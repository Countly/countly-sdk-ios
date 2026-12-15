// CountlyOtelLifecycle.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelEngine.h"

NS_ASSUME_NONNULL_BEGIN

/**
 * Follows the app through its life: sends what is waiting before the app is suspended or ends, tries failed requests again when it comes back, and measures its start.
 */
@interface CountlyOtelLifecycle : NSObject

/// Observes the app for an engine.
- (instancetype)initWithEngine:(CountlyOtelEngine *)engine;

/// Stops observing the app.
- (void)invalidate;

/// Sends what is waiting while the system keeps the process awake for it. Called when the app goes to the background.
- (void)flushInBackground;

/// Sends what is waiting and waits for it for a moment, since the process ends right after. Called when the app terminates.
- (void)flushBeforeTermination;

/// Records the app start as a span that begins at the given time and ends now, unless it took implausibly long.
- (void)recordAppStartFrom:(uint64_t)startTime;

@end

NS_ASSUME_NONNULL_END
