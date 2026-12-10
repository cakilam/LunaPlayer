#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <commctrl.h>
#include <windowsx.h>
#include <optional>

#include "flutter/generated_plugin_registrant.h"

#pragma comment(lib, "comctl32.lib")

namespace {

constexpr UINT_PTR kClickThroughSubclassId = 1;
constexpr UINT kNativeVideoPointerMessage = WM_APP + 41;
constexpr UINT kNativeVideoTapMessage = WM_APP + 42;
constexpr UINT kNativeVideoDoubleTapMessage = WM_APP + 43;
constexpr UINT kNativeVideoContextMenuMessage = WM_APP + 44;
constexpr const wchar_t kNativeVideoInputClass[] =
    L"LUNA_NATIVE_VIDEO_INPUT";

bool left_button_down = false;
bool left_button_moved = false;
DWORD left_button_down_time = 0;
POINT left_button_down_point{};
DWORD last_tap_time = 0;
POINT last_tap_point{};
DWORD last_pointer_message_time = 0;

POINT ScreenPointFromMouse(HWND source, LPARAM lparam) {
  const POINTS points = MAKEPOINTS(lparam);
  POINT point{points.x, points.y};
  ClientToScreen(source, &point);
  return point;
}

void PostToFlutterRoot(HWND source, UINT message, LPARAM lparam = 0) {
  HWND root = GetAncestor(source, GA_ROOT);
  if (root != nullptr) {
    PostMessage(root, message, 0, lparam);
  }
}

LRESULT CALLBACK ClickThroughSubclassProc(HWND window,
                                          UINT message,
                                          WPARAM wparam,
                                          LPARAM lparam,
                                          UINT_PTR subclass_id,
                                          DWORD_PTR ref_data) {
  if (message == WM_MOUSEACTIVATE) {
    return MA_NOACTIVATE;
  }
  if (message == WM_MOUSEMOVE || message == WM_MOUSEWHEEL) {
    const DWORD now = GetTickCount();
    if (message == WM_MOUSEMOVE && left_button_down) {
      const POINT point = ScreenPointFromMouse(window, lparam);
      if (abs(point.x - left_button_down_point.x) > 4 ||
          abs(point.y - left_button_down_point.y) > 4) {
        left_button_moved = true;
      }
    }
    if (now - last_pointer_message_time > 40) {
      last_pointer_message_time = now;
      PostToFlutterRoot(window, kNativeVideoPointerMessage);
    }
    return 0;
  }
  if (message == WM_LBUTTONDOWN) {
    left_button_down = true;
    left_button_moved = false;
    left_button_down_time = GetTickCount();
    left_button_down_point = ScreenPointFromMouse(window, lparam);
    PostToFlutterRoot(window, kNativeVideoPointerMessage);
    return 0;
  }
  if (message == WM_LBUTTONUP) {
    if (left_button_down && !left_button_moved &&
        GetTickCount() - left_button_down_time < 700) {
      const POINT point = ScreenPointFromMouse(window, lparam);
      const DWORD now = GetTickCount();
      const bool is_double_click =
          last_tap_time != 0 &&
          now - last_tap_time <=
              static_cast<DWORD>(GetDoubleClickTime()) &&
          abs(point.x - last_tap_point.x) <=
              GetSystemMetrics(SM_CXDOUBLECLK) / 2 &&
          abs(point.y - last_tap_point.y) <=
              GetSystemMetrics(SM_CYDOUBLECLK) / 2;
      if (is_double_click) {
        last_tap_time = 0;
        PostToFlutterRoot(window, kNativeVideoDoubleTapMessage);
      } else {
        last_tap_time = now;
        last_tap_point = point;
        PostToFlutterRoot(window, kNativeVideoTapMessage);
      }
    }
    left_button_down = false;
    return 0;
  }
  if (message == WM_RBUTTONUP) {
    const POINT screen_point = ScreenPointFromMouse(window, lparam);
    HWND root = GetAncestor(window, GA_ROOT);
    HWND flutter_view = FindWindowEx(root, nullptr, L"FLUTTERVIEW", nullptr);
    if (flutter_view != nullptr) {
      POINT client_point = screen_point;
      ScreenToClient(flutter_view, &client_point);
      PostToFlutterRoot(
          window, kNativeVideoContextMenuMessage,
          MAKELPARAM(static_cast<short>(client_point.x),
                     static_cast<short>(client_point.y)));
    }
    return 0;
  }
  return DefSubclassProc(window, message, wparam, lparam);
}

std::optional<int> ReadInt(const flutter::EncodableMap& arguments,
                           const char* name) {
  const auto it = arguments.find(flutter::EncodableValue(name));
  if (it == arguments.end()) {
    return std::nullopt;
  }
  if (const auto* value = std::get_if<int32_t>(&it->second)) {
    return *value;
  }
  if (const auto* value = std::get_if<int64_t>(&it->second)) {
    return static_cast<int>(*value);
  }
  return std::nullopt;
}

BOOL CALLBACK MakeWindowClickThrough(HWND window, LPARAM) {
  const LONG_PTR style = GetWindowLongPtr(window, GWL_EXSTYLE);
  SetWindowLongPtr(window, GWL_EXSTYLE, style | WS_EX_NOACTIVATE);
  DWORD_PTR ref_data = 0;
  if (!GetWindowSubclass(window, ClickThroughSubclassProc,
                         kClickThroughSubclassId, &ref_data)) {
    SetWindowSubclass(window, ClickThroughSubclassProc,
                      kClickThroughSubclassId, 0);
  }
  return TRUE;
}

void ApplyClickThrough(HWND window) {
  if (window == nullptr) {
    return;
  }
  MakeWindowClickThrough(window, 0);
  EnumChildWindows(window, MakeWindowClickThrough, 0);
}

HWND CreateNativeVideoInputWindow(HWND parent) {
  WNDCLASS window_class{};
  window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
  window_class.lpszClassName = kNativeVideoInputClass;
  window_class.hInstance = GetModuleHandle(nullptr);
  window_class.lpfnWndProc = DefWindowProc;
  RegisterClass(&window_class);

  HWND window = CreateWindowExW(
      WS_EX_LAYERED | WS_EX_NOACTIVATE, kNativeVideoInputClass, L"",
      WS_CHILD | WS_VISIBLE, 0, 0, 1, 1, parent, nullptr,
      GetModuleHandle(nullptr), nullptr);
  if (window != nullptr) {
    SetLayeredWindowAttributes(window, 0, 1, LWA_ALPHA);
    ApplyClickThrough(window);
    ShowWindow(window, SW_HIDE);
  }
  return window;
}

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
        if (call.method_name() == "createNativeVideoHost") {
          if (video_host_window_ == nullptr) {
            video_host_window_ = CreateWindowExW(
                WS_EX_TRANSPARENT | WS_EX_NOACTIVATE, L"STATIC", L"",
                WS_CHILD | SS_BLACKRECT, 0, 0, 1, 1, GetHandle(), nullptr,
                GetModuleHandle(nullptr), nullptr);
          }
          if (video_input_window_ == nullptr) {
            video_input_window_ =
                CreateNativeVideoInputWindow(GetHandle());
          }
          if (video_host_window_ == nullptr ||
              video_input_window_ == nullptr) {
            result->Error("create_failed",
                          "Unable to create the native video host window.");
            return;
          }
          ShowWindow(video_host_window_, SW_HIDE);
          if (video_input_window_ != nullptr) {
            ShowWindow(video_input_window_, SW_HIDE);
          }
          result->Success(flutter::EncodableValue(static_cast<int32_t>(
              reinterpret_cast<intptr_t>(video_host_window_))));
          return;
        }
        if (call.method_name() == "setNativeVideoBounds") {
          const auto* arguments =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (arguments == nullptr) {
            result->Error("invalid_arguments", "Expected a map.");
            return;
          }
          const auto x = ReadInt(*arguments, "x");
          const auto y = ReadInt(*arguments, "y");
          const auto width = ReadInt(*arguments, "width");
          const auto height = ReadInt(*arguments, "height");
          const auto visible_it =
              arguments->find(flutter::EncodableValue("visible"));
          const bool* visible =
              visible_it == arguments->end()
                  ? nullptr
                  : std::get_if<bool>(&visible_it->second);
          if (!x || !y || !width || !height || visible == nullptr) {
            result->Error("invalid_arguments",
                          "Expected x, y, width, height and visible.");
            return;
          }
          if (video_host_window_ == nullptr) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          if (!*visible || *width <= 0 || *height <= 0) {
            ShowWindow(video_host_window_, SW_HIDE);
            if (video_input_window_ != nullptr) {
              ShowWindow(video_input_window_, SW_HIDE);
            }
            result->Success(flutter::EncodableValue(false));
            return;
          }
          SetWindowPos(
              video_host_window_, HWND_TOP, *x, *y, std::max(*width, 1),
              std::max(*height, 1),
              SWP_NOACTIVATE | SWP_SHOWWINDOW | SWP_ASYNCWINDOWPOS);
          if (video_input_window_ != nullptr) {
            SetWindowPos(
                video_input_window_, HWND_TOP, *x, *y, std::max(*width, 1),
                std::max(*height, 1),
                SWP_NOACTIVATE | SWP_SHOWWINDOW | SWP_ASYNCWINDOWPOS);
          }
          result->Success(flutter::EncodableValue(true));
          return;
        }
        if (call.method_name() == "refreshNativeVideoInput") {
          if (video_input_window_ != nullptr) {
            ApplyClickThrough(video_input_window_);
          }
          result->Success();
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
    case kNativeVideoPointerMessage:
      if (window_channel_) {
        window_channel_->InvokeMethod(
            "nativeVideoPointerActivity",
            std::make_unique<flutter::EncodableValue>());
      }
      return 0;
    case kNativeVideoTapMessage:
      if (window_channel_) {
        window_channel_->InvokeMethod(
            "nativeVideoTap", std::make_unique<flutter::EncodableValue>());
      }
      return 0;
    case kNativeVideoDoubleTapMessage:
      if (window_channel_) {
        window_channel_->InvokeMethod(
            "nativeVideoDoubleTap",
            std::make_unique<flutter::EncodableValue>());
      }
      return 0;
    case kNativeVideoContextMenuMessage:
      if (window_channel_) {
        const POINTS points = MAKEPOINTS(lparam);
        flutter::EncodableMap arguments{
            {flutter::EncodableValue("x"), flutter::EncodableValue(points.x)},
            {flutter::EncodableValue("y"), flutter::EncodableValue(points.y)},
        };
        window_channel_->InvokeMethod(
            "nativeVideoContextMenu",
            std::make_unique<flutter::EncodableValue>(arguments));
      }
      return 0;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
