#import "CountlySessionReplayInternal.h"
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

@end

@interface CountlyServerConfig (SessionReplayTests)

// Applies behavior settings as a fetched answer does.
- (void)populateServerConfig:(NSMutableDictionary *)serverConfig withConfig:(CountlyConfig *)config NS_SWIFT_NAME(populate(_:config:));

@end
#endif
