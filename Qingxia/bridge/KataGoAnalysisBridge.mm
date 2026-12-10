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

#include <atomic>
#include <condition_variable>
#include <deque>
#include <exception>
#include <iostream>
#include <mutex>
#include <streambuf>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include <unistd.h> // chdir

#include "main.h" // KataGo: namespace MainCmds { int analysis(const vector<string>&); }

// 早期探针（定义在 BootProbe.mm），用于在进程被 jetsam/signal 杀死前记录进度。
extern "C" void qx_probe_stage(const char* tag);

namespace {

class QueueInBuf final : public std::streambuf {
public:
  void push(std::string line) {
    {
      std::lock_guard<std::mutex> lock(mutex_);
      queue_.push_back(std::move(line));
    }
    cv_.notify_one();
  }

  void close() {
    {
      std::lock_guard<std::mutex> lock(mutex_);
      closed_ = true;
    }
    cv_.notify_all();
  }

protected:
  int_type underflow() override {
    if (gptr() != nullptr && gptr() < egptr()) {
      return traits_type::to_int_type(*gptr());
    }
    std::unique_lock<std::mutex> lock(mutex_);
    cv_.wait(lock, [this] { return closed_ || !queue_.empty(); });
    if (queue_.empty()) {
      return traits_type::eof();
    }
    current_ = std::move(queue_.front());
    queue_.pop_front();
    char* begin = current_.data();
    setg(begin, begin, begin + current_.size());
    return traits_type::to_int_type(*gptr());
  }

private:
  std::mutex mutex_;
  std::condition_variable cv_;
  std::deque<std::string> queue_;
  std::string current_;
  bool closed_ = false;
};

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
    if (c == '\n') {
      std::string line;
      line.swap(buffer_);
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
  std::string buffer_;
  KataGoAnalysisBridge::LineHandler handler_;
  std::string prefix_;
};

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

  impl_->worker = std::thread([this]() {
    Impl& self = *impl_;

    // KataGo 会把日志写到当前工作目录，先切到沙箱可写目录。
    if (!self.options.workingDirectory.empty()) {
      ::chdir(self.options.workingDirectory.c_str());
    }

    // 替换全局流。注意这是进程级替换，App 内其他线程不要并发使用 cout。
    auto* oldIn = std::cin.rdbuf(self.inBuf.get());
    auto* oldOut = std::cout.rdbuf(self.outBuf.get());
    auto* oldErr = std::cerr.rdbuf(self.errBuf.get());

    // MainCmds::analysis 接收的是「去掉 analysis 子命令之后」的参数。
    std::vector<std::string> args = {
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
      MainCmds::analysis(args);
      qx_probe_stage("worker: MainCmds::analysis returned");
    } catch (const std::exception& e) {
      qx_probe_stage("worker: caught exception");
      std::string what = e.what();
      // JSON 转义，避免异常文本里的引号破坏 JSON。
      std::string esc;
      for (char c : what) {
        if (c == '"' || c == '\\') { esc.push_back('\\'); esc.push_back(c); }
        else if (c == '\n') { esc += "\\n"; }
        else { esc.push_back(c); }
      }
      self.handler(std::string("{\"error\":\"KataGo bridge: ") + esc + "\"}");
    } catch (...) {
      qx_probe_stage("worker: caught unknown exception");
      self.handler("{\"error\":\"KataGo bridge: unknown exception\"}");
    }

    // 恢复全局流。
    std::cerr.rdbuf(oldErr);
    std::cout.rdbuf(oldOut);
    std::cin.rdbuf(oldIn);
    self.inBuf->close();
  });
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
