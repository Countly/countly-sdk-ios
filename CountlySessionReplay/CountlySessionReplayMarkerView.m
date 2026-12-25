// CountlySessionReplayMarkerView.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlySessionReplayMarkerView.h"
#import "CountlySessionReplayMarkerView+Recorder.h"

#if (TARGET_OS_IOS)

/// The markers that are in a window now. Main thread only.
static NSHashTable<CountlySessionReplayMarkerView *> *s_markersInWindows = nil;

@implementation CountlySessionReplayMarkerView

/// A marker in effect that masks, takes no touches and is hidden from accessibility.
- (instancetype)initWithFrame:(CGRect)frame
{
    if (self = [super initWithFrame:frame])
        [self setUpMarker];

    return self;
}

/// A marker from a storyboard or a nib, set up like one made in code.
- (instancetype)initWithCoder:(NSCoder *)coder
{
    if (self = [super initWithCoder:coder])
        [self setUpMarker];

    return self;
}

/// Makes the view a marker in effect that masks, invisible, taking no touches and hidden from accessibility.
- (void)setUpMarker
{
    _mode = CountlySessionReplayMarkerModeMask;
    _active = YES;
    self.userInteractionEnabled = NO;
    self.backgroundColor = UIColor.clearColor;
    self.opaque = NO;
    self.isAccessibilityElement = NO;
    self.accessibilityElementsHidden = YES;
}

/// Keeps the list of the markers in a window, the ones the recorder looks for.
- (void)didMoveToWindow
{
    [super didMoveToWindow];

    if (!s_markersInWindows)
        s_markersInWindows = [NSHashTable weakObjectsHashTable];

    if (self.window)
        [s_markersInWindows addObject:self];
    else
        [s_markersInWindows removeObject:self];
}

+ (NSArray<CountlySessionReplayMarkerView *> *)markersInWindows
{
    return s_markersInWindows.allObjects ?: @[];
}

@end

#endif
