#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <shlobj.h>
#include <strsafe.h>

#include <algorithm>
#include <optional>
#include <sstream>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"
#include "utils.h"

namespace {

constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kTrayId = 1;
constexpr UINT kMenuOpen = 1;
constexpr UINT kMenuQuit = 2;

constexpr wchar_t kRunKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
// Where Task Manager notes the start-up apps switched off there.
constexpr wchar_t kApprovedKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer"
    L"\\StartupApproved\\Run";
constexpr const wchar_t* kMenuKeys[] = {
    L"Software\\Classes\\*\\shell\\Phyle",
    L"Software\\Classes\\Directory\\shell\\Phyle",
};

// Sent to every window when Explorer restarts and has forgotten all icons.
UINT TaskbarCreatedMessage() {
  static const UINT message = RegisterWindowMessage(L"TaskbarCreated");
  return message;
}

std::wstring ExePath() {
  std::wstring path(32768, L'\0');
  path.resize(GetModuleFileName(nullptr, path.data(),
                                static_cast<DWORD>(path.size())));
  return path;
}

std::wstring Utf16FromUtf8(const std::string& text) {
  if (text.empty()) return std::wstring();
  const int length = MultiByteToWideChar(
      CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
  std::wstring wide(length, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                      wide.data(), length);
  return wide;
}

bool SetText(const std::wstring& key, const wchar_t* name,
             const std::wstring& text) {
  return RegSetKeyValue(HKEY_CURRENT_USER, key.c_str(), name, REG_SZ,
                        text.c_str(),
                        static_cast<DWORD>((text.size() + 1) *
                                           sizeof(wchar_t))) == ERROR_SUCCESS;
}

bool SetLaunchAtLogin(bool on) {
  if (on) {
    return SetText(kRunKey, L"Phyle", L"\"" + ExePath() + L"\" --background");
  }
  // Or switching it on again here would still not start it.
  RegDeleteKeyValue(HKEY_CURRENT_USER, kApprovedKey, L"Phyle");
  const LSTATUS result =
      RegDeleteKeyValue(HKEY_CURRENT_USER, kRunKey, L"Phyle");
  return result == ERROR_SUCCESS || result == ERROR_FILE_NOT_FOUND;
}

bool SetExplorerMenu(bool on) {
  bool ok = true;
  const std::wstring exe = ExePath();
  for (const std::wstring key : kMenuKeys) {
    if (on) {
      ok = SetText(key, nullptr, L"Send with Phyle") &&
           SetText(key, L"Icon", L"\"" + exe + L"\"") &&
           // Without this the entry disappears for more than 15 files.
           SetText(key, L"MultiSelectModel", L"Player") &&
           SetText(key + L"\\command", nullptr, L"\"" + exe + L"\" \"%1\"") &&
           ok;
    } else {
      const LSTATUS result = RegDeleteTree(HKEY_CURRENT_USER, key.c_str());
      ok = (result == ERROR_SUCCESS || result == ERROR_FILE_NOT_FOUND) && ok;
    }
  }
  return ok;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool background, const std::wstring& paths)
    : project_(project), background_(background) {
  TakePaths(paths);
}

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
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "app.phyle/windows",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) { OnCall(call, std::move(result)); });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  if (background_) {
    SetTrayIcon(true);
  } else {
    flutter_controller_->engine()->SetNextFrameCallback([&]() {
      this->Show();
    });
  }

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  SetTrayIcon(false);
  channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::OnCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& name = call.method_name();
  const bool* flag = std::get_if<bool>(call.arguments());
  const std::string* text = std::get_if<std::string>(call.arguments());
  if (name == "ready") {
    dart_ready_ = true;
    result->Success();
    SendPaths();
  } else if (name == "setLaunchAtLogin" && flag) {
    // Started by hand, closing keeps it running just the same.
    SetTrayIcon(*flag || !IsWindowVisible(GetHandle()));
    if (SetLaunchAtLogin(*flag)) {
      result->Success();
    } else {
      result->Error("registry", "Could not change the start-up list");
    }
  } else if (name == "setExplorerMenu" && flag) {
    if (SetExplorerMenu(*flag)) {
      result->Success();
    } else {
      result->Error("registry", "Could not change the menu");
    }
  } else if (name == "attention") {
    if (!IsWindowVisible(GetHandle()) || IsIconic(GetHandle())) {
      BringToFront();
    } else if (GetForegroundWindow() != GetHandle()) {
      FLASHWINFO flash = {sizeof(flash), GetHandle(),
                          FLASHW_TRAY | FLASHW_TIMERNOFG, 0, 0};
      FlashWindowEx(&flash);
    }
    result->Success();
  } else if (name == "notify" && text) {
    if (!IsWindowVisible(GetHandle())) Notify(Utf16FromUtf8(*text));
    result->Success();
  } else if (name == "reveal" && text) {
    std::wstring path = Utf16FromUtf8(*text);
    // Paths put together in Dart can have a / in them.
    std::replace(path.begin(), path.end(), L'/', L'\\');
    if (PIDLIST_ABSOLUTE item = ILCreateFromPathW(path.c_str())) {
      SHOpenFolderAndSelectItems(item, 0, nullptr, 0);
      ILFree(item);
    }
    result->Success();
  } else {
    result->NotImplemented();
  }
}

