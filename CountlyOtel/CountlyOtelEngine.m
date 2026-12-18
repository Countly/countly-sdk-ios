// CountlyOtelEngine.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelEngine.h"
#import "CountlyOtelDeviceMetrics.h"
#import "CountlyOtelEncoding.h"
#import "CountlyOtelExceptionCapture.h"
#import "CountlyOtelHost.h"
#import "CountlyOtelLifecycle.h"
#import "CountlyOtelMetricStore.h"
#import "CountlyOtelNetworkInstrumentation.h"
#import "CountlyOtelPipeline.h"
#import "CountlyOtelScreenInstrumentation.h"
#import "CountlyOtelSpan+Internal.h"
#import "CountlyOtelTransport.h"

@interface CountlyOtelSpanContext ()
@property (nonatomic, copy) NSString* traceID;
@property (nonatomic, copy) NSString* spanID;
@property (nonatomic, copy, nullable) NSString* parentSpanID;
@property (nonatomic) BOOL isSampled;
@property (nonatomic) BOOL isHeld;
@property (nonatomic) BOOL isLocalRoot;
@property (nonatomic) BOOL isRemote;
@end

@implementation CountlyOtelSpanContext

- (NSString *)traceparent
{
    return [NSString stringWithFormat:@"00-%@-%@-%@", self.traceID, self.spanID, self.isSampled ? @"01" : @"00"];
}

+ (instancetype)contextFromTraceparent:(NSString *)traceparent
{
    NSArray<NSString *>* parts = [traceparent componentsSeparatedByString:@"-"];
    if (parts.count < 4 || [parts[0].lowercaseString isEqualToString:@"ff"])
        return nil;

    NSString* traceID = CLYOtelValidID(parts[1], 32);
    NSString* spanID = CLYOtelValidID(parts[2], 16);
    if (!traceID || !spanID)
        return nil;

    CountlyOtelSpanContext* context = CountlyOtelSpanContext.new;
    context.traceID = traceID;
    context.spanID = spanID;
    context.isSampled = strtoul(parts[3].UTF8String, NULL, 16) & 1;
    context.isRemote = YES;
    return context;
}

@end

@interface CountlyOtelEngine ()
@property (atomic) BOOL hasStopped;
@end

@implementation CountlyOtelEngine
{
    dispatch_queue_t _queue;
    CountlyOtelLifecycle* _lifecycle;
    CountlyOtelDeviceMetrics* _deviceMetrics;
    NSTimeInterval _startTime;

    // belong to the queue
    BOOL _isCollectScheduled;
    BOOL _hasReadStoredException;
    NSMutableDictionary<NSString *, NSMutableDictionary *>* _heldTraces;
    NSMutableDictionary<NSString *, NSArray *>* _decidedTraces;
    NSUInteger _heldSpanCount;
    uint64_t _sweptAt;
}

/// The most spans held outside the sampled share; above it the oldest trace is judged as it stands.
static const NSUInteger kCountlyOtelMaxHeldSpans = 2000;
/// Nanoseconds a trace is held at most, and a decision about a trace is kept.
static const uint64_t kCountlyOtelMaxHoldTime = 5 * 60 * NSEC_PER_SEC;
/// Nanoseconds between two looks for traces held too long.
static const uint64_t kCountlyOtelSweepInterval = NSEC_PER_SEC;
/// The trace state of a span sent whatever the share: it stands for itself.
static NSString* const kCountlyOtelKeptWhole = @"ot=th:0";

/// The OpenTelemetry sampling threshold of a share: the hex digits of (1 - share) * 2^56 without trailing zeros. A double holds 13 of the 14 digits exactly.
static NSString* CLYOtelThresholdOf(double share)
{
    double rest = 1 - share;
    NSMutableString* digits = NSMutableString.new;
    for (int i = 0; i < 13; i++)
    {
        rest *= 16;
        int digit = MIN(15, (int)floor(rest));
        [digits appendFormat:@"%x", digit];
        rest -= digit;
    }
    while (digits.length > 1 && [digits hasSuffix:@"0"])
        [digits deleteCharactersInRange:NSMakeRange(digits.length - 1, 1)];
    return digits.copy;
}

