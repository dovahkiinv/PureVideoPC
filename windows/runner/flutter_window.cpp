#include "flutter_window.h"

#include <optional>
#include <variant>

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

  window_channel_ = std::make_unique<
      flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "purevideo/window",
      &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        if (call.method_name() != "setFullscreen") {
          result->NotImplemented();
          return;
        }

        const auto* encoded_arguments = call.arguments();
        const auto* arguments = encoded_arguments == nullptr
                                    ? nullptr
                                    : std::get_if<flutter::EncodableMap>(
                                          encoded_arguments);
        if (arguments == nullptr) {
          result->Error("invalid_arguments", "Expected a fullscreen value.");
          return;
        }

        const auto fullscreen_entry =
            arguments->find(flutter::EncodableValue("fullscreen"));
        if (fullscreen_entry == arguments->end()) {
          result->Error("invalid_arguments", "Missing fullscreen value.");
          return;
        }

        const auto* fullscreen =
            std::get_if<bool>(&fullscreen_entry->second);
        if (fullscreen == nullptr) {
          result->Error("invalid_arguments",
                        "Fullscreen value must be a boolean.");
          return;
        }

        if (!SetFullscreen(*fullscreen)) {
          result->Error("fullscreen_failed", "Unable to change window mode.");
          return;
        }
        result->Success();
      });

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
  if (window_channel_) {
    window_channel_->SetMethodCallHandler({});
    window_channel_.reset();
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

bool FlutterWindow::SetFullscreen(bool fullscreen) {
  HWND window = GetHandle();
  if (window == nullptr) {
    return false;
  }
  if (fullscreen == is_fullscreen_) {
    return true;
  }

  if (fullscreen) {
    WINDOWPLACEMENT placement{};
    placement.length = sizeof(placement);
    if (!GetWindowPlacement(window, &placement)) {
      return false;
    }

    MONITORINFO monitor_info{};
    monitor_info.cbSize = sizeof(monitor_info);
    const HMONITOR monitor =
        MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
    if (!GetMonitorInfo(monitor, &monitor_info)) {
      return false;
    }

    windowed_placement_ = placement;
    windowed_style_ = static_cast<DWORD>(GetWindowLongPtr(window, GWL_STYLE));
    SetLastError(ERROR_SUCCESS);
    const DWORD fullscreen_style =
        (windowed_style_ & ~static_cast<DWORD>(WS_OVERLAPPEDWINDOW)) |
        static_cast<DWORD>(WS_POPUP);
    const LONG_PTR previous_style = SetWindowLongPtr(
        window, GWL_STYLE, static_cast<LONG_PTR>(fullscreen_style));
    if (previous_style == 0 && GetLastError() != ERROR_SUCCESS) {
      return false;
    }

    const RECT& bounds = monitor_info.rcMonitor;
    if (!SetWindowPos(window, HWND_TOP, bounds.left, bounds.top,
                      bounds.right - bounds.left, bounds.bottom - bounds.top,
                      SWP_NOOWNERZORDER | SWP_FRAMECHANGED)) {
      SetWindowLongPtr(window, GWL_STYLE, windowed_style_);
      SetWindowPlacement(window, &windowed_placement_);
      SetWindowPos(window, nullptr, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                       SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
      return false;
    }
  } else {
    SetLastError(ERROR_SUCCESS);
    const LONG_PTR previous_style =
        SetWindowLongPtr(window, GWL_STYLE, windowed_style_);
    if (previous_style == 0 && GetLastError() != ERROR_SUCCESS) {
      return false;
    }
    if (!SetWindowPlacement(window, &windowed_placement_)) {
      return false;
    }
    if (!SetWindowPos(window, nullptr, 0, 0, 0, 0,
                      SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                          SWP_NOOWNERZORDER | SWP_FRAMECHANGED)) {
      return false;
    }
  }

  is_fullscreen_ = fullscreen;
  return true;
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
