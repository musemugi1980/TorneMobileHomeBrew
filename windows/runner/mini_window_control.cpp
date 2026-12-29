#include "mini_window_control.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <flutter_windows.h>
#include <flutter/standard_method_codec.h>
#include <windowsx.h>

#include <algorithm>
#include <cmath>

namespace {

constexpr UINT kClampMiniMessage = WM_APP + 0x372;
constexpr UINT_PTR kMiniChildSubclass = 1;

int MonitorDpi(HMONITOR monitor) {
  const int dpi = static_cast<int>(FlutterDesktopGetDpiForMonitor(monitor));
  return (dpi >= 48 && dpi <= 960) ? dpi : 96;
}

int ScaleDimension(int value, int from_dpi, int to_dpi) {
  if (from_dpi <= 0) from_dpi = 96;
  const double scaled =
      static_cast<double>(value) * static_cast<double>(to_dpi) / from_dpi;
  return std::max(1, static_cast<int>(std::lround(scaled)));
}

const flutter::EncodableValue* Lookup(const flutter::EncodableValue* args,
                                      const char* key) {
  const auto* map = std::get_if<flutter::EncodableMap>(args);
  if (!map) return nullptr;
  const auto it = map->find(flutter::EncodableValue(key));
  return it == map->end() ? nullptr : &it->second;
}

bool ReadInt(const flutter::EncodableValue* args, const char* key, int* out) {
  const auto* value = Lookup(args, key);
  if (!value) return false;
  if (const auto* v = std::get_if<int32_t>(value)) {
    *out = *v;
    return true;
  }
  if (const auto* v = std::get_if<int64_t>(value)) {
    if (*v < -1000000 || *v > 1000000) return false;
    *out = static_cast<int>(*v);
    return true;
  }
  if (const auto* v = std::get_if<double>(value)) {
    if (!std::isfinite(*v) || *v < -1000000 || *v > 1000000) return false;
    *out = static_cast<int>(std::lround(*v));
    return true;
  }
  return false;
}

bool ReadBool(const flutter::EncodableValue* args, const char* key,
              bool fallback) {
  const auto* value = Lookup(args, key);
  if (value) {
    if (const auto* v = std::get_if<bool>(value)) return *v;
  }
  return fallback;
}

// Classifies the resize border of the mini rectangle. The
// Flutter child covers the whole client area, so its subclass
// lets only these edge pixels fall through to the top-level
// window, whose WM_NCHITTEST answers with the same codes.
LRESULT ResizeHitTest(HWND window, LPARAM point) {
  RECT outer{};
  if (!::GetWindowRect(window, &outer)) return HTCLIENT;
  const int dpi =
      MonitorDpi(::MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST));
  const int edge = ScaleDimension(8, 96, dpi);
  const int x = GET_X_LPARAM(point);
  const int y = GET_Y_LPARAM(point);
  const bool left = x >= outer.left && x < outer.left + edge;
  const bool right = x < outer.right && x >= outer.right - edge;
  const bool top = y >= outer.top && y < outer.top + edge;
  const bool bottom = y < outer.bottom && y >= outer.bottom - edge;
  if (top && left) return HTTOPLEFT;
  if (top && right) return HTTOPRIGHT;
  if (bottom && left) return HTBOTTOMLEFT;
  if (bottom && right) return HTBOTTOMRIGHT;
  if (left) return HTLEFT;
  if (right) return HTRIGHT;
  if (top) return HTTOP;
  if (bottom) return HTBOTTOM;
  return HTCLIENT;
}

LRESULT CALLBACK MiniChildHitTest(HWND view, UINT message, WPARAM wparam,
                                  LPARAM lparam, UINT_PTR id,
                                  DWORD_PTR parent_handle) {
  if (message == WM_NCDESTROY) {
    ::RemoveWindowSubclass(view, MiniChildHitTest, id);
  } else if (message == WM_NCHITTEST &&
             ResizeHitTest(reinterpret_cast<HWND>(parent_handle), lparam) !=
                 HTCLIENT) {
    return HTTRANSPARENT;
  }
  return ::DefSubclassProc(view, message, wparam, lparam);
}

