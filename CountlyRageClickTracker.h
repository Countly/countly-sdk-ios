// CountlyRageClickTracker.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>
#import "Resettable.h"

#if (TARGET_OS_IOS)
#import <UIKit/UIKit.h>

/**
 * Finds rage clicks, 4 taps on one spot of the screen within a second, and records each as a "[CLY]_action" event of the type
 * "rage_click". It follows the touches the app gets and changes none. It tells Session Replay of them, and of the taps it asks for.
 */
@interface CountlyRageClickTracker : NSObject <Resettable>

+ (instancetype)sharedInstance;

/// Starts to look for rage clicks among the touches the app gets.
- (void)startRageClickTracking;

/// Starts to follow the touches the app gets for Session Replay. Taps and rage clicks are looked for while it asks for them.
- (void)startFollowingTouches;

/**
 * Follows one event to find the taps: one finger that goes down and up in one place before it is a long press.
 * @param event The event, before the app handles it
 */
- (void)followEvent:(UIEvent *)event;

@end
#endif
