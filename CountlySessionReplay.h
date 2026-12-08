// CountlySessionReplay.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>
#if (TARGET_OS_IOS)
#import <UIKit/UIKit.h>
#endif

NS_ASSUME_NONNULL_BEGIN

@interface CountlySessionReplay : NSObject
#if (TARGET_OS_IOS)
+ (instancetype)sharedInstance;

/**
 * This is an experimental feature and it can have breaking changes.
 * Lets Session Replay record again after @c stop. It records by itself after the SDK starts, so this is only
 * needed after a @c stop call.
 */
- (void)start;

/**
 * This is an experimental feature and it can have breaking changes.
 * Stops recording until @c start is called. Recordings in progress are closed and sent.
 */
- (void)stop;

/**
 * This is an experimental feature and it can have breaking changes.
 * Sends the last seconds of the screen as a recording, as a trigger set in the SDK behavior settings would.
 * @param reason A short name for why the recording is sent, shown with it on the dashboard
 * @return The ID of the recording, or @c nil when nothing is recorded now or the daily limit is reached
 */
- (nullable NSString *)sendRecordingWithReason:(nullable NSString *)reason;

/**
 * This is an experimental feature and it can have breaking changes.
 * Hides the text of a view and of the views inside it in recordings. The view is still drawn.
 */
- (void)maskView:(UIView *)view;
- (void)unmaskView:(UIView *)view;

/**
 * This is an experimental feature and it can have breaking changes.
 * Replaces a view and everything inside it with an empty box in recordings.
 */
- (void)blockView:(UIView *)view;
- (void)unblockView:(UIView *)view;
#endif
@end

NS_ASSUME_NONNULL_END
