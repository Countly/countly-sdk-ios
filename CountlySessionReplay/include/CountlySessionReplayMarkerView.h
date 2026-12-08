// CountlySessionReplayMarkerView.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>
#if (TARGET_OS_IOS)
#import <UIKit/UIKit.h>
#endif

NS_ASSUME_NONNULL_BEGIN

/// What a marker does, in recordings, to the part of the screen it covers.
typedef NS_ENUM(NSInteger, CountlySessionReplayMarkerMode)
{
    /// The texts there become placeholders.
    CountlySessionReplayMarkerModeMask = 0,
    /// It becomes an empty box, and nothing there is recorded.
    CountlySessionReplayMarkerModeBlock = 1,
};

#if (TARGET_OS_IOS)
/**
 * This is an experimental feature and it can have breaking changes.
 * An invisible view that masks or blocks, in recordings, the part of the screen it covers. The SwiftUI modifiers
 * @c countlyMask() and @c countlyBlock() lay one over their content. A UIKit app can lay one over content that is not
 * a single view; for a single view, @c maskView: and @c blockView: of @c CountlySessionReplay are enough.
 * It takes no touches and is hidden from accessibility.
 */
@interface CountlySessionReplayMarkerView : UIView

/// What the marker does to the part of the screen it covers. Mask by default.
@property (nonatomic) CountlySessionReplayMarkerMode mode;

/// Whether the marker is in effect. YES by default.
@property (nonatomic, getter=isActive) BOOL active;

@end
#endif

NS_ASSUME_NONNULL_END
