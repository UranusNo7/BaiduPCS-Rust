#include "taskbar_progress.h"

#include <flutter/standard_method_codec.h>
#include <shobjidl.h>

#include <cmath>
#include <cstdint>
#include <variant>

namespace {

constexpr char kChannelName[] = "baidupcs/taskbar_progress";
constexpr ULONGLONG kProgressScale = 1000;

}  // namespace

class TaskbarProgress::Impl {
 public:
  explicit Impl(HWND window) : window_(window) {}

  ~Impl() { Release(); }

  bool Apply(double value) {
    if (window_ == nullptr || !::IsWindow(window_)) {
      return false;
    }
    // Remember the latest request even if COM is temporarily unavailable, so
    // Reapply() can restore it once the taskbar button exists again.
    last_value_ = value;
    has_value_ = true;
    if (!EnsureTaskbar()) {
      return false;
    }

    HRESULT hr = S_OK;
    if (!(value >= 0.0)) {
      // Negative (or NaN) clears the overlay.
      hr = taskbar_->SetProgressState(window_, TBPF_NOPROGRESS);
    } else if (value > 1.0) {
      hr = taskbar_->SetProgressState(window_, TBPF_INDETERMINATE);
    } else {
      hr = taskbar_->SetProgressState(window_, TBPF_NORMAL);
      if (SUCCEEDED(hr)) {
        const ULONGLONG completed =
            static_cast<ULONGLONG>(value * static_cast<double>(kProgressScale) +
                                   0.5);
        hr = taskbar_->SetProgressValue(window_, completed, kProgressScale);
      }
    }
    return SUCCEEDED(hr);
  }

  void Reapply() {
    // Clearing needs no restore; a recreated button starts without an overlay.
    if (!has_value_ || !(last_value_ >= 0.0)) {
      return;
    }
    Apply(last_value_);
  }

  void Reset() {
    has_value_ = false;
    last_value_ = -1.0;
    Release();
  }

 private:
  bool EnsureTaskbar() {
    if (taskbar_ != nullptr) {
      return true;
    }
    ITaskbarList3* taskbar = nullptr;
    HRESULT hr = ::CoCreateInstance(CLSID_TaskbarList, nullptr,
                                    CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&taskbar));
    if (FAILED(hr) || taskbar == nullptr) {
      return false;
    }
    hr = taskbar->HrInit();
    if (FAILED(hr)) {
      taskbar->Release();
      return false;
    }
    taskbar_ = taskbar;
    return true;
  }

  void Release() {
    if (taskbar_ != nullptr) {
      taskbar_->Release();
      taskbar_ = nullptr;
    }
  }

  HWND window_ = nullptr;
  ITaskbarList3* taskbar_ = nullptr;
  double last_value_ = -1.0;
  bool has_value_ = false;
};

TaskbarProgress::TaskbarProgress() = default;

TaskbarProgress::~TaskbarProgress() { Reset(); }

void TaskbarProgress::Register(flutter::BinaryMessenger* messenger,
                               HWND window) {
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
        if (call.method_name().compare("setProgress") != 0) {
          result->NotImplemented();
          return;
        }
        double value = -1.0;
        bool parsed = false;
        if (call.arguments() != nullptr) {
          if (const auto* d = std::get_if<double>(call.arguments())) {
            value = *d;
            parsed = true;
          } else if (const auto* i =
                         std::get_if<int32_t>(call.arguments())) {
            value = static_cast<double>(*i);
            parsed = true;
          } else if (const auto* l =
                         std::get_if<int64_t>(call.arguments())) {
            value = static_cast<double>(*l);
            parsed = true;
          }
        }
        if (!parsed) {
          result->Error("invalid_argument", "progress must be a number");
          return;
        }
        const bool applied = impl_ != nullptr && impl_->Apply(value);
        result->Success(flutter::EncodableValue(applied));
      });
}

void TaskbarProgress::Reapply() {
  if (impl_ != nullptr) {
    impl_->Reapply();
  }
}

void TaskbarProgress::Reset() {
  if (channel_ != nullptr) {
    channel_->SetMethodCallHandler(nullptr);
    channel_.reset();
  }
  if (impl_ != nullptr) {
    impl_->Reset();
    impl_.reset();
  }
}
