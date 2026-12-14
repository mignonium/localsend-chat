#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <ole2.h>
#include <shlobj.h>

#include <cstring>
#include <optional>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"

namespace {

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) {
    return {};
  }
  const int needed = ::MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  if (needed <= 0) {
    return {};
  }
  std::wstring result(static_cast<size_t>(needed), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                        result.data(), needed);
  return result;
}

class SimpleDropSource final : public IDropSource {
 public:
  SimpleDropSource() = default;

  IFACEMETHODIMP QueryInterface(REFIID riid, void** ppv) override {
    if (!ppv) {
      return E_POINTER;
    }
    if (riid == IID_IUnknown || riid == IID_IDropSource) {
      *ppv = static_cast<IDropSource*>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }

  IFACEMETHODIMP_(ULONG) AddRef() override {
    return static_cast<ULONG>(::InterlockedIncrement(&ref_count_));
  }

  IFACEMETHODIMP_(ULONG) Release() override {
    const LONG remaining = ::InterlockedDecrement(&ref_count_);
    if (remaining == 0) {
      delete this;
    }
    return static_cast<ULONG>(remaining);
  }

  IFACEMETHODIMP QueryContinueDrag(BOOL escape_pressed,
                                   DWORD key_state) override {
    if (escape_pressed) {
      return DRAGDROP_S_CANCEL;
    }
    if ((key_state & MK_LBUTTON) == 0U) {
      return DRAGDROP_S_DROP;
    }
    return S_OK;
  }

  IFACEMETHODIMP GiveFeedback(DWORD effect) override {
    return DRAGDROP_S_USEDEFAULTCURSORS;
  }

 private:
  ~SimpleDropSource() = default;
  LONG ref_count_ = 1;
};

class FileDropDataObject final : public IDataObject {
 public:
  explicit FileDropDataObject(std::vector<std::wstring> paths)
      : paths_(std::move(paths)) {}

