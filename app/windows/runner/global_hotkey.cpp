#include "global_hotkey.h"

#include <flutter/standard_method_codec.h>

#include <cstdint>
#include <string>

#ifndef MOD_NOREPEAT
#define MOD_NOREPEAT 0x4000
#endif

namespace {

constexpr char kChannelName[] = "baidupcs/global_hotkey";
constexpr char kHotkeyLabel[] = "Ctrl+Alt+Shift+B";
// RegisterHotKey application ids must be in 0x0000..0xBFFF. Fixed private id.
constexpr UINT kHotkeyId = 0xB0B1;
constexpr UINT kHotkeyModifiers =
    MOD_CONTROL | MOD_ALT | MOD_SHIFT | MOD_NOREPEAT;
constexpr UINT kHotkeyVirtualKey = 'B';

std::string WideToUtf8(LPCWSTR text, int length) {
  if (text == nullptr || length <= 0) {
    return std::string();
  }
  const int needed = ::WideCharToMultiByte(CP_UTF8, 0, text, length, nullptr, 0,
                                          nullptr, nullptr);
  if (needed <= 0) {
    return std::string();
  }
  std::string out(static_cast<size_t>(needed), '\0');
  if (::WideCharToMultiByte(CP_UTF8, 0, text, length, out.data(), needed,
                            nullptr, nullptr) <= 0) {
    return std::string();
  }
  return out;
}

std::string TrimAsciiWhitespace(std::string value) {
  const char* whitespace = " \t\r\n";
  const size_t first = value.find_first_not_of(whitespace);
  if (first == std::string::npos) {
    return std::string();
  }
  const size_t last = value.find_last_not_of(whitespace);
  return value.substr(first, last - first + 1);
}

// Formats a Win32 error using the system message table, falling back to a
// stable English description when FormatMessage has no text for |code|.
std::string DescribeWindowsError(DWORD code, const char* operation) {
  std::string message;
  LPWSTR buffer = nullptr;
  const DWORD length = ::FormatMessageW(
      FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM |
          FORMAT_MESSAGE_IGNORE_INSERTS,
      nullptr, code, 0, reinterpret_cast<LPWSTR>(&buffer), 0, nullptr);
  if (length > 0 && buffer != nullptr) {
    message = TrimAsciiWhitespace(
        WideToUtf8(buffer, static_cast<int>(length)));
  }
  if (buffer != nullptr) {
    ::LocalFree(buffer);
  }
  if (message.empty()) {
    message = std::string(operation) + " failed for Ctrl+Alt+Shift+B (Windows error " +
              std::to_string(static_cast<unsigned long>(code)) + ").";
  }
  return message;
}

flutter::EncodableMap MakeRegisterSuccess(bool already_registered) {
  flutter::EncodableMap map;
  map[flutter::EncodableValue("ok")] = flutter::EncodableValue(true);
  map[flutter::EncodableValue("registered")] = flutter::EncodableValue(true);
  map[flutter::EncodableValue("hotkey")] =
      flutter::EncodableValue(kHotkeyLabel);
  if (already_registered) {
    map[flutter::EncodableValue("alreadyRegistered")] =
        flutter::EncodableValue(true);
  }
  return map;
}

flutter::EncodableMap MakeUnregisterSuccess(bool was_registered) {
  flutter::EncodableMap map;
  map[flutter::EncodableValue("ok")] = flutter::EncodableValue(true);
  map[flutter::EncodableValue("registered")] = flutter::EncodableValue(false);
  map[flutter::EncodableValue("hotkey")] =
      flutter::EncodableValue(kHotkeyLabel);
  if (was_registered) {
    map[flutter::EncodableValue("wasRegistered")] =
        flutter::EncodableValue(true);
  }
  return map;
}

flutter::EncodableMap MakeFailure(DWORD error_code, const char* operation,
                                  bool still_registered) {
  const DWORD code = error_code == 0 ? ERROR_GEN_FAILURE : error_code;
  flutter::EncodableMap map;
  map[flutter::EncodableValue("ok")] = flutter::EncodableValue(false);
  map[flutter::EncodableValue("registered")] =
      flutter::EncodableValue(still_registered);
  map[flutter::EncodableValue("hotkey")] =
      flutter::EncodableValue(kHotkeyLabel);
  map[flutter::EncodableValue("errorCode")] =
      flutter::EncodableValue(static_cast<int32_t>(code));
  map[flutter::EncodableValue("error")] =
      flutter::EncodableValue(DescribeWindowsError(code, operation));
  return map;
}

}  // namespace

