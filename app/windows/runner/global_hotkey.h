#ifndef RUNNER_GLOBAL_HOTKEY_H_
#define RUNNER_GLOBAL_HOTKEY_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

// Runner-owned Windows system-wide hotkey: Ctrl+Alt+Shift+B.
//
// Exposes the method channel `baidupcs/global_hotkey`:
//   register()   -> {ok, registered, hotkey, alreadyRegistered?, errorCode?, error?}
//   unregister() -> {ok, registered, hotkey, wasRegistered?, errorCode?, error?}
//
// The hotkey is registered with RegisterHotKey against the top-level Flutter
// window HWND using MOD_CONTROL | MOD_ALT | MOD_SHIFT | MOD_NOREPEAT and 'B'.
// It keeps working while the window is hidden to the tray or minimized because
// WM_HOTKEY is posted to that same top-level window. Failures (for example
// ERROR_HOTKEY_ALREADY_REGISTERED when another app owns the combination) are
// returned as structured error maps with the Win32 code and system message;
// they never crash the runner. Repeated register/unregister calls are
// idempotent. A matching WM_HOTKEY is answered by invoking `onHotkey` on the
// channel (non-blocking) and consuming the message.
class GlobalHotkey {
 public:
  GlobalHotkey();
  ~GlobalHotkey();

  GlobalHotkey(const GlobalHotkey&) = delete;
  GlobalHotkey& operator=(const GlobalHotkey&) = delete;

  // Installs the method-channel handler for |window| on |messenger|. Does not
  // register the OS hotkey until Dart calls `register`.
  void Register(flutter::BinaryMessenger* messenger, HWND window);

  // Handles a window message; returns true when it was a WM_HOTKEY addressed
  // to this class's hotkey id (consumed by the runner).
  bool HandleMessage(UINT message, WPARAM wparam);

  // Unregisters the OS hotkey (if held), removes the channel handler and
  // releases all state. Idempotent; called before window destruction.
  void Reset();

 private:
  class Impl;
  std::unique_ptr<Impl> impl_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_GLOBAL_HOTKEY_H_
