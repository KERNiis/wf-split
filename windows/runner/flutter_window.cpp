#include "flutter_window.h"

#include <cstdint>
#include <cstdio>
#include <dwmapi.h>
#include <optional>
#include <string>
#include <winsvc.h>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {
constexpr UINT kTrayIconId = 1;
constexpr UINT kWmTrayIcon = WM_APP + 1;
constexpr UINT kMenuOpen = 1001;
constexpr UINT kMenuExit = 1002;

void RunHidden(const wchar_t* cmd_line, DWORD wait_ms) {
  STARTUPINFOW si{};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESHOWWINDOW;
  si.wShowWindow = SW_HIDE;
  PROCESS_INFORMATION pi{};
  std::wstring mutable_cmd(cmd_line);
  if (::CreateProcessW(nullptr, mutable_cmd.data(), nullptr, nullptr, FALSE,
                       CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) {
    ::WaitForSingleObject(pi.hProcess, wait_ms);
    ::CloseHandle(pi.hThread);
    ::CloseHandle(pi.hProcess);
  }
}

bool SplitTunnelServiceExists() {
  SC_HANDLE scm = ::OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
  if (!scm) return false;
  SC_HANDLE svc = ::OpenServiceW(scm, L"AmneziaWGTunnel$wf_split", SERVICE_QUERY_STATUS);
  bool exists = (svc != nullptr);
  if (svc) ::CloseServiceHandle(svc);
  ::CloseServiceHandle(scm);
  return exists;
}

void StopSplitTunnelOnExit() {
  // Guard with SCM check so amneziawg.exe never pops a GUI error when not installed.
  if (!SplitTunnelServiceExists()) return;
  RunHidden(L"sc.exe stop \"AmneziaWGTunnel$wf_split\"", 1800);
  if (!SplitTunnelServiceExists()) return;
  RunHidden(
      L"\"C:\\Program Files\\AmneziaWG\\amneziawg.exe\" "
      L"/uninstalltunnelservice wf_split",
      2200);
}

std::string EscapeJson(const std::string& s) {
  std::string out;
  out.reserve(s.size() + 8);
  for (unsigned char c : s) {
    switch (c) {
      case '"':
        out += "\\\"";
        break;
      case '\\':
        out += "\\\\";
        break;
      case '\b':
        out += "\\b";
        break;
      case '\f':
        out += "\\f";
        break;
      case '\n':
        out += "\\n";
        break;
      case '\r':
        out += "\\r";
        break;
      case '\t':
        out += "\\t";
        break;
      default:
        if (c < 0x20) {
          char buf[8];
          snprintf(buf, sizeof(buf), "\\u%04x", c);
          out += buf;
        } else {
          out.push_back(static_cast<char>(c));
        }
        break;
    }
  }
  return out;
}

bool WriteDiscordFrame(HANDLE pipe, uint32_t opcode, const std::string& json) {
  uint32_t header[2] = {opcode, static_cast<uint32_t>(json.size())};
  DWORD written = 0;
  if (!::WriteFile(pipe, header, sizeof(header), &written, nullptr) ||
      written != sizeof(header)) {
    return false;
  }
  if (!json.empty()) {
    if (!::WriteFile(pipe, json.data(), static_cast<DWORD>(json.size()),
                     &written, nullptr) ||
        written != json.size()) {
      return false;
    }
  }
  return true;
}

void DrainDiscordPipe(HANDLE pipe) {
  DWORD avail = 0;
  if (::PeekNamedPipe(pipe, nullptr, 0, nullptr, &avail, nullptr) &&
      avail > 0) {
    char buf[1024];
    DWORD read = 0;
    while (avail > 0) {
      DWORD to_read = avail < sizeof(buf) ? avail : sizeof(buf);
      if (!::ReadFile(pipe, buf, to_read, &read, nullptr) || read == 0) break;
      avail = avail > read ? avail - read : 0;
    }
  }
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

void FlutterWindow::AddTrayIcon() {
  if (tray_added_) return;
  HWND hwnd = GetHandle();
  if (!hwnd) return;

  tray_icon_ = {};
  tray_icon_.cbSize = sizeof(NOTIFYICONDATAW);
  tray_icon_.hWnd = hwnd;
  tray_icon_.uID = kTrayIconId;
  tray_icon_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  tray_icon_.uCallbackMessage = kWmTrayIcon;
  tray_icon_.hIcon = static_cast<HICON>(::LoadImageW(
      ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_TRAY_ICON), IMAGE_ICON,
      ::GetSystemMetrics(SM_CXSMICON), ::GetSystemMetrics(SM_CYSMICON), 0));
  wcscpy_s(tray_icon_.szTip, L"WF-Split 1.1.1");

  if (::Shell_NotifyIconW(NIM_ADD, &tray_icon_)) {
    tray_added_ = true;
  }
}

void FlutterWindow::RemoveTrayIcon() {
  if (!tray_added_) return;
  ::Shell_NotifyIconW(NIM_DELETE, &tray_icon_);
  if (tray_icon_.hIcon) {
    ::DestroyIcon(tray_icon_.hIcon);
    tray_icon_.hIcon = nullptr;
  }
  tray_added_ = false;
}

void FlutterWindow::ShowFromTray() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  ::ShowWindow(hwnd, SW_SHOW);
  if (::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_RESTORE);
  }
  ::SetForegroundWindow(hwnd);
}

