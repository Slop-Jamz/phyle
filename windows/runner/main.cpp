#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <shellapi.h>

#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {

// Files and folders to send, one per line. False if Phyle should stay hidden.
bool ReadCommandLine(std::wstring* paths) {
  bool show = true;
  int count = 0;
  wchar_t** arguments = ::CommandLineToArgvW(::GetCommandLineW(), &count);
  if (!arguments) return true;
  for (int i = 1; i < count; i++) {
    const std::wstring argument = arguments[i];
    if (argument == L"--background") {
      show = false;
    } else if (argument.rfind(L"--", 0) != 0) {
      *paths += argument + L"\n";
    }
  }
  ::LocalFree(arguments);
  return show;
}

// Gives the paths to the Phyle that is already running, once its window
// exists. False if it never appears.
bool HandOver(const std::wstring& paths) {
  for (int i = 0; i < 150; i++) {
    const HWND window = ::FindWindow(L"FLUTTER_RUNNER_WIN32_WINDOW", L"Phyle");
    if (window) {
      DWORD process = 0;
      ::GetWindowThreadProcessId(window, &process);
      ::AllowSetForegroundWindow(process);
      COPYDATASTRUCT data = {
          kPathsMessage, static_cast<DWORD>(paths.size() * sizeof(wchar_t)),
          const_cast<wchar_t*>(paths.data())};
      DWORD_PTR answer = 0;
      return ::SendMessageTimeout(window, WM_COPYDATA, 0,
                                  reinterpret_cast<LPARAM>(&data),
                                  SMTO_ABORTIFHUNG, 10000, &answer) != 0;
    }
    ::Sleep(100);
  }
  return false;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  std::wstring paths;
  const bool show = ReadCommandLine(&paths);
  // File Explorer starts Phyle once for every selected file. Only the first
  // one keeps running; Windows frees the name when it ends.
  ::CreateMutex(nullptr, FALSE, L"Local\\app.phyle.running");
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    if (!show || HandOver(paths)) return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, !show, paths);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"Phyle", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
