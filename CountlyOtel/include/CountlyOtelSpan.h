// CountlyOtelSpan.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>
#import "CountlyOtelOptions.h"

NS_ASSUME_NONNULL_BEGIN

/**
 * An operation that is being measured. Get one from @c startSpan: on @c CountlyOtel and call @c end on it when the operation is over.
 * @discussion Every method can be called from any thread. After the span has ended, the methods that change it do nothing.
 */
NS_SWIFT_SENDABLE
@interface CountlyOtelSpan : NSObject

/// ID of the trace the span belongs to, as 32 hexadecimal digits. Empty when telemetry was not active at the start of the span.
@property (nonatomic, readonly) NSString* traceID;

/// ID of the span, as 16 hexadecimal digits. Empty when telemetry was not active at the start of the span.
@property (nonatomic, readonly) NSString* spanID;

/// Value of the W3C "traceparent" HTTP header that makes a request part of this span. Empty when telemetry was not active at the start of the span.
@property (nonatomic, readonly) NSString* traceparent;

/**
 * Sets an attribute of the span, replacing the one with the same key.
 * @param key Key of the attribute
 * @param value A string, a number, a boolean, or an array or dictionary of those
 */
- (void)setAttribute:(NSString *)key value:(id)value;

/**
 * Sets several attributes of the span.
 * @param attributes Attributes to set
 */
- (void)setAttributes:(NSDictionary<NSString *, id> *)attributes;

/**
 * Sets the outcome of the span.
 * @param status The outcome
 */
- (void)setStatus:(CLYOtelStatus)status;

/**
 * Sets the outcome of the span.
 * @param status The outcome. Once it is @c CLYOtelStatusOk it stays so.
 * @param message Why the operation failed. It is kept only for @c CLYOtelStatusError.
 */
- (void)setStatus:(CLYOtelStatus)status message:(NSString * _Nullable)message;

/**
 * Adds an event that happened now.
 * @param name Name of the event
 */
- (void)addEvent:(NSString *)name;

/**
 * Adds an event that happened now.
 * @param name Name of the event
 * @param attributes Attributes of the event
 */
- (void)addEvent:(NSString *)name attributes:(NSDictionary<NSString *, id> * _Nullable)attributes;

/**
 * Adds an event.
 * @param name Name of the event
 * @param attributes Attributes of the event
 * @param timeMs Time of the event in milliseconds since 1970. 0 means now.
 */
- (void)addEvent:(NSString *)name attributes:(NSDictionary<NSString *, id> * _Nullable)attributes timeMs:(long long)timeMs;

/**
 * Records an exception as an event with its name, reason and stack trace, and sets the status to @c CLYOtelStatusError.
 * @param exception The exception
 */
- (void)recordException:(NSException *)exception NS_SWIFT_NAME(recordException(_:));

/**
 * Records an error as an event with its domain, code and description, and sets the status to @c CLYOtelStatusError.
 * @param error The error
 */
- (void)recordError:(NSError *)error NS_SWIFT_NAME(recordError(_:));

/**
 * Ends the span now and hands it over for sending. Only the first call counts.
 */
- (void)end;

/**
 * Ends the span at the given time and hands it over for sending. Only the first call counts.
 * @param endTimeMs End of the span in milliseconds since 1970. A time before the start of the span is replaced by the start.
 */
- (void)endAtTimeMs:(long long)endTimeMs;

- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END