void FlutterWindow::ShowTrayMenu() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;

  HMENU menu = ::CreatePopupMenu();
  if (!menu) return;

  // Use \u escapes so strings remain encoding-safe under any MSVC code page.
  ::AppendMenuW(menu, MF_STRING, kMenuOpen,
                L"\u041E\u0442\u043A\u0440\u044B\u0442\u044C WF-Split");
  ::SetMenuDefaultItem(menu, kMenuOpen, FALSE);
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kMenuExit,
                L"\u0412\u044B\u0445\u043E\u0434");

  POINT pt{};
  ::GetCursorPos(&pt);
  ::SetForegroundWindow(hwnd);
  ::TrackPopupMenu(menu, TPM_RIGHTBUTTON | TPM_BOTTOMALIGN, pt.x, pt.y, 0, hwnd,
                   nullptr);
  ::PostMessageW(hwnd, WM_NULL, 0, 0);
  ::DestroyMenu(menu);
}

void FlutterWindow::CloseDiscordPipe() {
  if (discord_pipe_ != INVALID_HANDLE_VALUE) {
    ::CloseHandle(discord_pipe_);
    discord_pipe_ = INVALID_HANDLE_VALUE;
  }
  discord_client_id_.clear();
}

std::string FlutterWindow::UpdateDiscordRpc(const std::string& client_id,
                                            const std::string& details,
                                            const std::string& state,
                                            int64_t start_ts,
                                            const std::string& btn1_label,
                                            const std::string& btn1_url,
                                            const std::string& btn2_label,
                                            const std::string& btn2_url) {
  if (client_id.empty()) {
    CloseDiscordPipe();
    return "no_client_id";
  }
  if (discord_pipe_ != INVALID_HANDLE_VALUE &&
      discord_client_id_ != client_id) {
    CloseDiscordPipe();
  }
  if (discord_pipe_ == INVALID_HANDLE_VALUE) {
    for (int i = 0; i < 10; ++i) {
      std::wstring pipe_name = L"\\\\.\\pipe\\discord-ipc-" + std::to_wstring(i);
      HANDLE h = ::CreateFileW(pipe_name.c_str(), GENERIC_READ | GENERIC_WRITE,
                               0, nullptr, OPEN_EXISTING, 0, nullptr);
      if (h != INVALID_HANDLE_VALUE) {
        discord_pipe_ = h;
        break;
      }
    }
    if (discord_pipe_ == INVALID_HANDLE_VALUE) {
      return "no_discord";
    }
    std::string hs =
        "{\"v\":1,\"client_id\":\"" + EscapeJson(client_id) + "\"}";
    if (!WriteDiscordFrame(discord_pipe_, 0, hs)) {
      CloseDiscordPipe();
      return "error";
    }
    discord_client_id_ = client_id;
    ::Sleep(160);
    DrainDiscordPipe(discord_pipe_);
  } else {
    DrainDiscordPipe(discord_pipe_);
  }

  std::string activity = "{";
  activity += "\"type\":0,";
  activity += "\"details\":\"" + EscapeJson(details) + "\",";
  activity += "\"state\":\"" + EscapeJson(state) + "\"";
  if (start_ts > 0) {
    activity += ",\"timestamps\":{\"start\":" + std::to_string(start_ts) + "}";
  }
  bool has_btn1 = !btn1_label.empty() && !btn1_url.empty();
  bool has_btn2 = !btn2_label.empty() && !btn2_url.empty();
  if (has_btn1 || has_btn2) {
    activity += ",\"buttons\":[";
    if (has_btn1) {
      activity += "{\"label\":\"" + EscapeJson(btn1_label) +
                  "\",\"url\":\"" + EscapeJson(btn1_url) + "\"}";
    }
    if (has_btn1 && has_btn2) activity += ",";
    if (has_btn2) {
      activity += "{\"label\":\"" + EscapeJson(btn2_label) +
                  "\",\"url\":\"" + EscapeJson(btn2_url) + "\"}";
    }
    activity += "]";
  }
  activity += "}";

  std::string payload =
      "{\"cmd\":\"SET_ACTIVITY\",\"args\":{\"pid\":" +
      std::to_string(::GetCurrentProcessId()) + ",\"activity\":" + activity +
      "},\"nonce\":\"" + std::to_string(discord_nonce_++) + "\"}";

  if (!WriteDiscordFrame(discord_pipe_, 1, payload)) {
    CloseDiscordPipe();
    return "error";
  }
  return "ok";
}

