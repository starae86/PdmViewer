#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"
#include "local_diagnostics.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  local_diagnostics::Initialize();
  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  const HRESULT com_result =
      ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  local_diagnostics::Write("native.com.ready");

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"PdmViewer", origin, size)) {
    local_diagnostics::Write("native.window.create.failed");
    window.Destroy();
    if (SUCCEEDED(com_result)) ::CoUninitialize();
    return EXIT_FAILURE;
  }
  local_diagnostics::Write("native.window.created messageLoop.begin");
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  // window_manager.destroy posts WM_QUIT without destroying the HWND.
  // Tear down Flutter while COM is alive and the window object is intact.
  local_diagnostics::Write("native.messageLoop.end window.destroy.begin");
  window.Destroy();
  local_diagnostics::Write("native.window.destroy.end");
  if (SUCCEEDED(com_result)) ::CoUninitialize();
  local_diagnostics::Write("native.exit");
  return EXIT_SUCCESS;
}
