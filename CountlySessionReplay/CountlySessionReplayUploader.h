// CountlySessionReplayUploader.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

#if (TARGET_OS_IOS)

NS_ASSUME_NONNULL_BEGIN

/// What an answer means for the chunk that was sent.
typedef NS_ENUM(NSInteger, CLYSROutcome)
{
    /// The server is done with the chunk: it has it, or does not need it.
    CLYSROutcomeDelivered = 0,
    /// The recording of the chunk waits, the others go on.
    CLYSROutcomePutOff,
    /// Any other answer, or none: the chunk stays, and nothing is sent for a while.
    CLYSROutcomeNoAnswer,
};

/// Has the SDK send recording chunks one at a time and in order, apart from the request queue, so a chunk never holds up
/// events. A chunk is kept on disk until the server is done with it, also after a restart. A recording the server puts off
/// waits on its own, for longer each time, while the others go on. After any other answer, or none, nothing is sent for a
/// while, also for longer each time, and then another recording goes first. Once the server takes or puts off that one, the
/// first waits on its own too.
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

/// Drops the waiting chunks of this app with a "privacy" the block says NO to. One that is being sent can still arrive, but is
/// not sent again.
- (void)keepChunksHidingEnough:(BOOL (^)(NSDictionary *privacy))hidesEnough;

/// The server merges a user into another one: the chunks waiting under the first device ID are sent under the second,
/// also chunks recorded before the merge that are queued after it.
/// @param newDeviceIDType the type value of the second device ID
- (void)mergeDeviceID:(NSString *)oldDeviceID into:(NSString *)newDeviceID type:(NSUInteger)newDeviceIDType;

/// A device ID is the one in use from now on. When it was merged into another one before, that is over: only the chunks queued
/// until now are sent under the other one.
- (void)useDeviceID:(NSString *)deviceID;

/// Stops sending and takes no more chunks. One that is being sent still arrives. With @c removeChunks the waiting chunks are
/// deleted, also from disk; without it they stay on disk for the uploader of the next start.
- (void)stopRemovingChunks:(BOOL)removeChunks;

/// What an answer means for the chunk that was sent. Only a JSON object with "result" and a status that says it went well is
/// the server's word that it is done with the chunk. A page of a proxy, a login page or an error is not.
/// @param status the HTTP status, 0 when no answer came
/// @param reply the JSON of the answer, nil when it has none
+ (CLYSROutcome)outcomeOfStatus:(NSInteger)status reply:(nullable id)reply;

/// How long a recording waits that the server puts off, in seconds: as long as the server asks for, but at least twice as long
/// as the last time and at most an hour.
/// @param reply the JSON of the answer, nil when it has none
/// @param lastTime how long the recording waited the last time, 0 when it did not
+ (NSTimeInterval)putOffTimeForReply:(nullable id)reply lastTime:(NSTimeInterval)lastTime;

@end

NS_ASSUME_NONNULL_END
#endif
