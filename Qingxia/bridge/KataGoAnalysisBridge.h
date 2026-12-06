// KataGoAnalysisBridge.h
// 参考骨架：在 App 进程内运行 KataGo analysis 引擎，不依赖子进程。
// 需要在 macOS/Xcode 中按实际工程路径校准 #include 与 target membership。
#pragma once

#include <functional>
#include <memory>
#include <string>

class KataGoAnalysisBridge {
public:
  // 收到 KataGo 输出的一行 JSON（stderr 日志加 "STDERR " 前缀）。
  using LineHandler = std::function<void(const std::string&)>;

  struct Options {
    std::string configPath;       // Bundle 中的 .cfg 复制到可写目录后的绝对路径
    std::string modelPath;        // .bin.gz 的绝对路径
    std::string workingDirectory; // 沙箱可写目录，KataGo 会在其中写日志
    // 0 表示完全由 config 文件决定；>0 时追加 -analysis-threads N，
    // 注意此时 config 中不得再出现 numAnalysisThreads。
    int analysisThreads = 0;
    bool quitWithoutWaiting = true;
  };

  KataGoAnalysisBridge(Options options, LineHandler handler);
  ~KataGoAnalysisBridge();

  KataGoAnalysisBridge(const KataGoAnalysisBridge&) = delete;
  KataGoAnalysisBridge& operator=(const KataGoAnalysisBridge&) = delete;

  void start();
  void send(const std::string& jsonLine);
  void terminateAll();
  void closeInput();
  void waitUntilFinished();

private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};
