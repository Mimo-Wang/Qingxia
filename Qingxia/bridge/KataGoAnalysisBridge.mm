// KataGoAnalysisBridge.mm
// 参考骨架。核心思路：替换 cin/cout/cerr 的 streambuf 为线程安全队列，
// 然后在后台线程直接调用 MainCmds::analysis(subArgs)。
//
// 注意：
//  1. 把 KataGo 的 cpp/ 目录加入 Header Search Paths，以便 #include "main.h"。
//  2. 不要把 KataGo 的 main.cpp 编译进 App target（避免 main 符号冲突）。
//  3. 需要把 command/analysis.cpp、core/、game/、search/、neuralnet/ 等源文件
//     编译进 KataGoCore 静态库；Metal 后端文件使用路线 A 或 B 对应的版本。
//  4. 该文件用 .mm 仅为兼容 ObjC++ 工程；实现本身是纯 C++。

#include "KataGoAnalysisBridge.h"
#include "QueueInBuf.h"

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <exception>
#include <iostream>
#include <mutex>
#include <streambuf>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include <unistd.h>
#include <limits.h>
#include "external/nlohmann_json/json.hpp"
#include "neuralnet/nninputs.h"
#include <os/proc.h> // os_proc_available_memory

#include "main.h" // KataGo: namespace MainCmds { int analysis(const vector<string>&); }

// 早期探针（定义在 BootProbe.mm），用于在进程被 jetsam/signal 杀死前记录进度。
extern "C" void qx_probe_stage(const char* tag);

namespace {

using qx::QueueInBuf;

std::mutex processStreams;
std::string bridgeError(const std::string& message) {
  nlohmann::json value = {{"error", "KataGo bridge: " + message}};
  return value.dump(-1, ' ', false, nlohmann::json::error_handler_t::replace);
}

// 只把启动阶段的前若干行同步写进探针文件（fsync 每条，量大时太慢）。
// 这样即使进程在下一行之前被系统杀掉，引擎自己的日志（包括 FATAL ERROR 文本）
// 也已经落盘。
static constexpr int QX_MAX_MIRRORED_ENGINE_LINES = 400;
static std::atomic<int> qx_mirrored_engine_lines{0};

class QueueOutBuf final : public std::streambuf {
public:
  explicit QueueOutBuf(KataGoAnalysisBridge::LineHandler handler, std::string prefix = "")
      : handler_(std::move(handler)), prefix_(std::move(prefix)) {}

protected:
  int_type overflow(int_type ch) override {
    if (traits_type::eq_int_type(ch, traits_type::eof())) {
      return traits_type::not_eof(ch);
    }
    const char c = traits_type::to_char_type(ch);
    // 线程安全：logToStderr=true 时 KataGo 的多个线程（分析线程、NN server 线程）
    // 会并发写 cerr，这里共享 buffer_ 和 handler_，必须整体加锁，否则会堆损坏。
    std::lock_guard<std::mutex> lock(mutex_);
    if (c == '\n') {
      std::string line;
      line.swap(buffer_);
      // 同步落盘（仅启动阶段的前若干行），避免“进程先死、主线程还没来得及写 BootLog”。
      int mirrored = qx_mirrored_engine_lines.fetch_add(1);
      if (!prefix_.empty() && mirrored < QX_MAX_MIRRORED_ENGINE_LINES) {
        qx_probe_stage((prefix_ + line).c_str());
      }
      // KataGo 的写线程可能并发调用 cout；handler_ 必须是线程安全的，
      // Swift 侧应 dispatch 到主线程或串行队列。
      handler_(prefix_ + line);
    } else if (c != '\r') {
      buffer_.push_back(c);
    }
    return ch;
  }

  int sync() override { return 0; }

private:
  std::mutex mutex_;
  std::string buffer_;
  KataGoAnalysisBridge::LineHandler handler_;
  std::string prefix_;
};

// ---------------------------------------------------------------------------
// 进程级兜底：KataGo 的 NN server 线程刻意不捕获异常（nneval.cpp 的 serveEvals
// 注释：「let the exception escape to toplevel」）。一旦 std::bad_alloc 之类异常
// 逃出 std::thread，C++ 运行时会调用 std::terminate —— 默认行为是直接 abort，
// App 瞬间消失且不留下任何可读原因。这里在 abort 前把异常文本写进早期探针文件，
// 让下一次启动的诊断页能直接看到 [TERMINATE] 原因。
// ---------------------------------------------------------------------------
void qx_terminate_handler() {
  // 注意：这里可能正是因为 std::bad_alloc 才进来的，所以只用固定缓冲区 +
  // snprintf，不做堆分配，避免在终止处理器里再次抛异常。
  const char* what = "std::terminate without active exception";
  std::exception_ptr eptr = std::current_exception();
  if (eptr != nullptr) {
    try {
      std::rethrow_exception(eptr);
    } catch (const std::exception& e) {
      what = e.what();
    } catch (...) {
      what = "unknown non-std exception";
    }
  }
  char line[768];
  std::snprintf(line, sizeof(line), "[TERMINATE] %s", what);
  // qx_probe_stage 只用 open/write/fsync，在终止处理器里调用是安全的。
  qx_probe_stage(line);
  std::abort();
}

void qx_log_available_memory(const char* where) {
  size_t bytes = os_proc_available_memory();
  char buf[160];
  std::snprintf(buf, sizeof(buf), "%s: os_proc_available_memory=%zu MB (raw=%zu)",
                where, bytes / (1024u * 1024u), bytes);
  qx_probe_stage(buf);
}

} // namespace

