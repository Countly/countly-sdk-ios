// CountlyOtelConfig+Internal.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelConfig.h"

NS_ASSUME_NONNULL_BEGIN

@interface CountlyOtelConfig ()

/// Seconds before a failed request is sent again for the first time. It doubles with every further failure.
@property (nonatomic) NSTimeInterval retryBaseDelay;
/// Longest time in seconds between two tries of a failed request, unless the server asks for a longer one.
@property (nonatomic) NSTimeInterval retryMaxDelay;
/// Seconds an export request may take.
@property (nonatomic) NSTimeInterval requestTimeout;
/// Most bytes, estimated, that the records of one signal may take while they wait.
@property (nonatomic) NSUInteger maxQueueBytes;
/// Most bytes, estimated, that the records of one request may take.
@property (nonatomic) NSUInteger maxBatchBytes;

/// The batch size in use: @c maxBatchSize, which cannot be more than fits in the queue.
- (NSUInteger)effectiveBatchSize;

@end

NS_ASSUME_NONNULL_END
