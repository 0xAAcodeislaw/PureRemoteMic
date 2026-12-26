#ifndef AudioGuard_h
#define AudioGuard_h

#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>
#import <IOKit/hidsystem/IOHIDEventSystemClient.h>
#import <IOKit/hidsystem/IOHIDServiceClient.h>

NS_ASSUME_NONNULL_BEGIN

/// 安全启动 AVAudioPlayerNode，捕获音频路由瞬时切换时可能抛出的 Objective-C 异常。
BOOL PureRemoteTryPlayAudioPlayerNode(AVAudioPlayerNode *player);

/// 安全停止并清理 AVAudioEngine，防止极端异常导致进程崩溃。
BOOL PureRemoteTryStartAudioEngine(AVAudioEngine *engine, NSError * _Nullable * _Nullable error);

NS_ASSUME_NONNULL_END

#endif /* AudioGuard_h */
