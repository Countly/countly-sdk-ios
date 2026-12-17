// CountlyOtelPipeline.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelPipeline.h"
#import "CountlyOtelEncoding.h"
#import "CountlyOtelHost.h"
#import "CountlyOtelTransport.h"
#import <os/lock.h>

/// A record that waits to be sent.
@interface CountlyOtelRecord : NSObject
@property (nonatomic) NSDictionary* JSON;
@property (nonatomic) CountlyOtelOwner* owner;
@property (nonatomic) NSUInteger size;
@property (nonatomic) NSUInteger number;
@property (nonatomic, copy) dispatch_block_t finishedHandler;
@end

@implementation CountlyOtelRecord
@end

/// A flush that waits: for every record up to the last one there was when it was asked for.
@interface CountlyOtelFlush : NSObject
@property (nonatomic) NSUInteger lastNumber;
@property (nonatomic, copy, nullable) dispatch_block_t completion;
@end

@implementation CountlyOtelFlush
@end

@implementation CountlyOtelPipeline
{
    CLYOtelSignal _signal;
    CountlyOtelConfig* _config;
    CountlyOtelHost* _host;
    CountlyOtelTransport* _transport;
    dispatch_queue_t _queue;

    // guards the waiting records, which any thread adds
    os_unfair_lock _lock;
    NSMutableArray<CountlyOtelRecord *>* _waiting;
    NSUInteger _waitingSize;
    NSUInteger _totalDropped;
    NSUInteger _totalAdded;
    BOOL _isWakeScheduled;
    BOOL _isSendScheduled;

    // everything below belongs to the queue
    NSArray<CountlyOtelRecord *>* _batch;
    NSURLSessionTask* _task;
    BOOL _isSending;
    BOOL _isNextSendDue; // the next batch was asked for while a request was on its way
    NSUInteger _requestID;
    NSUInteger _failureCount;
    uint64_t _serverDelayEnd;
    uint64_t _retryDelayEnd;
    dispatch_source_t _timer;
    uint64_t _timerEnd;
    NSUInteger _loggedDropped;
    NSMutableArray<CountlyOtelFlush *>* _flushes;
}

- (instancetype)initWithSignal:(CLYOtelSignal)signal config:(CountlyOtelConfig *)config host:(CountlyOtelHost *)host transport:(CountlyOtelTransport *)transport queue:(dispatch_queue_t)queue
{
    if (self = [super init])
    {
        _signal = signal;
        _config = config;
        _host = host;
        _transport = transport;
        _queue = queue;
        _lock = OS_UNFAIR_LOCK_INIT;
        _waiting = NSMutableArray.new;
        _flushes = NSMutableArray.new;
    }

    return self;
}

- (void)dealloc
{
    if (_timer)
        dispatch_source_cancel(_timer);
}

#pragma mark - Waiting records

- (void)addRecord:(NSDictionary *)JSON owner:(CountlyOtelOwner *)owner
{
    [self addRecord:JSON owner:owner finishedHandler:nil];
}

- (void)addRecord:(NSDictionary *)JSON owner:(CountlyOtelOwner *)owner finishedHandler:(dispatch_block_t)finishedHandler
{
    CountlyOtelRecord* record = CountlyOtelRecord.new;
    record.JSON = JSON;
    record.owner = owner;
    record.size = CLYOtelEstimatedSize(JSON);
    record.finishedHandler = finishedHandler;
    NSMutableArray<CountlyOtelRecord *>* dropped = nil;

    os_unfair_lock_lock(&_lock);
    record.number = ++_totalAdded;
    [_waiting addObject:record];
    _waitingSize += record.size;
    while (_waiting.count > _config.maxQueueSize || (_waitingSize > _config.maxQueueBytes && _waiting.count > 1))
    {
        dropped = dropped ?: NSMutableArray.new;
        [dropped addObject:_waiting.firstObject];
        _waitingSize -= _waiting.firstObject.size;
        [_waiting removeObjectAtIndex:0];
        _totalDropped++;
    }

    BOOL isFull = _waiting.count >= _config.effectiveBatchSize;
    BOOL shouldSend = isFull && !_isSendScheduled;
    BOOL shouldWake = !isFull && !_isWakeScheduled;
    _isSendScheduled = _isSendScheduled || shouldSend;
    _isWakeScheduled = _isWakeScheduled || shouldWake;
    os_unfair_lock_unlock(&_lock);
    [self finishRecords:dropped];

    if (shouldSend)
        dispatch_async(_queue, ^{ [self sendNextBatchIgnoringRetryDelay:NO]; });
    else if (shouldWake)
        dispatch_async(_queue, ^{ [self wakeAfter:self.exportDelay]; });
}