void FlutterWindow::TakePaths(const std::wstring& lines) {
  std::wistringstream stream(lines);
  std::wstring line;
  while (std::getline(stream, line)) {
    if (!line.empty()) paths_.push_back(line);
  }
}

void FlutterWindow::SendPaths() {
  if (!dart_ready_ || !channel_ || paths_.empty()) return;
  flutter::EncodableList list;
  for (const std::wstring& path : paths_) {
    list.emplace_back(Utf8FromUtf16(path.c_str()));
  }
  paths_.clear();
  channel_->InvokeMethod("files",
                         std::make_unique<flutter::EncodableValue>(list));
}

void FlutterWindow::BringToFront() {
  const HWND window = GetHandle();
  ShowWindow(window, IsIconic(window) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(window);
  if (flutter_controller_) flutter_controller_->ForceRedraw();
}

void FlutterWindow::SetTrayIcon(bool on) {
  if (on == in_tray_ || !GetHandle()) return;
  NOTIFYICONDATA icon = {sizeof(icon)};
  icon.hWnd = GetHandle();
  icon.uID = kTrayId;
  if (on) {
    icon.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
    icon.uCallbackMessage = kTrayMessage;
    icon.hIcon = LoadIcon(GetModuleHandle(nullptr),
                          MAKEINTRESOURCE(IDI_APP_ICON));
    StringCchCopy(icon.szTip, ARRAYSIZE(icon.szTip), L"Phyle");
  }
  // At login the taskbar may not exist yet; TaskbarCreated adds it then.
  Shell_NotifyIcon(on ? NIM_ADD : NIM_DELETE, &icon);
  in_tray_ = on;
}

void FlutterWindow::ShowTrayMenu() {
  POINT at;
  GetCursorPos(&at);
  HMENU menu = CreatePopupMenu();
  AppendMenu(menu, MF_STRING, kMenuOpen, L"Open Phyle");
  AppendMenu(menu, MF_STRING, kMenuQuit, L"Quit");
  SetMenuDefaultItem(menu, kMenuOpen, FALSE);
  // Without this the menu would not close when clicking elsewhere.
  SetForegroundWindow(GetHandle());
  const UINT chosen =
      TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
                     at.x, at.y, 0, GetHandle(), nullptr);
  DestroyMenu(menu);
  if (chosen == kMenuOpen) BringToFront();
  if (chosen == kMenuQuit) DestroyWindow(GetHandle());
}

void FlutterWindow::Notify(const std::wstring& text) {
  if (!in_tray_) return;
  NOTIFYICONDATA icon = {sizeof(icon)};
  icon.hWnd = GetHandle();
  icon.uID = kTrayId;
  icon.uFlags = NIF_INFO;
  icon.dwInfoFlags = NIIF_NOSOUND;  // The app has its own chime.
  StringCchCopy(icon.szInfoTitle, ARRAYSIZE(icon.szInfoTitle), L"Phyle");
  StringCchCopy(icon.szInfo, ARRAYSIZE(icon.szInfo), text.c_str());
  Shell_NotifyIcon(NIM_MODIFY, &icon);
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Before Flutter, which would end the app.
  if (message == WM_CLOSE && in_tray_) {
    ShowWindow(hwnd, SW_HIDE);
    if (!told_about_tray_) {
      told_about_tray_ = true;
      Notify(L"Phyle is still running, ready to receive.");
    }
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

    case kTrayMessage:
      if (lparam == WM_LBUTTONUP || lparam == NIN_BALLOONUSERCLICK) {
        BringToFront();
      } else if (lparam == WM_RBUTTONUP) {
        ShowTrayMenu();
      }
      return 0;

    case WM_COPYDATA: {
      const auto* data = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
      if (data->dwData != kPathsMessage) break;
      if (data->cbData >= sizeof(wchar_t)) {
        TakePaths(std::wstring(static_cast<const wchar_t*>(data->lpData),
                               data->cbData / sizeof(wchar_t)));
      }
      SendPaths();
      BringToFront();
      return TRUE;
    }
  }

  if (message == TaskbarCreatedMessage() && in_tray_) {
    in_tray_ = false;
    SetTrayIcon(true);
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
