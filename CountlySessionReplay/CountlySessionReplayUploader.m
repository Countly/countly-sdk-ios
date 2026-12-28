// CountlySessionReplayUploader.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyCommon.h"
#import "CountlySessionReplayUploader.h"

#if (TARGET_OS_IOS)

static NSString* const kCountlySREndpointChunk = @"/v2/session-replays/chunk";
static NSString* const kCountlySRJobFileExtension = @"srjob";

static NSString* const kCountlySRJobRecordingID = @"rid";
static NSString* const kCountlySRJobStream = @"stream";
static NSString* const kCountlySRJobSequence = @"seq";
static NSString* const kCountlySRJobFinal = @"final";
static NSString* const kCountlySRJobChunkStart = @"ct0";
static NSString* const kCountlySRJobChunkEnd = @"ct1";
static NSString* const kCountlySRJobMeta = @"meta";
static NSString* const kCountlySRJobChunk = @"chunk";
static NSString* const kCountlySRJobDeviceID = @"device_id";
static NSString* const kCountlySRJobDeviceIDType = @"device_id_type";
static NSString* const kCountlySRJobCreated = @"created";
static NSString* const kCountlySRJobFile = @"file";
static NSString* const kCountlySRJobOwner = @"owner";

static const NSUInteger kCountlySRMaxJobs = 400;
static const NSTimeInterval kCountlySRRetryNotReady = 10;
static const NSTimeInterval kCountlySRRetryNetworkError = 30;
static const NSTimeInterval kCountlySRRetryDefault = 60;
static const NSTimeInterval kCountlySRRetryMax = 3600;
static const NSTimeInterval kCountlySRMaxAge = 7 * 24 * 3600;

@implementation CountlySessionReplayUploader
{
    NSURL *_directory;
    dispatch_queue_t _queue;
    NSMutableArray<NSMutableDictionary *> *_jobs;
    BOOL _isSending;
    BOOL _isStopped;
    NSUInteger _generation;
    NSURLSessionTask *_sendingTask;
    NSDictionary *_sendingJob;
    // until when each recording the server put off waits, by its ID
    NSMutableDictionary<NSString *, NSDate *> *_putOffUntil;
    NSUInteger _wakeCount;
    // the device IDs merged into another one in this run, with that one and its type as a job has them
    NSMutableDictionary<NSString *, NSDictionary *> *_mergedInto;
}

- (instancetype)initWithDirectory:(NSURL *)directory
{
    if (self = [super init])
    {
        _directory = directory;
        _queue = dispatch_queue_create("ly.count.sessionreplay.upload", DISPATCH_QUEUE_SERIAL);
        _jobs = NSMutableArray.new;
        _putOffUntil = NSMutableDictionary.new;
        _mergedInto = NSMutableDictionary.new;

        dispatch_async(_queue, ^
        {
            [self restoreJobs];
            [self forgetOldJobs];
            if (!self->_jobs.count)
                return;

            // not at once, so that the settings of this run can still drop a chunk that shows more than they allow
            self->_isSending = YES;
            [self retryAfter:kCountlySRRetryNotReady];
        });
    }

    return self;
}

+ (NSTimeInterval)retryDelayForStatus:(NSInteger)status reply:(NSDictionary *)reply
{
    if (status >= 200 && status < 300)
        return 0;

    if (status == 0)
        return kCountlySRRetryNetworkError;

    id retryAfter = [reply isKindOfClass:NSDictionary.class] ? reply[@"retry_after"] : nil;
    BOOL hasRetryAfter = [retryAfter isKindOfClass:NSNumber.class];
    if (status == 429 || status >= 500 || (status == 409 && hasRetryAfter))
    {
        NSTimeInterval delay = hasRetryAfter && [retryAfter doubleValue] > 0 ? [retryAfter doubleValue] : kCountlySRRetryDefault;
        return MIN(kCountlySRRetryMax, delay);
    }

    return -1;
}

