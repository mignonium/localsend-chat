#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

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
  paste_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "org.localsend.chat/windows_paste",
          &flutter::StandardMethodCodec::GetInstance());
  clipboard_listener_registered_ =
      (::AddClipboardFormatListener(GetHandle()) == TRUE);
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  return true;
}

void FlutterWindow::OnDestroy() {
  if (clipboard_listener_registered_) {
    ::RemoveClipboardFormatListener(GetHandle());
    clipboard_listener_registered_ = false;
  }
  paste_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::TriggerNativePaste(bool is_synthetic) {
  if (!paste_channel_) {
    return;
  }
  const ULONGLONG now = ::GetTickCount64();
  if (last_paste_tick_ != 0ULL && (now - last_paste_tick_) < 80ULL) {
    return;
  }
  last_paste_tick_ = now;
  paste_channel_->InvokeMethod(
      "onNativePaste",
      std::make_unique<flutter::EncodableValue>(is_synthetic));
}

bool FlutterWindow::HandlePreDispatchMessage(MSG* msg) {
  if (!msg || !paste_channel_) {
    return false;
  }

  if (msg->message == WM_PASTE) {
    TriggerNativePaste(true);
    return true;
  }

  if (msg->message == WM_KEYDOWN || msg->message == WM_SYSKEYDOWN) {
    const UINT scancode =
        static_cast<UINT>((static_cast<ULONG_PTR>(msg->lParam) >> 16) & 0xFFU);
    const bool is_repeat =
        (static_cast<ULONG_PTR>(msg->lParam) & 0x40000000ULL) != 0;

    if (msg->wParam == static_cast<WPARAM>(VK_CONTROL) ||
        msg->wParam == static_cast<WPARAM>(VK_LCONTROL) ||
        msg->wParam == static_cast<WPARAM>(VK_RCONTROL)) {
      if (scancode == 0U) {
        last_synthetic_ctrl_tick_ = ::GetTickCount64();
      }
      return false;
    }

    bool is_v_key = (msg->wParam == static_cast<WPARAM>('V'));
    if (!is_v_key && msg->wParam == static_cast<WPARAM>(VK_PROCESSKEY) &&
        scancode != 0U) {
      is_v_key = (::MapVirtualKeyW(scancode, MAPVK_VSC_TO_VK) ==
                  static_cast<UINT>('V'));
    }

    if (is_v_key) {
      const bool alt_down = (::GetKeyState(VK_MENU) & 0x8000) != 0;
      const bool ctrl_down =
          ((::GetKeyState(VK_CONTROL) & 0x8000) != 0) ||
          ((::GetAsyncKeyState(VK_CONTROL) & 0x8000) != 0);
      const bool synthetic_v = (scancode == 0U);
      const ULONGLONG now = ::GetTickCount64();
      const bool synthetic_ctrl_recent =
          last_synthetic_ctrl_tick_ != 0ULL &&
          (now - last_synthetic_ctrl_tick_) <= 350ULL;

      if (!alt_down && (ctrl_down || synthetic_v || synthetic_ctrl_recent)) {
        swallow_next_v_keyup_ = true;
        if (!is_repeat) {
          TriggerNativePaste(synthetic_v || synthetic_ctrl_recent);
        }
        return true;
      }
    }
  } else if (msg->message == WM_KEYUP || msg->message == WM_SYSKEYUP) {
    if (swallow_next_v_keyup_) {
      const UINT scancode =
          static_cast<UINT>((static_cast<ULONG_PTR>(msg->lParam) >> 16) & 0xFFU);
      bool is_v_key = (msg->wParam == static_cast<WPARAM>('V'));
      if (!is_v_key && scancode != 0U) {
        is_v_key = (::MapVirtualKeyW(scancode, MAPVK_VSC_TO_VK) ==
                    static_cast<UINT>('V'));
      }
      if (is_v_key) {
        swallow_next_v_keyup_ = false;
        return true;
      }
    }
  } else if (msg->message == WM_CHAR &&
             msg->wParam == static_cast<WPARAM>(0x16)) {
    // ASCII 0x16 (SYN) is Control+V; handle it if WM_KEYDOWN wasn't seen,
    // or swallow it if we already dispatched paste.
    const ULONGLONG now = ::GetTickCount64();
    if (last_paste_tick_ == 0ULL || (now - last_paste_tick_) > 250ULL) {
      TriggerNativePaste(true);
    }
    return true;
  }

  return false;
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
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
    case WM_CLIPBOARDUPDATE:
      if (paste_channel_) {
        const ULONGLONG now = ::GetTickCount64();
        if (last_clipboard_update_tick_ == 0ULL ||
            (now - last_clipboard_update_tick_) >= 150ULL) {
          last_clipboard_update_tick_ = now;
          paste_channel_->InvokeMethod("onWindowsClipboardChanged", nullptr);
        }
      }
      return 0;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