class GlobalHotkey::Impl {
 public:
  explicit Impl(HWND window) : window_(window) {}

  ~Impl() { Reset(); }

  bool registered() const { return registered_; }

  flutter::EncodableMap RegisterGlobalHotkey() {
    if (registered_) {
      return MakeRegisterSuccess(true);
    }
    if (window_ == nullptr || !::IsWindow(window_)) {
      return MakeFailure(ERROR_INVALID_WINDOW_HANDLE, "RegisterHotKey", false);
    }
    if (!::RegisterHotKey(window_, kHotkeyId, kHotkeyModifiers,
                          kHotkeyVirtualKey)) {
      return MakeFailure(::GetLastError(), "RegisterHotKey", false);
    }
    registered_ = true;
    return MakeRegisterSuccess(false);
  }

  flutter::EncodableMap UnregisterGlobalHotkey() {
    if (!registered_) {
      return MakeUnregisterSuccess(false);
    }
    if (window_ == nullptr || !::IsWindow(window_)) {
      return MakeFailure(ERROR_INVALID_WINDOW_HANDLE, "UnregisterHotKey", true);
    }
    if (!::UnregisterHotKey(window_, kHotkeyId)) {
      return MakeFailure(::GetLastError(), "UnregisterHotKey", true);
    }
    registered_ = false;
    return MakeUnregisterSuccess(true);
  }

  void Reset() {
    if (registered_) {
      // Best effort during destruction: the window (and therefore any
      // window-bound hotkey) may already be going away.
      if (window_ != nullptr && ::IsWindow(window_)) {
        ::UnregisterHotKey(window_, kHotkeyId);
      }
      registered_ = false;
    }
    window_ = nullptr;
  }

 private:
  HWND window_ = nullptr;
  bool registered_ = false;
};

GlobalHotkey::GlobalHotkey() = default;

GlobalHotkey::~GlobalHotkey() { Reset(); }

void GlobalHotkey::Register(flutter::BinaryMessenger* messenger, HWND window) {
  if (channel_ != nullptr || messenger == nullptr) {
    return;
  }
  impl_ = std::make_unique<Impl>(window);
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (impl_ == nullptr) {
          result->Error("not_initialized", "global hotkey is not initialized");
          return;
        }
        if (call.method_name().compare("register") == 0) {
          result->Success(flutter::EncodableValue(
              impl_->RegisterGlobalHotkey()));
          return;
        }
        if (call.method_name().compare("unregister") == 0) {
          result->Success(flutter::EncodableValue(
              impl_->UnregisterGlobalHotkey()));
          return;
        }
        result->NotImplemented();
      });
}

bool GlobalHotkey::HandleMessage(UINT message, WPARAM wparam) {
  if (message != WM_HOTKEY || wparam != static_cast<WPARAM>(kHotkeyId)) {
    return false;
  }
  if (impl_ == nullptr || !impl_->registered()) {
    // Stale hotkey notification after unregister; consume it quietly.
    return true;
  }
  if (channel_ != nullptr) {
    flutter::EncodableMap payload;
    payload[flutter::EncodableValue("hotkey")] =
        flutter::EncodableValue(kHotkeyLabel);
    channel_->InvokeMethod(
        "onHotkey",
        std::make_unique<flutter::EncodableValue>(std::move(payload)));
  }
  return true;
}

void GlobalHotkey::Reset() {
  if (channel_ != nullptr) {
    channel_->SetMethodCallHandler(nullptr);
    channel_.reset();
  }
  if (impl_ != nullptr) {
    impl_->Reset();
    impl_.reset();
  }
}
