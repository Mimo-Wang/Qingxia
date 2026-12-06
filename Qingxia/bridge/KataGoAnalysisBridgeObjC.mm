// KataGoAnalysisBridgeObjC.mm
// 把 C++ KataGoAnalysisBridge 包成 ObjC 对象，供 Swift 调用。
#import "KataGoAnalysisBridgeObjC.h"

#include <memory>
#include <string>

#include "KataGoAnalysisBridge.h"

@interface KataGoAnalysisBridgeObjC () {
  std::unique_ptr<KataGoAnalysisBridge> _bridge;
}
@end

@implementation KataGoAnalysisBridgeObjC

- (instancetype)initWithConfigPath:(NSString *)configPath
                         modelPath:(NSString *)modelPath
                  workingDirectory:(NSString *)workingDirectory
                       lineHandler:(void (^)(NSString *line))lineHandler {
  self = [super init];
  if (self) {
    void (^handler)(NSString *) = [lineHandler copy];
    KataGoAnalysisBridge::LineHandler cppHandler = [handler](const std::string &line) {
      NSString *value = [NSString stringWithUTF8String:line.c_str()] ?: @"";
      // 所有回调统一切回主线程，Swift 侧 UI 更新无需再次切线程。
      dispatch_async(dispatch_get_main_queue(), ^{
        handler(value);
      });
    };

    KataGoAnalysisBridge::Options options;
    options.configPath = configPath.UTF8String;
    options.modelPath = modelPath.UTF8String;
    options.workingDirectory = workingDirectory.UTF8String;
    options.analysisThreads = 0; // 由 config 文件决定
    options.quitWithoutWaiting = true;

    _bridge.reset(new KataGoAnalysisBridge(std::move(options), std::move(cppHandler)));
  }
  return self;
}

- (void)start { _bridge->start(); }
- (void)sendJSON:(NSString *)jsonLine { _bridge->send(jsonLine.UTF8String); }
- (void)terminateAll { _bridge->terminateAll(); }
- (void)stopAndWait {
  _bridge->closeInput();
  _bridge->waitUntilFinished();
}

@end