- (instancetype)initWithConfig:(CountlyOtelConfig *)config
{
    if (self = [super init])
    {
        _config = config;
        _startTime = NSDate.date.timeIntervalSince1970;
        _inShareTraceState = config.sampleRate < 1 ? [@"ot=th:" stringByAppendingString:CLYOtelThresholdOf(config.sampleRate)] : nil;
        _heldTraces = NSMutableDictionary.new;
        _decidedTraces = NSMutableDictionary.new;
        _queue = dispatch_queue_create("ly.count.otel", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
        _host = CountlyOtelHost.new;
        _transport = [CountlyOtelTransport.alloc initWithConfig:config host:_host];
        _metricStore = [CountlyOtelMetricStore.alloc initWithConfig:config];
        _traces = [CountlyOtelPipeline.alloc initWithSignal:CLYOtelSignalTraces config:config host:_host transport:_transport queue:_queue];
        _metrics = [CountlyOtelPipeline.alloc initWithSignal:CLYOtelSignalMetrics config:config host:_host transport:_transport queue:_queue];
        _logs = [CountlyOtelPipeline.alloc initWithSignal:CLYOtelSignalLogs config:config host:_host transport:_transport queue:_queue];
    }

    return self;
}

- (void)start
{
    __weak typeof(self) weakSelf = self;
    _host.consentWithdrawalHandler = ^{
        [weakSelf dropWithdrawnRecords];
    };
    if (_config.autoInstrument && _config.captureErrors)
    {
        _host.ownerAvailableHandler = ^{
            [weakSelf sendStoredException];
        };
        [CountlyOtelExceptionCapture install];
    }
    // the consent is watched from here on, also when nothing is recorded for a while
    [_host currentOwner];

    _lifecycle = [CountlyOtelLifecycle.alloc initWithEngine:self];
    if (!_config.autoInstrument)
        return;

    if (_config.instrumentNetwork)
        [CountlyOtelNetworkInstrumentation install];
    if (_config.instrumentScreens)
        [CountlyOtelScreenInstrumentation install];
    if (_config.deviceMetrics)
        _deviceMetrics = [CountlyOtelDeviceMetrics.alloc initWithEngine:self];
}

- (void)stop
{
    self.hasStopped = YES;
    [_lifecycle invalidate];
    [_deviceMetrics invalidate];
    [CountlyOtelExceptionCapture uninstall];
    [self flushWithCompletion:^{
        [self.transport invalidate];
        [self.host invalidate];
    }];
}

/// Drops what was recorded under a consent that was withdrawn.
- (void)dropWithdrawnRecords
{
    CLY_LOG_I(@"%s the performance monitoring consent was withdrawn, the waiting telemetry is dropped", __FUNCTION__);
    CountlyOtelHost* host = _host;
    [_metricStore keepMetricsPassingTest:^BOOL(CountlyOtelOwner* owner) { return [host isConsentStandingForRecordOf:owner]; }];
    [_traces dropWithdrawnRecords];
    [_metrics dropWithdrawnRecords];
    [_logs dropWithdrawnRecords];
    [CountlyOtelExceptionCapture removeStoredException];
}

- (CountlyOtelOwner *)currentOwner
{
    return self.hasStopped ? nil : [_host currentOwner];
}

#pragma mark - Traces

- (CountlyOtelSpanContext *)contextWithParent:(CountlyOtelSpanContext *)parent
{
    CountlyOtelSpanContext* context = CountlyOtelSpanContext.new;
    context.spanID = CLYOtelRandomID(8);
    if (parent)
    {
        context.traceID = parent.traceID;
        context.parentSpanID = parent.spanID;
        context.isSampled = parent.isSampled;
        context.isHeld = !context.isSampled && _config.sampleRate < 1;
        context.isLocalRoot = parent.isRemote;
        return context;
    }

    context.traceID = CLYOtelRandomID(16);
    // the trace ID is random, so a share of its range is the same share of the traces
    uint64_t random = strtoull([context.traceID substringFromIndex:16].UTF8String, NULL, 16) >> 11;
    context.isSampled = random < _config.sampleRate * (double)(1ULL << 53);
    context.isHeld = !context.isSampled && _config.sampleRate < 1;
    context.isLocalRoot = YES;
    return context;
}

- (CountlyOtelSpan *)startSpan:(NSString *)name options:(CountlyOtelSpanOptions *)options
{
    CountlyOtelSpanContext* parent = options.parent.context;
    if (!parent && (options.traceID || options.parentSpanID))
    {
        NSString* traceID = CLYOtelValidID(options.traceID, 32);
        NSString* parentSpanID = CLYOtelValidID(options.parentSpanID, 16);
        if (traceID && parentSpanID)
        {
            parent = CountlyOtelSpanContext.new;
            parent.traceID = traceID;
            parent.spanID = parentSpanID;
            parent.isSampled = YES;
            parent.isRemote = YES;
        }
        else
        {
            CLY_LOG_W(@"%s ignoring the parent of the span, its trace ID has to be 32 and its span ID 16 hexadecimal digits", __FUNCTION__);
        }
    }

    return [self startSpan:name options:options context:[self contextWithParent:parent]];
}

- (CountlyOtelSpan *)startSpan:(NSString *)name options:(CountlyOtelSpanOptions *)options context:(CountlyOtelSpanContext *)context
{
    BOOL isValid = [name isKindOfClass:NSString.class] && name.length;
    if (!isValid)
        CLY_LOG_W(@"%s a span without a name records nothing", __FUNCTION__);

    CountlyOtelOwner* owner = isValid ? self.currentOwner : nil;
    return [CountlyOtelSpan.alloc initWithName:isValid ? name : @"" options:options context:owner ? context : nil owner:owner engine:self];
}

- (void)addSpan:(NSDictionary *)span owner:(CountlyOtelOwner *)owner
{
    if (self.currentOwner && [_host mayExportRecordOf:owner])
        [_traces addRecord:span owner:owner];
}

- (void)holdSpan:(NSDictionary *)span context:(CountlyOtelSpanContext *)context owner:(CountlyOtelOwner *)owner isBad:(BOOL)isBad
{
    dispatch_async(_queue, ^{
        uint64_t now = CLYOtelMonotonicNow();
        if (now - self->_sweptAt >= kCountlyOtelSweepInterval)
        {
            self->_sweptAt = now;
            [self forgetHeldTracesAt:now];
        }

        NSArray* decision = self->_decidedTraces[context.traceID];
        if (decision)
        {
            if ([decision[0] boolValue])
                [self addSpan:[self keptWhole:span] owner:owner];
            return;
        }

        NSMutableDictionary* trace = self->_heldTraces[context.traceID];
        if (!trace)
        {
            trace = [NSMutableDictionary dictionaryWithDictionary:@{@"since": @(now), @"spans": NSMutableArray.new, @"bad": @NO}];
            self->_heldTraces[context.traceID] = trace;
        }
        [trace[@"spans"] addObject:@[span, owner]];
        if (isBad)
            trace[@"bad"] = @YES;
        self->_heldSpanCount++;
        if (context.isLocalRoot)
            [self decideHeldTrace:context.traceID at:now];
        while (self->_heldSpanCount > kCountlyOtelMaxHeldSpans)
            [self decideHeldTrace:[self oldestHeldTrace] at:now];
    });
}

/// Sends a held trace when it went wrong and drops it otherwise, keeping the decision for its later spans. Runs on the queue.
- (void)decideHeldTrace:(NSString *)traceID at:(uint64_t)now
{
    NSMutableDictionary* trace = traceID ? _heldTraces[traceID] : nil;
    if (!trace)
        return;

    [_heldTraces removeObjectForKey:traceID];
    NSArray* spans = trace[@"spans"];
    _heldSpanCount -= spans.count;
    BOOL keep = [trace[@"bad"] boolValue];
    _decidedTraces[traceID] = @[@(keep), @(now)];
    if (!keep)
        return;

    for (NSArray* held in spans)
        [self addSpan:[self keptWhole:held[0]] owner:held[1]];
}

/// Judges every trace held now as it stands, so that the ones that went wrong are sent too. Runs on the queue.
- (void)decideAllHeldTraces
{
    uint64_t now = CLYOtelMonotonicNow();
    for (NSString* traceID in _heldTraces.allKeys)
        [self decideHeldTrace:traceID at:now];
}

/// The trace held the longest. Runs on the queue.
- (nullable NSString *)oldestHeldTrace
{
    NSString* oldest = nil;
    uint64_t since = UINT64_MAX;
    for (NSString* traceID in _heldTraces)
    {
        uint64_t held = [_heldTraces[traceID][@"since"] unsignedLongLongValue];
        if (held < since)
        {
            since = held;
            oldest = traceID;
        }
    }
    return oldest;
}

/// Judges the traces held too long as they stand, and forgets old decisions. Runs on the queue.
- (void)forgetHeldTracesAt:(uint64_t)now
{
    for (NSString* traceID in _heldTraces.allKeys)
    {
        if (now - [_heldTraces[traceID][@"since"] unsignedLongLongValue] > kCountlyOtelMaxHoldTime)
            [self decideHeldTrace:traceID at:now];
    }
    for (NSString* traceID in _decidedTraces.allKeys)
    {
        if (now - [_decidedTraces[traceID][1] unsignedLongLongValue] > kCountlyOtelMaxHoldTime)
            [_decidedTraces removeObjectForKey:traceID];
    }
}

/// A held span as it is sent when its trace went wrong: sampled, and standing for itself.
- (NSDictionary *)keptWhole:(NSDictionary *)span
{
    NSMutableDictionary* kept = span.mutableCopy;
    kept[@"flags"] = @1;
    kept[@"traceState"] = kCountlyOtelKeptWhole;
    return kept.copy;
}

#pragma mark - Metrics

- (void)recordMetric:(NSString *)name value:(double)value options:(CountlyOtelMetricOptions *)options
{
    CountlyOtelOwner* owner = self.currentOwner;
    if (!owner)
        return;

    if (![name isKindOfClass:NSString.class] || !name.length || !isfinite(value))
    {
        CLY_LOG_W(@"%s ignoring a metric without a name or with a value that is not finite", __FUNCTION__);
        return;
    }

    if ([_metricStore recordMetric:name value:value options:options owner:owner])
        dispatch_async(_queue, ^{ [self scheduleCollect]; });
}

/// Collects the metrics at the end of the running interval.
- (void)scheduleCollect
{
    if (_isCollectScheduled)
        return;

    _isCollectScheduled = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(self.metricInterval * NSEC_PER_SEC)), _queue, ^{
        [weakSelf collectAfterInterval];
    });
}