- (void)addChunk:(NSData *)chunk deviceID:(NSString *)deviceID deviceIDType:(NSUInteger)deviceIDType recordingID:(NSString *)recordingID stream:(NSString *)stream sequence:(NSInteger)sequence isFinal:(BOOL)isFinal chunkStart:(long long)chunkStart chunkEnd:(long long)chunkEnd meta:(NSDictionary *)meta owner:(NSDictionary *)owner
{
    NSData* metaData = [NSJSONSerialization dataWithJSONObject:meta options:0 error:nil];
    if (!chunk.length || !metaData)
        return;

    NSMutableDictionary* job = NSMutableDictionary.new;
    job[kCountlySRJobRecordingID] = recordingID;
    job[kCountlySRJobStream] = stream;
    job[kCountlySRJobSequence] = @(sequence);
    job[kCountlySRJobFinal] = @(isFinal);
    job[kCountlySRJobChunkStart] = @(chunkStart);
    job[kCountlySRJobChunkEnd] = @(chunkEnd);
    job[kCountlySRJobMeta] = metaData;
    job[kCountlySRJobChunk] = chunk;
    job[kCountlySRJobOwner] = owner;
    job[kCountlySRJobCreated] = @((long long)(NSDate.date.timeIntervalSince1970 * 1000));

    dispatch_async(_queue, ^
    {
        if (self->_isStopped)
            return;

        // the chunk belongs to the user who was recorded, also when the device ID changes before it is sent
        if (deviceID.length)
            [job addEntriesFromDictionary:self->_mergedInto[deviceID] ?: @{kCountlySRJobDeviceID: deviceID, kCountlySRJobDeviceIDType: @(deviceIDType)}];

        while (self->_jobs.count >= kCountlySRMaxJobs)
        {
            // the oldest waiting chunk makes room, unless it is the one being sent
            NSUInteger oldest = self->_sendingJob && self->_jobs.firstObject == self->_sendingJob ? 1 : 0;
            if (oldest >= self->_jobs.count)
                break;

            CLY_LOG_W(@"%s too many recording chunks are waiting, the oldest one is dropped", __FUNCTION__);
            [self forgetJobAtIndex:oldest];
        }

        [self persistJob:job];
        [self->_jobs addObject:job];
        [self sendNext];
    });
}

- (void)mergeDeviceID:(NSString *)oldDeviceID into:(NSString *)newDeviceID type:(NSUInteger)newDeviceIDType
{
    NSDictionary* user = @{kCountlySRJobDeviceID: newDeviceID, kCountlySRJobDeviceIDType: @(newDeviceIDType)};
    dispatch_async(_queue, ^
    {
        for (NSString* deviceID in self->_mergedInto.allKeys)
        {
            if ([self->_mergedInto[deviceID][kCountlySRJobDeviceID] isEqual:oldDeviceID])
                self->_mergedInto[deviceID] = user;
        }

        self->_mergedInto[oldDeviceID] = user;
        [self->_mergedInto removeObjectForKey:newDeviceID];

        for (NSMutableDictionary* job in self->_jobs)
        {
            if (![job[kCountlySRJobDeviceID] isEqual:oldDeviceID])
                continue;

            [job addEntriesFromDictionary:user];
            [self rewriteJobFile:job];
        }
    });
}

- (void)keepChunksHidingEnough:(BOOL (^)(NSDictionary *privacy))hidesEnough
{
    dispatch_async(_queue, ^
    {
        for (NSInteger index = (NSInteger)self->_jobs.count - 1; index >= 0; index--)
        {
            NSDictionary* job = self->_jobs[index];
            NSDictionary* privacy = [self ownerOfJob:job][@"privacy"];
            if (job == self->_sendingJob || ![privacy isKindOfClass:NSDictionary.class] || ![self isJobOfThisApp:job] || hidesEnough(privacy))
                continue;

            CLY_LOG_D(@"%s more is hidden than when a recording chunk was made, it is dropped, sequence: [%@]", __FUNCTION__, job[kCountlySRJobSequence]);
            [self forgetJobAtIndex:index];
        }
    });
}

- (NSDictionary *)ownerOfJob:(NSDictionary *)job
{
    return [job[kCountlySRJobOwner] isKindOfClass:NSDictionary.class] ? job[kCountlySRJobOwner] : nil;
}

/// Whether a chunk was recorded for the app the SDK sends to now.
- (BOOL)isJobOfThisApp:(NSDictionary *)job
{
    NSString* appKey = [self ownerOfJob:job][@"app_key"];
    return ![appKey isKindOfClass:NSString.class] || !appKey.length || [appKey isEqualToString:CountlyConnectionManager.sharedInstance.appKey];
}

- (void)stopRemovingChunks:(BOOL)removeChunks
{
    dispatch_async(_queue, ^
    {
        self->_isStopped = YES;
        if (removeChunks)
        {
            [self forgetEveryJob];
            return;
        }

        self->_generation++;
        self->_isSending = NO;
        self->_sendingJob = nil;
        [self->_jobs removeAllObjects];
    });
}

/// Deletes every waiting chunk and its file, and cancels the one being sent, whose answer is then ignored. Upload queue
/// only.
- (void)forgetEveryJob
{
    _generation++;
    _isSending = NO;
    [_sendingTask cancel];
    _sendingTask = nil;
    _sendingJob = nil;
    [_mergedInto removeAllObjects];
    [_putOffUntil removeAllObjects];
    while (_jobs.count)
        [self forgetJobAtIndex:0];
}

