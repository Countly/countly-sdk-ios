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
    static CountlySessionReplay* s_sharedInstance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{s_sharedInstance = self.new;});
    return s_sharedInstance;
}

- (void)enableWithConfig:(CountlySessionReplayConfig *)config
{
    CLY_LOG_I(@"%s session replay is turned on, maskAllText: [%@]", __FUNCTION__, config.getEnableTextMasking ? @"YES" : @"NO");
    [CountlySessionReplayInternal.sharedInstance enableWithConfig:config];
}

- (void)start
{
    CLY_LOG_I(@"%s session replay is allowed to record again", __FUNCTION__);

    if (!CountlyCommon.sharedInstance.hasStarted)
    {
        CLY_LOG_W(@"%s omitting the call, the SDK has not been started yet", __FUNCTION__);
        return;
    }

    [CountlySessionReplayInternal.sharedInstance start];
}

- (void)stop
{
    CLY_LOG_I(@"%s session replay is stopped", __FUNCTION__);

    if (!CountlyCommon.sharedInstance.hasStarted)
    {
        CLY_LOG_W(@"%s omitting the call, the SDK has not been started yet", __FUNCTION__);
        return;
    }

    [CountlySessionReplayInternal.sharedInstance stop];
}

- (NSString *)sendRecordingWithReason:(NSString *)reason
{
    CLY_LOG_I(@"%s a recording is requested, reason: [%@]", __FUNCTION__, reason);

    if (!CountlyCommon.sharedInstance.hasStarted)
    {
        CLY_LOG_W(@"%s omitting the call, the SDK has not been started yet", __FUNCTION__);
        return nil;
    }

    return [CountlySessionReplayInternal.sharedInstance sendRecordingWithReason:reason];
}

- (void)maskView:(UIView *)view
{
    CLY_LOG_I(@"%s masking a view in recordings, viewClass: [%@]", __FUNCTION__, view ? NSStringFromClass(view.class) : @"nil");

    if (![self canMarkView:view caller:__FUNCTION__])
        return;

    CountlyRunOnMainThread(^{ [CountlySessionReplayRecorder setView:view masked:YES]; });
}

- (void)unmaskView:(UIView *)view
{
    CLY_LOG_I(@"%s unmasking a view in recordings, viewClass: [%@]", __FUNCTION__, view ? NSStringFromClass(view.class) : @"nil");

    if (![self canMarkView:view caller:__FUNCTION__])
        return;

    CountlyRunOnMainThread(^{ [CountlySessionReplayRecorder setView:view masked:NO]; });
}

- (void)showView:(UIView *)view
{
    CLY_LOG_I(@"%s showing a view in recordings, viewClass: [%@]", __FUNCTION__, view ? NSStringFromClass(view.class) : @"nil");

    if (![self canMarkView:view caller:__FUNCTION__])
        return;

    CountlyRunOnMainThread(^{ [CountlySessionReplayRecorder setView:view shown:YES]; });
}

- (void)unshowView:(UIView *)view
{
    CLY_LOG_I(@"%s no longer showing a view in recordings, viewClass: [%@]", __FUNCTION__, view ? NSStringFromClass(view.class) : @"nil");

    if (![self canMarkView:view caller:__FUNCTION__])
        return;

    CountlyRunOnMainThread(^{ [CountlySessionReplayRecorder setView:view shown:NO]; });
}

- (void)blockView:(UIView *)view
{
    CLY_LOG_I(@"%s blocking a view in recordings, viewClass: [%@]", __FUNCTION__, view ? NSStringFromClass(view.class) : @"nil");

    if (![self canMarkView:view caller:__FUNCTION__])
        return;

    CountlyRunOnMainThread(^{ [CountlySessionReplayRecorder setView:view blocked:YES]; });
}

- (void)unblockView:(UIView *)view
{
    CLY_LOG_I(@"%s unblocking a view in recordings, viewClass: [%@]", __FUNCTION__, view ? NSStringFromClass(view.class) : @"nil");

    if (![self canMarkView:view caller:__FUNCTION__])
        return;

    CountlyRunOnMainThread(^{ [CountlySessionReplayRecorder setView:view blocked:NO]; });
}

/// Whether a call can mark the view: a view is given. A mark records nothing, so it is kept also before
/// the SDK starts. Logs why, under the caller's name, when it can not.
- (BOOL)canMarkView:(UIView *)view caller:(const char *)caller
{
    if (!view)
    {
        CLY_LOG_W(@"%s omitting the call, the view is nil", caller);
        return NO;
    }

    return YES;
}
#endif
@end