/// Collects and sends the metrics of the interval that has just ended.
- (void)collectAfterInterval
{
    _isCollectScheduled = NO;
    [self collectMetrics];
    [_metrics sendWaiting];
}

- (NSTimeInterval)metricInterval
{
    return CLYOtelExportDelay(_config.metricExportIntervalMillis);
}

/// Hands the metrics of the running interval over for sending.
- (void)collectMetrics
{
    [_metricStore collectWithHandler:^(NSDictionary* metric, CountlyOtelOwner* owner)
    {
        if ([self->_host mayExportRecordOf:owner])
            [self->_metrics addRecord:metric owner:owner];
    }];
}

#pragma mark - Logs

/// The severity number of OTLP for a severity, INFO for one that is not known.
+ (NSInteger)numberOfSeverity:(CLYOtelSeverity)severity
{
    static NSDictionary<NSString *, NSNumber *>* numbers;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        numbers = @{CLYOtelSeverityTrace: @1, CLYOtelSeverityDebug: @5, CLYOtelSeverityInfo: @9, CLYOtelSeverityWarn: @13, CLYOtelSeverityError: @17, CLYOtelSeverityFatal: @21};
    });

    NSNumber* number = numbers[severity.lowercaseString];
    if (!number)
        CLY_LOG_W(@"%s the severity is not known, the log is sent as info, severity: [%@]", __FUNCTION__, severity);

    return number ? number.integerValue : 9;
}

