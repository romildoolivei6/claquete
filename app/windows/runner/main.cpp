#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "native_channel.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t* command_line, _In_ int show_command) {
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Aberto junto com o Windows: fica ao lado do relógio, pronto para os vídeos do calendário.
  const bool background = ::wcsstr(command_line, L"--segundo-plano") != nullptr;

  // Uma janela só: abrir de novo traz a que já existe.
  ::CreateMutexW(nullptr, FALSE, L"Local\\Claquete");
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    if (HWND open = ::FindWindowW(nullptr, L"Claquete")) {
      if (background) return EXIT_SUCCESS;
      ::ShowWindow(open, ::IsIconic(open) ? SW_RESTORE : SW_SHOW);
      ::SetForegroundWindow(open);
      return EXIT_SUCCESS;
    }
  }

  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  project.set_dart_entrypoint_arguments(GetCommandLineArguments());

  FlutterWindow window(project, background);
  if (!window.Create(L"Claquete", Win32Window::Point(60, 40), Win32Window::Size(1280, 800))) {
    return EXIT_FAILURE;
  }
  NativeChannel::RestorePlacement(window.GetHandle());
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
