#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <memory>
#include <string>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void AddTrayIcon();
  void RemoveTrayIcon();
  void ShowFromTray();
  void ShowTrayMenu();
  void SetupMethodChannel();
  void CloseDiscordPipe();
  std::string UpdateDiscordRpc(const std::string& client_id,
                               const std::string& details,
                               const std::string& state,
                               int64_t start_ts,
                               const std::string& btn1_label,
                               const std::string& btn1_url,
                               const std::string& btn2_label,
                               const std::string& btn2_url);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  NOTIFYICONDATAW tray_icon_{};
  HICON big_window_icon_ = nullptr;
  HICON small_window_icon_ = nullptr;
  bool tray_added_ = false;
  bool exiting_ = false;
  bool minimize_to_tray_ = true;
  UINT taskbar_created_msg_ = 0;
  UINT restore_window_msg_ = 0;

  HANDLE discord_pipe_ = INVALID_HANDLE_VALUE;
  std::string discord_client_id_;
  uint64_t discord_nonce_ = 1;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
