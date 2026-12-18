// CountlyOtelOptions.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

@class CountlyOtelSpan;

NS_ASSUME_NONNULL_BEGIN

/// What a span stands for in the communication between services.
typedef NSString* CLYOtelSpanKind NS_TYPED_ENUM;
extern CLYOtelSpanKind const CLYOtelSpanKindInternal;
extern CLYOtelSpanKind const CLYOtelSpanKindServer;
extern CLYOtelSpanKind const CLYOtelSpanKindClient;
extern CLYOtelSpanKind const CLYOtelSpanKindProducer;
extern CLYOtelSpanKind const CLYOtelSpanKindConsumer;

/// Outcome of a span.
typedef NSString* CLYOtelStatus NS_TYPED_ENUM;
extern CLYOtelStatus const CLYOtelStatusUnset;
extern CLYOtelStatus const CLYOtelStatusOk;
extern CLYOtelStatus const CLYOtelStatusError;

/// Severity of a log.
typedef NSString* CLYOtelSeverity NS_TYPED_ENUM;
extern CLYOtelSeverity const CLYOtelSeverityTrace;
extern CLYOtelSeverity const CLYOtelSeverityDebug;
extern CLYOtelSeverity const CLYOtelSeverityInfo;
extern CLYOtelSeverity const CLYOtelSeverityWarn;
extern CLYOtelSeverity const CLYOtelSeverityError;
extern CLYOtelSeverity const CLYOtelSeverityFatal;

/// Type of a metric.
typedef NSString* CLYOtelMetricType NS_TYPED_ENUM;
extern CLYOtelMetricType const CLYOtelMetricTypeGauge;
extern CLYOtelMetricType const CLYOtelMetricTypeCounter;

/**
 * Options of a span.
 * @discussion An attribute value can be a string, a number, a boolean, or an array or dictionary of those. Other values are dropped with a warning.
 */
@interface CountlyOtelSpanOptions : NSObject

/// Kind of the span. Default is @c CLYOtelSpanKindInternal.
@property (nonatomic, copy) CLYOtelSpanKind kind;

/// Span this one is a part of.
@property (nonatomic, nullable) CountlyOtelSpan* parent;

/// Trace to join, as 32 hexadecimal digits, for a parent outside of the app. Needs @c parentSpanID, and is ignored when @c parent is set.
@property (nonatomic, copy, nullable) NSString* traceID;

/// ID of the parent span outside of the app, as 16 hexadecimal digits. Needs @c traceID, and is ignored when @c parent is set.
@property (nonatomic, copy, nullable) NSString* parentSpanID;

/// Attributes the span starts with.
@property (nonatomic, copy, nullable) NSDictionary<NSString *, id>* attributes;

/// Start of the span in milliseconds since 1970. 0, the default, means now.
@property (nonatomic) long long startTimeMs;

@end

/**
 * Options of a metric.
 */
@interface CountlyOtelMetricOptions : NSObject

/// Type of the metric. Default is @c CLYOtelMetricTypeGauge.
@property (nonatomic, copy) CLYOtelMetricType type;

/// Unit of the value, such as "ms" or "By".
@property (nonatomic, copy, nullable) NSString* unit;

/// What the metric measures.
@property (nonatomic, copy, nullable) NSString* metricDescription;

/// Attributes of the value. Values with different attributes are counted apart.
@property (nonatomic, copy, nullable) NSDictionary<NSString *, id>* attributes;

@end

/**
 * Options of a log.
 */
@interface CountlyOtelLogOptions : NSObject

/// Severity of the log. Default is @c CLYOtelSeverityInfo.
@property (nonatomic, copy) CLYOtelSeverity severity;

/// OpenTelemetry severity number from 1 to 24, for a finer level than @c severity. 0, the default, uses the number of @c severity.
@property (nonatomic) NSInteger severityNumber;

/// Attributes of the log.
@property (nonatomic, copy, nullable) NSDictionary<NSString *, id>* attributes;

/// Span the log belongs to.
@property (nonatomic, nullable) CountlyOtelSpan* span;

@end

NS_ASSUME_NONNULL_END
