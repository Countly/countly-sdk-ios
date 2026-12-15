// CountlyOtelMetricStore.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelInternal.h"

@class CountlyOtelOwner;

NS_ASSUME_NONNULL_BEGIN

/**
 * The metric values of the running export interval: the last value of each gauge and the sum of each counter, per set of attributes.
 */
@interface CountlyOtelMetricStore : NSObject

/// Number of values left out because too many sets of attributes were recorded in one interval.
@property (atomic, readonly) NSUInteger droppedCount;

/// Creates an empty store.
- (instancetype)initWithConfig:(CountlyOtelConfig *)config;

/// Records a finite value.
/// @return Whether it is the first value of the interval
- (BOOL)recordMetric:(NSString *)name value:(double)value options:(CountlyOtelMetricOptions * _Nullable)options owner:(CountlyOtelOwner *)owner;

/// Ends the interval and hands every metric over in its OTLP/JSON form, together with its owner.
- (void)collectWithHandler:(void (^)(NSDictionary *metric, CountlyOtelOwner *owner))handler;

/// Forgets the values whose owner does not pass a test.
- (void)keepMetricsPassingTest:(BOOL (^)(CountlyOtelOwner *owner))test;

@end

NS_ASSUME_NONNULL_END