  IFACEMETHODIMP QueryInterface(REFIID riid, void** ppv) override {
    if (!ppv) {
      return E_POINTER;
    }
    if (riid == IID_IUnknown || riid == IID_IDataObject) {
      *ppv = static_cast<IDataObject*>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }

  IFACEMETHODIMP_(ULONG) AddRef() override {
    return static_cast<ULONG>(::InterlockedIncrement(&ref_count_));
  }

  IFACEMETHODIMP_(ULONG) Release() override {
    const LONG remaining = ::InterlockedDecrement(&ref_count_);
    if (remaining == 0) {
      delete this;
    }
    return static_cast<ULONG>(remaining);
  }

  IFACEMETHODIMP GetData(FORMATETC* pfe, STGMEDIUM* pmed) override {
    if (!pfe || !pmed) {
      return E_INVALIDARG;
    }
    if (!IsHDropFormat(pfe)) {
      return DV_E_FORMATETC;
    }
    HGLOBAL hglobal = CreateHDropGlobal();
    if (!hglobal) {
      return E_OUTOFMEMORY;
    }
    pmed->tymed = TYMED_HGLOBAL;
    pmed->hGlobal = hglobal;
    pmed->pUnkForRelease = nullptr;
    return S_OK;
  }

  IFACEMETHODIMP GetDataHere(FORMATETC* pfe, STGMEDIUM* pmed) override {
    return E_NOTIMPL;
  }

  IFACEMETHODIMP QueryGetData(FORMATETC* pfe) override {
    return IsHDropFormat(pfe) ? S_OK : DV_E_FORMATETC;
  }

  IFACEMETHODIMP GetCanonicalFormatEtc(FORMATETC* pfe_in,
                                       FORMATETC* pfe_out) override {
    if (pfe_out) {
      pfe_out->ptd = nullptr;
    }
    return E_NOTIMPL;
  }

  IFACEMETHODIMP SetData(FORMATETC* pfe, STGMEDIUM* pmed,
                         BOOL release) override {
    return E_NOTIMPL;
  }

  IFACEMETHODIMP EnumFormatEtc(DWORD direction,
                               IEnumFORMATETC** ppenum) override {
    if (!ppenum) {
      return E_POINTER;
    }
    *ppenum = nullptr;
    if (direction != DATADIR_GET) {
      return E_NOTIMPL;
    }
    FORMATETC fmt = {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    return ::SHCreateStdEnumFmtEtc(1U, &fmt, ppenum);
  }

  IFACEMETHODIMP DAdvise(FORMATETC* pfe, DWORD advf, IAdviseSink* sink,
                         DWORD* connection) override {
    if (connection) {
      *connection = 0;
    }
    return OLE_E_ADVISENOTSUPPORTED;
  }

  IFACEMETHODIMP DUnadvise(DWORD connection) override {
    return OLE_E_ADVISENOTSUPPORTED;
  }

  IFACEMETHODIMP EnumDAdvise(IEnumSTATDATA** ppenum) override {
    if (ppenum) {
      *ppenum = nullptr;
    }
    return OLE_E_ADVISENOTSUPPORTED;
  }

 private:
  ~FileDropDataObject() = default;

  static bool IsHDropFormat(const FORMATETC* pfe) {
    return pfe != nullptr && pfe->cfFormat == CF_HDROP &&
           pfe->dwAspect == DVASPECT_CONTENT &&
           (pfe->tymed & TYMED_HGLOBAL) != 0U;
  }

  HGLOBAL CreateHDropGlobal() const {
    size_t total_chars = 1;  // Double-null terminator
    for (const auto& path : paths_) {
      total_chars += path.size() + 1;
    }
    const SIZE_T total_bytes =
        sizeof(DROPFILES) + total_chars * sizeof(wchar_t);
    HGLOBAL hglobal = ::GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, total_bytes);
    if (!hglobal) {
      return nullptr;
    }
    void* raw = ::GlobalLock(hglobal);
    if (!raw) {
      ::GlobalFree(hglobal);
      return nullptr;
    }
    auto* df = static_cast<DROPFILES*>(raw);
    df->pFiles = static_cast<DWORD>(sizeof(DROPFILES));
    df->pt = POINT{0, 0};
    df->fNC = FALSE;
    df->fWide = TRUE;

    auto* dst = reinterpret_cast<wchar_t*>(
        static_cast<BYTE*>(raw) + sizeof(DROPFILES));
    for (const auto& path : paths_) {
      const size_t len_with_null = path.size() + 1;
      std::memcpy(dst, path.c_str(), len_with_null * sizeof(wchar_t));
      dst += len_with_null;
    }
    *dst = L'\0';

    ::GlobalUnlock(hglobal);
    return hglobal;
  }

  std::vector<std::wstring> paths_;
  LONG ref_count_ = 1;
};

}  // namespace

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
  paste_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "startNativeFileDrag") {
          const auto* list =
              std::get_if<flutter::EncodableList>(call.arguments());
          if (!list || list->empty()) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          std::vector<std::wstring> valid_paths;
          valid_paths.reserve(list->size());
          for (const auto& item : *list) {
            const auto* utf8 = std::get_if<std::string>(&item);
            if (!utf8 || utf8->empty()) {
              continue;
            }
            std::wstring wide = Utf8ToWide(*utf8);
            if (!wide.empty() &&
                ::GetFileAttributesW(wide.c_str()) != INVALID_FILE_ATTRIBUTES) {
              valid_paths.push_back(std::move(wide));
            }
          }
          const bool dropped = StartNativeFileDrag(valid_paths);
          result->Success(flutter::EncodableValue(dropped));
          return;
        }
        result->NotImplemented();
      });
  clipboard_listener_registered_ =
      (::AddClipboardFormatListener(GetHandle()) == TRUE);
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  return true;
}

bool FlutterWindow::StartNativeFileDrag(
    const std::vector<std::wstring>& paths) {
  if (is_dragging_files_ || paths.empty()) {
    return false;
  }
  // Ensure the primary mouse button is still physically held when starting drag.
  if ((::GetAsyncKeyState(VK_LBUTTON) & 0x8000) == 0) {
    return false;
  }

  is_dragging_files_ = true;
  ::ReleaseCapture();

  auto* data_object = new FileDropDataObject(paths);
  auto* drop_source = new SimpleDropSource();
  DWORD effect = DROPEFFECT_NONE;
  const HRESULT hr =
      ::DoDragDrop(data_object, drop_source, DROPEFFECT_COPY, &effect);

  data_object->Release();
  drop_source->Release();
  is_dragging_files_ = false;

  // Reset Flutter's pointer arena cleanly since DoDragDrop consumed WM_LBUTTONUP.
  if (flutter_controller_ && flutter_controller_->view()) {
    HWND view_hwnd = flutter_controller_->view()->GetNativeWindow();
    if (view_hwnd) {
      ::PostMessageW(view_hwnd, WM_CANCELMODE, 0, 0);
      ::PostMessageW(view_hwnd, WM_LBUTTONUP, 0, 0);
    }
  }

  return (hr == DRAGDROP_S_DROP && effect != DROPEFFECT_NONE);
}

void FlutterWindow::OnDestroy() {
  if (clipboard_listener_registered_) {
    ::RemoveClipboardFormatListener(GetHandle());
    clipboard_listener_registered_ = false;
  }
  if (paste_channel_) {
    paste_channel_->SetMethodCallHandler(nullptr);
    paste_channel_ = nullptr;
  }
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
