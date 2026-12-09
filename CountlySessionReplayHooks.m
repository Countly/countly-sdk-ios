// CountlySessionReplayHooks.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlySessionReplayHooks.h"

NSString* const kCountlyReservedEventRecordingStart = @"[CLY]_recording_start";
NSString* const kCountlyReservedEventAction = @"[CLY]_action";

static id<CountlySessionReplayHooks> s_sessionReplayHooks = nil;
static NSObject* s_sessionReplayHooksLock = nil;

/// The lock that guards the registered package, made once.
static NSObject* CountlySessionReplayHooksLock(void)
{
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ s_sessionReplayHooksLock = NSObject.new; });
    return s_sessionReplayHooksLock;
}

id<CountlySessionReplayHooks> CountlySessionReplayHooksCurrent(void)
{
    @synchronized (CountlySessionReplayHooksLock())
    {
        return s_sessionReplayHooks;
    }
}

void CountlySessionReplayHooksRegister(id<CountlySessionReplayHooks> hooks)
{
    @synchronized (CountlySessionReplayHooksLock())
    {
        s_sessionReplayHooks = hooks;
    }
}
