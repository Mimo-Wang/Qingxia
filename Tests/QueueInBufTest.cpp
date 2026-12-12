// c++ -std=c++17 -pthread QueueInBufTest.cpp -o /tmp/qx-frame && /tmp/qx-frame
#if !defined(__APPLE__) || !defined(__ENVIRONMENT_IPHONE_OS_VERSION_MIN_REQUIRED__)
#include "../Qingxia/bridge/QueueInBuf.h"
#include <chrono>
#include <future>
#include <iostream>
#include <stdexcept>
using namespace std::chrono_literals;

int main() {
  qx::QueueInBuf buf;
  std::istream in(&buf);
  const auto expect = [&](std::string expected, bool eof = false) {
    auto read = std::async(std::launch::async, [&] {
      std::string line;
      const bool got = static_cast<bool>(std::getline(in, line));
      return got != eof && line == expected;
    });
    if (read.wait_for(2s) != std::future_status::ready) {
      buf.close();
      throw std::runtime_error("getline stalled before next push");
    }
    if (!read.get()) throw std::runtime_error("wrong frame or EOF");
  };
  const std::string version = R"({"id":"version","action":"query_version"})";
  buf.push(version);
  expect(version); // No second write or close to rescue a missing delimiter.
  const std::string query = R"({"id":"q1","moves":[],"note":"a\nb"})";
  const std::string cancel = R"({"id":"stop","action":"terminate_all"})";
  buf.push(query + "\r\n");
  buf.push(cancel + "\n\n");
  buf.push("bad\nframe");
  buf.push("");
  buf.push(version);
  expect(query);
  expect(cancel);
  expect("");
  buf.close();
  buf.push("late");
  expect(version);
  expect("", true);
  std::cout << "QueueInBuf framing passed\n";
}
#endif