- (NSUInteger)droppedCount
{
    os_unfair_lock_lock(&_lock);
    NSUInteger count = _totalDropped;
    os_unfair_lock_unlock(&_lock);
    return count;
}

- (NSUInteger)waitingCount
{
    __block NSUInteger count = 0;
    dispatch_sync(_queue, ^{
        os_unfair_lock_lock(&self->_lock);
        count = self->_waiting.count + self->_batch.count;
        os_unfair_lock_unlock(&self->_lock);
    });
    return count;
}

/// Tells the records that asked for it that they have left the queue. Never called under the lock.
- (void)finishRecords:(NSArray<CountlyOtelRecord *> *)records
{
    for (CountlyOtelRecord* record in records)
    {
        if (record.finishedHandler)
            record.finishedHandler();
    }
}

/// Whether records wait besides those of a failed request.
- (BOOL)hasWaiting
{
    os_unfair_lock_lock(&_lock);
    BOOL hasWaiting = _waiting.count > 0;
    os_unfair_lock_unlock(&_lock);
    return hasWaiting;
}

/// Takes the records of the next request from the front: as many as fit, all recorded under one app key, since a request carries only one.
- (NSArray<CountlyOtelRecord *> *)takeBatch
{
    NSMutableArray<CountlyOtelRecord *>* batch = NSMutableArray.new;
    NSUInteger size = 0;

    os_unfair_lock_lock(&_lock);
    _isSendScheduled = NO;
    while (_waiting.count && batch.count < _config.effectiveBatchSize)
    {
        CountlyOtelRecord* record = _waiting.firstObject;
        BOOL isSameApp = !batch.count || [record.owner.appKey isEqualToString:batch.firstObject.owner.appKey];
        if (!isSameApp || (batch.count && size + record.size > _config.maxBatchBytes))
            break;

        size += record.size;
        _waitingSize -= record.size;
        [batch addObject:record];
        [_waiting removeObjectAtIndex:0];
    }
    NSUInteger totalDropped = _totalDropped;
    os_unfair_lock_unlock(&_lock);

    if (totalDropped > _loggedDropped)
    {
        CLY_LOG_W(@"%s the oldest records were dropped because too many were waiting, signal: [%@], dropped: [%lu]", __FUNCTION__, self.path, (unsigned long)(totalDropped - _loggedDropped));
        _loggedDropped = totalDropped;
    }

    return batch;
}

- (void)dropWithdrawnRecords
{
    dispatch_async(_queue, ^{
        NSMutableArray<CountlyOtelRecord *>* kept = NSMutableArray.new;
        NSMutableArray<CountlyOtelRecord *>* dropped = NSMutableArray.new;
        NSUInteger keptSize = 0;
        os_unfair_lock_lock(&self->_lock);
        for (CountlyOtelRecord* record in self->_waiting)
        {
            if (![self->_host isConsentStandingForRecordOf:record.owner])
            {
                [dropped addObject:record];
                continue;
            }

            [kept addObject:record];
            keptSize += record.size;
        }
        self->_waiting = kept;
        self->_waitingSize = keptSize;
        os_unfair_lock_unlock(&self->_lock);

        [self finishRecords:dropped];
        if (dropped.count)
            CLY_LOG_D(@"%s dropping the records whose consent was withdrawn, signal: [%@], count: [%lu]", __FUNCTION__, self.path, (unsigned long)dropped.count);

        if (!self->_batch || [self exportableRecordsOf:self->_batch])
            return;

        // the answer of the cancelled request is not read
        self->_requestID++;
        self->_isSending = NO;
        [self->_task cancel];
        self->_task = nil;
        self->_batch = nil;
        self->_failureCount = 0;
        self->_retryDelayEnd = 0;
        [self finishReachedFlushes];
        [self sendNextBatchIgnoringRetryDelay:self->_flushes.count > 0];
    });
}

#pragma mark - Sending

- (void)sendWaiting
{
    dispatch_async(_queue, ^{ [self sendNextBatchIgnoringRetryDelay:NO]; });
}

