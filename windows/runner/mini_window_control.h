// Windows mini-player window control (plan 185 supplement,
// adopted from tak's KAI derivative).
//
// Registers the com.markun.tmhb/window_control method channel.
// Entering mini mode turns the top-level window into a frameless,
// freely resizable, optionally topmost rectangle at the
// remembered geometry; leaving restores the saved style,
// extended style, placement and topmost state. The Flutter
// view, playback session and player are untouched throughout.
#ifndef RUNNER_MINI_WINDOW_CONTROL_H_
#define RUNNER_MINI_WINDOW_CONTROL_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/plugin_registrar.h>
#include <windows.h>

#include <memory>

class MiniWindowControl {
 public:
  MiniWindowControl() = default;
  ~MiniWindowControl();

  MiniWindowControl(const MiniWindowControl&) = delete;
  MiniWindowControl& operator=(const MiniWindowControl&) = delete;

  // Registers the channel. |window| is the top-level HWND and
  // |view| the Flutter child HWND filling its client area.
  void Register(flutter::PluginRegistrar* registrar, HWND window, HWND view);

  // Handles the mini-mode window messages (full-client
  // WM_NCCALCSIZE, resize hit testing, minimum track size and
  // work-area clamping). Returns true when consumed.
  bool HandleMessage(UINT message, WPARAM wparam, LPARAM lparam,
                     LRESULT* result);

 private:
  bool Enter(const flutter::EncodableValue* arguments);
  bool Exit();
  bool SetPinned(bool pinned);
  bool Drag() const;
  flutter::EncodableValue Geometry() const;
  void ClampToWorkArea() const;
  void RestoreFramePolicy();
  void RollbackEnter();

  HWND window_ = nullptr;
  HWND view_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  bool active_ = false;
  bool pinned_ = true;
  bool child_hook_ = false;
  bool dwm_override_ = false;
  WINDOWPLACEMENT normal_placement_{};
  LONG_PTR normal_style_ = 0;
  LONG_PTR normal_exstyle_ = 0;
  bool normal_topmost_ = false;
};

#endif  // RUNNER_MINI_WINDOW_CONTROL_H_
