// CountlyOtelExceptionCapture.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelExceptionCapture.h"
#import "CountlyOtelEncoding.h"
#import "CountlyOtelHost.h"
#import <stdatomic.h>

static NSString* const kCountlyOtelStoredLog = @"log";
static NSString* const kCountlyOtelStoredDeviceID = @"deviceID";
static NSString* const kCountlyOtelStoredAppVersion = @"appVersion";
static NSString* const kCountlyOtelStoredAppKeyHash = @"appKeyHash";
static NSString* const kCountlyOtelStoredTime = @"time";

/// Severity number of OTLP for FATAL.
static const NSInteger kCountlyOtelFatalSeverity = 21;
/// Seconds after which the server would replace the time of a log.
static const NSTimeInterval kCountlyOtelMaxStoredAge = 24 * 60 * 60;

static NSUncaughtExceptionHandler* s_replacedHandler = NULL;
static BOOL s_isInstalled = NO;
static atomic_bool s_isHandling = false;

/// Stores the exception and passes it on. A handler that chains back into this one gets nothing more from it.
static void CLYOtelUncaughtExceptionHandler(NSException* exception)
{
    bool expected = false;
    if (!atomic_compare_exchange_strong(&s_isHandling, &expected, true))
        return;

    NSUncaughtExceptionHandler* replacedHandler = s_replacedHandler;
    @try
    {
        [CountlyOtelExceptionCapture storeException:exception engine:CLYOtelRunningEngine()];
    }
    @catch (id ignored)
    {
        // the crash reporting that comes next matters more than this record
    }

    if (replacedHandler && replacedHandler != &CLYOtelUncaughtExceptionHandler)
        replacedHandler(exception);
}

@interface CountlyOtelStoredException ()
@property (nonatomic) NSDictionary* log;
@property (nonatomic, nullable) NSString* deviceID;
@property (nonatomic, nullable) NSString* appVersion;
@property (nonatomic) NSString* appKeyHash;
@end

@implementation CountlyOtelStoredException
@end

@implementation CountlyOtelExceptionCapture

+ (void)install
{
    @synchronized (self)
    {
        // the folder is made now, so the handler only has to write
        [NSFileManager.defaultManager createDirectoryAtURL:self.fileURL.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        atomic_store(&s_isHandling, false);

        NSUncaughtExceptionHandler* current = NSGetUncaughtExceptionHandler();
        // a handler that was installed over this one calls it, so installing again would put it into the chain twice
        BOOL isInChain = current == &CLYOtelUncaughtExceptionHandler || (s_isInstalled && current && current != s_replacedHandler);
        if (isInChain)
            return;

        s_replacedHandler = current;
        s_isInstalled = YES;
        NSSetUncaughtExceptionHandler(&CLYOtelUncaughtExceptionHandler);
    }
}

+ (void)uninstall
{
    @synchronized (self)
    {
        if (NSGetUncaughtExceptionHandler() != &CLYOtelUncaughtExceptionHandler)
            return;

        NSSetUncaughtExceptionHandler(s_replacedHandler);
        s_replacedHandler = NULL;
        s_isInstalled = NO;
    }
}

+ (void)storeException:(NSException *)exception engine:(CountlyOtelEngine *)engine
{
    CountlyOtelOwner* owner = engine.config.captureErrors ? [engine.host ownerWithoutWaiting] : nil;
    if (!owner)
        return;

    NSMutableDictionary* stored = NSMutableDictionary.new;
    stored[kCountlyOtelStoredLog] = [engine logWithBody:exception.reason.length ? CLYOtelRedactedText(exception.reason) : exception.name
                                         severityNumber:kCountlyOtelFatalSeverity
                                             attributes:CLYOtelExceptionAttributes(exception)
                                                context:nil];
    stored[kCountlyOtelStoredDeviceID] = owner.deviceID;
    stored[kCountlyOtelStoredAppVersion] = owner.appVersion;
    stored[kCountlyOtelStoredAppKeyHash] = owner.appKey.cly_SHA256;
    stored[kCountlyOtelStoredTime] = @(NSDate.date.timeIntervalSince1970);
    NSData* data = [NSJSONSerialization dataWithJSONObject:stored options:0 error:nil];
    [data writeToURL:self.fileURL options:NSDataWritingAtomic error:nil];
}

+ (CountlyOtelStoredException *)exceptionStoredBefore:(NSTimeInterval)time
{
    NSData* data = [NSData dataWithContentsOfURL:self.fileURL];
    if (!data)
        return nil;

    id JSON = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    NSDictionary* stored = [JSON isKindOfClass:NSDictionary.class] ? JSON : nil;
    NSTimeInterval storedTime = [stored[kCountlyOtelStoredTime] isKindOfClass:NSNumber.class] ? [stored[kCountlyOtelStoredTime] doubleValue] : 0;
    NSTimeInterval age = NSDate.date.timeIntervalSince1970 - storedTime;
    BOOL isComplete = [stored[kCountlyOtelStoredLog] isKindOfClass:NSDictionary.class] && [stored[kCountlyOtelStoredAppKeyHash] isKindOfClass:NSString.class];
    if (!isComplete || age > kCountlyOtelMaxStoredAge)
    {
        CLY_LOG_D(@"%s removing a stored exception that is damaged or too old", __FUNCTION__);
        [self removeStoredException];
        return nil;
    }

    if (storedTime > time)
        return nil;

    CountlyOtelStoredException* exception = CountlyOtelStoredException.new;
    exception.log = stored[kCountlyOtelStoredLog];
    exception.deviceID = stored[kCountlyOtelStoredDeviceID];
    exception.appVersion = stored[kCountlyOtelStoredAppVersion];
    exception.appKeyHash = stored[kCountlyOtelStoredAppKeyHash];
    return exception;
}

+ (void)removeStoredException
{
    [NSFileManager.defaultManager removeItemAtURL:self.fileURL error:nil];
}

+ (NSURL *)fileURL
{
    static NSURL* URL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL* caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
        // the folder is shared by all apps of a Mac that are not sandboxed
        NSString* app = NSBundle.mainBundle.bundleIdentifier ?: NSProcessInfo.processInfo.processName;
        URL = [[caches URLByAppendingPathComponent:app] URLByAppendingPathComponent:@"CountlyOtelException.json"];
    });
    return URL;
}

@end
