// CountlyOtel.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtel.h"
#import "CountlyOtelEncoding.h"
#import "CountlyOtelScreenInstrumentation.h"
#import "CountlyOtelSpan+Internal.h"

@interface CountlyOtel ()
/// The telemetry that runs now, nil before the start and after the stop.
@property (atomic) CountlyOtelEngine* engine;
@end

CountlyOtelEngine* CLYOtelRunningEngine(void)
{
    return CountlyOtel.sharedInstance.engine;
}

@implementation CountlyOtel

+ (instancetype)sharedInstance
{
    static CountlyOtel* s_sharedInstance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s_sharedInstance = [[self alloc] initInternal]; });
    return s_sharedInstance;
}

/// Creates the singleton. The public initializer is not available.
- (instancetype)initInternal
{
    return [super init];
}

- (void)startWithConfig:(CountlyOtelConfig *)config
{
    CLY_LOG_I(@"%s starting telemetry, enabled: [%@], autoInstrument: [%@], sampleRate: [%.3f], custom endpoint: [%@]", __FUNCTION__, config.enabled ? @"YES" : @"NO", config.autoInstrument ? @"YES" : @"NO", config.sampleRate, config.endpoint ? @"YES" : @"NO");

    if (![config isKindOfClass:CountlyOtelConfig.class])
    {
        CLY_LOG_W(@"%s telemetry is not started without a configuration", __FUNCTION__);
        return;
    }

    if (!config.enabled)
    {
        CLY_LOG_I(@"%s telemetry is turned off in its configuration", __FUNCTION__);
        return;
    }

    @synchronized (self)
    {
        if (self.engine)
        {
            CLY_LOG_W(@"%s omitting the call, telemetry has already been started", __FUNCTION__);
            return;
        }

        self.engine = [CountlyOtelEngine.alloc initWithConfig:config.copy];
        [self.engine start];
    }
}

- (void)stop
{
    CLY_LOG_I(@"%s stopping telemetry", __FUNCTION__);

    @synchronized (self)
    {
        CountlyOtelEngine* engine = self.engine;
        self.engine = nil;
        [engine stop];
    }
}

- (BOOL)isActive
{
    return self.engine.currentOwner != nil;
}

#pragma mark - Traces

- (CountlyOtelSpan *)startSpan:(NSString *)name
{
    return [self startSpan:name options:nil];
}

- (CountlyOtelSpan *)startSpan:(NSString *)name options:(CountlyOtelSpanOptions *)options
{
    CLY_LOG_V(@"%s span start requested, kind: [%@], hasParent: [%@]", __FUNCTION__, options.kind, options.parent ? @"YES" : @"NO");

    CountlyOtelEngine* engine = self.engine;
    if (!engine)
        return [CountlyOtelSpan.alloc initWithName:@"" options:nil context:nil owner:nil engine:nil];

    return [engine startSpan:name options:options];
}

- (void)reportTrace:(NSString *)name type:(NSString *)type startTimeMs:(long long)startTimeMs endTimeMs:(long long)endTimeMs metrics:(NSDictionary<NSString *, NSNumber *> *)metrics attributes:(NSDictionary<NSString *, id> *)attributes
{
    CLY_LOG_V(@"%s trace report requested, type: [%@], metric count: [%lu]", __FUNCTION__, type, (unsigned long)metrics.count);

    if (startTimeMs <= 0 || endTimeMs < startTimeMs)
    {
        CLY_LOG_W(@"%s ignoring a trace whose start is not positive or whose end is before its start", __FUNCTION__);
        return;
    }

    NSMutableDictionary* spanAttributes = [NSMutableDictionary dictionaryWithDictionary:attributes ?: @{}];
    [metrics enumerateKeysAndObjectsUsingBlock:^(NSString* key, NSNumber* value, BOOL* stop)
    {
        spanAttributes[[@"apm." stringByAppendingString:key.description]] = value;
    }];
    CountlyOtelSpanOptions* options = CountlyOtelSpanOptions.new;
    options.kind = [type isEqual:@"network"] ? CLYOtelSpanKindClient : CLYOtelSpanKindInternal;
    options.startTimeMs = startTimeMs;
    options.attributes = spanAttributes;
    [[self.engine startSpan:name options:options] endAtTimeMs:endTimeMs];
}

- (void)recordScreen:(NSString *)name
{
    CLY_LOG_V(@"%s screen record requested", __FUNCTION__);

    if (![name isKindOfClass:NSString.class] || !name.length)
    {
        CLY_LOG_W(@"%s ignoring a screen without a name", __FUNCTION__);
        return;
    }

    [CountlyOtelScreenInstrumentation recordScreen:name startTime:0 engine:self.engine];
}

#pragma mark - Metrics

- (void)recordMetric:(NSString *)name value:(double)value
{
    [self recordMetric:name value:value options:nil];
}

- (void)recordMetric:(NSString *)name value:(double)value options:(CountlyOtelMetricOptions *)options
{
    CLY_LOG_V(@"%s metric record requested, type: [%@]", __FUNCTION__, options.type);

    [self.engine recordMetric:name value:value options:options];
}

#pragma mark - Logs

- (void)emitLog:(NSString *)body
{
    [self emitLog:body options:nil];
}

- (void)emitLog:(NSString *)body options:(CountlyOtelLogOptions *)options
{
    CLY_LOG_V(@"%s log record requested, severity: [%@]", __FUNCTION__, options.severity);

    [self.engine emitLog:body options:options];
}

#pragma mark - Delivery

- (void)flush
{
    [self flushWithCompletion:nil];
}

- (void)flushWithCompletion:(void (^)(void))completion
{
    CLY_LOG_I(@"%s sending the waiting telemetry now", __FUNCTION__);

    dispatch_block_t done = completion ? ^{ dispatch_async(dispatch_get_main_queue(), completion); } : nil;
    CountlyOtelEngine* engine = self.engine;
    if (engine)
        [engine flushWithCompletion:done];
    else if (done)
        done();
}

@end
