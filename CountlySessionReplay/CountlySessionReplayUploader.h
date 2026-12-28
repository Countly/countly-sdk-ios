// CountlySessionReplayUploader.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

#if (TARGET_OS_IOS)

NS_ASSUME_NONNULL_BEGIN

/// Has the SDK send recording chunks one at a time and in order, apart from the request queue, so a chunk never holds up
/// events. Waiting chunks are kept on disk and sent after a restart. A recording the server puts off waits on its own,
/// while the others go on.
@interface CountlySessionReplayUploader : NSObject

/// @param directory where waiting chunks are kept, nil keeps them in memory only
- (instancetype)initWithDirectory:(nullable NSURL *)directory;

/// Queues one chunk.
/// @param chunk the gzip compressed chunk
/// @param deviceID the device ID of the user who was recorded, nil or empty while it is temporary; the chunk is sent under it
/// @param deviceIDType the type value of that device ID
/// @param meta the fields of the recording, the same for each of its chunks
/// @param owner the "app_key" the chunk was recorded for, and what was hidden in it as "privacy", or nil. A chunk of another
/// app than the one the SDK sends to waits for that one.
- (void)addChunk:(NSData *)chunk deviceID:(nullable NSString *)deviceID deviceIDType:(NSUInteger)deviceIDType recordingID:(NSString *)recordingID stream:(NSString *)stream sequence:(NSInteger)sequence isFinal:(BOOL)isFinal chunkStart:(long long)chunkStart chunkEnd:(long long)chunkEnd meta:(NSDictionary *)meta owner:(nullable NSDictionary *)owner;

/// Drops the waiting chunks of this app with a "privacy" the block says NO to, except the one being sent.
- (void)keepChunksHidingEnough:(BOOL (^)(NSDictionary *privacy))hidesEnough;

/// The server merges a user into another one: the chunks waiting under the first device ID are sent under the second,
/// also chunks recorded before the merge that are queued after it.
/// @param newDeviceIDType the type value of the second device ID
- (void)mergeDeviceID:(NSString *)oldDeviceID into:(NSString *)newDeviceID type:(NSUInteger)newDeviceIDType;

/// Stops sending and takes no more chunks. One that is being sent still arrives. With @c removeChunks the waiting chunks are
/// deleted, also from disk; without it they stay on disk for the uploader of the next start.
- (void)stopRemovingChunks:(BOOL)removeChunks;

/// How long to wait before the next try, in seconds, for what the server answered. 0 means the chunk is done and
/// a negative value that the recording is refused and its waiting chunks are dropped.
+ (NSTimeInterval)retryDelayForStatus:(NSInteger)status reply:(nullable NSDictionary *)reply;

@end

NS_ASSUME_NONNULL_END
#endif
