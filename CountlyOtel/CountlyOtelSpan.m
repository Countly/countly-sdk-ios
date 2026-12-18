// CountlyOtelSpan.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelSpan+Internal.h"
#import "CountlyOtelEncoding.h"
#import <os/lock.h>

/// Most events of a span, as many as the server keeps.
static const NSUInteger kCountlyOtelMaxEvents = 128;

/// Status codes of OTLP.
static const NSInteger kCountlyOtelStatusCodeUnset = 0;
static const NSInteger kCountlyOtelStatusCodeOk = 1;
static const NSInteger kCountlyOtelStatusCodeError = 2;

@implementation CountlyOtelSpan
{
    // only a span that is recorded has these
    __weak CountlyOtelEngine* _engine;
    CountlyOtelOwner* _owner;
    NSString* _name;
    NSInteger _kind;
    uint64_t _startTime;
    uint64_t _monotonicStartTime; // 0 when the app gave the start time, which the monotonic clock knows nothing about

    os_unfair_lock _lock;
    CountlyOtelAttributes* _attributes;
    NSMutableArray<NSDictionary *>* _events;
    NSUInteger _droppedEventCount;
    NSInteger _statusCode;
    NSString* _statusMessage;
    BOOL _hasEnded;
}

- (instancetype)initWithName:(NSString *)name options:(CountlyOtelSpanOptions *)options context:(CountlyOtelSpanContext *)context owner:(CountlyOtelOwner *)owner engine:(CountlyOtelEngine *)engine
{
    if (self = [super init])
    {
        _lock = OS_UNFAIR_LOCK_INIT;
        _context = context;
        // a trace that is neither sampled nor held only passes its IDs on
        if (!engine || !owner || !(context.isSampled || context.isHeld))
        {
            _hasEnded = YES;
            return self;
        }

        _engine = engine;
        _owner = owner;
        _name = CLYOtelCleanString(name, kCountlyOtelNameLimit);
        _kind = [CountlyOtelSpan numberOfKind:options.kind];
        _attributes = [self newAttributes];
        [_attributes setAttributes:options.attributes];
        _events = NSMutableArray.new;

        if (options.startTimeMs < 0)
            CLY_LOG_W(@"%s ignoring a negative start time, the span starts now", __FUNCTION__);
        BOOL isStartGiven = options.startTimeMs > 0;
        _startTime = isStartGiven ? CLYOtelNanosFromMillis(options.startTimeMs) : CLYOtelNow();
        _monotonicStartTime = isStartGiven ? 0 : CLYOtelMonotonicNow();
    }

    return self;
}

/// The SpanKind number of OTLP for a kind, INTERNAL for one that is not known.
+ (NSInteger)numberOfKind:(CLYOtelSpanKind)kind
{
    static NSDictionary<NSString *, NSNumber *>* numbers;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        numbers = @{CLYOtelSpanKindInternal: @1, CLYOtelSpanKindServer: @2, CLYOtelSpanKindClient: @3, CLYOtelSpanKindProducer: @4, CLYOtelSpanKindConsumer: @5};
    });

    NSNumber* number = kind ? numbers[kind.lowercaseString] : @1;
    if (!number)
        CLY_LOG_W(@"%s the span kind is not known, the span is internal, kind: [%@]", __FUNCTION__, kind);

    return number ? number.integerValue : 1;
}

/// An empty set of attributes with the configured limits.
- (CountlyOtelAttributes *)newAttributes
{
    CountlyOtelConfig* config = _engine.config;
    return [CountlyOtelAttributes.alloc initWithCountLimit:config.attributeCountLimit valueLengthLimit:config.attributeValueLengthLimit];
}

- (NSString *)traceID
{
    return _context.traceID ?: @"";
}

- (NSString *)spanID
{
    return _context.spanID ?: @"";
}

- (NSString *)traceparent
{
    return _context.traceparent ?: @"";
}

#pragma mark - Attributes and status

- (void)setAttribute:(NSString *)key value:(id)value
{
    if (_attributes)
        [self addEncodedAttributes:[_attributes encodeValue:value forAttribute:key]];
}

- (void)setAttributes:(NSDictionary<NSString *, id> *)attributes
{
    if (_attributes)
        [self addEncodedAttributes:[_attributes encodeAttributes:attributes]];
}

/// Sets encoded attributes unless the span has ended.
- (void)addEncodedAttributes:(NSDictionary *)encoded
{
    os_unfair_lock_lock(&_lock);
    if (!_hasEnded)
        [_attributes addEncoded:encoded];
    os_unfair_lock_unlock(&_lock);
}

- (void)setStatus:(CLYOtelStatus)status
{
    [self setStatus:status message:nil];
}

- (void)setStatus:(CLYOtelStatus)status message:(NSString *)message
{
    NSString* lowercase = status.lowercaseString;
    BOOL isOk = [lowercase isEqualToString:CLYOtelStatusOk];
    BOOL isError = [lowercase isEqualToString:CLYOtelStatusError];
    if (!isOk && !isError)
    {
        if (![lowercase isEqualToString:CLYOtelStatusUnset])
            CLY_LOG_W(@"%s ignoring a status that is not known, status: [%@]", __FUNCTION__, status);
        return;
    }

    NSString* statusMessage = isError && [message isKindOfClass:NSString.class] ? CLYOtelRedactedText(CLYOtelCleanString(message, kCountlyOtelNameLimit)) : nil;
    os_unfair_lock_lock(&_lock);
    if (!_hasEnded && _statusCode != kCountlyOtelStatusCodeOk)
    {
        _statusCode = isOk ? kCountlyOtelStatusCodeOk : kCountlyOtelStatusCodeError;
        _statusMessage = statusMessage;
    }
    os_unfair_lock_unlock(&_lock);
}

