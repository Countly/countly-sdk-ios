// CountlyOtelEngine.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelInternal.h"

@class CountlyOtelHost;
@class CountlyOtelMetricStore;
@class CountlyOtelOwner;
@class CountlyOtelPipeline;
@class CountlyOtelTransport;

NS_ASSUME_NONNULL_BEGIN

/// The IDs a span is sent with, decided before the span starts when its request has to carry them.
@interface CountlyOtelSpanContext : NSObject

@property (nonatomic, readonly, copy) NSString* traceID;
@property (nonatomic, readonly, copy) NSString* spanID;
@property (nonatomic, readonly, copy, nullable) NSString* parentSpanID;
@property (nonatomic, readonly) BOOL isSampled;
/// Recorded although outside the sampled share: its trace is sent only when it goes wrong.
@property (nonatomic, readonly) BOOL isHeld;
/// The first span of its trace in this app: its parent is in another process, or it has none.
@property (nonatomic, readonly) BOOL isLocalRoot;
/// Value of the W3C "traceparent" header.
@property (nonatomic, readonly) NSString* traceparent;

/// The context a "traceparent" header value describes, or nil when it is not valid.
+ (nullable instancetype)contextFromTraceparent:(NSString * _Nullable)traceparent;

@end

/**
 * Telemetry from a start to the stop that ends it: the queues, the configuration and the instrumentations.
 */
@interface CountlyOtelEngine : NSObject

@property (nonatomic, readonly) CountlyOtelConfig* config;
@property (nonatomic, readonly) CountlyOtelHost* host;
@property (nonatomic, readonly) CountlyOtelTransport* transport;
@property (nonatomic, readonly) CountlyOtelMetricStore* metricStore;
@property (nonatomic, readonly) CountlyOtelPipeline* traces;
@property (nonatomic, readonly) CountlyOtelPipeline* metrics;
@property (nonatomic, readonly) CountlyOtelPipeline* logs;

/// Creates an engine with a configuration nobody changes any more.
- (instancetype)initWithConfig:(CountlyOtelConfig *)config;

/// Starts the instrumentations and the observation of the app.
- (void)start;

/// Stops the instrumentations, sends what is waiting once and takes nothing more.
- (void)stop;

/// The owner of something recorded now, or nil when nothing is recorded now.
- (nullable CountlyOtelOwner *)currentOwner;

/// A context for a new span: a part of the parent's trace, or a new trace that the sample rate decides about.
- (CountlyOtelSpanContext *)contextWithParent:(CountlyOtelSpanContext * _Nullable)parent;

/// Starts a span, or returns one that records nothing when telemetry is not active.
- (CountlyOtelSpan *)startSpan:(NSString *)name options:(CountlyOtelSpanOptions * _Nullable)options;

/// Starts a span with a context that was decided before.
- (CountlyOtelSpan *)startSpan:(NSString *)name options:(CountlyOtelSpanOptions * _Nullable)options context:(CountlyOtelSpanContext *)context;

/// Takes a finished span in its OTLP/JSON form.
- (void)addSpan:(NSDictionary *)span owner:(CountlyOtelOwner *)owner;

/// The "tracestate" of a span inside the sampled share, which says how many spans it stands for, or nil when every trace is sent.
@property (nonatomic, readonly, nullable) NSString* inShareTraceState;

/// Takes a finished span outside the sampled share in its OTLP/JSON form: it waits until its trace can be judged.
- (void)holdSpan:(NSDictionary *)span context:(CountlyOtelSpanContext *)context owner:(CountlyOtelOwner *)owner isBad:(BOOL)isBad;

/// Records a metric value.
- (void)recordMetric:(NSString *)name value:(double)value options:(CountlyOtelMetricOptions * _Nullable)options;

/// Seconds between two exports of the metrics.
- (NSTimeInterval)metricInterval;

/// Records a log.
- (void)emitLog:(NSString *)body options:(CountlyOtelLogOptions * _Nullable)options;

/// Tries requests that failed again now, when the app comes back to the foreground.
- (void)retryNow;

/// A log in its OTLP/JSON form, made now.
- (NSDictionary *)logWithBody:(NSString *)body severityNumber:(NSInteger)severityNumber attributes:(NSDictionary<NSString *, id> * _Nullable)attributes context:(CountlyOtelSpanContext * _Nullable)context;

/// Sends the uncaught exception that ended an earlier launch, once, as soon as the consent is given.
- (void)sendStoredException;

/// Sends everything that is waiting. The completion runs on a background queue.
- (void)flushWithCompletion:(dispatch_block_t _Nullable)completion;

@end

/// The engine that runs now, for the instrumentations, which stay installed for the life of the process.
CountlyOtelEngine* _Nullable CLYOtelRunningEngine(void);

NS_ASSUME_NONNULL_END
