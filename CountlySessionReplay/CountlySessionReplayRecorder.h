// CountlySessionReplayRecorder.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

#if (TARGET_OS_IOS)
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString* const kCountlySRFormat;
extern NSString* const kCountlySRRecorderName;
extern NSString* const kCountlySRRecorderVersion;

/// What the project hides on a screen, besides what the other settings hide.
typedef NS_ENUM(NSInteger, CLYSRHides)
{
    CLYSRHidesNothing = 0,
    /// What reads as an email, a card number, an IBAN or a phone number.
    CLYSRHidesSensitive,
    /// Every text but for its start or its end.
    CLYSRHidesPart,
    /// Every text.
    CLYSRHidesText,
    /// All of it: the screen is not recorded.
    CLYSRHidesAll,
};

/// Reads the app's windows as a scene of boxes, colors and text, without taking a picture of the screen.
/// Positions are relative to the parent node, and a scroll view keeps its own offset.
@interface CountlySessionReplayRecorder : NSObject

/// What is hidden of the texts of every screen.
@property (nonatomic) CLYSRHides hidesEverywhere;

/// Where a part of a text shows, it is the end, not the start.
@property (nonatomic) BOOL showsEnd;

/// What the project hides on the screen shown now.
@property (nonatomic) CLYSRHides hides;

/// What is hidden of the texts of the screen shown now, by the project or for that screen.
@property (nonatomic, readonly) CLYSRHides hidesOfTexts;

/// When a finger was last on something hidden: a menu that opens then says what it hides.
@property (nonatomic) long long hiddenTouchAt;

/// The windows read.
@property (nonatomic, readonly) NSArray<UIWindow *> *windows;

/// The same of a text the app marked as shown: what is hidden everywhere no longer is, but for what is sensitive.
@property (nonatomic, readonly) CLYSRHides hidesOfShownTexts;

/// Time spent reading the screen since the last packed chunk, in milliseconds.
@property (nonatomic, readonly) double captureMs;

/// Reads the screen now. A keyframe holds every node, any other frame only what changed since the last read.
/// Returns nil when nothing changed. Main thread only.
- (nullable NSArray *)captureFrame:(BOOL)keyframe timestamp:(long long)timestamp;

/// A whole frame that shows a screen that is not recorded: one box in its place.
- (NSArray *)hiddenFrameAt:(long long)timestamp;

/// The frames of one chunk as its data: the styles they use, once, and the frames pointing into them.
- (NSDictionary *)packChunk:(NSArray<NSArray *> *)frames;

/// Whether a view lies, in the last read frame, where a marker masks or blocks the screen. Main thread only.
- (BOOL)isViewUnderMarker:(nullable UIView *)view;

/// The node of the view in the last read scene, or of its nearest ancestor that is in it. 0 when none is.
- (NSInteger)nodeIDForView:(nullable UIView *)view;

/// Whether views of the app's windows still wait for their layout, so that the screen is not what a user gets to see
/// yet. Main thread only.
+ (BOOL)isScreenWaitingForLayout;

/// Whether one of the windows is turning with the device, half way between the two sizes of the screen. Main thread only.
+ (BOOL)isTurningAnyOf:(NSArray<UIWindow *> *)windows;

/// The same for the app's windows.
+ (BOOL)isScreenTurning;

/// Whether the app is on its way from one screen to another, when both can be seen. Main thread only.
+ (BOOL)isScreenChanging;

/// The size of the screen the windows are placed on, in points.
+ (CGSize)screenSize;

/// The text cut to at most the given length, never inside a character made of several code units, such as an emoji.
+ (NSString *)text:(NSString *)text cutTo:(NSUInteger)limit;

/// Marks a view so that its text, and the text of the views inside it, is masked in recordings, or removes the mark.
+ (void)setView:(UIView *)view masked:(BOOL)masked;
/// Marks a view so that it and the views inside it are recorded as an empty box, or removes the mark.
+ (void)setView:(UIView *)view blocked:(BOOL)blocked;
/// Marks a view so that its text, and the text of the views inside it, is shown where every text is masked, or removes
/// the mark.
+ (void)setView:(UIView *)view shown:(BOOL)shown;
/// Whether a view or one of its superviews is marked to have its text shown where every text is masked.
+ (BOOL)isViewShown:(nullable UIView *)view;
/// Whether the text of a view is hidden in recordings: it or one of its superviews is masked or blocked.
+ (BOOL)isViewMasked:(nullable UIView *)view;
/// Whether a touch may not be recorded, since where it is can tell what recordings hide: it is on the keyboard, or where
/// the window shows something masked or blocked. The point is in the window's coordinates. Main thread only.
+ (BOOL)hidesTouchAt:(CGPoint)point onView:(nullable UIView *)view inWindow:(UIWindow *)window;
/// Whether a view holds text that recordings never show: it or a view inside it is masked, blocked or a field the user
/// types in.
+ (BOOL)holdsHiddenText:(nullable UIView *)view;

@end

NS_ASSUME_NONNULL_END
#endif
