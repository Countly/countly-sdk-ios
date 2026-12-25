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
    /// Its @c text is recorded there, in place of the placeholders of the texts the recorder can not read, such as
    /// SwiftUI texts. Masking still applies to it.
    CountlySessionReplayMarkerModeText = 2,
};

#if (TARGET_OS_IOS)
/**
 * This is an experimental feature and it can have breaking changes.
 * An invisible view that masks or blocks, in recordings, the part of the screen it covers, or records there a text the
 * app gives. The SwiftUI modifiers @c countlyMask(), @c countlyBlock() and @c countlyText(_:) lay one over their
 * content. A UIKit app can lay one over content that is not a single view; for a single view, @c maskView: and
 * @c blockView: of @c CountlySessionReplay are enough.
 * It takes no touches and is hidden from accessibility.
 */
@interface CountlySessionReplayMarkerView : UIView

/// What the marker does to the part of the screen it covers. Mask by default.
@property (nonatomic) CountlySessionReplayMarkerMode mode;

/// Whether the marker is in effect. YES by default.
@property (nonatomic, getter=isActive) BOOL active;

/// The text a text marker records where it is: what the content it covers says, since the recorder can not read a
/// SwiftUI text. Pass only text that may leave the device. Nil by default, which records nothing.
@property (nonatomic, copy, nullable) NSString *text;

/// Whether the text of a text marker is recorded also where every text is masked. A mask, a block and the screens the SDK
/// behavior settings name still hide it. NO by default.
@property (nonatomic) BOOL showsText;

@end
#endif

NS_ASSUME_NONNULL_END
