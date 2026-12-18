// CountlyOtelInternal.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wnullability-completeness"
#import "CountlyCommon.h"
#pragma clang diagnostic pop
#import "CountlyOtelConfig+Internal.h"
#import "CountlyOtelOptions.h"
#import "CountlyOtelSpan.h"

#if (TARGET_OS_OSX)
#import <AppKit/AppKit.h>
#endif

NS_ASSUME_NONNULL_BEGIN

/// Name of the SDK in the resource and of the instrumentation scope.
extern NSString* const kCountlyOtelName;

/// The signals of OTLP, each with its own path and envelope.
typedef NS_ENUM(NSUInteger, CLYOtelSignal)
{
    CLYOtelSignalTraces,
    CLYOtelSignalMetrics,
    CLYOtelSignalLogs,
};

/// Nanoseconds since 1970 on the system clock.
uint64_t CLYOtelNow(void);
/// Nanoseconds on a clock that a change of the system clock does not move. Only for durations.
uint64_t CLYOtelMonotonicNow(void);
/// The seconds of a configured delay in milliseconds, four times as long in Low Power Mode.
NSTimeInterval CLYOtelExportDelay(NSUInteger milliseconds);

NS_ASSUME_NONNULL_END
