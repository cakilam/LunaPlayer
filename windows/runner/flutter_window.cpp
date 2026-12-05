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

  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "luna_player/window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<
                 flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "setDarkMode") {
          const bool* dark_mode = std::get_if<bool>(call.arguments());
          if (dark_mode == nullptr) {
            result->Error("invalid_arguments", "Expected a boolean.");
            return;
          }
          SetDarkMode(*dark_mode);
          result->Success();
          return;
        }
        if (call.method_name() == "setWindowChrome") {
          const auto* arguments =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (arguments == nullptr) {
            result->Error("invalid_arguments", "Expected a map.");
            return;
          }

          const auto rounded_it =
              arguments->find(flutter::EncodableValue("rounded"));
          if (rounded_it == arguments->end()) {
            result->Error("invalid_arguments", "Expected a rounded value.");
            return;
          }

          const bool* rounded = std::get_if<bool>(&rounded_it->second);
          if (rounded == nullptr) {
            result->Error("invalid_arguments", "Expected boolean rounded.");
            return;
          }

          bool show_border = true;
          const auto border_it =
              arguments->find(flutter::EncodableValue("showBorder"));
          if (border_it != arguments->end()) {
            const bool* border = std::get_if<bool>(&border_it->second);
            if (border == nullptr) {
              result->Error("invalid_arguments",
                            "Expected boolean showBorder.");
              return;
            }
            show_border = *border;
          }

          bool glass_mode = false;
          const auto glass_it =
              arguments->find(flutter::EncodableValue("glass"));
          if (glass_it != arguments->end()) {
            const bool* glass = std::get_if<bool>(&glass_it->second);
            if (glass == nullptr) {
              result->Error("invalid_arguments",
                            "Expected boolean glass.");
              return;
            }
            glass_mode = *glass;
          }

          SetGlassMode(glass_mode);
          SetRoundedCorners(*rounded);
          SetWindowBorderVisible(show_border);
          result->Success();
          return;
        }
        if (call.method_name() == "getPerformanceInfo") {
          SYSTEM_INFO system_info{};
          GetSystemInfo(&system_info);
          MEMORYSTATUSEX memory_status{};
          memory_status.dwLength = sizeof(memory_status);
          GlobalMemoryStatusEx(&memory_status);
          const int total_memory_mb = static_cast<int>(
              memory_status.ullTotalPhys / (1024ULL * 1024ULL));
          const int available_memory_mb = static_cast<int>(
              memory_status.ullAvailPhys / (1024ULL * 1024ULL));
          const int processors =
              static_cast<int>(system_info.dwNumberOfProcessors);
          wchar_t temp_path[MAX_PATH]{};
          ULONGLONG temp_free_bytes = 0;
          if (GetTempPathW(MAX_PATH, temp_path) > 0) {
            ULARGE_INTEGER free_bytes{};
            if (GetDiskFreeSpaceExW(temp_path, &free_bytes, nullptr, nullptr)) {
              temp_free_bytes = free_bytes.QuadPart;
            }
          }
          const bool low_performance =
              processors <= 4 || total_memory_mb <= 8192;
          flutter::EncodableMap info{
              {flutter::EncodableValue("processors"),
               flutter::EncodableValue(processors)},
              {flutter::EncodableValue("totalMemoryMb"),
               flutter::EncodableValue(total_memory_mb)},
              {flutter::EncodableValue("availableMemoryMb"),
               flutter::EncodableValue(available_memory_mb)},
              {flutter::EncodableValue("tempFreeBytes"),
               flutter::EncodableValue(
                   static_cast<int64_t>(temp_free_bytes))},
              {flutter::EncodableValue("lowPerformance"),
               flutter::EncodableValue(low_performance)},
          };
          result->Success(flutter::EncodableValue(info));
          return;
        }
        result->NotImplemented();
      });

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
  window_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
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
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
