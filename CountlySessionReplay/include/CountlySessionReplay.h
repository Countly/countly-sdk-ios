// CountlySessionReplay.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>
#import "CountlySessionReplayConfig.h"
#import "CountlySessionReplayMarkerView.h"
#if (TARGET_OS_IOS)
#import <UIKit/UIKit.h>
#endif

NS_ASSUME_NONNULL_BEGIN

@interface CountlySessionReplay : NSObject
#if (TARGET_OS_IOS)
/**
 * The Session Replay interface. Until the SDK starts, @c start, @c stop and @c sendRecordingWithReason: are ignored with
 * a warning; enabling it and marking views work at any time.
 */
+ (instancetype)sharedInstance;

/**
 * This is an experimental feature and it can have breaking changes.
 * Turns Session Replay on. The SDK then records what the app's screens show as boxes, colors and text, never as
 * pictures of the screen, together with touches, and sends a recording when the server asks for one: for a Behaviour
 * study, or when a trigger set in the SDK behavior settings fires. Typed text is never recorded.
 * Call it once, before or after the SDK starts. It records once the SDK behavior settings of the server turn it on.
 * Recording starts only after consent for @c CLYConsentSessionReplay is given, also when consents are not required.
 * This is a one-way switch.
 * @param config The recording options, or nil for the defaults
 */
- (void)enableWithConfig:(nullable CountlySessionReplayConfig *)config;

/**
 * This is an experimental feature and it can have breaking changes.
 * Lets Session Replay record again after @c stop. It records by itself once it is enabled, the SDK has started and the
 * server has turned recording on, so this is only needed after a @c stop call.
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
 * Can be called on any thread; off the main thread the recording is made on the main thread right after the call.
 * @return The ID of the recording, or @c nil when nothing is recorded now or the daily limit is reached
 */
- (nullable NSString *)sendRecordingWithReason:(nullable NSString *)reason;

/**
 * This is an experimental feature and it can have breaking changes.
 * Hides the text of a view and of the views inside it in recordings. The view is still drawn.
 * Can be called before the SDK starts.
 * @param view The view to mask. A nil view is ignored with a warning.
 */
- (void)maskView:(UIView *)view;

/**
 * This is an experimental feature and it can have breaking changes.
 * Records the text of a view masked with @c maskView: again. A view inside a masked view stays masked.
 * Can be called before the SDK starts.
 * @param view The view to unmask. A nil view is ignored with a warning.
 */
- (void)unmaskView:(UIView *)view;

/**
 * This is an experimental feature and it can have breaking changes.
 * Records the text of a view and of the views inside it where every text is masked. What a user types, what is masked or
 * blocked, and the screens the SDK behavior settings name stay hidden, and an email, a card number, an IBAN or a phone
 * number is recorded only as what it is.
 * Can be called before the SDK starts.
 * @param view The view to show. A nil view is ignored with a warning.
 */
- (void)showView:(UIView *)view NS_SWIFT_NAME(showView(_:));

/**
 * This is an experimental feature and it can have breaking changes.
 * Takes back @c showView: : the text of the view is masked again where every text is.
 * Can be called before the SDK starts.
 * @param view The view to no longer show. A nil view is ignored with a warning.
 */
- (void)unshowView:(UIView *)view;

/**
 * This is an experimental feature and it can have breaking changes.
 * Replaces a view and everything inside it with an empty box in recordings.
 * Can be called before the SDK starts.
 * @param view The view to block. A nil view is ignored with a warning.
 */
- (void)blockView:(UIView *)view;

/**
 * This is an experimental feature and it can have breaking changes.
 * Records a view blocked with @c blockView: again. A view inside a blocked view stays blocked.
 * Can be called before the SDK starts.
 * @param view The view to unblock. A nil view is ignored with a warning.
 */
- (void)unblockView:(UIView *)view;
#endif
@end

NS_ASSUME_NONNULL_END
