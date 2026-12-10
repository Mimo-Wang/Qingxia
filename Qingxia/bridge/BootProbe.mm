// BootProbe.mm
// 极早期启动探针：在 dyld 加载 Mach-O 的瞬间（早于所有 Swift / C++ 静态初始化）
// 写哨兵文件，并安装信号处理器捕获 SIGABRT / SIGSEGV 等致命信号。
// 目的：定位「一进 App 即闪退且无任何日志」的崩溃发生在哪一层。
//
// 只用纯 POSIX async-signal-safe 函数（open/write/fsync/_exit），
// 不在 constructor / signal handler 里调用 Foundation/UIKit。
//
// 2026-12 增补（用于定位「启动引擎后静默消失」）：
//  - 每行带「启动后毫秒数 + 剩余可用内存」，能看出是加载到一半被系统杀掉还是别的原因；
//  - 信号处理器改用 sigaction + 独立信号栈（SA_ONSTACK）：栈溢出导致的 SIGSEGV
//    也能落地，而不会因为栈已不可用而静默退出；
//  - 注册 atexit：若进程是被 exit() 结束的，会留下一条 [EXIT]；
//  - 提供 QX_PROBE_STAGE 供 KataGo 内部各启动步骤埋点。

#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include <os/proc.h>

static int qx_probe_fd = -1;
static long long qx_t0_ms = -1;

// 只做 open/write/fsync，不分配内存，可在信号处理器中安全调用。
static void qx_write_raw(const char *msg) {
  if (qx_probe_fd < 0) {
    const char *home = getenv("HOME");
    char path[1024];
    if (home != NULL) {
      snprintf(path, sizeof(path), "%s/Documents/qingxia_probe.log", home);
    } else {
      snprintf(path, sizeof(path), "/tmp/qingxia_probe.log");
    }
    qx_probe_fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0666);
  }
  if (qx_probe_fd >= 0) {
    size_t n = strlen(msg);
    ssize_t written = write(qx_probe_fd, msg, n);
    (void)written;
    fsync(qx_probe_fd);
  }
}

// 普通（非信号）路径：带时间戳与可用内存；时间戳是「进程启动后毫秒数」。
static void qx_probe_line(const char *msg) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  long long now_ms = (long long)ts.tv_sec * 1000 + (long long)(ts.tv_nsec / 1000000);
  if (qx_t0_ms < 0) {
    qx_t0_ms = now_ms;
  }
  size_t mem_mb = os_proc_available_memory() / (1024u * 1024u);
  char buf[1024];
  snprintf(buf, sizeof(buf), "[%lldms mem=%zuMB] %s\n", now_ms - qx_t0_ms, mem_mb, msg);
  qx_write_raw(buf);
}

static void qx_signal_handler(int sig, siginfo_t *info, void *ucontext) {
  (void)ucontext;
  // 信号处理器里不调用 os_proc_available_memory / clock_gettime 之外的东西，
  // 也不做任何堆分配。
  char buf[192];
  void *addr = (info != NULL) ? info->si_addr : NULL;
  snprintf(buf, sizeof(buf), "[FATAL SIGNAL %d] addr=%p\n", sig, addr);
  qx_write_raw(buf);
  _exit(128 + sig);
}

static void qx_atexit_probe(void) {
  qx_write_raw("[EXIT] atexit fired: normal exit or a call to exit()\n");
}

// 独立信号栈：栈溢出时普通信号处理器无法运行，必须靠它。
static unsigned char qx_signal_stack[64 * 1024];

// 供 KataGo C++ 代码在关键节点写探针（fatalError / 模型加载等）。
extern "C" void qx_probe_stage(const char *tag) {
  qx_probe_line(tag);
}

// 优先级 101（远小于 C++ 静态对象默认的 65535），确保尽早执行。
__attribute__((constructor(101))) static void qx_dyld_constructor(void) {
  qx_probe_line("=== [PROBE] dyld constructor: Mach-O mapped, before static init ===");

  stack_t ss;
  memset(&ss, 0, sizeof(ss));
  ss.ss_sp = qx_signal_stack;
  ss.ss_size = sizeof(qx_signal_stack);
  sigaltstack(&ss, NULL);

  struct sigaction sa;
  memset(&sa, 0, sizeof(sa));
  sa.sa_sigaction = qx_signal_handler;
  sa.sa_flags = SA_SIGINFO | SA_ONSTACK;
  sigemptyset(&sa.sa_mask);
  const int fatalSignals[] = {SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP};
  for (size_t i = 0; i < sizeof(fatalSignals) / sizeof(fatalSignals[0]); i++) {
    sigaction(fatalSignals[i], &sa, NULL);
  }
  signal(SIGPIPE, SIG_IGN);

  atexit(qx_atexit_probe);
}