- (void)flushWithCompletion:(dispatch_block_t)completion
{
    CountlyOtelFlush* flush = CountlyOtelFlush.new;
    flush.completion = completion;
    os_unfair_lock_lock(&_lock);
    flush.lastNumber = _totalAdded;
    os_unfair_lock_unlock(&_lock);

    dispatch_async(_queue, ^{
        [self->_flushes addObject:flush];
        [self finishReachedFlushes];
        if (self->_flushes.count)
            [self sendNextBatchIgnoringRetryDelay:YES];
    });
}

- (void)retryNow
{
    dispatch_async(_queue, ^{
        if (self->_batch)
            [self sendNextBatchIgnoringRetryDelay:YES];
    });
}

/// Ends every flush that waits, as nothing more can be sent for now.
- (void)finishFlushes
{
    [self finishFlushesUpTo:NSUIntegerMax];
}

/// Ends the flushes whose records have all left. What was recorded after a flush was asked for does not hold it up, so an app that keeps recording does not keep it sending.
- (void)finishReachedFlushes
{
    os_unfair_lock_lock(&_lock);
    CountlyOtelRecord* oldest = _batch.firstObject ?: _waiting.firstObject;
    NSUInteger lastGone = oldest ? oldest.number - 1 : _totalAdded;
    os_unfair_lock_unlock(&_lock);
    [self finishFlushesUpTo:lastGone];
}

/// Ends the flushes that wait for no record after the given one.
- (void)finishFlushesUpTo:(NSUInteger)number
{
    for (CountlyOtelFlush* flush in _flushes.copy)
    {
        if (flush.lastNumber > number)
            continue;

        [_flushes removeObject:flush];
        if (flush.completion)
            flush.completion();
    }
}

/// Sends the failed batch again, or the next one, unless a request is on its way or a delay has to pass first.
- (void)sendNextBatchIgnoringRetryDelay:(BOOL)isRetryDelayIgnored
{
    if (_isSending)
    {
        _isNextSendDue = YES;
        return;
    }

    uint64_t delayEnd = isRetryDelayIgnored ? _serverDelayEnd : MAX(_serverDelayEnd, _retryDelayEnd);
    uint64_t now = CLYOtelMonotonicNow();
    if (now < delayEnd)
    {
        [self allowNextSend];
        [self wakeAfter:(delayEnd - now) / (double)NSEC_PER_SEC];
        [self finishFlushes];
        return;
    }

    if (!_host.isNetworkingEnabled || _host.isDeviceIDTemporary)
    {
        CLY_LOG_D(@"%s not sending, networking is turned off in SDK behavior settings or the device ID is temporary, signal: [%@]", __FUNCTION__, self.path);
        [self allowNextSend];
        if (_batch || self.hasWaiting)
            [self wakeAfter:self.exportDelay];
        [self finishFlushes];
        return;
    }

    _batch = [self exportableRecordsOf:_batch ?: [self takeBatch]];
    while (!_batch && self.hasWaiting)
        _batch = [self exportableRecordsOf:[self takeBatch]];

    if (!_batch)
    {
        [self finishFlushes];
        return;
    }

    NSData* body = [self bodyOfBatch:_batch];
    if (!body)
    {
        [self finishRecords:_batch];
        _batch = nil;
        [self sendNextBatchIgnoringRetryDelay:isRetryDelayIgnored];
        return;
    }

    _isSending = YES;
    NSUInteger requestID = ++_requestID;
    _task = [_transport sendBody:body toPath:self.path appKey:_batch.firstObject.owner.appKey completion:^(CLYOtelExportResult result, NSTimeInterval retryAfter)
    {
        dispatch_async(self->_queue, ^{
            if (requestID == self->_requestID)
                [self finishRequestWithResult:result retryAfter:retryAfter];
        });
    }];
}

/// Lets the next full queue ask for a request again.
- (void)allowNextSend
{
    os_unfair_lock_lock(&_lock);
    _isSendScheduled = NO;
    os_unfair_lock_unlock(&_lock);
}

