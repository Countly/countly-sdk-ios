// CountlySessionReplayHooks.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

@class UIEvent;
@class UIView;

NS_ASSUME_NONNULL_BEGIN

extern NSString* const kCountlyReservedEventRecordingStart;

/// What the SDK tells the Session Replay package once the app has added the package and turned it on. The package is a
/// separate library, so the SDK never names its classes and calls it only through this protocol.
@protocol CountlySessionReplayHooks <NSObject>

/// The SDK has started and is about to give the consents of its configuration.
- (void)sdkDidStart;

/// Starts or stops recording to match the consent, the behavior settings and the app state. Can be called on any thread.
- (void)ensureCapture;

/// The session replay consent was given or withdrawn.
- (void)consentChanged:(BOOL)given;

/// The user goes on with another device ID, and the server merges the one they had into it. Called before
/// @c deviceIDChangedWithoutMerge:. Can be called on any thread.
- (void)deviceIDMerged:(NSString *)oldDeviceID into:(NSString *)newDeviceID;

/// The device ID changed, also when the offline (temporary ID) mode ends: to another user without a merge, or to another
/// device ID of the same user. Can be called on any thread.
- (void)deviceIDChangedWithoutMerge:(BOOL)withoutMerge;

/// An event was recorded, by the app or by the SDK itself, such as a view or a rage click ("[CLY]_action"). Can be called
/// on any thread.
- (void)eventRecorded:(NSString *)key segmentation:(nullable NSDictionary *)segmentation;

/// The app recorded an error. Can be called on any thread.
- (void)errorRecorded:(BOOL)isFatal;

#if (TARGET_OS_IOS)
/// The app gets touches, which it handles after this call. The event is not to be changed or kept. Called on the main
/// thread.
/// @return YES when the SDK should find the tap these touches can be, for @c tapReceived:segmentation:timestamp:, and look for
/// rage clicks with it, also in an app that did not turn those on
- (BOOL)touchesReceived:(UIEvent *)event;

/// The user tapped a view, with touches that @c touchesReceived: asked for from the first to the last. The app handles the
/// tap after this call. Called on the main thread.
/// @param element The control or the cell the tapped view is part of, or the tapped view itself. nil when it is gone already
/// @param segmentation The tap as a click event tells it: "x", "y", "width", "height", "view" and "sel"
/// @param timestamp When it happened, in seconds since 1970
/// @return The words a recording shows on the view, for a rage click that starts with this tap. nil when it shows none
- (nullable NSString *)tapReceived:(nullable UIView *)element segmentation:(NSDictionary *)segmentation timestamp:(NSTimeInterval)timestamp;

/// Taps became a rage click, the last of them the one @c tapReceived:segmentation:timestamp: just told of. One the app turned on is
/// recorded by the SDK after this call, any other is left to the package. Called on the main thread.
/// @param segmentation The rage click as its event tells it: what its first tap has, and "txt", the words of that tap, which the
/// package takes out when the SDK may not tell them now
/// @param timestamp When the first tap happened, in seconds since 1970
/// @param isRecordedBySDK YES when the SDK records it, with what the segmentation has after this call
- (void)rageClickReceived:(NSMutableDictionary *)segmentation timestamp:(NSTimeInterval)timestamp isRecordedBySDK:(BOOL)isRecordedBySDK;
#endif

/// The SDK halts: the package forgets this run, and deletes the chunks waiting to be sent when the storage is cleared.
- (void)resetInstance:(BOOL)clearStorage;

@end

/// The Session Replay package the app turned on, nil while it has not. Can be called on any thread.
FOUNDATION_EXPORT id<CountlySessionReplayHooks> _Nullable CountlySessionReplayHooksCurrent(void);

/// Lets the SDK reach the Session Replay package. The package calls it when the app turns it on, and with nil when the SDK
/// halts.
FOUNDATION_EXPORT void CountlySessionReplayHooksRegister(id<CountlySessionReplayHooks> _Nullable hooks);

NS_ASSUME_NONNULL_END
