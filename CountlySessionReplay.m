// CountlySessionReplay.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlySessionReplay.h"
#import "CountlySessionReplayInternal.h"
#import "CountlySessionReplayRecorder.h"
#import "CountlyCommon.h"

@implementation CountlySessionReplay
#if (TARGET_OS_IOS)
+ (instancetype)sharedInstance
{
    if (!CountlyCommon.sharedInstance.hasStarted)
        return nil;

    static CountlySessionReplay* s_sharedInstance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{s_sharedInstance = self.new;});
    return s_sharedInstance;
}

- (void)start
{
    CLY_LOG_I(@"%s session replay is allowed to record again", __FUNCTION__);
    [CountlySessionReplayInternal.sharedInstance start];
}

- (void)stop
{
    CLY_LOG_I(@"%s session replay is stopped", __FUNCTION__);
    [CountlySessionReplayInternal.sharedInstance stop];
}

- (NSString *)sendRecordingWithReason:(NSString *)reason
{
    CLY_LOG_I(@"%s a recording is requested, reason: [%@]", __FUNCTION__, reason);
    return [CountlySessionReplayInternal.sharedInstance sendRecordingWithReason:reason];
}

- (void)maskView:(UIView *)view
{
    if (!view)
        return;

    CountlyRunOnMainThread(^{ [CountlySessionReplayRecorder setView:view masked:YES]; });
}

- (void)unmaskView:(UIView *)view
{
    if (!view)
        return;

    CountlyRunOnMainThread(^{ [CountlySessionReplayRecorder setView:view masked:NO]; });
}

- (void)blockView:(UIView *)view
{
    if (!view)
        return;

    CountlyRunOnMainThread(^{ [CountlySessionReplayRecorder setView:view blocked:YES]; });
}

- (void)unblockView:(UIView *)view
{
    if (!view)
        return;

    CountlyRunOnMainThread(^{ [CountlySessionReplayRecorder setView:view blocked:NO]; });
}
#endif
@end
