#import "CountlySessionReplayInternal.h"
#import "CountlySessionReplayRecorder.h"
#import "CountlyServerConfig.h"

#if (TARGET_OS_IOS)
#import <UIKit/UIKit.h>

@class CountlyConfig;

@interface CountlySessionReplayInternal (Tests)

// Closes the current chunk now, as the keyframe timer does.
- (void)seal;

// The name of the screen as a recording carries it.
- (NSString *)recordedViewName;

// Records a tap as the touch handling does when a finger lifts.
- (void)recordTapAt:(CGPoint)point onView:(UIView *)view at:(long long)timestamp NS_SWIFT_NAME(recordTap(point:view:timestamp:));

// Follows a touch event of a window.
- (void)handleTouchEvent:(UIEvent *)event inWindow:(UIWindow *)window NS_SWIFT_NAME(handleTouch(_:in:));

// The screens the server names as ones to hide more of, and what they hide.
+ (NSArray<NSDictionary *> *)hiddenScreensOf:(id)value NS_SWIFT_NAME(hiddenScreens(of:));
+ (CLYSRHides)rules:(NSArray<NSDictionary *> *)rules hideOnScreenNamed:(NSArray<NSString *> *)names;
+ (BOOL)rules:(NSArray<NSDictionary *> *)rules hideAsMuchAs:(NSArray<NSDictionary *> *)others;

@end

@interface CountlyServerConfig (SessionReplayTests)

// Applies behavior settings as a fetched answer does.
- (void)populateServerConfig:(NSMutableDictionary *)serverConfig withConfig:(CountlyConfig *)config NS_SWIFT_NAME(populate(_:config:));

@end
#endif
