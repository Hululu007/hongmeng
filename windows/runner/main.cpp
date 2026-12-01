#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

namespace {

// 单实例互斥量名（Local\ = 每登录会话一个实例；不同用户互不影响）。
constexpr wchar_t kSingleInstanceMutex[] =
    L"Local\\com.dsplayer.ds_player.single-instance";

struct FindExistingCtx {
  HWND found = nullptr;
};

// 找同 exe 的既有主窗口：类名是 Flutter 模板通用值，须再核对进程映像名，
// 避免误聚焦其它 Flutter 应用的窗口
BOOL CALLBACK FindExistingWindowProc(HWND hwnd, LPARAM lparam) {
  auto* ctx = reinterpret_cast<FindExistingCtx*>(lparam);
  wchar_t class_name[64] = {};
  if (!::GetClassNameW(hwnd, class_name, 64)) return TRUE;
  if (wcscmp(class_name, L"FLUTTER_RUNNER_WIN32_WINDOW") != 0) return TRUE;
  DWORD pid = 0;
  ::GetWindowThreadProcessId(hwnd, &pid);
  if (pid == 0 || pid == GetCurrentProcessId()) return TRUE;
  wchar_t exe[MAX_PATH] = {};
  DWORD len = MAX_PATH;
  HANDLE proc = ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (proc) {
    if (::QueryFullProcessImageNameW(proc, 0, exe, &len)) {
      const wchar_t* base = wcsrchr(exe, L'\\');
      base = base ? base + 1 : exe;
      if (_wcsicmp(base, L"ds_player.exe") == 0) ctx->found = hwnd;
    }
    ::CloseHandle(proc);
  }
  return ctx->found == nullptr;
}

void ActivateExistingInstance() {
  FindExistingCtx ctx;
  ::EnumWindows(FindExistingWindowProc, reinterpret_cast<LPARAM>(&ctx));
  if (ctx.found == nullptr) {
    // 活实例持锁但无窗口（异常形态）：给用户可感知的出口，勿静默退出
    ::MessageBoxW(
        nullptr,
        L"DsPlayer Open 已在运行但没有窗口（进程可能异常）。\n"
        L"请打开任务管理器结束 ds_player.exe 后重试。",
        L"DsPlayer Open", MB_OK | MB_ICONINFORMATION);
    return;
  }
  // 前台锁兜底组合拳（SetForegroundWindow 单打在焦点被占用时会静默失败，
  // 用户感知为「双击没反应」——2026-10-10 实锤）：还原 + 置顶 + 前台，
  // 再失败闪任务栏
  if (::IsIconic(ctx.found)) {
    ::ShowWindow(ctx.found, SW_RESTORE);
  }
  ::SetWindowPos(ctx.found, HWND_TOP, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
  if (!::SetForegroundWindow(ctx.found)) {
    ::FlashWindow(ctx.found, TRUE);
  }
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // 提权运行（管理员）允许启动（2026-10-10 用户拍板撤除拒绝守卫）：
  // 数据安全由单实例互斥兜底（双写交错损坏已根治）；提权实例僵死仍会
  // 「普通任务管理器杀不动」，那是 Windows 权限模型固有的，见排障文档

  // 单实例互斥：hive 无跨进程写保护，双实例交错写同一 box 必损坏（帧边界
  // 错位 → unknown typeId）。前任实例健康运行时唤起其窗口后退出；前任
  // UI 线程已死（僵尸形态）时其持有线程终止 → 互斥量被废弃
  // （WAIT_ABANDONED），新实例安全接管启动，不再被僵尸挡在门外。
  static HANDLE single_instance =
      ::CreateMutexW(nullptr, TRUE, kSingleInstanceMutex);
  if (single_instance != nullptr && GetLastError() == ERROR_ALREADY_EXISTS) {
    const DWORD wait = ::WaitForSingleObject(single_instance, 300);
    if (wait != WAIT_OBJECT_0 && wait != WAIT_ABANDONED) {
      // 活实例仍在持有：唤起它，本次启动结束
      ActivateExistingInstance();
      return EXIT_SUCCESS;
    }
    // 走到这 = 前任已退出/已废弃，所有权归本进程，正常启动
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
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  // 窗口标题 = 产品名（与 android:label / Constants.appName 同口径）
  if (!window.Create(L"DsPlayer Open", origin, size)) {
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
