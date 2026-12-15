// CountlyOtelDeviceMetrics.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelEngine.h"

NS_ASSUME_NONNULL_BEGIN

/**
 * Records the memory and CPU use of the app once per export interval.
 * @discussion Free storage is left out on purpose: Apple lets an app read it only for reasons that do not cover analytics.
 */
@interface CountlyOtelDeviceMetrics : NSObject

/// Starts recording for an engine.
- (instancetype)initWithEngine:(CountlyOtelEngine *)engine;

/// Records every value once.
- (void)sample;

/// Stops recording.
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END
