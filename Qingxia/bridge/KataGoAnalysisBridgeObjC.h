// KataGoAnalysisBridgeObjC.h
// Objective-C 外壳，供 Swift 通过 Bridging Header 使用。
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface KataGoAnalysisBridgeObjC : NSObject

- (instancetype)initWithConfigPath:(NSString *)configPath
                         modelPath:(NSString *)modelPath
                  workingDirectory:(NSString *)workingDirectory
                       lineHandler:(void (^)(NSString *line))lineHandler NS_DESIGNATED_INITIALIZER;

- (void)start;
- (void)sendJSON:(NSString *)jsonLine;
- (void)terminateAll;
- (void)stopAndWait;

- (instancetype)init NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END