/// The severity whose range a severity number is in, as OTLP divides them.
+ (NSString *)textOfSeverityNumber:(NSInteger)number
{
    NSArray<NSString *>* texts = @[@"TRACE", @"DEBUG", @"INFO", @"WARN", @"ERROR", @"FATAL"];
    return texts[(number - 1) / 4];
}

- (void)emitLog:(NSString *)body options:(CountlyOtelLogOptions *)options
{
    CountlyOtelOwner* owner = self.currentOwner;
    if (!owner)
        return;

    if (![body isKindOfClass:NSString.class] || !body.length)
    {
        CLY_LOG_W(@"%s ignoring a log without a text", __FUNCTION__);
        return;
    }

    NSInteger severityNumber = options.severityNumber;
    if (severityNumber < 0 || severityNumber > 24)
    {
        CLY_LOG_W(@"%s ignoring a severity number that is not between 1 and 24, severityNumber: [%ld]", __FUNCTION__, (long)severityNumber);
        severityNumber = 0;
    }
    if (severityNumber == 0)
        severityNumber = [CountlyOtelEngine numberOfSeverity:options ? options.severity : CLYOtelSeverityInfo];

    [_logs addRecord:[self logWithBody:body severityNumber:severityNumber attributes:options.attributes context:options.span.context] owner:owner];
}