/// The records whose consent still stands, or nil when there is none.
- (NSArray<CountlyOtelRecord *> *)exportableRecordsOf:(NSArray<CountlyOtelRecord *> *)records
{
    NSIndexSet* exportable = [records indexesOfObjectsPassingTest:^BOOL(CountlyOtelRecord* record, NSUInteger index, BOOL* stop)
    {
        return [self->_host mayExportRecordOf:record.owner];
    }];
    if (exportable.count < records.count)
    {
        CLY_LOG_D(@"%s dropping records whose consent was withdrawn, signal: [%@], count: [%lu]", __FUNCTION__, self.path, (unsigned long)(records.count - exportable.count));
        NSMutableIndexSet* others = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(0, records.count)];
        [others removeIndexes:exportable];
        [self finishRecords:[records objectsAtIndexes:others]];
    }

    return exportable.count ? [records objectsAtIndexes:exportable] : nil;
}

/// Goes on after the answer to a request.
- (void)finishRequestWithResult:(CLYOtelExportResult)result retryAfter:(NSTimeInterval)retryAfter
{
    BOOL isNextSendDue = _isNextSendDue;
    _isNextSendDue = NO;
    _isSending = NO;
    _task = nil;

    if (result != CLYOtelExportResultRetry)
    {
        [self finishRecords:_batch];
        _batch = nil;
        _failureCount = 0;
        _retryDelayEnd = 0;
        _serverDelayEnd = 0;

        os_unfair_lock_lock(&_lock);
        _isSendScheduled = NO;
        BOOL isFull = _waiting.count >= _config.effectiveBatchSize;
        BOOL hasWaiting = _waiting.count > 0;
        os_unfair_lock_unlock(&_lock);

        [self finishReachedFlushes];
        if (isFull || _flushes.count || (isNextSendDue && hasWaiting))
            [self sendNextBatchIgnoringRetryDelay:_flushes.count > 0];
        else if (hasWaiting)
            [self wakeAfter:self.exportDelay];
        return;
    }

    uint64_t now = CLYOtelMonotonicNow();
    NSTimeInterval delay = MIN(_config.retryMaxDelay, _config.retryBaseDelay * pow(2, MIN(_failureCount, 16)));
    // spread, so the apps that lost a server do not all come back at once
    delay *= 0.5 + arc4random_uniform(501) / 1000.0;
    _failureCount++;
    _retryDelayEnd = now + (uint64_t)(delay * NSEC_PER_SEC);
    _serverDelayEnd = retryAfter > 0 ? now + (uint64_t)(retryAfter * NSEC_PER_SEC) : 0;
    [self allowNextSend];
    [self wakeAfter:MAX(delay, retryAfter)];
    [self finishFlushes];
}

#pragma mark - Timer

/// Seconds a record waits for others before it is sent.
- (NSTimeInterval)exportDelay
{
    return CLYOtelExportDelay(_config.scheduledDelayMillis);
}

/// Sends the next batch after a delay, unless the timer already goes off earlier.
- (void)wakeAfter:(NSTimeInterval)delay
{
    // the timer stands still while the device sleeps, so its end is told by a clock that does too
    uint64_t end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + (uint64_t)(delay * NSEC_PER_SEC);
    if (_timer && _timerEnd <= end)
        return;

    if (_timer)
        dispatch_source_cancel(_timer);

    _timerEnd = end;
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), DISPATCH_TIME_FOREVER, (uint64_t)(delay * NSEC_PER_SEC / 10));
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(_timer, ^{
        [weakSelf timerFired];
    });
    dispatch_resume(_timer);
}

/// Sends the next batch when the timer goes off.
- (void)timerFired
{
    dispatch_source_cancel(_timer);
    _timer = nil;

    os_unfair_lock_lock(&_lock);
    _isWakeScheduled = NO;
    os_unfair_lock_unlock(&_lock);

    [self sendNextBatchIgnoringRetryDelay:NO];
}

#pragma mark - Body

/// Path of the signal in the OTLP URLs.
- (NSString *)path
{
    switch (_signal)
    {
        case CLYOtelSignalTraces: return @"traces";
        case CLYOtelSignalMetrics: return @"metrics";
        case CLYOtelSignalLogs: return @"logs";
    }
}