#pragma mark - Storage

/// Loads the chunks waiting on disk from an earlier run, oldest first, leaving their data on disk.
- (void)restoreJobs
{
    if (!_directory)
        return;

    [NSFileManager.defaultManager createDirectoryAtURL:_directory withIntermediateDirectories:YES attributes:nil error:nil];
    // what waits to be sent is for this device only
    [_directory setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    NSArray<NSURL *>* files = [NSFileManager.defaultManager contentsOfDirectoryAtURL:_directory includingPropertiesForKeys:nil options:0 error:nil];
    for (NSURL* file in files)
    {
        if (![file.pathExtension isEqualToString:kCountlySRJobFileExtension])
            continue;

        NSMutableDictionary* job = [self readJobFile:file];
        if (!job)
        {
            [NSFileManager.defaultManager removeItemAtURL:file error:nil];
            continue;
        }

        // the chunk itself stays on disk until it is sent
        [job removeObjectForKey:kCountlySRJobChunk];
        job[kCountlySRJobFile] = file;
        [_jobs addObject:job];
    }

    [_jobs sortUsingComparator:^NSComparisonResult(NSDictionary* first, NSDictionary* second)
    {
        NSComparisonResult byTime = [first[kCountlySRJobCreated] compare:second[kCountlySRJobCreated]];
        return byTime != NSOrderedSame ? byTime : [first[kCountlySRJobSequence] compare:second[kCountlySRJobSequence]];
    }];

    if (_jobs.count)
        CLY_LOG_D(@"%s recording chunks kept from an earlier run will be sent, count: [%lu]", __FUNCTION__, (unsigned long)_jobs.count);
}

/// Reads one waiting chunk from disk. nil when the file can not be read or is not a chunk.
- (NSMutableDictionary *)readJobFile:(NSURL *)file
{
    NSData* data = [NSData dataWithContentsOfURL:file];
    if (!data)
        return nil;

    id job = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListMutableContainers format:nil error:nil];
    if (![job isKindOfClass:NSDictionary.class])
        return nil;

    BOOL isValid = [job[kCountlySRJobRecordingID] isKindOfClass:NSString.class] && [job[kCountlySRJobStream] isKindOfClass:NSString.class] &&
        [job[kCountlySRJobSequence] isKindOfClass:NSNumber.class] && [job[kCountlySRJobMeta] isKindOfClass:NSData.class] &&
        [job[kCountlySRJobChunk] isKindOfClass:NSData.class] && [job[kCountlySRJobCreated] isKindOfClass:NSNumber.class] &&
        (!job[kCountlySRJobDeviceID] || ([job[kCountlySRJobDeviceID] isKindOfClass:NSString.class] && [job[kCountlySRJobDeviceIDType] isKindOfClass:NSNumber.class]));
    return isValid ? [job mutableCopy] : nil;
}

