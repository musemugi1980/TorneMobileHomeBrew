#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"

#include <flutter/plugin_registrar_windows.h>

#include "ake_socket.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  // Native AKE socket channels (IP TTL 3): the nasne refuses AKE
  // connections whose IP TTL exceeds 3, and dart:io cannot set the
  // TTL, so Windows uses a native Winsock socket like the other
  // platforms. Worker threads post their events back to this
  // window's message loop (see ake_socket.h).
  // GetRegistrarForPlugin returns the C handle; the C++ wrapper
  // (owned by the PluginRegistrarManager for the handle's lifetime)
  // is what AkeSocketRegister takes.
  auto* ake_registrar = flutter::PluginRegistrarManager::GetInstance()
                            ->GetRegistrar<flutter::PluginRegistrarWindows>(
                                flutter_controller_->engine()
                                    ->GetRegistrarForPlugin("AkeSocket"));
  AkeSocketRegister(ake_registrar, GetHandle());

  // The mini-player window control channel, registered the same
  // way as the AKE socket hub above.
  auto* window_registrar =
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(
              flutter_controller_->engine()->GetRegistrarForPlugin(
                  "WindowControl"));
  mini_window_control_ = std::make_unique<MiniWindowControl>();
  mini_window_control_->Register(
      window_registrar, GetHandle(),
      flutter_controller_->view()->GetNativeWindow());

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  // Remove the mini player's child subclass before the Flutter
  // view it is attached to goes away.
  mini_window_control_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // AKE socket worker threads post their events and connect results
  // to this thread with kAkeSocketMessage; consume those before
  // Flutter sees them (they are not window input).
  if (AkeSocketHandleMessage(message, wparam, lparam)) {
    return 0;
  }

  // The mini player's frame messages come before Flutter's
  // handling: its full-client sizing and resize hit testing
  // decide what the child view sees.
  if (mini_window_control_) {
    LRESULT mini_result = 0;
    if (mini_window_control_->HandleMessage(message, wparam, lparam,
                                            &mini_result)) {
      return mini_result;
    }
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
