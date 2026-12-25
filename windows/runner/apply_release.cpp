#include <windows.h>
#include <filesystem>
#include <string>
#include <vector>

namespace fs = std::filesystem;
namespace {
constexpr wchar_t kExe[] = L"exile_check.exe";

// A short retry accommodates scanners releasing an image after process exit.
bool Move(const fs::path& from, const fs::path& to) {
  for (int i = 0; i != 20; ++i) {
    if (MoveFileExW(from.c_str(), to.c_str(), MOVEFILE_WRITE_THROUGH)) return true;
    Sleep(100);
  }
  return false;
}

bool Mark(const fs::path& path) {
  HANDLE file = CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr,
                            CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  CloseHandle(file);
  return true;
}

bool Launch(const fs::path& root, const fs::path& stage, bool rollback) {
  const auto exe = root / kExe;
  auto cmd = L"\"" + exe.wstring() + L"\" " +
             (rollback ? L"--rollback=" : L"--updated=") +
             stage.filename().wstring();
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION process{};
  if (!CreateProcessW(exe.c_str(), cmd.data(), nullptr, nullptr, FALSE, 0,
                      nullptr, root.c_str(), &startup, &process)) return false;
  CloseHandle(process.hThread);
  bool ok = rollback;
  if (!rollback) {
    const auto ready = stage / L"ready";
    for (int i = 0; i < 450; ++i) {
      if (WaitForSingleObject(process.hProcess, 100) != WAIT_TIMEOUT) break;
      if (GetFileAttributesW(ready.c_str()) != INVALID_FILE_ATTRIBUTES) {
        ok = true;
        break;
      }
    }
    // Only the child we just launched can be stopped on failed startup.
    if (!ok && WaitForSingleObject(process.hProcess, 0) == WAIT_TIMEOUT) {
      TerminateProcess(process.hProcess, 1);
      WaitForSingleObject(process.hProcess, 5000);
    }
  }
  CloseHandle(process.hProcess);
  return ok;
}

int Apply(DWORD pid) {
  wchar_t image[32768];
  if (!GetModuleFileNameW(nullptr, image, 32768)) return 1;
  const auto stage = fs::path(image).parent_path();
  const auto root = stage.parent_path();
  const auto next = stage / L"next";
  const auto old = stage / L"old";
  if (stage.filename().wstring().find(L".exile-swap-") != 0 ||
      !fs::exists(next / kExe) || !fs::exists(next / L"data" / L"app.so") ||
      !fs::create_directory(old)) return 2;

  std::vector<fs::path> names;
  fs::create_directory(old / L"data");
  for (const auto& entry : fs::directory_iterator(next)) {
    const auto name = entry.path().filename();
    if (name == L"data") {
      // Portable builds can share a directory with other software. Never
      // replace the entire existing data directory or remove unrelated files.
      for (const auto& file : fs::directory_iterator(entry.path())) {
        const auto part = file.path().filename();
        if (part != L"app.so" && part != L"flutter_assets" &&
            part != L"icudtl.dat") return 3;
        names.push_back(name / part);
      }
      continue;
    }
    if (name != kExe && name != L"exile_apply.exe" &&
        name.extension() != L".dll") return 3;
    names.push_back(name);
  }
  std::vector<fs::path> backup, installed;
  backup.reserve(names.size());
  installed.reserve(names.size());
  HANDLE parent = OpenProcess(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION,
                              FALSE, pid);
  if (!parent) return 4;
  DWORD size = 32768;
  const bool armed = QueryFullProcessImageNameW(parent, 0, image, &size) &&
                     fs::equivalent(image, root / kExe) && Mark(stage / L"armed");
  const bool exited = armed && WaitForSingleObject(parent, 30000) == WAIT_OBJECT_0;
  CloseHandle(parent);
  if (!exited || !fs::exists(stage / L"commit")) return 5;

  bool ok = true;
  try {
    for (const auto& name : names) {
      if (fs::exists(root / name)) {
        if (!Move(root / name, old / name)) { ok = false; break; }
        backup.push_back(name);
      }
      if (!Move(next / name, root / name)) { ok = false; break; }
      installed.push_back(name);
    }
    if (ok && Launch(root, stage, false)) {
      Mark(stage / L"complete");
      return 0;
    }
  } catch (const std::exception&) {
    // Roll back only entries that were actually moved.
  }
  bool restored = true;
  for (const auto& name : installed) {
    if (!Move(root / name, next / name)) restored = false;
  }
  for (const auto& name : backup) {
    if (!Move(old / name, root / name)) restored = false;
  }
  if (!restored) return 6;  // Keep the entire backup for manual recovery.
  if (!Launch(root, stage, true)) return 7;
  Mark(stage / L"complete");
  return 8;
}
}  // namespace

int APIENTRY wWinMain(HINSTANCE, HINSTANCE, wchar_t* args, int) {
  try {
    return Apply(std::stoul(args));
  } catch (const std::exception&) {
    return 9;
  }
}
