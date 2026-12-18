// CountlyOtelPipeline.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelInternal.h"

@class CountlyOtelHost;
@class CountlyOtelOwner;
@class CountlyOtelTransport;

NS_ASSUME_NONNULL_BEGIN

/**
 * The waiting records of one signal, and their way to the server: in batches, by size or by time, again after a failure, and never more than the configured number in memory.
 */
@interface CountlyOtelPipeline : NSObject

/// Number of records dropped because the queue was full.
@property (atomic, readonly) NSUInteger droppedCount;
/// Number of records that wait to be sent, those of a failed request included.
@property (atomic, readonly) NSUInteger waitingCount;

/// Creates a pipeline that works on the given serial queue.
- (instancetype)initWithSignal:(CLYOtelSignal)signal config:(CountlyOtelConfig *)config host:(CountlyOtelHost *)host transport:(CountlyOtelTransport *)transport queue:(dispatch_queue_t)queue;

/// Adds a record in the OTLP/JSON form of its signal. Can be called from any thread.
- (void)addRecord:(NSDictionary *)record owner:(CountlyOtelOwner *)owner;

/// Adds a record and tells when it has left the queue for good: it was taken by the server, refused or dropped. The handler runs on any thread.
- (void)addRecord:(NSDictionary *)record owner:(CountlyOtelOwner *)owner finishedHandler:(dispatch_block_t _Nullable)finishedHandler;

/// Sends what is waiting, unless a retry delay has to pass first.
- (void)sendWaiting;

/// Sends what is waiting now, without waiting for the end of a retry delay of its own. The completion runs on the queue of the pipeline once everything is sent or could not be sent for now.
- (void)flushWithCompletion:(dispatch_block_t _Nullable)completion;

/// Tries a failed request again now. Called when the app comes back to the foreground, where the network may have come back too.
- (void)retryNow;

/// Drops the waiting records whose consent was withdrawn, and cancels their request when it is on its way. What was recorded under a newer consent stays.
- (void)dropWithdrawnRecords;

@end

NS_ASSUME_NONNULL_END
