#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>
#include <vector>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

  // Intercepts native Win32 paste commands (Ctrl+V, Chinese IME Ctrl+V,
  // WM_PASTE, and Windows 11 Win+V synthetic SendInput sequences) before
  // Flutter's Windows embedder can drop malformed scancode==0 events.
  bool HandlePreDispatchMessage(MSG* msg);

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void TriggerNativePaste(bool is_synthetic);
  bool StartNativeFileDrag(const std::vector<std::wstring>& paths);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Channel used to notify Dart when native Win32 Ctrl+V / Win+V arrives
  // and to invoke native Win32 OLE file drag-out.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      paste_channel_;

  ULONGLONG last_synthetic_ctrl_tick_ = 0;
  ULONGLONG last_paste_tick_ = 0;
  ULONGLONG last_clipboard_update_tick_ = 0;
  bool swallow_next_v_keyup_ = false;
  bool clipboard_listener_registered_ = false;
  bool is_dragging_files_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