RECT ClampRectToWork(RECT rect, const RECT& work, int min_width,
                     int min_height) {
  const int work_width = static_cast<int>(work.right - work.left);
  const int work_height = static_cast<int>(work.bottom - work.top);
  int width = static_cast<int>(rect.right - rect.left);
  int height = static_cast<int>(rect.bottom - rect.top);
  width = std::min(std::max(width, std::min(min_width, work_width)),
                   work_width);
  height = std::min(std::max(height, std::min(min_height, work_height)),
                    work_height);
  const int x = std::min(std::max(static_cast<int>(rect.left),
                                  static_cast<int>(work.left)),
                         static_cast<int>(work.right) - width);
  const int y = std::min(std::max(static_cast<int>(rect.top),
                                  static_cast<int>(work.top)),
                         static_cast<int>(work.bottom) - height);
  return RECT{x, y, x + width, y + height};
}

}  // namespace

MiniWindowControl::~MiniWindowControl() { RestoreFramePolicy(); }

void MiniWindowControl::Register(flutter::PluginRegistrar* registrar,
                                 HWND window, HWND view) {
  window_ = window;
  view_ = view;
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      registrar->messenger(), "com.markun.tmhb/window_control",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const auto& method = call.method_name();
        if (method == "enterMiniPlayer") {
          result->Success(flutter::EncodableValue(Enter(call.arguments())));
        } else if (method == "exitMiniPlayer") {
          result->Success(flutter::EncodableValue(Exit()));
        } else if (method == "miniPlayerGeometry") {
          result->Success(Geometry());
        } else if (method == "setMiniPlayerPinned") {
          result->Success(flutter::EncodableValue(
              SetPinned(ReadBool(call.arguments(), "pinned", true))));
        } else if (method == "dragMiniPlayer") {
          result->Success(flutter::EncodableValue(Drag()));
        } else {
          result->NotImplemented();
        }
      });
}

bool MiniWindowControl::Enter(const flutter::EncodableValue* arguments) {
  if (!window_ || !::IsWindow(window_)) return false;
  if (active_) return true;

  normal_placement_.length = sizeof(normal_placement_);
  if (!::GetWindowPlacement(window_, &normal_placement_)) return false;
  normal_style_ = ::GetWindowLongPtrW(window_, GWL_STYLE);
  normal_exstyle_ = ::GetWindowLongPtrW(window_, GWL_EXSTYLE);
  normal_topmost_ = (normal_exstyle_ & WS_EX_TOPMOST) != 0;

  int saved_x = 0;
  int saved_y = 0;
  int saved_width = 0;
  int saved_height = 0;
  int saved_dpi = 96;
  const bool saved = ReadInt(arguments, "x", &saved_x) &&
                     ReadInt(arguments, "y", &saved_y) &&
                     ReadInt(arguments, "width", &saved_width) &&
                     ReadInt(arguments, "height", &saved_height) &&
                     saved_width >= 160 && saved_width <= 16000 &&
                     saved_height >= 90 && saved_height <= 16000;
  ReadInt(arguments, "dpi", &saved_dpi);
  if (saved_dpi < 48 || saved_dpi > 960) saved_dpi = 96;
  pinned_ = ReadBool(arguments, "pinned", true);

  HMONITOR monitor;
  if (saved) {
    const RECT remembered{saved_x, saved_y, saved_x + saved_width,
                          saved_y + saved_height};
    monitor = ::MonitorFromRect(&remembered, MONITOR_DEFAULTTONEAREST);
  } else {
    monitor = ::MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST);
  }
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (!::GetMonitorInfoW(monitor, &info)) return false;
  const int dpi = MonitorDpi(monitor);
  const int margin = ScaleDimension(16, 96, dpi);
  const int width =
      saved ? ScaleDimension(saved_width, saved_dpi, dpi)
            : ScaleDimension(480, 96, dpi);
  const int height =
      saved ? ScaleDimension(saved_height, saved_dpi, dpi)
            : ScaleDimension(270, 96, dpi);
  RECT target{
      saved ? saved_x : static_cast<int>(info.rcWork.right) - width - margin,
      saved ? saved_y : static_cast<int>(info.rcWork.bottom) - height - margin,
      0, 0};
  target.right = target.left + width;
  target.bottom = target.top + height;
  target = ClampRectToWork(target, info.rcWork, ScaleDimension(320, 96, dpi),
                           ScaleDimension(180, 96, dpi));

  if (view_ && ::IsWindow(view_) &&
      !::SetWindowSubclass(view_, MiniChildHitTest, kMiniChildSubclass,
                           reinterpret_cast<DWORD_PTR>(window_))) {
    return false;
  }
  child_hook_ = view_ && ::IsWindow(view_);

  ::ShowWindow(window_, SW_RESTORE);
  active_ = true;
  const DWMNCRENDERINGPOLICY policy = DWMNCRP_DISABLED;
  dwm_override_ = SUCCEEDED(::DwmSetWindowAttribute(
      window_, DWMWA_NCRENDERING_POLICY, &policy, sizeof(policy)));
  ::SetWindowLongPtrW(window_, GWL_STYLE,
                      WS_POPUP | WS_THICKFRAME | WS_VISIBLE);
  LONG_PTR exstyle = normal_exstyle_ & ~(WS_EX_WINDOWEDGE | WS_EX_CLIENTEDGE |
                                         WS_EX_DLGMODALFRAME);
  if (pinned_) {
    exstyle |= WS_EX_TOPMOST;
  } else {
    exstyle &= ~WS_EX_TOPMOST;
  }
  ::SetWindowLongPtrW(window_, GWL_EXSTYLE, exstyle);
  if (!::SetWindowPos(window_, pinned_ ? HWND_TOPMOST : HWND_NOTOPMOST,
                      target.left, target.top,
                      target.right - target.left,
                      target.bottom - target.top,
                      SWP_NOOWNERZORDER | SWP_FRAMECHANGED | SWP_SHOWWINDOW)) {
    RollbackEnter();
    return false;
  }
  return true;
}