/// Writes a waiting chunk to disk and drops its data from memory once it is written.
- (void)persistJob:(NSMutableDictionary *)job
{
    if (!_directory)
        return;

    NSData* data = [NSPropertyListSerialization dataWithPropertyList:job format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    NSString* name = [NSString stringWithFormat:@"%@-%@-%@.%@", job[kCountlySRJobCreated], job[kCountlySRJobRecordingID], job[kCountlySRJobSequence], kCountlySRJobFileExtension];
    NSURL* file = [_directory URLByAppendingPathComponent:name];
    if ([data writeToURL:file atomically:YES])
    {
        job[kCountlySRJobFile] = file;
        [job removeObjectForKey:kCountlySRJobChunk];
    }
}

/// Stores the device ID of a waiting chunk and its type again, after they changed.
- (void)rewriteJobFile:(NSDictionary *)job
{
    NSURL* file = job[kCountlySRJobFile];
    NSMutableDictionary* stored = file ? [self readJobFile:file] : nil;
    if (!stored)
        return;

    stored[kCountlySRJobDeviceID] = job[kCountlySRJobDeviceID];
    stored[kCountlySRJobDeviceIDType] = job[kCountlySRJobDeviceIDType];
    NSData* data = [NSPropertyListSerialization dataWithPropertyList:stored format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    [data writeToURL:file atomically:YES];
}

/// The data of a waiting chunk, from memory or from its file.
- (NSData *)chunkOfJob:(NSDictionary *)job
{
    if (job[kCountlySRJobChunk])
        return job[kCountlySRJobChunk];

    NSURL* file = job[kCountlySRJobFile];
    return file ? [self readJobFile:file][kCountlySRJobChunk] : nil;
}

/// Removes a waiting chunk and its file.
- (void)forgetJobAtIndex:(NSUInteger)index
{
    if (index >= _jobs.count)
        return;

    NSURL* file = _jobs[index][kCountlySRJobFile];
    if (file)
        [NSFileManager.defaultManager removeItemAtURL:file error:nil];

    [_jobs removeObjectAtIndex:index];
}

/// Removes every waiting chunk of a recording.
- (void)forgetRecording:(NSString *)recordingID
{
    for (NSInteger index = (NSInteger)_jobs.count - 1; index >= 0; index--)
    {
        if ([_jobs[index][kCountlySRJobRecordingID] isEqualToString:recordingID])
            [self forgetJobAtIndex:index];
    }

    [_putOffUntil removeObjectForKey:recordingID];
}

/// Removes the chunks that waited for too long.
- (void)forgetOldJobs
{
    long long oldest = (long long)((NSDate.date.timeIntervalSince1970 - kCountlySRMaxAge) * 1000);
    for (NSInteger index = (NSInteger)_jobs.count - 1; index >= 0; index--)
    {
        if ([_jobs[index][kCountlySRJobCreated] longLongValue] >= oldest)
            continue;

        CLY_LOG_W(@"%s a recording chunk waited for too long and is dropped, sequence: [%@]", __FUNCTION__, _jobs[index][kCountlySRJobSequence]);
        [self forgetJobAtIndex:index];
    }
}

#pragma mark - Sending

/// The first waiting chunk of this app whose recording the server did not put off, nil when every one waits.
- (NSMutableDictionary *)nextJob
{
    NSDate* now = NSDate.date;
    for (NSString* recordingID in _putOffUntil.allKeys)
    {
        if ([_putOffUntil[recordingID] compare:now] != NSOrderedDescending)
            [_putOffUntil removeObjectForKey:recordingID];
    }

    for (NSMutableDictionary* job in _jobs)
    {
        if (!_putOffUntil[job[kCountlySRJobRecordingID]] && [self isJobOfThisApp:job])
            return job;
    }

    return nil;
}

/// Goes on when the first recording that was put off can be sent. A chunk of another recording is sent meanwhile.
- (void)wakeForPutOffRecordings
{
    NSDate* first = nil;
    for (NSDate* until in _putOffUntil.allValues)
        first = first ? [first earlierDate:until] : until;

    // only the last wake counts, so they do not pile up
    NSUInteger wake = ++_wakeCount;
    // (none was put off: they wait for another app)
    NSTimeInterval delay = first ? MAX(0.01, first.timeIntervalSinceNow) : kCountlySRRetryNotReady;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), _queue, ^
    {
        if (wake == self->_wakeCount)
            [self sendNext];
    });
}

/// Goes on with the waiting chunks after a delay, unless the queue was emptied meanwhile.
- (void)retryAfter:(NSTimeInterval)delay
{
    NSUInteger generation = _generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), _queue, ^
    {
        if (generation != self->_generation)
            return;

        self->_isSending = NO;
        [self sendNext];
    });
}

