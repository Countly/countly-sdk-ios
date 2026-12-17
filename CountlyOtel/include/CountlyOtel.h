// CountlyOtel.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>
#import "CountlyOtelConfig.h"
#import "CountlyOtelOptions.h"
#import "CountlyOtelSpan.h"

NS_ASSUME_NONNULL_BEGIN

/**
 * OpenTelemetry traces, metrics and logs for apps that use the Countly SDK, sent to the Countly server (or to a collector of your own) over OTLP/HTTP.
 * @discussion Nothing is recorded or sent unless @c Countly is started and, when consent is required, the @c CLYConsentPerformanceMonitoring consent is given. Withdrawing the consent drops what is waiting to be sent.
 * @discussion Every method can be called from any thread, returns without waiting for the network, and does nothing when telemetry is not active.
 */
NS_SWIFT_SENDABLE
@interface CountlyOtel : NSObject

/**
 * Returns the @c CountlyOtel singleton to be used throughout the app.
 * @return The shared @c CountlyOtel object
 */
+ (instancetype)sharedInstance;

/**
 * Starts telemetry with the given configuration. It can be called before or after @c Countly is started.
 * @discussion The configuration is copied, so changing it later has no effect. A call made while telemetry is running is ignored, call @c stop first to start it with another configuration.
 * @param config Configuration to start with
 */
- (void)startWithConfig:(CountlyOtelConfig *)config;

/**
 * Stops telemetry. What was recorded until now is sent once, and spans that are still running are dropped.
 */
- (void)stop;

/**
 * Tells whether telemetry is recorded right now: it is started and enabled, @c Countly is started, and the performance monitoring consent is given when consent is required.
 * @return @c YES when a span, metric or log recorded now would be sent
 */
- (BOOL)isActive;

#pragma mark - Traces

/**
 * Starts a span of the @c internal kind that has no parent.
 * @param name Name of the operation, such as "checkout". Keep it free of IDs, so equal operations are grouped together.
 * @return The running span. It is sent after @c end is called on it. When telemetry is not active, the returned span records nothing.
 */
- (CountlyOtelSpan *)startSpan:(NSString *)name;

/**
 * Starts a span with the given options.
 * @param name Name of the operation, such as "checkout". Keep it free of IDs, so equal operations are grouped together.
 * @param options Kind, parent, attributes and start time of the span
 * @return The running span. It is sent after @c end is called on it. When telemetry is not active, the returned span records nothing.
 */
- (CountlyOtelSpan *)startSpan:(NSString *)name options:(CountlyOtelSpanOptions * _Nullable)options;

/**
 * Records a finished legacy performance trace as a span, for apps that already measure with @c recordNetworkTrace: or custom traces.
 * @param name Name of the trace
 * @param type "network" becomes a span of the @c client kind, anything else a span of the @c internal kind
 * @param startTimeMs Start of the trace, in milliseconds since 1970
 * @param endTimeMs End of the trace, in milliseconds since 1970
 * @param metrics Numbers measured by the trace, recorded as attributes with the "apm." prefix
 * @param attributes Further attributes of the span
 */
- (void)reportTrace:(NSString *)name type:(NSString *)type startTimeMs:(long long)startTimeMs endTimeMs:(long long)endTimeMs metrics:(NSDictionary<NSString *, NSNumber *> * _Nullable)metrics attributes:(NSDictionary<NSString *, id> * _Nullable)attributes;

/**
 * Records that a screen was shown, as a span with the screen's name.
 * @discussion Use it for SwiftUI screens, for example in @c onAppear, because their view controllers have no meaningful name. UIKit screens are recorded automatically with @c autoInstrument.
 * @param name Name of the screen, such as "Checkout"
 */
- (void)recordScreen:(NSString *)name;

#pragma mark - Metrics

/**
 * Records the current value of a gauge.
 * @param name Name of the metric, such as "cart.size"
 * @param value The value. NaN and infinity are ignored.
 */
- (void)recordMetric:(NSString *)name value:(double)value;

/**
 * Records a gauge value or adds to a counter. Values are sent once per export interval: the last value of a gauge and the sum of a counter, for each set of attributes. Up to 1000 different sets of attributes are kept in one interval, further ones are ignored with a warning.
 * @param name Name of the metric, such as "cart.size"
 * @param value The value. NaN and infinity are ignored, and so is a negative value for a counter.
 * @param options Type, unit, description and attributes of the metric
 */
- (void)recordMetric:(NSString *)name value:(double)value options:(CountlyOtelMetricOptions * _Nullable)options;

#pragma mark - Logs

/**
 * Records a log with the @c info severity.
 * @param body Text of the log
 */
- (void)emitLog:(NSString *)body;

/**
 * Records a log with the given options.
 * @param body Text of the log
 * @param options Severity, attributes and the span the log belongs to
 */
- (void)emitLog:(NSString *)body options:(CountlyOtelLogOptions * _Nullable)options;

#pragma mark - Delivery

/**
 * Sends what is waiting now instead of at the next export interval.
 */
- (void)flush;

/**
 * Sends what is waiting now instead of at the next export interval.
 * @param completion Called on the main queue once everything that was waiting is sent, or could not be sent for now
 */
- (void)flushWithCompletion:(void (NS_SWIFT_SENDABLE ^ _Nullable)(void))completion NS_SWIFT_DISABLE_ASYNC;

- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END