/// The OTLP/JSON body of a batch, or nil when it has nothing to send.
- (NSData *)bodyOfBatch:(NSArray<CountlyOtelRecord *> *)batch
{
    NSData* body = [self dataFromRecords:batch];
    if (body)
        return body;

    // one record that cannot be encoded must not take the others with it
    NSIndexSet* encodable = [batch indexesOfObjectsPassingTest:^BOOL(CountlyOtelRecord* record, NSUInteger index, BOOL* stop)
    {
        return [self dataFromRecords:@[record]] != nil;
    }];
    CLY_LOG_W(@"%s dropping records that cannot be encoded, signal: [%@], count: [%lu]", __FUNCTION__, self.path, (unsigned long)(batch.count - encodable.count));
    return encodable.count ? [self dataFromRecords:[batch objectsAtIndexes:encodable]] : nil;
}

/// Encodes records with the resource of their owner around them.
- (NSData *)dataFromRecords:(NSArray<CountlyOtelRecord *> *)records
{
    NSString* resourceKey = nil;
    NSString* scopeKey = nil;
    NSString* recordKey = nil;
    switch (_signal)
    {
        case CLYOtelSignalTraces:
            resourceKey = @"resourceSpans";
            scopeKey = @"scopeSpans";
            recordKey = @"spans";
            break;
        case CLYOtelSignalMetrics:
            resourceKey = @"resourceMetrics";
            scopeKey = @"scopeMetrics";
            recordKey = @"metrics";
            break;
        case CLYOtelSignalLogs:
            resourceKey = @"resourceLogs";
            scopeKey = @"scopeLogs";
            recordKey = @"logRecords";
            break;
    }

    // records of one device and app version share a resource, in the order they were made
    NSMutableArray<CountlyOtelOwner *>* owners = NSMutableArray.new;
    NSMutableDictionary<NSArray *, NSMutableArray *>* recordsByResource = NSMutableDictionary.new;
    for (CountlyOtelRecord* record in records)
    {
        NSArray* resource = [self resourceIdentityOfOwner:record.owner];
        if (!recordsByResource[resource])
        {
            [owners addObject:record.owner];
            recordsByResource[resource] = NSMutableArray.new;
        }
        [recordsByResource[resource] addObject:record.JSON];
    }

    NSMutableArray* resources = NSMutableArray.new;
    for (CountlyOtelOwner* owner in owners)
    {
        NSDictionary* scope = @{@"name": kCountlyOtelName, @"version": kCountlySDKVersion};
        [resources addObject:@{
            @"resource": @{@"attributes": [self resourceAttributesForOwner:owner]},
            scopeKey: @[@{@"scope": scope, recordKey: recordsByResource[[self resourceIdentityOfOwner:owner]]}],
        }];
    }

    NSDictionary* envelope = @{resourceKey: resources};
    if (![NSJSONSerialization isValidJSONObject:envelope])
        return nil;

    return [NSJSONSerialization dataWithJSONObject:envelope options:0 error:nil];
}

/// What differs between the resources of two owners.
- (NSArray *)resourceIdentityOfOwner:(CountlyOtelOwner *)owner
{
    return @[owner.deviceID ?: NSNull.null, owner.appVersion ?: NSNull.null];
}

/// What describes the app and the user: the attributes of the configuration over the defaults, and those only the SDK sets over both.
- (NSArray<NSDictionary *> *)resourceAttributesForOwner:(CountlyOtelOwner *)owner
{
    // the limits of the configuration are for what is recorded: a device ID that was cut would be another user
    CountlyOtelAttributes* attributes = [CountlyOtelAttributes.alloc initWithCountLimit:NSUIntegerMax valueLengthLimit:kCountlyOtelLongTextLimit];
    NSMutableDictionary* defaults = @{
        @"telemetry.sdk.language": @"swift",
        @"telemetry.sdk.name": kCountlyOtelName,
        @"telemetry.sdk.version": kCountlySDKVersion,
        @"service.name": NSBundle.mainBundle.bundleIdentifier ?: NSProcessInfo.processInfo.processName,
    }.mutableCopy;
    defaults[@"service.version"] = owner.appVersion;
    defaults[@"device.id"] = owner.deviceID;
    [attributes setAttributes:defaults];

    NSMutableDictionary* custom = _config.resourceAttributes.mutableCopy;
    for (NSString* key in _config.resourceAttributes)
    {
        if ([key isKindOfClass:NSString.class] && ([key isEqualToString:@"device.id"] || [key hasPrefix:@"telemetry.sdk."]))
            [custom removeObjectForKey:key];
    }
    [attributes setAttributes:custom];
    return attributes.encoded;
}

@end
