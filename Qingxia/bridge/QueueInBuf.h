#pragma once
#include <condition_variable>
#include <deque>
#include <mutex>
#include <streambuf>
#include <string>
#include <utility>

namespace qx {
class QueueInBuf final : public std::streambuf {
public:
  void push(std::string line) {
    // One push is one getline frame, including an empty request. Reject
    // embedded raw line breaks: JSON strings must escape them as \n or \r.
    while (!line.empty() && (line.back() == '\r' || line.back() == '\n')) line.pop_back();
    if (line.find_first_of("\r\n") != std::string::npos) return;
    line.push_back('\n');
    {
      std::lock_guard<std::mutex> lock(mutex_);
      // 引擎线程已经退出（模型/配置加载失败等）后，不再堆积永远没人读的请求。
      if (closed_) return;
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

} // namespace qx