#pragma mark - Events

- (void)addEvent:(NSString *)name
{
    [self addEvent:name attributes:nil timeMs:0];
}

- (void)addEvent:(NSString *)name attributes:(NSDictionary<NSString *, id> *)attributes
{
    [self addEvent:name attributes:attributes timeMs:0];
}

- (void)addEvent:(NSString *)name attributes:(NSDictionary<NSString *, id> *)attributes timeMs:(long long)timeMs
{
    if (![name isKindOfClass:NSString.class] || !name.length)
    {
        CLY_LOG_W(@"%s ignoring an event without a name", __FUNCTION__);
        return;
    }

    if (timeMs < 0)
        CLY_LOG_W(@"%s ignoring a negative event time, the event happens now", __FUNCTION__);

    if (!_attributes)
        return;

    uint64_t time = timeMs > 0 ? CLYOtelNanosFromMillis(timeMs) : [self now];
    CountlyOtelAttributes* eventAttributes = [self newAttributes];
    [eventAttributes setAttributes:attributes];
    NSDictionary* event = @{
        @"timeUnixNano": CLYOtelNanoString(time),
        @"name": CLYOtelCleanString(name, kCountlyOtelNameLimit),
        @"attributes": eventAttributes.encoded,
        @"droppedAttributesCount": @(eventAttributes.droppedCount),
    };

    os_unfair_lock_lock(&_lock);
    if (!_hasEnded && _events.count < kCountlyOtelMaxEvents)
        [_events addObject:event];
    else if (!_hasEnded)
        _droppedEventCount++;
    os_unfair_lock_unlock(&_lock);
}

- (void)recordException:(NSException *)exception
{
    if (![exception isKindOfClass:NSException.class])
    {
        CLY_LOG_W(@"%s ignoring something that is not an exception", __FUNCTION__);
        return;
    }

    [self addEvent:@"exception" attributes:CLYOtelExceptionAttributes(exception)];
    [self setStatus:CLYOtelStatusError message:exception.reason];
}

- (void)recordError:(NSError *)error
{
    if (![error isKindOfClass:NSError.class])
    {
        CLY_LOG_W(@"%s ignoring something that is not an error", __FUNCTION__);
        return;
    }

    NSDictionary* attributes = @{
        @"exception.type": [NSString stringWithFormat:@"%@:%ld", error.domain, (long)error.code],
        @"exception.message": error.localizedDescription ?: @"",
    };
    [self addEvent:@"exception" attributes:attributes];
    [self setStatus:CLYOtelStatusError message:error.localizedDescription];
}

#pragma mark - End

/// Now on the clock of the span: its start plus the time that passed since, so a change of the system clock while it runs does not change its length.
- (uint64_t)now
{
    return _monotonicStartTime ? _startTime + (CLYOtelMonotonicNow() - _monotonicStartTime) : CLYOtelNow();
}

- (void)end
{
    [self endAtNanos:[self now]];
}

- (void)endAtTimeMs:(long long)endTimeMs
{
    if (endTimeMs <= 0)
        CLY_LOG_W(@"%s ignoring an end time that is not positive, the span ends now", __FUNCTION__);

    [self endAtNanos:endTimeMs > 0 ? CLYOtelNanosFromMillis(endTimeMs) : [self now]];
}

/// Ends the span and hands it over, the first time it is called.
- (void)endAtNanos:(uint64_t)endTime
{
    os_unfair_lock_lock(&_lock);
    BOOL hadEnded = _hasEnded;
    _hasEnded = YES;
    os_unfair_lock_unlock(&_lock);

    if (hadEnded)
    {
        if (_owner)
            CLY_LOG_D(@"%s ignoring the call, the span has already ended", __FUNCTION__);
        return;
    }

    if (endTime < _startTime)
        CLY_LOG_W(@"%s the end of the span is before its start, it ends at its start", __FUNCTION__);

    // nothing changes the span any more, so it can be read without the lock
    NSMutableDictionary* JSON = NSMutableDictionary.new;
    JSON[@"traceId"] = _context.traceID;
    JSON[@"spanId"] = _context.spanID;
    JSON[@"parentSpanId"] = _context.parentSpanID;
    JSON[@"flags"] = @1;
    JSON[@"name"] = _name;
    JSON[@"kind"] = @(_kind);
    JSON[@"startTimeUnixNano"] = CLYOtelNanoString(_startTime);
    JSON[@"endTimeUnixNano"] = CLYOtelNanoString(MAX(endTime, _startTime));
    JSON[@"attributes"] = _attributes.encoded;
    JSON[@"droppedAttributesCount"] = @(_attributes.droppedCount);
    JSON[@"events"] = _events.copy;
    JSON[@"droppedEventsCount"] = @(_droppedEventCount);
    NSMutableDictionary* status = NSMutableDictionary.new;
    if (_statusCode != kCountlyOtelStatusCodeUnset)
        status[@"code"] = @(_statusCode);
    status[@"message"] = _statusMessage;
    JSON[@"status"] = status.copy;
    if (_context.isHeld)
    {
        BOOL isSlow = MAX(endTime, _startTime) - _startTime > _engine.config.keepSlowerThanMs * NSEC_PER_MSEC;
        [_engine holdSpan:JSON.copy context:_context owner:_owner isBad:isSlow || _statusCode == kCountlyOtelStatusCodeError || [self hasException]];
        return;
    }

    JSON[@"traceState"] = _engine.inShareTraceState;
    [_engine addSpan:JSON.copy owner:_owner];
}

/// Whether the span recorded an exception. Called once nothing changes the span any more.
- (BOOL)hasException
{
    for (NSDictionary* event in _events)
    {
        if ([event[@"name"] isEqual:@"exception"])
            return YES;
    }
    return NO;
}

@end