/// Sends the first chunk that can go, unless one is being sent. While networking is off and in the offline (temporary ID)
/// mode the chunks are tried again later. Each was recorded with the consent, so it is sent also when that is removed
/// meanwhile. Upload queue only.
- (void)sendNext
{
    if (_isStopped || _isSending)
        return;

    [self forgetOldJobs];
    if (!_jobs.count)
        return;

    NSMutableDictionary* job = [self nextJob];
    if (!job)
    {
        [self wakeForPutOffRecordings];
        return;
    }

    _isSending = YES;

    CountlyConnectionManager* connection = CountlyConnectionManager.sharedInstance;
    NSString* deviceID = job[kCountlySRJobDeviceID] ?: CountlyDeviceInfo.sharedInstance.deviceID;
    if (!connection.host.length || !connection.appKey.length || !deviceID.length || !CountlyServerConfig.sharedInstance.networkingEnabled ||
        CountlyDeviceInfo.sharedInstance.isDeviceIDTemporary)
    {
        [self retryAfter:kCountlySRRetryNotReady];
        return;
    }

    NSData* chunk = [self chunkOfJob:job];
    if (!chunk)
    {
        [self forgetJobAtIndex:[_jobs indexOfObjectIdenticalTo:job]];
        _isSending = NO;
        [self sendNext];
        return;
    }

    NSString* query = [NSString stringWithFormat:@"%@=%@&%@=%@&rid=%@&stream=%@&seq=%@&final=%d&ct0=%@&ct1=%@&t=%lld",
        kCountlyQSKeyAppKey, connection.appKey.cly_URLEscaped,
        kCountlyQSKeyDeviceID, deviceID.cly_URLEscaped,
        [job[kCountlySRJobRecordingID] cly_URLEscaped], [job[kCountlySRJobStream] cly_URLEscaped],
        job[kCountlySRJobSequence], [job[kCountlySRJobFinal] boolValue] ? 1 : 0,
        job[kCountlySRJobChunkStart], job[kCountlySRJobChunkEnd],
        (long long)(NSDate.date.timeIntervalSince1970 * 1000)];
    query = [connection appendChecksum:query];

    NSURL* URL = [NSURL URLWithString:[NSString stringWithFormat:@"%@%@?%@", connection.host, kCountlySREndpointChunk, query]];
    if (!URL)
    {
        [self forgetJobAtIndex:[_jobs indexOfObjectIdenticalTo:job]];
        _isSending = NO;
        [self sendNext];
        return;
    }

    NSString* boundary = [@"cly" stringByAppendingString:[NSUUID.UUID.UUIDString stringByReplacingOccurrencesOfString:@"-" withString:@""]];
    NSMutableData* body = NSMutableData.new;
    [body appendData:[[NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"meta\"\r\n\r\n", boundary] cly_dataUTF8]];
    [body appendData:job[kCountlySRJobMeta]];
    [body appendData:[[NSString stringWithFormat:@"\r\n--%@\r\nContent-Disposition: form-data; name=\"chunk\"; filename=\"chunk.gz\"\r\nContent-Type: application/gzip\r\n\r\n", boundary] cly_dataUTF8]];
    [body appendData:chunk];
    [body appendData:[[NSString stringWithFormat:@"\r\n--%@--\r\n", boundary] cly_dataUTF8]];

    NSMutableURLRequest* request = [NSMutableURLRequest requestWithURL:URL];
    request.HTTPMethod = @"POST";
    [request setValue:[@"multipart/form-data; boundary=" stringByAppendingString:boundary] forHTTPHeaderField:@"Content-Type"];
    request.HTTPBody = body;

    NSString* recordingID = job[kCountlySRJobRecordingID];
    NSNumber* sequence = job[kCountlySRJobSequence];
    NSUInteger generation = _generation;
    NSURLSessionTask* task = [CountlyCommon.sharedInstance immediateDataTaskWithRequest:request completionHandler:^(NSData* data, NSURLResponse* response, NSError* error)
    {
        NSInteger status = !error && [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        id reply = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSTimeInterval delay = [CountlySessionReplayUploader retryDelayForStatus:status reply:reply];

        dispatch_async(self->_queue, ^
        {
            if (generation != self->_generation)
            {
                // the queue was stopped meanwhile: a chunk the server took is not left on disk for the next start
                NSURL* file = job[kCountlySRJobFile];
                if (delay == 0 && file)
                    [NSFileManager.defaultManager removeItemAtURL:file error:nil];

                return;
            }

            self->_sendingTask = nil;
            self->_sendingJob = nil;
            if (delay > 0)
            {
                CLY_LOG_D(@"%s recording chunk will be sent again, sequence: [%@], statusCode: [%ld], retryInSeconds: [%.0f]", __FUNCTION__, sequence, (long)status, delay);
                if (status == 409 || status == 429)
                {
                    // only this recording has to wait
                    self->_putOffUntil[recordingID] = [NSDate dateWithTimeIntervalSinceNow:delay];
                    self->_isSending = NO;
                    [self sendNext];
                    return;
                }

                [self retryAfter:delay];
                return;
            }

            if (delay < 0)
            {
                NSString* reason = [reply isKindOfClass:NSDictionary.class] && [reply[@"error"] isKindOfClass:NSString.class] ? reply[@"error"] : @"";
                CLY_LOG_W(@"%s the server refused the recording, its waiting chunks are dropped, statusCode: [%ld], reason: [%@]", __FUNCTION__, (long)status, reason);
                [self forgetRecording:recordingID];
            }
            else
            {
                CLY_LOG_D(@"%s recording chunk sent, sequence: [%@], bytes: [%lu]", __FUNCTION__, sequence, (unsigned long)chunk.length);
                [self forgetJobAtIndex:[self->_jobs indexOfObjectIdenticalTo:job]];
            }

            self->_isSending = NO;
            [self sendNext];
        });
    }];
    // IMMEDIATE REQUEST to find them better in search
    _sendingTask = task;
    _sendingJob = job;
    [task resume];
}

@end
#endif