void FlutterWindow::SetupMethodChannel() {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "wf_split/native",
      &flutter::StandardMethodCodec::GetInstance());

  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const auto* args =
            std::get_if<flutter::EncodableMap>(call.arguments());
        if (call.method_name() == "setMinimizeToTray") {
          if (args) {
            auto it = args->find(flutter::EncodableValue("enabled"));
            if (it != args->end()) {
              if (const auto* b = std::get_if<bool>(&it->second)) {
                minimize_to_tray_ = *b;
              }
            }
          }
          result->Success();
          return;
        }
        if (call.method_name() == "discordRpcClear") {
          CloseDiscordPipe();
          result->Success();
          return;
        }
        if (call.method_name() == "discordRpcUpdate") {
          std::string client_id, details, state;
          int64_t start_ts = 0;
          if (args) {
            auto read_str = [&](const char* key) -> std::string {
              auto it = args->find(flutter::EncodableValue(key));
              if (it != args->end()) {
                if (const auto* s = std::get_if<std::string>(&it->second)) {
                  return *s;
                }
              }
              return "";
            };
            client_id = read_str("clientId");
            details = read_str("details");
            state = read_str("state");
            std::string btn1_label = read_str("btn1Label");
            std::string btn1_url = read_str("btn1Url");
            std::string btn2_label = read_str("btn2Label");
            std::string btn2_url = read_str("btn2Url");
            auto ts_it = args->find(flutter::EncodableValue("startTimestamp"));
            if (ts_it != args->end()) {
              if (const auto* i32 = std::get_if<int32_t>(&ts_it->second)) {
                start_ts = *i32;
              } else if (const auto* i64 =
                             std::get_if<int64_t>(&ts_it->second)) {
                start_ts = *i64;
              }
            }
            std::string status = UpdateDiscordRpc(
                client_id, details, state, start_ts, btn1_label, btn1_url,
                btn2_label, btn2_url);
            result->Success(flutter::EncodableValue(status));
            return;
          }
          std::string status =
              UpdateDiscordRpc(client_id, details, state, start_ts, "", "", "", "");
          result->Success(flutter::EncodableValue(status));
          return;
        }
        result->NotImplemented();
      });
}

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

  // Use native dark title bar on Windows 10/11 and tint it warm obsidian on Win11.
  BOOL use_dark_mode = TRUE;
  ::DwmSetWindowAttribute(GetHandle(), 20, &use_dark_mode, sizeof(use_dark_mode));
  COLORREF border_color = RGB(0x2D, 0x28, 0x1F);
  COLORREF caption_color = RGB(0x0C, 0x0B, 0x09);
  COLORREF text_color = RGB(0xF0, 0xEA, 0xDD);
  ::DwmSetWindowAttribute(GetHandle(), 34, &border_color, sizeof(border_color));
  ::DwmSetWindowAttribute(GetHandle(), 35, &caption_color, sizeof(caption_color));
  ::DwmSetWindowAttribute(GetHandle(), 36, &text_color, sizeof(text_color));

  // Explicitly set both taskbar (big) and titlebar (small) icons from IDI_APP_ICON.
  big_window_icon_ = static_cast<HICON>(::LoadImageW(
      ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      ::GetSystemMetrics(SM_CXICON), ::GetSystemMetrics(SM_CYICON), 0));
  small_window_icon_ = static_cast<HICON>(::LoadImageW(
      ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      ::GetSystemMetrics(SM_CXSMICON), ::GetSystemMetrics(SM_CYSMICON), 0));
  if (big_window_icon_) {
    ::SendMessageW(GetHandle(), WM_SETICON, ICON_BIG,
                   reinterpret_cast<LPARAM>(big_window_icon_));
  }
  if (small_window_icon_) {
    ::SendMessageW(GetHandle(), WM_SETICON, ICON_SMALL,
                   reinterpret_cast<LPARAM>(small_window_icon_));
  }

  taskbar_created_msg_ = ::RegisterWindowMessageW(L"TaskbarCreated");
  restore_window_msg_ = ::RegisterWindowMessageW(L"wf_split_restore_window_msg");
  SetupMethodChannel();
  AddTrayIcon();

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
  CloseDiscordPipe();
  RemoveTrayIcon();
  if (big_window_icon_) {
    ::DestroyIcon(big_window_icon_);
    big_window_icon_ = nullptr;
  }
  if (small_window_icon_) {
    ::DestroyIcon(small_window_icon_);
    small_window_icon_ = nullptr;
  }
  channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == taskbar_created_msg_ && taskbar_created_msg_ != 0) {
    tray_added_ = false;
    AddTrayIcon();
    return 0;
  }

  if (message == restore_window_msg_ && restore_window_msg_ != 0) {
    ShowFromTray();
    return 0;
  }

  if (message == kWmTrayIcon) {
    switch (LOWORD(lparam)) {
      case WM_LBUTTONUP:
      case WM_LBUTTONDBLCLK:
        ShowFromTray();
        return 0;
      case WM_RBUTTONUP:
      case WM_CONTEXTMENU:
        ShowTrayMenu();
        return 0;
    }
    return 0;
  }

  if (message == WM_COMMAND) {
    switch (LOWORD(wparam)) {
      case kMenuOpen:
        ShowFromTray();
        return 0;
      case kMenuExit:
        exiting_ = true;
        RemoveTrayIcon();
        StopSplitTunnelOnExit();
        ::DestroyWindow(hwnd);
        return 0;
    }
  }

  if (message == WM_CLOSE && !exiting_) {
    if (!minimize_to_tray_) {
      exiting_ = true;
      CloseDiscordPipe();
      RemoveTrayIcon();
      StopSplitTunnelOnExit();
      ::DestroyWindow(hwnd);
      return 0;
    }
    AddTrayIcon();
    ::ShowWindow(hwnd, SW_HIDE);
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