- (NSDictionary *)logWithBody:(NSString *)body severityNumber:(NSInteger)severityNumber attributes:(NSDictionary<NSString *, id> *)attributes context:(CountlyOtelSpanContext *)context
{
    CountlyOtelAttributes* logAttributes = [CountlyOtelAttributes.alloc initWithCountLimit:_config.attributeCountLimit valueLengthLimit:_config.attributeValueLengthLimit];
    [logAttributes setAttributes:attributes];
    NSString* time = CLYOtelNanoString(CLYOtelNow());
    NSMutableDictionary* JSON = NSMutableDictionary.new;
    JSON[@"timeUnixNano"] = time;
    JSON[@"observedTimeUnixNano"] = time;
    JSON[@"severityNumber"] = @(severityNumber);
    JSON[@"severityText"] = [CountlyOtelEngine textOfSeverityNumber:severityNumber];
    JSON[@"body"] = CLYOtelAnyValue(body, kCountlyOtelLongTextLimit);
    JSON[@"attributes"] = logAttributes.encoded;
    JSON[@"droppedAttributesCount"] = @(logAttributes.droppedCount);
    if (context)
    {
        JSON[@"traceId"] = context.traceID;
        JSON[@"spanId"] = context.spanID;
        JSON[@"flags"] = context.isSampled ? @1 : @0;
    }
    return JSON.copy;
}

- (void)sendStoredException
{
    dispatch_async(_queue, ^{
        CountlyOtelOwner* owner = self->_hasReadStoredException ? nil : self.currentOwner;
        if (!owner.deviceID)
            return;

        self->_hasReadStoredException = YES;
        // one stored after the start is ending this very run, and the next launch sends it
        CountlyOtelStoredException* stored = [CountlyOtelExceptionCapture exceptionStoredBefore:self->_startTime];
        if (!stored)
            return;

        if (![stored.appKeyHash isEqualToString:owner.appKey.cly_SHA256])
        {
            CLY_LOG_D(@"%s removing a stored exception of another app key", __FUNCTION__);
            [CountlyOtelExceptionCapture removeStoredException];
            return;
        }

        CLY_LOG_D(@"%s sending the exception that ended an earlier launch", __FUNCTION__);
        CountlyOtelOwner* earlierOwner = [owner ownerWithDeviceID:stored.deviceID ?: owner.deviceID appVersion:stored.appVersion];
        [self->_logs addRecord:stored.log owner:earlierOwner finishedHandler:^{ [CountlyOtelExceptionCapture removeStoredException]; }];
        // an app that ends soon after its start again would never reach the export delay
        [self->_logs sendWaiting];
    });
}

#pragma mark - Delivery

- (void)retryNow
{
    [_traces retryNow];
    [_metrics retryNow];
    [_logs retryNow];
}

- (void)flushWithCompletion:(dispatch_block_t)completion
{
    dispatch_async(_queue, ^{
        [self decideAllHeldTraces];
        [self collectMetrics];
        dispatch_group_t group = dispatch_group_create();
        for (CountlyOtelPipeline* pipeline in @[self->_traces, self->_metrics, self->_logs])
        {
            dispatch_group_enter(group);
            [pipeline flushWithCompletion:^{ dispatch_group_leave(group); }];
        }
        if (completion)
            dispatch_group_notify(group, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), completion);
    });
}

@end
