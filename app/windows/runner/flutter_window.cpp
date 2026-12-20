#include "flutter_window.h"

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
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Runner-owned taskbar progress (correct TBPF_NORMAL fill for 0..1).
  taskbar_progress_ = std::make_unique<TaskbarProgress>();
  taskbar_progress_->Register(flutter_controller_->engine()->messenger(),
                              GetHandle());
  taskbar_button_created_message_ =
      ::RegisterWindowMessageW(L"TaskbarButtonCreated");

  // Runner-owned global show/hide hotkey (Ctrl+Alt+Shift+B). The channel is
  // installed lazily-safe here; the OS hotkey is only registered when Dart
  // parses the opt-in preference and calls `register`.
  global_hotkey_ = std::make_unique<GlobalHotkey>();
  global_hotkey_->Register(flutter_controller_->engine()->messenger(),
                           GetHandle());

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
  // Release the OS hotkey and remove the channel callback while the window
  // still exists, then tear down the taskbar overlay and Flutter controller.
  if (global_hotkey_) {
    global_hotkey_->Reset();
    global_hotkey_.reset();
  }
  if (taskbar_progress_) {
    taskbar_progress_->Reset();
    taskbar_progress_.reset();
  }
  taskbar_button_created_message_ = 0;

  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Explorer (re)creates the taskbar button when a hidden window is shown
  // again or after an Explorer restart. Re-apply the last visible progress so
  // the overlay survives hide-to-tray with unchanged progress.
  if (taskbar_button_created_message_ != 0 &&
      message == taskbar_button_created_message_) {
    if (taskbar_progress_) {
      taskbar_progress_->Reapply();
    }
  }

  // Our registered global hotkey (WM_HOTKEY with the runner's private id):
  // forward to Dart as `onHotkey` without blocking and consume the message.
  // Works while the window is hidden to the tray or minimized because
  // RegisterHotKey is bound to this top-level HWND.
  if (global_hotkey_ && global_hotkey_->HandleMessage(message, wparam)) {
    return 0;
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
