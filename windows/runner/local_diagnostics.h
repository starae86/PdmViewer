#ifndef RUNNER_LOCAL_DIAGNOSTICS_H_
#define RUNNER_LOCAL_DIAGNOSTICS_H_

#include <windows.h>
#include <cstdio>
#include <string>

namespace local_diagnostics {
inline std::wstring directory;

inline void Rotate(const std::wstring& file) {
  WIN32_FILE_ATTRIBUTE_DATA data = {};
  if (GetFileAttributesExW(file.c_str(), GetFileExInfoStandard, &data) &&
      (data.nFileSizeHigh != 0 || data.nFileSizeLow >= 512 * 1024)) {
    MoveFileExW(file.c_str(), (file + L".1").c_str(), MOVEFILE_REPLACE_EXISTING);
  }
}

inline void Write(const char* stage) {
  if (directory.empty()) return;
  const auto file = directory + L"\\native-startup.log";
  Rotate(file);
  HANDLE handle = CreateFileW(file.c_str(), FILE_APPEND_DATA,
                              FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                              nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (handle == INVALID_HANDLE_VALUE) return;
  SYSTEMTIME time;
  GetLocalTime(&time);
  char line[768];
  const int length = std::snprintf(
      line, sizeof(line),
      "%04u-%02u-%02uT%02u:%02u:%02u.%03u [pid=%lu] %s\r\n",
      time.wYear, time.wMonth, time.wDay, time.wHour, time.wMinute,
      time.wSecond, time.wMilliseconds, GetCurrentProcessId(), stage);
  if (length > 0 && length < static_cast<int>(sizeof(line))) {
    DWORD written;
    WriteFile(handle, line, static_cast<DWORD>(length), &written, nullptr);
  }
  CloseHandle(handle);
}

inline void Initialize() {
  wchar_t base[32768];
  const DWORD length = GetEnvironmentVariableW(L"LOCALAPPDATA", base, 32768);
  if (length == 0 || length >= 32768) return;
  auto root = std::wstring(base) + L"\\PdmViewer";
  CreateDirectoryW(root.c_str(), nullptr);
  directory = root + L"\\logs";
  CreateDirectoryW(directory.c_str(), nullptr);
  Write("native.entry version=" FLUTTER_VERSION);
  // Preserve engine stderr in GUI release launches without a console.
  if (GetConsoleWindow() == nullptr) {
    const auto output = directory + L"\\native-engine.log";
    Rotate(output);
    FILE* stream = nullptr;
    if (_wfreopen_s(&stream, output.c_str(), L"ab", stderr) == 0 && stream) {
      setvbuf(stream, nullptr, _IONBF, 0);
    }
  }
}
}  // namespace local_diagnostics

#endif  // RUNNER_LOCAL_DIAGNOSTICS_H_
