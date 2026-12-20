#ifndef RUNNER_TASKBAR_PROGRESS_H_
#define RUNNER_TASKBAR_PROGRESS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

// Applies Windows taskbar button progress (ITaskbarList3) for the main window.
//
// Exposes the method channel `baidupcs/taskbar_progress`:
//   setProgress(double value) -> bool
//     value < 0  : clear the overlay (TBPF_NOPROGRESS)
//     0..1       : determinate fill (TBPF_NORMAL + SetProgressValue)
//     value > 1  : indeterminate marquee (TBPF_INDETERMINATE)
//
// Value semantics intentionally match `window_manager.setProgressBar`, but
// the determinate branch uses TBPF_NORMAL. window_manager 0.5.2's native
// Windows SetProgressBar sets TBPF_INDETERMINATE for values in 0..1 too, which
// would render normal progress as an endless marquee instead of a fill.
//
// All failures (COM unavailable, invalid window, HRESULT errors) are reported
// as `false`/no-op and never throw across the platform channel.
class TaskbarProgress {
 public:
  TaskbarProgress();
  ~TaskbarProgress();

  TaskbarProgress(const TaskbarProgress&) = delete;
  TaskbarProgress& operator=(const TaskbarProgress&) = delete;

  // Registers the method channel handler on |messenger| for |window|.
  void Register(flutter::BinaryMessenger* messenger, HWND window);

  // Re-applies the last visible state, e.g. after Explorer (re)creates the
  // taskbar button for the window (unhide from tray, Explorer restart).
  void Reapply();

  // Removes the channel handler and releases the COM taskbar object.
  void Reset();

 private:
  class Impl;
  std::unique_ptr<Impl> impl_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_TASKBAR_PROGRESS_H_
