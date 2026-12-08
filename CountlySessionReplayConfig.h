// CountlySessionReplayConfig.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The recording options of Session Replay, given to @c enableWithConfig: of @c CountlySessionReplay.
@interface CountlySessionReplayConfig : NSObject

#if (TARGET_OS_IOS)
/**
 * This is an experimental feature and it can have breaking changes.
 * Replaces every text on the recorded screens with placeholders of the same length. Without it only typed text and
 * the views marked with @c maskView: are hidden. This is a one-way switch. Disabled by default.
 */
- (void)enableTextMasking;

/**
 * Whether @c enableTextMasking was called.
 */
- (BOOL)getEnableTextMasking;
#endif

@end

NS_ASSUME_NONNULL_END
