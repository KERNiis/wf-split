#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Single-instance guard: wake the existing instance (even if hidden in tray).
  constexpr const wchar_t kMutexName[] = L"Local\\wf_split_single_instance_mutex";
  constexpr const wchar_t kRestoreMsgName[] = L"wf_split_restore_window_msg";
  HANDLE instance_mutex = ::CreateMutexW(nullptr, TRUE, kMutexName);
  if (instance_mutex && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    UINT restore_msg = ::RegisterWindowMessageW(kRestoreMsgName);
    HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"WF-Split 1.1.1");
    if (existing) {
      DWORD pid = 0;
      ::GetWindowThreadProcessId(existing, &pid);
      if (pid != 0) {
        ::AllowSetForegroundWindow(pid);
      }
      ::PostMessageW(existing, restore_msg, 0, 0);
    } else {
      ::PostMessageW(HWND_BROADCAST, restore_msg, 0, 0);
    }
    ::CloseHandle(instance_mutex);
    return EXIT_SUCCESS;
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

  FlutterWindow window(project);
  Win32Window::Point origin(120, 80);
  Win32Window::Size size(1040, 680);
  if (!window.Create(L"WF-Split 1.1.1", origin, size)) {
    if (instance_mutex) ::CloseHandle(instance_mutex);
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (instance_mutex) {
    ::ReleaseMutex(instance_mutex);
    ::CloseHandle(instance_mutex);
  }
  return EXIT_SUCCESS;
}
