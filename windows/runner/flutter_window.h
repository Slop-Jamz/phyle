#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>
#include <vector>

#include "win32_window.h"

// Marks a WM_COPYDATA message as paths from another start of Phyle, as UTF-16
// text with one path per line. Empty just shows the window.
constexpr ULONG_PTR kPathsMessage = 0x5048594C;  // "PHYL"

// Hosts the Flutter view, and connects it to Windows: the icon by the clock,
// start at login and File Explorer's menu (lib/windows_bridge.dart).
class FlutterWindow : public Win32Window {
 public:
  // With |background| the window stays hidden until it is needed.
  FlutterWindow(const flutter::DartProject& project, bool background,
                const std::wstring& paths);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void OnCall(const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                  result);
  void TakePaths(const std::wstring& lines);
  void SendPaths();
  void BringToFront();
  void SetTrayIcon(bool on);
  void ShowTrayMenu();
  void Notify(const std::wstring& text);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  bool background_;
  bool dart_ready_ = false;
  bool in_tray_ = false;
  bool told_about_tray_ = false;
  std::vector<std::wstring> paths_;  // until Dart is ready for them
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
