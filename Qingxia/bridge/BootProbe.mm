// BootProbe.mm
// 极早期启动探针：在 dyld 加载 Mach-O 的瞬间（早于所有 Swift / C++ 静态初始化）
// 写哨兵文件，并安装signal处理器捕获 SIGABRT / SIGSEGV 等致命信号。
// 目的：定位「一进 App 即闪退且无任何日志」的崩溃发生在哪一层。
//
// 只用纯 POSIX async-signal-safe 函数（open/write/fsync/_exit），
// 不在 constructor / signal handler 里调用 Foundation/UIKit。

#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int qx_probe_fd = -1;

static void qx_append(const char *msg) {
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

static void qx_signal_handler(int sig) {
  char buf[96];
  int n = snprintf(buf, sizeof(buf), "[FATAL SIGNAL %d] process terminated\n", sig);
  if (n > 0) {
    qx_append(buf);
  }
  _exit(128 + sig);
}

// 供 KataGo C++ 代码在关键节点写探针（fatalError / 模型加载等）。
extern "C" void qx_probe_stage(const char *tag) {
  char buf[512];
  int n = snprintf(buf, sizeof(buf), "[STAGE] %s\n", tag);
  if (n > 0) {
    qx_append(buf);
  }
}

// 优先级 101（远小于 C++ 静态对象默认的 65535），确保尽早执行。
__attribute__((constructor(101))) static void qx_dyld_constructor(void) {
  qx_append("=== [PROBE] dyld constructor: Mach-O mapped, before static init ===\n");
  signal(SIGABRT, qx_signal_handler);
  signal(SIGSEGV, qx_signal_handler);
  signal(SIGBUS, qx_signal_handler);
  signal(SIGILL, qx_signal_handler);
  signal(SIGFPE, qx_signal_handler);
  signal(SIGPIPE, SIG_IGN);
}
