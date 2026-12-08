// CountlySessionReplayConfig.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface CountlySessionReplayConfig : NSObject

#if (TARGET_OS_IOS)
/**
 * This is an experimental feature and it can have breaking changes.
 * Turns Session Replay on. The SDK then records what the app's screens show as boxes, colors and text, never as
 * pictures of the screen, together with touches, and sends a recording when the server asks for one: for a
 * Behaviour study, or when a trigger set in the SDK behavior settings fires. Typed text is never recorded.
 * Recording starts only after consent for @c CLYConsentSessionReplay is given, also when consents are not required.
 * This is a one-way switch. Disabled by default.
 */
- (void)enableSessionReplay;

/**
 * Whether @c enableSessionReplay was called.
 */
- (BOOL)getEnableSessionReplay;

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