void MiniWindowControl::RollbackEnter() {
  active_ = false;
  RestoreFramePolicy();
  ::SetWindowLongPtrW(window_, GWL_STYLE, normal_style_);
  ::SetWindowLongPtrW(window_, GWL_EXSTYLE, normal_exstyle_);
  ::SetWindowPlacement(window_, &normal_placement_);
  ::SetWindowPos(window_, normal_topmost_ ? HWND_TOPMOST : HWND_NOTOPMOST, 0,
                 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOOWNERZORDER |
                     SWP_FRAMECHANGED);
}

bool MiniWindowControl::Exit() {
  if (!active_ || !window_ || !::IsWindow(window_)) return false;
  active_ = false;
  RestoreFramePolicy();
  ::SetWindowLongPtrW(window_, GWL_STYLE, normal_style_);
  ::SetWindowLongPtrW(window_, GWL_EXSTYLE, normal_exstyle_);
  ::SetWindowPlacement(window_, &normal_placement_);
  ::SetWindowPos(window_, normal_topmost_ ? HWND_TOPMOST : HWND_NOTOPMOST, 0,
                 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOOWNERZORDER |
                     SWP_FRAMECHANGED);
  // A monitor may have disappeared while mini was open; pull a
  // normal window that landed nowhere back into a work area.
  if (!::IsZoomed(window_)) {
    RECT rect{};
    if (::GetWindowRect(window_, &rect) &&
        !::MonitorFromRect(&rect, MONITOR_DEFAULTTONULL)) {
      ClampToWorkArea();
    }
  }
  return true;
}

bool MiniWindowControl::SetPinned(bool pinned) {
  if (!active_ || !window_ || !::IsWindow(window_)) return false;
  if (!::SetWindowPos(window_, pinned ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0,
                      0, 0,
                      SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE |
                          SWP_NOOWNERZORDER)) {
    return false;
  }
  pinned_ = pinned;
  return true;
}

bool MiniWindowControl::Drag() const {
  if (!active_ || !window_ || !(::GetKeyState(VK_LBUTTON) & 0x8000)) {
    return false;
  }
  POINT point{};
  if (!::GetCursorPos(&point)) return false;
  ::ReleaseCapture();
  return ::PostMessageW(window_, WM_NCLBUTTONDOWN, HTCAPTION,
                        MAKELPARAM(point.x, point.y)) != FALSE;
}