struct KataGoAnalysisBridge::Impl {
  Options options;
  LineHandler handler;
  std::shared_ptr<QueueInBuf> inBuf;
  std::shared_ptr<QueueOutBuf> outBuf;
  std::shared_ptr<QueueOutBuf> errBuf;
  std::thread worker;
  std::atomic<bool> started{false};
};

KataGoAnalysisBridge::KataGoAnalysisBridge(Options options, LineHandler handler)
    : impl_(new Impl()) {
  impl_->options = std::move(options);
  impl_->handler = std::move(handler);
  impl_->inBuf = std::make_shared<QueueInBuf>();
  impl_->outBuf = std::make_shared<QueueOutBuf>(impl_->handler);
  impl_->errBuf = std::make_shared<QueueOutBuf>(impl_->handler, "STDERR ");
}

KataGoAnalysisBridge::~KataGoAnalysisBridge() {
  closeInput();
  waitUntilFinished();
}

void KataGoAnalysisBridge::start() {
  if (impl_->started.exchange(true)) {
    return;
  }

  // 进程级兜底：把 std::terminate 的异常原因写进探针文件（见文件上方说明）。
  std::set_terminate(&qx_terminate_handler);
  qx_log_available_memory("bridge: start()");
  qx_probe_stage("bridge: spawning engine worker thread");

  try {
  impl_->worker = std::thread([this]() {
    Impl& self = *impl_;

    // The standard streams, cwd and ScoreValue tables are process-wide.
    std::unique_lock<std::mutex> lock(processStreams, std::try_to_lock);
    if (!lock.owns_lock()) {
      self.inBuf->close();
      self.handler(bridgeError("another engine is active"));
      return;
    }
    qx_mirrored_engine_lines = 0;
    qx_probe_stage("worker: thread started");
    qx_log_available_memory("worker: before chdir");

    // KataGo 会把日志写到当前工作目录，先切到沙箱可写目录。
    char cwd[PATH_MAX] = {};
    if (!self.options.workingDirectory.empty()) {
      if (!::getcwd(cwd, sizeof(cwd)) || ::chdir(self.options.workingDirectory.c_str()) != 0) {
        self.inBuf->close();
        self.handler(bridgeError("working directory unavailable"));
        return;
      }
    }

    // 替换全局流。注意这是进程级替换，App 内其他线程不要并发使用 cout。
    auto* oldIn = std::cin.rdbuf(self.inBuf.get());
    auto* oldOut = std::cout.rdbuf(self.outBuf.get());
    auto* oldErr = std::cerr.rdbuf(self.errBuf.get());

    // MainCmds::analysis 接收的是「去掉 analysis 子命令之后」的参数。但注意：
    // TCLAP 的 CmdLine::parse(vector<string>&) 会把第一个元素当成程序名直接
    // args.erase(args.begin()) 丢掉（tclap-1.2.2/CmdLine.h 第 450-451 行）。
    // KataGo 的 main() 传的 subArgs[0] 是 "analysis"，所以这里也必须补一个占位；
    // 否则 -config 会被吃掉，配置路径变成非法位置参数，TCLAP 直接 exit(1)，
    // 表现为「点启动引擎后 App 无任何提示瞬间消失」。
    std::vector<std::string> args = {
        "qingxia-katago-analysis",
        "-config", self.options.configPath,
        "-model",  self.options.modelPath,
    };
    if (self.options.analysisThreads > 0) {
      args.push_back("-analysis-threads");
      args.push_back(std::to_string(self.options.analysisThreads));
    }
    if (self.options.quitWithoutWaiting) {
      args.push_back("-quit-without-waiting");
    }

    try {
      qx_probe_stage("worker: entering MainCmds::analysis (loading config+model)");
      const int status = MainCmds::analysis(args);
      if (status != 0) self.handler(bridgeError("analysis exited with status " + std::to_string(status)));
      else self.handler("{\"action\":\"bridge_exit\"}");
    } catch (const std::exception& e) {
      qx_probe_stage(e.what());
      self.handler(bridgeError(e.what()));
    } catch (...) {
      qx_probe_stage("worker: caught unknown exception");
      self.handler(bridgeError("unknown exception"));
    }
    // On a config/model error analysis() skips its normal cleanup. Safe
    // even after a normal return: freeTables() checks initialization.
    ScoreValue::freeTables();
    if (cwd[0] && ::chdir(cwd) != 0) qx_probe_stage("bridge: cannot restore cwd");
    // 恢复全局流。
    std::cerr.rdbuf(oldErr);
    std::cout.rdbuf(oldOut);
    std::cin.rdbuf(oldIn);
    self.inBuf->close();
  });
  } catch (const std::exception& e) {
    impl_->inBuf->close();
    impl_->handler(bridgeError(e.what()));
  }
}

void KataGoAnalysisBridge::send(const std::string& jsonLine) {
  if (!impl_->started.load()) {
    start();
  }
  impl_->inBuf->push(jsonLine);
}

void KataGoAnalysisBridge::terminateAll() {
  send("{\"id\":\"__bridge_terminate_all__\",\"action\":\"terminate_all\"}");
}

void KataGoAnalysisBridge::closeInput() {
  impl_->inBuf->close();
}

void KataGoAnalysisBridge::waitUntilFinished() {
  if (impl_->worker.joinable()) {
    impl_->worker.join();
  }
}