flutter::EncodableValue MiniWindowControl::Geometry() const {
  RECT rect{};
  if (!active_ || !window_ || !::GetWindowRect(window_, &rect) ||
      ::IsIconic(window_)) {
    return flutter::EncodableValue();
  }
  const int dpi = MonitorDpi(
      ::MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST));
  using Value = flutter::EncodableValue;
  return Value(flutter::EncodableMap{
      {Value("x"), Value(static_cast<int>(rect.left))},
      {Value("y"), Value(static_cast<int>(rect.top))},
      {Value("width"), Value(static_cast<int>(rect.right - rect.left))},
      {Value("height"), Value(static_cast<int>(rect.bottom - rect.top))},
      {Value("dpi"), Value(dpi)},
      {Value("pinned"), Value(pinned_)},
  });
}

void MiniWindowControl::ClampToWorkArea() const {
  if (!window_ || !::IsWindow(window_) || ::IsIconic(window_)) return;
  RECT rect{};
  if (!::GetWindowRect(window_, &rect)) return;
  HMONITOR monitor = ::MonitorFromRect(&rect, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (!::GetMonitorInfoW(monitor, &info)) return;
  const int dpi = MonitorDpi(monitor);
  const RECT clamped =
      ClampRectToWork(rect, info.rcWork,
                      active_ ? ScaleDimension(320, 96, dpi) : 1,
                      active_ ? ScaleDimension(180, 96, dpi) : 1);
  if (clamped.left == rect.left && clamped.top == rect.top &&
      clamped.right == rect.right && clamped.bottom == rect.bottom) {
    return;
  }
  ::SetWindowPos(window_, nullptr, clamped.left, clamped.top,
                 clamped.right - clamped.left, clamped.bottom - clamped.top,
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
}

void MiniWindowControl::RestoreFramePolicy() {
  if (child_hook_) {
    if (view_ && ::IsWindow(view_)) {
      ::RemoveWindowSubclass(view_, MiniChildHitTest, kMiniChildSubclass);
    }
    child_hook_ = false;
  }
  if (dwm_override_) {
    if (window_ && ::IsWindow(window_)) {
      const DWMNCRENDERINGPOLICY normal = DWMNCRP_USEWINDOWSTYLE;
      ::DwmSetWindowAttribute(window_, DWMWA_NCRENDERING_POLICY, &normal,
                              sizeof(normal));
    }
    dwm_override_ = false;
  }
}

bool MiniWindowControl::HandleMessage(UINT message, WPARAM wparam,
                                      LPARAM lparam, LRESULT* result) {
  if (!active_) return false;
  *result = 0;
  switch (message) {
    case WM_NCCALCSIZE:
      // Keep the incoming rectangle: the client covers the
      // whole mini window, with no caption strip.
      return true;
    case WM_NCHITTEST:
      *result = ResizeHitTest(window_, lparam);
      return true;
    case kClampMiniMessage:
      ClampToWorkArea();
      return true;
    case WM_EXITSIZEMOVE:
      ClampToWorkArea();
      return false;
    case WM_DPICHANGED:
    case WM_DISPLAYCHANGE:
      ::PostMessageW(window_, kClampMiniMessage, 0, 0);
      return false;
    case WM_GETMINMAXINFO: {
      if (!lparam) return false;
      auto* limits = reinterpret_cast<MINMAXINFO*>(lparam);
      HMONITOR monitor =
          ::MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST);
      MONITORINFO info{};
      info.cbSize = sizeof(info);
      if (!::GetMonitorInfoW(monitor, &info)) return false;
      const int dpi = MonitorDpi(monitor);
      const int work_width =
          static_cast<int>(info.rcWork.right - info.rcWork.left);
      const int work_height =
          static_cast<int>(info.rcWork.bottom - info.rcWork.top);
      limits->ptMinTrackSize.x =
          std::min(work_width, ScaleDimension(320, 96, dpi));
      limits->ptMinTrackSize.y =
          std::min(work_height, ScaleDimension(180, 96, dpi));
      return true;
    }
    default:
      (void)wparam;
      return false;
  }
}
