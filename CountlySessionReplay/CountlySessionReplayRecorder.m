// CountlySessionReplayRecorder.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyCommon.h"
#import "CountlySessionReplayRecorder.h"
#import "CountlySessionReplaySensitiveTexts.h"
#import "CountlySessionReplayMarkerView+Recorder.h"

#if (TARGET_OS_IOS)

NSString* const kCountlySRFormat = @"cly-wire/2";
NSString* const kCountlySRRecorderName = @"countly-wire-ios";
NSString* const kCountlySRRecorderVersion = @"0.1.0";

typedef NS_ENUM(NSInteger, CLYSRKind)
{
    CLYSRKindSurface = 0,
    CLYSRKindText = 1,
    CLYSRKindButton = 2,
    CLYSRKindField = 3,
    CLYSRKindImage = 4,
    CLYSRKindMedia = 5,
    CLYSRKindBlocked = 6,
    CLYSRKindFrame = 7,
    CLYSRKindScroll = 8,
};

// what the markers do to something read at a place on the screen
typedef NS_ENUM(NSInteger, CLYSRMarkerEffect)
{
    CLYSRMarkerEffectNone = 0,
    CLYSRMarkerEffectMask,
    CLYSRMarkerEffectBlock,
};

// what SwiftUI drew into a layer of its own, which can not be read, only where it is
typedef NS_ENUM(NSInteger, CLYSRDrawnContent)
{
    CLYSRDrawnContentNone = 0,
    CLYSRDrawnContentText,
    CLYSRDrawnContentImage,
    CLYSRDrawnContentCanvas,
};

typedef NS_OPTIONS(NSInteger, CLYSRFlag)
{
    CLYSRFlagMasked = 2,
    CLYSRFlagField = 4,
    CLYSRFlagChecked = 8,
    CLYSRFlagClip = 16,
    CLYSRFlagKeyboard = 32,
    /// The box stands for a whole screen the project does not record.
    CLYSRFlagHiddenScreen = 2048,
    // only the start or the end of the text shows
    CLYSRFlagPart = 8192,
};

static const NSUInteger kCountlySRMaxNodes = 1500;
static const NSUInteger kCountlySRMaxText = 300;
static const NSUInteger kCountlySRMaxWordsLength = 64;
static const NSUInteger kCountlySRMaxGradientStops = 12;
static const NSUInteger kCountlySRMaxSiblingsCompared = 200;
// a field that holds a secret is recorded with this many placeholders whatever its length, so a length never tells
static const NSUInteger kCountlySRSecretMaskLength = 8;
// a hidden box up to this size that grows, shrinks or moves this little is one that is pressed
static const NSInteger kCountlySRPressedSize = 200;
static const double kCountlySRPressedScale = 0.25;
static const double kCountlySRPressedShift = 4;
// a code that is typed has this many characters, and a field nobody sees is this small or see-through
static const NSUInteger kCountlySRLeastCode = 4;
static const NSUInteger kCountlySRLongestCode = 12;
static const CGFloat kCountlySRUnseenSize = 2;
static const long long kCountlySRMenuOpensMs = 1000;
static const CGFloat kCountlySRUnseenAlpha = 0.05;
// where a node's opacity is in its style
static const NSUInteger kCountlySRStyleOpacity = 8;
// views this far outside the visible area are still read, so a scroll does not uncover blanks between two reads
static const CGFloat kCountlySRCullBand = 100.0;

static const char kCountlySRMaskedKey;
static const char kCountlySRBlockedKey;
static const char kCountlySRShownKey;
static const char kCountlySRSelectionKey;
static const char kCountlySRContentKey;
static const char kCountlySRTextPlaceKey;
static const char kCountlySRDrawnTextKey;
static const char kCountlySRPictureShapeKey;
static const char kCountlySRPictureBorderKey;
static const char kCountlySRParagraphKey;
// a line thinner than a pixel is still drawn as one, down to this
static const CGFloat kCountlySRThinnestLine = 0.2;
// how much of its color such a line keeps at the least, as it is drawn thicker than it is
static const CGFloat kCountlySRFaintestLine = 0.4;
// a slider's knob is at least this high, unlike its track, in points
static const CGFloat kCountlySRSmallestKnob = 16;
static NSString* const kCountlySRKnobShadow = @"0px 1px 4px rgba(0, 0, 0, 0.25)";
// an image up to this size, in points, is a color to stretch and not a picture
static const CGFloat kCountlySRLargestFillImage = 4.0;
// an image to stretch with a side longer than this, in pixels, is not looked through for its shape
static const size_t kCountlySRLargestShapeImage = 1024;
// a picture in a layer with a side longer than this, in pixels, is not looked through for what it covers
static const size_t kCountlySRLargestCoveredImage = 2048;
// a label with a side longer than this, in points, is not drawn to find its text
static const size_t kCountlySRLargestDrawnLabel = 1024;
// a free shape up to this size, in points, is an icon
static const CGFloat kCountlySRLargestIcon = 48.0;
// one up to this size can be an icon as well, when nothing else is known to draw it
static const CGFloat kCountlySRLargestDrawing = 128.0;
// a picture is looked through for its shape in this many steps across and down
static const size_t kCountlySRShapeSteps = 64;
// a text narrower than this share of its height is only a space
static const CGFloat kCountlySRNarrowestText = 0.2;
// a text about as wide as it is high is a symbol from this height on, in points
static const CGFloat kCountlySRSmallestSymbol = 30.0;
static const CGFloat kCountlySRLargestSymbol = 64.0;
// a line of a text is about this high, in points, at the usual text size, and a text this many times as high has several
static const CGFloat kCountlySRUsualLine = 21.0;
static const CGFloat kCountlySRLowestLines = 2.19;
// the share of a line that is free over its letters, and under them
static const CGFloat kCountlySRLineMargin = 0.15;
// a text blurred from this far on, in points, is one the app hides
static const CGFloat kCountlySRUnreadableBlur = 3.0;
// a part of a circle is looked for in this many directions
static const NSUInteger kCountlySRSectorSteps = 120;

// positions of a node's fields
static const NSUInteger kCountlySRNodeID = 0;
static const NSUInteger kCountlySRNodeParent = 1;
static const NSUInteger kCountlySRNodeStyle = 7;

/// The place of a pixel in the bytes of a picture, given how deep it is from an edge that is level or upright, and where along it.
static NSInteger CountlySRPixelIndex(NSInteger across, BOOL isLevel, NSInteger deep, NSInteger along)
{
    return isLevel ? deep * across + along : along * across + deep;
}

/// A color as the player reads it, or an empty string for no color and for one that can not be read.
static NSString* CountlySRColor(UIColor *color, UITraitCollection *traits, CGFloat alphaScale)
{
    if (!color)
        return @"";

    UIColor* resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat red = 0, green = 0, blue = 0, alpha = 0;
    if (![resolved getRed:&red green:&green blue:&blue alpha:&alpha])
        return @"";

    alpha *= alphaScale;
    if (alpha <= 0.001)
        return @"";

    int r = (int)lround(MAX(0.0, MIN(1.0, red)) * 255);
    int g = (int)lround(MAX(0.0, MIN(1.0, green)) * 255);
    int b = (int)lround(MAX(0.0, MIN(1.0, blue)) * 255);
    if (alpha >= 0.999)
        return [NSString stringWithFormat:@"rgb(%d, %d, %d)", r, g, b];

    return [NSString stringWithFormat:@"rgba(%d, %d, %d, %.2f)", r, g, b, alpha];
}

static NSString* CountlySRPixels(CGFloat value)
{
    return [NSString stringWithFormat:@"%gpx", round(value * 100) / 100];
}

/// How round the corners of a layer are. Corners as round as the layer allows, as of a capsule, have no number of their own.
static CGFloat CountlySRCornerRadius(CALayer *layer)
{
    CGFloat radius = layer.cornerRadius;
    return isfinite(radius) ? radius : MIN(layer.bounds.size.width, layer.bounds.size.height) / 2;
}

/// A radius as the player reads it, only for the corners of the layer that are round.
static NSString* CountlySRRadius(CGFloat radius, CALayer *layer)
{
    if (radius <= 0)
        return @"";

    CACornerMask all = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner | kCALayerMinXMaxYCorner;
    CACornerMask corners = layer.maskedCorners & all;
    NSString* round = CountlySRPixels(radius);
    if (corners == all || layer.cornerRadius <= 0)
        return round;

    return [NSString stringWithFormat:@"%@ %@ %@ %@", corners & kCALayerMinXMinYCorner ? round : @"0px", corners & kCALayerMaxXMinYCorner ? round : @"0px",
        corners & kCALayerMaxXMaxYCorner ? round : @"0px", corners & kCALayerMinXMaxYCorner ? round : @"0px"];
}

/// The border that stands for an image that is only a frame.
static NSString* const CountlySRHollowBorder = @"1px solid rgba(128, 128, 128, 0.40)";

/// How much of its color a box keeps: one thinner than a pixel of the player is drawn as thick as one, and would stand out.
static CGFloat CountlySRLineStrength(CGSize size, CGSize scale)
{
    CGFloat thickness = MIN(size.width * scale.width, size.height * scale.height);
    return thickness >= 0.95 ? 1 : MAX(kCountlySRFaintestLine, thickness);
}

/// How high each line of a text SwiftUI drew is taken to be, which only the height of all its lines tells.
static CGFloat CountlySRDrawnLine(CGFloat height, CGFloat usual)
{
    return height < usual * kCountlySRLowestLines ? height : height / round(height / usual);
}

/// The fill of the box in the place of a text SwiftUI drew: a bar for each of its lines.
static NSString* CountlySRDrawnLines(NSString *color, CGFloat height, CGFloat usual, CGFloat scale)
{
    if (height < usual * kCountlySRLowestLines || !color.length)
        return color;

    CGFloat line = CountlySRDrawnLine(height, usual) * scale;
    NSString* bar = CountlySRPixels(line * (1 - 2 * kCountlySRLineMargin));
    return [NSString stringWithFormat:@"repeating-linear-gradient(180deg, %@ 0px %@, rgba(0, 0, 0, 0) %@ %@)", color, bar, bar, CountlySRPixels(line)];
}

/// A layer's border as the player reads it, or an empty string when it has none.
static NSString* CountlySRBorder(CALayer *layer)
{
    if (layer.borderWidth <= 0 || !layer.borderColor)
        return @"";

    NSString* borderColor = CountlySRColor([UIColor colorWithCGColor:layer.borderColor], nil, layer.borderWidth >= 0.95 ? 1 : MAX(kCountlySRFaintestLine, layer.borderWidth));
    return borderColor.length ? [NSString stringWithFormat:@"%@ solid %@", CountlySRPixels(layer.borderWidth), borderColor] : @"";
}

/// How much a layer's transform scales what is inside it. A turned layer counts as not scaled.
static CGSize CountlySRScale(CALayer *layer)
{
    CATransform3D transform = layer.transform;
    if (CATransform3DIsIdentity(transform) || fabs(transform.m12) > 0.001 || fabs(transform.m21) > 0.001)
        return CGSizeMake(1, 1);

    return CGSizeMake(fabs(transform.m11), fabs(transform.m22));
}

/// A place in a scaled view as the same place in the views inside it.
static CGRect CountlySRRectInside(CGRect rect, CGRect frame, CGRect bounds, CGSize scale)
{
    return CGRectMake((rect.origin.x - frame.origin.x) / scale.width + bounds.origin.x, (rect.origin.y - frame.origin.y) / scale.height + bounds.origin.y,
        rect.size.width / scale.width, rect.size.height / scale.height);
}

/// A layer's shadow as the player reads it, or an empty string when it has none.
static NSString* CountlySRShadow(CALayer *layer)
{
    // a layer that clips clips its shadow too
    if (layer.shadowOpacity <= 0 || !layer.shadowColor || layer.masksToBounds)
        return @"";

    NSString* shadowColor = CountlySRColor([UIColor colorWithCGColor:layer.shadowColor], nil, layer.shadowOpacity);
    if (!shadowColor.length)
        return @"";

    return [NSString stringWithFormat:@"%@ %@ %@ %@", CountlySRPixels(layer.shadowOffset.width), CountlySRPixels(layer.shadowOffset.height), CountlySRPixels(layer.shadowRadius), shadowColor];
}

@interface CountlySessionReplayRecorder ()
@property (nonatomic) double captureMs;
/// The windows to read instead of the app's own, for a caller that has no scene.
@property (nonatomic, copy) NSArray<UIWindow *> *windowsOverride;
@end

@implementation CountlySessionReplayRecorder
{
    NSMapTable<id, NSNumber *> *_ids;
    NSInteger _nextID;
    NSDictionary<NSNumber *, NSArray *> *_lastScene;
    NSArray<NSNumber *> *_lastOrder;
    /// The nodes in the order a player draws them in: as the last whole scene had them, with nodes sent since drawn last.
    NSArray<NSNumber *> *_shownOrder;
    NSMutableDictionary<Class, NSNumber *> *_specialKinds;
    NSArray<Class> *_mediaViewClasses;
    NSArray<Class> *_mediaLayerClasses;
    // views read as one picture whatever is inside them
    NSArray<Class> *_pictureViewClasses;
    NSRegularExpression *_visibleCharacters;
    NSObject *_keyboardKey;
    NSObject *_hiddenScreenKey;
    CountlySessionReplaySensitiveTexts *_sensitiveTexts;
    CGRect _keyboardFrame;
    // above zero while the views of a control drawn from pictures are read
    NSUInteger _pictureControlDepth;
    NSMutableDictionary<Class, NSNumber *> *_drawnContents;
    NSMutableDictionary<Class, NSNumber *> *_hostingClasses;
    // whether views of a class are only the mask of others
    NSMutableDictionary<Class, NSNumber *> *_maskClasses;
    // above zero while what a SwiftUI hosting view holds is read
    NSUInteger _hostingDepth;
    // the window being read, and the places on the screen the markers in effect mask, block or give a text for
    __weak UIWindow *_readWindow;
    NSArray<NSValue *> *_maskRects;
    NSArray<NSValue *> *_blockRects;
    NSArray<NSValue *> *_textRects;
    // the font each text marker's text fits its box in, since the same texts are read at every capture
    NSCache<NSString *, UIFont *> *_fittedFonts;
    NSArray<NSValue *> *_visibleBlockRects;
    NSArray<CountlySessionReplayMarkerView *> *_blockMarkers;
    BOOL _hasMarkerNotLaidOut;
    // what is hidden of the texts where the view being read is
    CLYSRHides _hidesHere;
    // how far outside the clip what is being read is still read
    CGSize _cullBand;
    // how much the views above the one being read scale it
    CGSize _scale;
    // the size of the node that holds the views being read, as it is and as the player gets it
    CGSize _holderSize;
    CGSize _holderPixels;
    // above zero while what is inside a vibrancy effect is read
    NSUInteger _vibrancyDepth;
    // above zero while what is inside a slider is read
    NSUInteger _pictureKnobDepth;
    // above zero while what is inside a control that draws its pictures in its tint is read
    NSUInteger _tintingDepth;
    // how high a line of a text SwiftUI drew is taken to be
    CGFloat _usualLine;
    // whether an image has nothing in its middle
    NSMapTable<UIImage *, NSNumber *> *_hollowImages;
    // the window under all others, which is black where the app paints nothing
    __weak UIWindow *_lowestWindow;
    Class _alertActionClass;
    // whether labels of a class choose where in themselves they draw their text
    NSMutableDictionary<Class, NSNumber *> *_placingLabels;
    // whether views of a class draw themselves
    NSMutableDictionary<Class, NSNumber *> *_drawingClasses;
    // the color of the images that only fill a place with one, and null for the pictures
    NSMapTable<UIImage *, id> *_imageFills;
    // the view of a React Native text, which draws the text itself
    Class _paragraphClass;
    // the nodes of the scene being read that are in something masked or blocked
    NSMutableSet<NSNumber *> *_hiddenNodes;
    NSSet<NSNumber *> *_hiddenNodesBefore;
    // the fields that were typed in: one nobody sees, or one for a one-time code, can have what it holds shown in cells
    NSHashTable<UITextField *> *_typedFields;
    // the views right in a window that were seen, and those of them that are menus of something hidden
    NSHashTable<UIView *> *_overlays;
    NSHashTable<UIView *> *_menusOfHidden;
    // the views of the app's own that were typed in
    NSHashTable<UIView *> *_typedViews;
}

- (instancetype)init
{
    if (self = [super init])
    {
        _ids = [NSMapTable weakToStrongObjectsMapTable];
        _nextID = 1;
        _specialKinds = NSMutableDictionary.new;
        _drawnContents = NSMutableDictionary.new;
        _hostingClasses = NSMutableDictionary.new;
        _maskClasses = NSMutableDictionary.new;
        _fittedFonts = NSCache.new;
        _fittedFonts.countLimit = 256;
        _scale = CGSizeMake(1, 1);
        _drawingClasses = NSMutableDictionary.new;
        _alertActionClass = NSClassFromString(@"_UIAlertControllerActionView");
        _placingLabels = NSMutableDictionary.new;
        _paragraphClass = NSClassFromString(@"RCTParagraphComponentView");
        _imageFills = [NSMapTable weakToStrongObjectsMapTable];
        _hollowImages = [NSMapTable weakToStrongObjectsMapTable];
        _mediaViewClasses = [self existingClasses:@[@"SCNView", @"SKView", @"ARSCNView", @"ARSKView", @"GLKView", @"MTKView"]];
        _pictureViewClasses = [self existingClasses:@[@"MKMapView", @"PKCanvasView"]];
        _mediaLayerClasses = [self existingClasses:@[@"CAMetalLayer", @"CAEAGLLayer", @"AVPlayerLayer", @"AVCaptureVideoPreviewLayer", @"AVSampleBufferDisplayLayer"]];
        _visibleCharacters = [NSRegularExpression regularExpressionWithPattern:@"\\S" options:0 error:nil];
        _hiddenNodes = NSMutableSet.new;
        _typedFields = NSHashTable.weakObjectsHashTable;
        _typedViews = NSHashTable.weakObjectsHashTable;
        _overlays = NSHashTable.weakObjectsHashTable;
        _menusOfHidden = NSHashTable.weakObjectsHashTable;
        _keyboardKey = NSObject.new;
        _hiddenScreenKey = NSObject.new;
        _sensitiveTexts = CountlySessionReplaySensitiveTexts.new;
        _keyboardFrame = CGRectZero;

        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardWillChangeFrame:) name:UIKeyboardWillChangeFrameNotification object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(textDidChange:) name:UITextFieldTextDidChangeNotification object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(textDidChange:) name:UITextFieldTextDidBeginEditingNotification object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardDidHide:) name:UIKeyboardDidHideNotification object:nil];
    }

    return self;
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

/// The classes of these names that the app has, so a framework the app does not link costs nothing.
- (NSArray<Class> *)existingClasses:(NSArray<NSString *> *)names
{
    NSMutableArray<Class>* classes = NSMutableArray.new;
    for (NSString* name in names)
    {
        Class existing = NSClassFromString(name);
        if (existing)
            [classes addObject:existing];
    }

    return classes.copy;
}

/// Keeps where the keyboard is, to draw it as a box.
- (void)keyboardWillChangeFrame:(NSNotification *)notification
{
    _keyboardFrame = [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
}

/// Forgets the keyboard once it is hidden.
- (void)keyboardDidHide:(NSNotification *)notification
{
    _keyboardFrame = CGRectZero;
}

#pragma mark - Marking views

+ (void)setView:(UIView *)view masked:(BOOL)masked
{
    objc_setAssociatedObject(view, &kCountlySRMaskedKey, masked ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

+ (void)setView:(UIView *)view blocked:(BOOL)blocked
{
    objc_setAssociatedObject(view, &kCountlySRBlockedKey, blocked ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

+ (void)setView:(UIView *)view shown:(BOOL)shown
{
    objc_setAssociatedObject(view, &kCountlySRShownKey, shown ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

+ (BOOL)isViewMasked:(UIView *)view
{
    for (UIView* current = view; current; current = current.superview)
    {
        if (objc_getAssociatedObject(current, &kCountlySRMaskedKey) || objc_getAssociatedObject(current, &kCountlySRBlockedKey))
            return YES;
    }

    return NO;
}

/// What a view is at a place of its window.
typedef NS_ENUM(NSInteger, CLYSRPlace)
{
    /// Nothing is hidden there, and what lies under the view can be touched.
    CLYSRPlaceOpen = 0,
    /// Nothing is hidden there, and the view is the one that is touched.
    CLYSRPlaceTouched,
    /// It is masked or blocked there.
    CLYSRPlaceHidden,
};

/// What a view and the views inside it are at a place of their window, the topmost first.
+ (CLYSRPlace)placeOf:(CGPoint)point inView:(UIView *)view touched:(UIView *)touched
{
    if (view.isHidden || view.alpha < 0.01)
        return CLYSRPlaceOpen;

    BOOL isInside = CGRectContainsPoint(view.bounds, [view convertPoint:point fromView:nil]);
    if (!isInside && view.clipsToBounds)
        return CLYSRPlaceOpen;

    if (isInside)
    {
        CountlySessionReplayMarkerView* marker = [view isKindOfClass:CountlySessionReplayMarkerView.class] ? (CountlySessionReplayMarkerView *)view : nil;
        if ((marker.isActive && marker.mode != CountlySessionReplayMarkerModeText) || objc_getAssociatedObject(view, &kCountlySRMaskedKey) || objc_getAssociatedObject(view, &kCountlySRBlockedKey))
            return CLYSRPlaceHidden;
    }

    for (UIView* subview in view.subviews.reverseObjectEnumerator)
    {
        CLYSRPlace place = [self placeOf:point inView:subview touched:touched];
        if (place != CLYSRPlaceOpen)
            return place;
    }

    return view == touched ? CLYSRPlaceTouched : CLYSRPlaceOpen;
}

+ (BOOL)hidesTouchAt:(CGPoint)point onView:(UIView *)view inWindow:(UIWindow *)window
{
    return [self isKeyboardWindow:window] || [self isViewMasked:view] || [self placeOf:point inView:window touched:view] == CLYSRPlaceHidden;
}

/// Whether a window is one of the system's own, which hold the keyboard.
+ (BOOL)isKeyboardWindow:(UIWindow *)window
{
    NSString* className = NSStringFromClass(window.class);
    return [className hasPrefix:@"UIRemoteKeyboard"] || [className hasPrefix:@"UITextEffects"];
}

/// The windows of the scenes the user can see.
+ (NSArray<UIWindow *> *)appWindows
{
    NSMutableArray<UIWindow *>* windows = NSMutableArray.new;
    for (UIScene* windowScene in UIApplication.sharedApplication.connectedScenes.allObjects)
    {
        if (![windowScene isKindOfClass:UIWindowScene.class])
            continue;

        if (windowScene.activationState == UISceneActivationStateBackground || windowScene.activationState == UISceneActivationStateUnattached)
            continue;

        [windows addObjectsFromArray:((UIWindowScene *)windowScene).windows];
    }

    return windows;
}

- (NSArray<UIWindow *> *)windows
{
    return self.windowsOverride ?: [CountlySessionReplayRecorder appWindows];
}

+ (BOOL)isScreenWaitingForLayout
{
    return [self isLayoutPendingInViews:[self appWindows]];
}

+ (BOOL)isScreenTurning
{
    return [self isTurningAnyOf:[self appWindows]];
}

+ (BOOL)isScreenChanging
{
    UIViewController* top = CountlyCommon.sharedInstance.topViewController;
    return top.transitionCoordinator != nil || top.navigationController.transitionCoordinator != nil;
}

+ (BOOL)isTurningAnyOf:(NSArray<UIWindow *> *)windows
{
    for (UIWindow* window in windows)
    {
        CALayer* shown = window.layer.animationKeys.count ? window.layer.presentationLayer : nil;
        CGSize now = shown.bounds.size, end = window.layer.bounds.size;
        // a turn makes the window wider and lower, or the other way around
        if (shown && !window.isHidden && (now.width - end.width) * (now.height - end.height) < -1)
            return YES;
    }

    return NO;
}

/// Whether one of the views, or a view inside them, waits for its layout. Hidden ones do not count.
+ (BOOL)isLayoutPendingInViews:(NSArray<UIView *> *)views
{
    NSMutableArray<UIView *>* pending = views.mutableCopy;
    for (NSUInteger visited = 0; pending.count && visited < kCountlySRMaxNodes; visited++)
    {
        UIView* view = pending.lastObject;
        [pending removeLastObject];
        if (view.isHidden)
            continue;

        if (view.layer.needsLayout)
            return YES;

        [pending addObjectsFromArray:view.subviews];
    }

    return NO;
}

+ (CGSize)screenSize
{
    return [CountlyCommon screenBounds].size;
}

+ (NSString *)text:(NSString *)text cutTo:(NSUInteger)limit
{
    if (text.length <= limit)
        return text;

    // a lone half of a surrogate pair would make the whole chunk impossible to serialize
    NSRange boundary = [text rangeOfComposedCharacterSequenceAtIndex:limit];
    return [text substringToIndex:boundary.location];
}

#pragma mark - Reading the screen

- (CLYSRHides)hidesOfTexts
{
    return MAX(self.hidesEverywhere, self.hides);
}

- (CLYSRHides)hidesOfShownTexts
{
    return MAX(MIN(self.hidesEverywhere, CLYSRHidesSensitive), self.hides);
}

- (NSArray *)captureFrame:(BOOL)keyframe timestamp:(long long)timestamp
{
    CFTimeInterval started = CACurrentMediaTime();

    NSMutableArray<NSArray *>* scene = NSMutableArray.new;
    _hiddenNodesBefore = _hiddenNodes;
    _hiddenNodes = NSMutableSet.new;
    if (self.hides == CLYSRHidesAll)
    {
        [scene addObject:[self hiddenScreenNode]];
    }
    else
    {
        [_sensitiveTexts begin];
        [self readWindowsInto:scene];
        [self hideCodeCellsIn:scene];
        if (self.hidesOfTexts != CLYSRHidesNothing)
            [_sensitiveTexts hideInScene:scene longestText:kCountlySRMaxText showsEnd:self.showsEnd];

        [self holdLooksOf:scene];
    }

    NSMutableDictionary<NSNumber *, NSArray *>* current = [NSMutableDictionary dictionaryWithCapacity:scene.count];
    NSMutableArray<NSNumber *>* order = [NSMutableArray arrayWithCapacity:scene.count];
    for (NSArray* node in scene)
    {
        current[node[kCountlySRNodeID]] = node;
        [order addObject:node[kCountlySRNodeID]];
    }

    NSArray* upserts = scene;
    NSArray* removes = @[];
    if (!_lastScene)
        keyframe = YES;

    if (!keyframe)
    {
        NSMutableArray<NSNumber *>* gone = NSMutableArray.new;
        for (NSNumber* nodeID in _lastOrder)
        {
            if (current[nodeID])
                continue;

            // a removal takes the nodes under it along, so only the topmost one is listed
            NSNumber* parent = _lastScene[nodeID][kCountlySRNodeParent];
            if (_lastScene[parent] && !current[parent])
                continue;

            [gone addObject:nodeID];
        }

        NSMutableArray<NSArray *>* changed = NSMutableArray.new;
        for (NSArray* node in scene)
        {
            NSArray* before = _lastScene[node[kCountlySRNodeID]];
            if (!before || ![before isEqualToArray:node] || (gone.count && [self wasUnderRemovedNode:before current:current]))
                [changed addObject:node];
        }

        upserts = changed;
        removes = gone;

        // what changed does not say where a node is among the nodes beside it, so a player draws a node that is new
        // over them; the nodes that are to be drawn over it are sent again, which draws them last
        // the same nodes in the same order are drawn as they were
        BOOL sameOrder = [order isEqualToArray:_lastOrder];
        NSArray<NSNumber *>* shown = sameOrder ? _shownOrder : [self orderShownAfterRemoving:gone.count > 0 current:current order:order];
        NSMutableArray<NSNumber *>* again = NSMutableArray.new;
        NSSet<NSNumber *>* redrawn = sameOrder ? nil : [self nodesToDrawAgainFor:shown order:order current:current roots:again];
        if (redrawn.count)
        {
            NSMutableArray<NSArray *>* withRedrawn = NSMutableArray.new;
            NSMutableArray<NSNumber *>* kept = NSMutableArray.new;
            NSMutableArray<NSNumber *>* last = NSMutableArray.new;
            NSMutableSet<NSNumber *>* changedIDs = [NSMutableSet setWithCapacity:changed.count];
            for (NSArray* node in changed)
                [changedIDs addObject:node[kCountlySRNodeID]];

            NSMutableSet<NSNumber *>* keptIDs = NSMutableSet.new;
            for (NSNumber* nodeID in shown)
            {
                if (![redrawn containsObject:nodeID] && _lastScene[nodeID] && !(gone.count && [self wasUnderRemovedNode:_lastScene[nodeID] current:current]))
                {
                    [kept addObject:nodeID];
                    [keptIDs addObject:nodeID];
                }
            }

            for (NSArray* node in scene)
            {
                NSNumber* nodeID = node[kCountlySRNodeID];
                if ([redrawn containsObject:nodeID] || [changedIDs containsObject:nodeID])
                    [withRedrawn addObject:node];

                if (![keptIDs containsObject:nodeID])
                    [last addObject:nodeID];
            }

            for (NSNumber* nodeID in again)
            {
                if (_lastScene[nodeID])
                    [gone addObject:nodeID];
            }

            upserts = withRedrawn;
            shown = [kept arrayByAddingObjectsFromArray:last];
        }

        _shownOrder = shown;
    }

    if (keyframe)
        _shownOrder = order;

    _lastScene = current;
    _lastOrder = order;
    self.captureMs += (CACurrentMediaTime() - started) * 1000;

    if (!keyframe && !upserts.count && !removes.count)
        return nil;

    CGSize screen = [CountlySessionReplayRecorder screenSize];
    return @[@(timestamp), @(keyframe ? 1 : 0), @(lround(screen.width)), @(lround(screen.height)), upserts, removes];
}

/// A screen that is not recorded, as one box.
- (NSArray *)hiddenScreenNode
{
    CGSize screen = [CountlySessionReplayRecorder screenSize];
    NSArray* style = @[@"", @"", @"", @"", @"", @"", @"", @"", @"1", @"", @""];
    return @[[self nodeIDForObject:_hiddenScreenKey], @0, @(CLYSRKindBlocked), @0, @0, @(lround(screen.width)), @(lround(screen.height)), style, NSNull.null, @(CLYSRFlagHiddenScreen)];
}

- (NSArray *)hiddenFrameAt:(long long)timestamp
{
    CGSize screen = [CountlySessionReplayRecorder screenSize];
    return @[@(timestamp), @1, @(lround(screen.width)), @(lround(screen.height)), @[[self hiddenScreenNode]], @[]];
}

- (void)textDidChange:(NSNotification *)notification
{
    if ([notification.object isKindOfClass:UITextField.class])
        [_typedFields addObject:notification.object];
}

/// Whether nobody sees a field: the app shows what is typed in it another way.
+ (BOOL)isFieldUnseen:(UITextField *)field
{
    if (MIN(field.bounds.size.width, field.bounds.size.height) <= kCountlySRUnseenSize || (field.textColor && CGColorGetAlpha(field.textColor.CGColor) < kCountlySRUnseenAlpha))
        return YES;

    for (UIView* view = field; view; view = view.superview)
    {
        if (view.isHidden || view.alpha < kCountlySRUnseenAlpha)
            return YES;
    }

    return NO;
}

/// Hides the cells an app shows a typed code in, a character in each. Every text of a single character is hidden, not only
/// the code's own, as which of them is hidden would tell.
- (void)hideCodeCellsIn:(NSMutableArray<NSArray *> *)scene
{
    NSMutableSet<NSString *>* codes = NSMutableSet.new;
    for (UITextField* field in _typedFields)
    {
        NSUInteger length = field.text.length;
        BOOL isCode = [field.textContentType isEqualToString:UITextContentTypeOneTimeCode];
        if (length && length <= kCountlySRLongestCode && field.window && (isCode || [CountlySessionReplayRecorder isFieldUnseen:field]))
            [codes addObject:field.text];
    }

    NSCharacterSet* spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    for (NSUInteger index = 0; codes.count && index < scene.count; index++)
    {
        NSArray* node = scene[index];
        NSInteger flags = [node[9] integerValue];
        if (node[8] == NSNull.null || (flags & CLYSRFlagMasked))
            continue;

        NSString* text = [node[8] stringByTrimmingCharactersInSet:spaces];
        BOOL isCharacter = text.length == 1 && [NSCharacterSet.alphanumericCharacterSet characterIsMember:[text characterAtIndex:0]];
        NSString* plain = [[text componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" -"]] componentsJoinedByString:@""];
        if (!isCharacter && !(plain.length >= kCountlySRLeastCode && [codes containsObject:plain]))
            continue;

        NSMutableArray* masked = node.mutableCopy;
        masked[8] = [self maskedText:node[8]];
        masked[9] = @((flags & ~CLYSRFlagPart) | CLYSRFlagMasked);
        scene[index] = masked.copy;
    }
}

/// How far outside the clip what a view holds is still read: not at all along the pages of one that shows one page at a
/// time, as the ones beside it are ones the user has not seen.
- (CGSize)cullBandInside:(UIView *)view
{
    CGSize band = _cullBand;
    if ([view isKindOfClass:UIScrollView.class] && ((UIScrollView *)view).isPagingEnabled)
    {
        CGSize content = ((UIScrollView *)view).contentSize;
        if (content.width > view.bounds.size.width)
            band.width = -1;

        if (content.height > view.bounds.size.height)
            band.height = -1;
    }

    return band;
}

/// Whether a view is a menu or a popover that came up over the window right after a touch on something hidden.
- (BOOL)isMenuOfHidden:(UIView *)view
{
    if (![view.superview isKindOfClass:UIWindow.class])
        return NO;

    if ([_overlays containsObject:view])
        return [_menusOfHidden containsObject:view];

    [_overlays addObject:view];
    BOOL isMenu = [NSStringFromClass(view.class) containsString:@"ContextMenu"];
    for (UIView* inside in view.subviews)
        isMenu = isMenu || [NSStringFromClass(inside.class) containsString:@"Popover"];

    long long now = (long long)(NSDate.date.timeIntervalSince1970 * 1000);
    if (isMenu && now - self.hiddenTouchAt < kCountlySRMenuOpensMs)
        [_menusOfHidden addObject:view];

    return [_menusOfHidden containsObject:view];
}

/// Whether a view of the app's own was typed in, and so shows what is typed as its texts. A SwiftUI screen takes keys too,
/// for all that is in it.
- (BOOL)isTypedIn:(UIView *)view
{
    if (view.isFirstResponder && [view conformsToProtocol:@protocol(UIKeyInput)] && ![view isKindOfClass:UITextField.class] && ![view isKindOfClass:UITextView.class] && ![self isHostingView:view])
        [_typedViews addObject:view];

    return _typedViews.count && [_typedViews containsObject:view];
}

/// Keeps the look of what is masked or blocked as it was first recorded: a key that looks pressed tells what is entered.
/// Its texts, and where it is, still follow the screen.
- (void)holdLooksOf:(NSMutableArray<NSArray *> *)scene
{
    if (!_hiddenNodes.count || !_lastScene)
        return;

    NSMutableDictionary<NSNumber *, NSArray *>* current = [NSMutableDictionary dictionaryWithCapacity:scene.count];
    NSMutableArray<NSArray *>* stayed = NSMutableArray.new;
    NSMutableArray<NSArray *>* fresh = NSMutableArray.new;
    for (NSArray* node in scene)
    {
        current[node[kCountlySRNodeID]] = node;
        if ([_hiddenNodes containsObject:node[kCountlySRNodeID]])
            [_lastScene[node[kCountlySRNodeID]] ? stayed : fresh addObject:node];
    }

    NSMutableDictionary<NSNumber *, NSNumber *>* renamed = NSMutableDictionary.new;
    NSMutableSet<NSNumber *>* dropped = NSMutableSet.new;
    if (stayed.count && fresh.count)
        [self findPressesIn:fresh over:stayed current:current renamed:renamed dropped:dropped];

    for (NSUInteger index = scene.count; index-- > 0;)
    {
        NSArray* node = scene[index];
        if ([dropped containsObject:node[kCountlySRNodeID]])
        {
            [scene removeObjectAtIndex:index];
            continue;
        }

        if (renamed.count || dropped.count)
            node = [self node:node withParentKeptIn:current renamed:renamed dropped:dropped];

        NSArray* before = [_hiddenNodes containsObject:node[kCountlySRNodeID]] ? _lastScene[node[kCountlySRNodeID]] : nil;
        scene[index] = before ? [self node:node withLookOf:before] : node;
    }
}

/// Finds, among what is new in something hidden, the views made again for their other look, in the place of ones that are
/// gone, and what comes up over something small that was there, which is how that shows a press: a box, or the letter of a
/// key drawn large.
- (void)findPressesIn:(NSArray<NSArray *> *)fresh over:(NSArray<NSArray *> *)stayed current:(NSDictionary<NSNumber *, NSArray *> *)current
              renamed:(NSMutableDictionary<NSNumber *, NSNumber *> *)renamed dropped:(NSMutableSet<NSNumber *> *)dropped
{
    NSMutableArray<NSValue *>* boxes = NSMutableArray.new;
    for (NSArray* node in stayed)
        [boxes addObject:[NSValue valueWithCGRect:[self boxOfNode:_lastScene[node[kCountlySRNodeID]] in:_lastScene]]];

    NSMutableArray<NSNumber *>* gone = NSMutableArray.new;
    // (many new ones are another screen)
    for (NSNumber* nodeID in fresh.count <= stayed.count ? _hiddenNodesBefore : NSSet.new)
    {
        if (_lastScene[nodeID] && !current[nodeID])
            [gone addObject:nodeID];
    }

    for (NSArray* node in fresh)
    {
        CGRect box = [self boxOfNode:node in:current];
        for (NSNumber* nodeID in gone)
        {
            NSArray* before = _lastScene[nodeID];
            CGRect boxBefore = [self boxOfNode:before in:_lastScene];
            if ((node[8] == NSNull.null) != (before[8] == NSNull.null) || ![CountlySessionReplayRecorder isBox:box pressedFrom:boxBefore])
                continue;

            renamed[node[kCountlySRNodeID]] = nodeID;
            [_hiddenNodes addObject:nodeID];
            [boxes addObject:[NSValue valueWithCGRect:boxBefore]];
            [gone removeObject:nodeID];
            break;
        }
    }

    for (NSArray* node in fresh)
    {
        NSString* text = node[8] == NSNull.null ? nil : [node[8] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        BOOL isMark = text ? text.length == 1 : [node[2] integerValue] == CLYSRKindSurface;
        CGRect box = [self boxOfNode:node in:current];
        if (!isMark || renamed[node[kCountlySRNodeID]] || MIN(box.size.width, box.size.height) > kCountlySRPressedSize)
            continue;

        for (NSValue* value in boxes)
        {
            // over something as small as a key, or as a row of a list, by half of the smaller one or more
            CGRect other = value.CGRectValue;
            CGRect both = CGRectIntersection(box, other);
            CGFloat area = CGRectIsNull(both) ? 0 : both.size.width * both.size.height;
            if (MIN(other.size.width, other.size.height) <= kCountlySRPressedSize && area > 0 && area * 2 >= MIN(box.size.width * box.size.height, other.size.width * other.size.height))
            {
                [dropped addObject:node[kCountlySRNodeID]];
                break;
            }
        }
    }
}

/// A node under the nearest node that is recorded, in its place there, and with the ID it had.
- (NSArray *)node:(NSArray *)read withParentKeptIn:(NSDictionary<NSNumber *, NSArray *> *)current renamed:(NSDictionary<NSNumber *, NSNumber *> *)renamed dropped:(NSSet<NSNumber *> *)dropped
{
    NSMutableArray* node = read.mutableCopy;
    NSNumber* parent = read[kCountlySRNodeParent];
    while ([dropped containsObject:parent])
    {
        NSArray* around = current[parent];
        for (NSUInteger place = 3; place < 5; place++)
            node[place] = @([node[place] integerValue] + [around[place] integerValue]);

        parent = around[kCountlySRNodeParent];
    }

    node[kCountlySRNodeID] = renamed[read[kCountlySRNodeID]] ?: read[kCountlySRNodeID];
    node[kCountlySRNodeParent] = renamed[parent] ?: parent;
    return node.copy;
}

/// Where a node is on the screen, but for how far it is scrolled.
- (CGRect)boxOfNode:(NSArray *)node in:(NSDictionary<NSNumber *, NSArray *> *)nodes
{
    CGRect box = CGRectMake(0, 0, [node[5] doubleValue], [node[6] doubleValue]);
    for (NSArray* at = node; at; at = nodes[at[kCountlySRNodeParent]])
        box = CGRectOffset(box, [at[3] doubleValue], [at[4] doubleValue]);

    return box;
}

/// Whether a box changed no more than that of one that is pressed.
+ (BOOL)isBox:(CGRect)box pressedFrom:(CGRect)before
{
    CGFloat sizes[] = { box.size.width, box.size.height }, sizesBefore[] = { before.size.width, before.size.height };
    CGFloat shifts[] = { CGRectGetMidX(box) - CGRectGetMidX(before), CGRectGetMidY(box) - CGRectGetMidY(before) };
    for (NSUInteger axis = 0; axis < 2; axis++)
    {
        if (MAX(sizes[axis], sizesBefore[axis]) > kCountlySRPressedSize || fabs(sizes[axis] - sizesBefore[axis]) > sizesBefore[axis] * kCountlySRPressedScale || fabs(shifts[axis]) > kCountlySRPressedShift)
            return NO;
    }

    return YES;
}

/// A node with the kind, the style and the checked state it had, and with its box when that only changed as one that is
/// pressed does.
- (NSArray *)node:(NSArray *)node withLookOf:(NSArray *)before
{
    NSInteger kind = [node[2] integerValue], kindBefore = [before[2] integerValue];
    BOOL isOtherContent = (node[8] == NSNull.null) != (before[8] == NSNull.null);
    if (isOtherContent || (kind != kindBefore && (kind == CLYSRKindBlocked || kindBefore == CLYSRKindBlocked || kind == CLYSRKindScroll || kindBefore == CLYSRKindScroll)))
        return node;

    NSMutableArray* held = node.mutableCopy;
    held[2] = before[2];
    held[9] = @(([node[9] integerValue] & ~CLYSRFlagChecked) | ([before[9] integerValue] & CLYSRFlagChecked));

    // one first seen while it faded in is shown in full once it is
    NSString* opacity = node[7][kCountlySRStyleOpacity];
    NSMutableArray* style = [before[7] mutableCopy];
    if (opacity.doubleValue > [style[kCountlySRStyleOpacity] doubleValue])
        style[kCountlySRStyleOpacity] = opacity;
    held[7] = style;

    CGRect box = CGRectMake([node[3] doubleValue], [node[4] doubleValue], [node[5] doubleValue], [node[6] doubleValue]);
    CGRect boxBefore = CGRectMake([before[3] doubleValue], [before[4] doubleValue], [before[5] doubleValue], [before[6] doubleValue]);
    BOOL isPressed = [node[8] isEqual:before[8]] && [CountlySessionReplayRecorder isBox:box pressedFrom:boxBefore];
    for (NSUInteger place = 3; isPressed && place < 7; place++)
        held[place] = before[place];

    return held.copy;
}

/// Whether a node that is still there sat under one that is gone, and so has to be sent again.
/// The order a player draws the nodes in once it has what changed: the nodes it keeps in the order it had them, then the rest.
- (NSArray<NSNumber *> *)orderShownAfterRemoving:(BOOL)anyRemoved current:(NSDictionary<NSNumber *, NSArray *> *)current order:(NSArray<NSNumber *> *)order
{
    NSMutableArray<NSNumber *>* shown = [NSMutableArray arrayWithCapacity:order.count];
    NSMutableSet<NSNumber *>* kept = [NSMutableSet setWithCapacity:order.count];
    for (NSNumber* nodeID in _shownOrder)
    {
        NSArray* before = _lastScene[nodeID];
        if (!current[nodeID] || !before || (anyRemoved && [self wasUnderRemovedNode:before current:current]))
            continue;

        [shown addObject:nodeID];
        [kept addObject:nodeID];
    }

    for (NSNumber* nodeID in order)
    {
        if (![kept containsObject:nodeID])
            [shown addObject:nodeID];
    }

    return shown;
}

/// The nodes a player would draw under a node beside them that they are over on the screen, with what is inside them.
/// Only nodes that overlap count, as the order of the others can not be seen.
- (NSSet<NSNumber *> *)nodesToDrawAgainFor:(NSArray<NSNumber *> *)shown order:(NSArray<NSNumber *> *)order current:(NSDictionary<NSNumber *, NSArray *> *)current roots:(NSMutableArray<NSNumber *> *)roots
{
    NSMutableDictionary<NSNumber *, NSNumber *>* place = [NSMutableDictionary dictionaryWithCapacity:shown.count];
    for (NSUInteger index = 0; index < shown.count; index++)
        place[shown[index]] = @(index);

    // the children of every node in the order they are drawn in, and whether a player has them in another order
    NSMutableDictionary<NSNumber *, NSMutableArray<NSNumber *> *>* children = NSMutableDictionary.new;
    NSMutableSet<NSNumber *>* mixed = NSMutableSet.new;
    for (NSNumber* nodeID in order)
    {
        NSNumber* parent = current[nodeID][kCountlySRNodeParent];
        NSMutableArray<NSNumber *>* list = children[parent];
        if (!list)
            children[parent] = list = NSMutableArray.new;

        if (list.count && place[list.lastObject].unsignedIntegerValue > place[nodeID].unsignedIntegerValue)
            [mixed addObject:parent];

        [list addObject:nodeID];
    }

    NSMutableSet<NSNumber *>* redrawn = NSMutableSet.new;
    if (!mixed.count)
        return redrawn;

    NSMutableDictionary<NSNumber *, NSNumber *>* firstAgain = NSMutableDictionary.new;
    for (NSNumber* nodeID in order)
    {
        NSNumber* parent = current[nodeID][kCountlySRNodeParent];
        if ([redrawn containsObject:parent])
        {
            [redrawn addObject:nodeID];
            continue;
        }

        if (![mixed containsObject:parent])
            continue;

        NSArray<NSNumber *>* list = children[parent];
        NSNumber* from = firstAgain[parent];
        if (from == nil)
            firstAgain[parent] = from = @([self firstChildToDrawAgainOf:list place:place current:current]);

        if ([list indexOfObject:nodeID] >= from.unsignedIntegerValue)
        {
            [redrawn addObject:nodeID];
            [roots addObject:nodeID];
        }
    }

    return redrawn;
}

/// Where in the children of a node those start that are to be sent again: after the first one a player draws over
/// a later one that it overlaps. The count of the children when there is none.
- (NSUInteger)firstChildToDrawAgainOf:(NSArray<NSNumber *> *)list place:(NSDictionary<NSNumber *, NSNumber *> *)place current:(NSDictionary<NSNumber *, NSArray *> *)current
{
    for (NSUInteger under = 0; under + 1 < list.count; under++)
    {
        NSUInteger underPlace = place[list[under]].unsignedIntegerValue;
        NSArray* underNode = current[list[under]];
        for (NSUInteger over = under + 1; over < list.count; over++)
        {
            if (place[list[over]].unsignedIntegerValue > underPlace)
                continue;

            // with very many children the boxes are not compared, every wrong order counts
            if (list.count > kCountlySRMaxSiblingsCompared || [self node:underNode overlaps:current[list[over]]])
                return under + 1;
        }
    }

    return list.count;
}

/// Whether the boxes of two nodes of one parent overlap.
- (BOOL)node:(NSArray *)first overlaps:(NSArray *)second
{
    CGRect one = CGRectMake([first[3] doubleValue], [first[4] doubleValue], [first[5] doubleValue], [first[6] doubleValue]);
    CGRect other = CGRectMake([second[3] doubleValue], [second[4] doubleValue], [second[5] doubleValue], [second[6] doubleValue]);
    CGRect both = CGRectIntersection(one, other);
    return !CGRectIsNull(both) && both.size.width > 0 && both.size.height > 0;
}

- (BOOL)wasUnderRemovedNode:(NSArray *)node current:(NSDictionary<NSNumber *, NSArray *> *)current
{
    NSNumber* parent = node[kCountlySRNodeParent];
    while (parent.integerValue != 0)
    {
        NSArray* ancestor = _lastScene[parent];
        if (!ancestor)
            return NO;

        if (!current[parent])
            return YES;

        parent = ancestor[kCountlySRNodeParent];
    }

    return NO;
}

- (NSDictionary *)packChunk:(NSArray<NSArray *> *)frames
{
    NSMutableArray<NSArray *>* styles = NSMutableArray.new;
    NSMutableDictionary<NSString *, NSNumber *>* styleIndexes = NSMutableDictionary.new;
    NSMutableArray<NSArray *>* packedFrames = [NSMutableArray arrayWithCapacity:frames.count];

    for (NSArray* frame in frames)
    {
        NSArray<NSArray *>* upserts = frame[4];
        NSMutableArray<NSArray *>* packedNodes = [NSMutableArray arrayWithCapacity:upserts.count];
        for (NSArray* node in upserts)
        {
            NSArray* style = node[kCountlySRNodeStyle];
            NSString* styleKey = [style componentsJoinedByString:@"\x1f"];
            NSNumber* styleIndex = styleIndexes[styleKey];
            if (styleIndex == nil)
            {
                styleIndex = @(styles.count);
                styleIndexes[styleKey] = styleIndex;
                [styles addObject:style];
            }

            NSMutableArray* packedNode = node.mutableCopy;
            packedNode[kCountlySRNodeStyle] = styleIndex;
            [packedNodes addObject:packedNode];
        }

        [packedFrames addObject:@[frame[0], frame[1], frame[2], frame[3], packedNodes, frame[5]]];
    }

    NSDictionary* data = @{@"styles": styles, @"frames": packedFrames, @"captureMs": @(lround(self.captureMs))};
    self.captureMs = 0;
    return data;
}

/// The node ID of a view or a stand-in object, given once and kept for as long as the object lives.
- (NSNumber *)nodeIDForObject:(id)object
{
    NSNumber* nodeID = [_ids objectForKey:object];
    if (nodeID == nil)
    {
        nodeID = @(_nextID++);
        [_ids setObject:nodeID forKey:object];
    }

    return nodeID;
}

/// Reads the windows of the active scenes, the lowest first, and then the keyboard into a scene.
- (void)readWindowsInto:(NSMutableArray<NSArray *> *)scene
{
    NSMutableArray<UIWindow *>* windows = self.windows.mutableCopy;
    [windows sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(UIWindow* first, UIWindow* second)
    {
        if (first.windowLevel == second.windowLevel)
            return NSOrderedSame;

        return first.windowLevel < second.windowLevel ? NSOrderedAscending : NSOrderedDescending;
    }];

    CGSize screen = [CountlySessionReplayRecorder screenSize];
    CGRect screenRect = CGRectMake(0, 0, screen.width, screen.height);
    [self collectMarkersInWindows:windows];
    _hidesHere = self.hidesOfTexts;
    _cullBand = CGSizeMake(kCountlySRCullBand, kCountlySRCullBand);
    _lowestWindow = nil;
    // the size of texts the person chose changes how high a line is
    _usualLine = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledValueForValue:kCountlySRUsualLine];
    for (UIWindow* window in windows)
    {
        if (!window.isHidden && CGRectContainsRect(window.frame, screenRect))
        {
            _lowestWindow = window;
            break;
        }
    }

    for (UIWindow* window in windows)
    {
        // the keyboard is recorded as a box below
        if ([CountlySessionReplayRecorder isKeyboardWindow:window])
            continue;

        _readWindow = window;
        [self visit:window parent:0 offset:CGPointZero clip:screenRect masked:NO scene:scene];
    }

    _readWindow = nil;
    for (NSUInteger index = 0; index < _visibleBlockRects.count && scene.count < kCountlySRMaxNodes; index++)
    {
        CGRect block = CGRectIntersection(_visibleBlockRects[index].CGRectValue, screenRect);
        if (CGRectIsEmpty(block))
            continue;

        NSArray* style = @[@"", @"", @"", @"", @"", @"", @"", @"", @"1", @"", @""];
        [scene addObject:@[[self nodeIDForObject:_blockMarkers[index]], @0, @(CLYSRKindBlocked), @(lround(block.origin.x)), @(lround(block.origin.y)), @(lround(block.size.width)), @(lround(block.size.height)), style, NSNull.null, @0]];
    }

    CGRect keyboard = CGRectIntersection(_keyboardFrame, screenRect);
    if (!CGRectIsEmpty(keyboard) && scene.count < kCountlySRMaxNodes)
    {
        NSArray* style = @[@"", @"", @"", @"", @"", @"", @"", @"", @"1", @"", @""];
        [scene addObject:@[[self nodeIDForObject:_keyboardKey], @0, @(CLYSRKindBlocked), @(lround(keyboard.origin.x)), @(lround(keyboard.origin.y)), @(lround(keyboard.size.width)), @(lround(keyboard.size.height)), style, NSNull.null, @(CLYSRFlagKeyboard)]];
    }
}

/// The kind of a view that is read as one box whatever is inside it, or surface for any other view.
- (CLYSRKind)specialKindForView:(UIView *)view
{
    Class viewClass = view.class;
    NSNumber* known = _specialKinds[viewClass];
    if (known != nil)
        return known.integerValue;

    CLYSRKind kind = CLYSRKindSurface;
    NSString* className = NSStringFromClass(viewClass);
    if ([view isKindOfClass:WKWebView.class])
    {
        kind = CLYSRKindFrame;
    }
    else if ([className containsString:@"SFSafariView"])
    {
        // a web page shown by the system in the app, drawn by another process
        kind = CLYSRKindFrame;
    }
    else if ([className containsString:@"FlutterView"] || [className containsString:@"ComposeView"])
    {
        // drawn by another UI toolkit, there are no views inside to read
        kind = CLYSRKindBlocked;
    }
    else
    {
        for (Class mediaClass in _mediaViewClasses)
        {
            if ([view isKindOfClass:mediaClass])
                kind = CLYSRKindMedia;
        }

        for (Class pictureClass in _pictureViewClasses)
        {
            if ([view isKindOfClass:pictureClass])
                kind = CLYSRKindImage;
        }

        for (Class mediaClass in _mediaLayerClasses)
        {
            if ([view.layer isKindOfClass:mediaClass])
                kind = CLYSRKindMedia;
        }
    }

    _specialKinds[(id<NSCopying>)viewClass] = @(kind);
    return kind;
}

/// Whether a text field holds a secret: a password or a code, also while its text is shown.
- (BOOL)isSecretField:(UITextField *)field
{
    if (field.isSecureTextEntry)
        return YES;

    UITextContentType type = field.textContentType;
    return [type isEqualToString:UITextContentTypePassword] || [type isEqualToString:UITextContentTypeNewPassword] || [type isEqualToString:UITextContentTypeOneTimeCode];
}

/// What SwiftUI drew into a layer: a text, a picture or a canvas, found by the end of the layer's class name since the
/// classes are not public. A layer of a view SwiftUI draws into, before iOS 26, is one of these too.
- (CLYSRDrawnContent)drawnContentOfLayer:(CALayer *)layer
{
    Class layerClass = layer.class;
    NSNumber* known = _drawnContents[layerClass];
    if (known != nil)
        return known.integerValue;

    NSString* name = NSStringFromClass(layerClass);
    CLYSRDrawnContent content = CLYSRDrawnContentNone;
    if ([name hasSuffix:@"CGDrawingLayer"])
        content = CLYSRDrawnContentText;
    else if ([name hasSuffix:@"ImageLayer"])
        content = CLYSRDrawnContentImage;
    else if ([name hasSuffix:@"RBDrawingLayer"] || [name hasSuffix:@"RenderBoxLayer"])
        content = CLYSRDrawnContentCanvas;

    _drawnContents[(id<NSCopying>)layerClass] = @(content);
    return content;
}

/// The kind of a node SwiftUI drew content into, and its look: a light box where the letters of a text are, a light box in
/// the shape of an icon, or a picture box, also for a canvas, a chart or a drawing group. The box is in the layer's own
/// coordinates, and null when there is nothing to see.
- (CLYSRKind)kindOfDrawnContent:(CLYSRDrawnContent)content ofLayer:(CALayer *)layer box:(CGRect *)box color:(UIColor **)color radius:(CGFloat *)radius
{
    CGRect bounds = layer.bounds;
    *box = bounds;
    if (content == CLYSRDrawnContentText)
    {
        *color = [UIColor colorWithWhite:0.5 alpha:0.22];
        if (bounds.size.width < bounds.size.height * kCountlySRNarrowestText)
        {
            *box = CGRectNull;
        }
        else if (bounds.size.height >= kCountlySRSmallestSymbol && bounds.size.height <= kCountlySRLargestSymbol && fabs(bounds.size.width / bounds.size.height - 1) < 0.35)
        {
            // as high as it is wide it can be a symbol, which is drawn as a text is
            *radius = MIN(bounds.size.width, bounds.size.height) / 4;
            return CLYSRKindSurface;
        }
        else
        {
            *box = CGRectInset(bounds, 0, MIN(CountlySRDrawnLine(bounds.size.height, _usualLine) * kCountlySRLineMargin, 4));
        }

        *radius = MIN(bounds.size.height / 2, 4);
        return CLYSRKindSurface;
    }

    if (content == CLYSRDrawnContentImage)
        [self readShapeOfPictureIn:layer box:box color:color radius:radius];

    return CLYSRKindImage;
}

/// Finds how a picture SwiftUI drew looks as a box: an icon, which has one tone, in a grey, and a round picture round. Only
/// where the picture covers its box is looked at. Any other picture is left as it is.
- (void)readShapeOfPictureIn:(CALayer *)layer box:(CGRect *)box color:(UIColor **)color radius:(CGFloat *)radius
{
    id contents = layer.contents;
    if (!contents || CFGetTypeID((__bridge CFTypeRef)contents) != CGImageGetTypeID())
        return;

    CGImageRef image = (__bridge CGImageRef)contents;
    CGImageAlphaInfo alpha = CGImageGetAlphaInfo(image);
    if (alpha == kCGImageAlphaNone || alpha == kCGImageAlphaNoneSkipFirst || alpha == kCGImageAlphaNoneSkipLast || CGImageGetWidth(image) > kCountlySRLargestShapeImage || CGImageGetHeight(image) > kCountlySRLargestShapeImage)
        return;

    CGRect bounds = layer.bounds;
    BOOL isIcon = bounds.size.height <= kCountlySRLargestIcon && CGColorSpaceGetModel(CGImageGetColorSpace(image)) == kCGColorSpaceModelMonochrome;
    NSNumber* picture = @((uintptr_t)image);
    NSArray* known = objc_getAssociatedObject(layer, &kCountlySRPictureShapeKey);
    if (![known.firstObject isEqual:picture])
    {
        CGRect covered = CGRectZero;
        CGFloat roundness = [self roundnessOfImage:image covered:&covered];
        known = @[picture, @(roundness), [NSValue valueWithCGRect:covered]];
        objc_setAssociatedObject(layer, &kCountlySRPictureShapeKey, known, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    CGFloat roundness = [known[1] doubleValue];
    CGRect covered = [known[2] CGRectValue];
    CGFloat across = covered.size.width * bounds.size.width, down = covered.size.height * bounds.size.height;
    // a picture that is not an icon is round only as a photo in a circle is, any other shape is what the picture shows
    if (roundness > 0 && (isIcon || fabs(across - down) <= MAX(across, down) * 0.1))
    {
        *box = CGRectMake(bounds.origin.x + covered.origin.x * bounds.size.width, bounds.origin.y + covered.origin.y * bounds.size.height, across, down);
        *radius = roundness * MIN(box->size.width, box->size.height);
    }
    else if (isIcon)
    {
        *radius = MIN(bounds.size.width, bounds.size.height) / 4;
    }

    if (isIcon)
        *color = [UIColor colorWithWhite:0.45 alpha:0.45];
}

/// The part of a plain layer the picture the app gave it covers, as shares of its size, or null when it has no picture. The
/// rest of a picture is often clear, and as a box would cover what is around it.
- (CGRect)partCoveredByPictureIn:(CALayer *)layer
{
    id contents = layer.contents;
    if (layer.class != CALayer.class || layer.sublayers.count || !contents || CFGetTypeID((__bridge CFTypeRef)contents) != CGImageGetTypeID())
        return CGRectNull;

    CGImageRef image = (__bridge CGImageRef)contents;
    if (CGImageGetWidth(image) <= 1 || CGImageGetHeight(image) <= 1 || CGImageGetWidth(image) > kCountlySRLargestCoveredImage || CGImageGetHeight(image) > kCountlySRLargestCoveredImage)
        return CGRectNull;

    NSNumber* picture = @((uintptr_t)image);
    NSArray* known = objc_getAssociatedObject(layer, &kCountlySRPictureShapeKey);
    if (![known.firstObject isEqual:picture])
    {
        CGRect covered = CGRectNull;
        [self roundnessOfImage:image covered:&covered];
        known = @[picture, [NSValue valueWithCGRect:covered]];
        objc_setAssociatedObject(layer, &kCountlySRPictureShapeKey, known, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    return [known[1] CGRectValue];
}

/// The borders a plain layer draws with a picture that has nothing in its middle, from the top on clockwise and empty where
/// there is none, and how round they are. A picture not made to be stretched is one only with a line on every side. Nil for
/// a layer with any other picture.
- (NSArray<NSString *> *)bordersOfPictureIn:(CALayer *)layer radius:(CGFloat *)radius
{
    id contents = layer.contents;
    if (layer.class != CALayer.class || layer.sublayers.count || !contents || CFGetTypeID((__bridge CFTypeRef)contents) != CGImageGetTypeID())
        return nil;

    CGImageRef image = (__bridge CGImageRef)contents;
    NSNumber* picture = @((uintptr_t)image);
    NSArray* known = objc_getAssociatedObject(layer, &kCountlySRPictureBorderKey);
    if (![known.firstObject isEqual:picture])
    {
        CGFloat round = 0;
        CGRect stretched = layer.contentsCenter;
        BOOL isStretched = !CGRectEqualToRect(stretched, CGRectMake(0, 0, 1, 1));
        NSArray<NSString *>* borders = [self bordersOfImage:image middle:CGPointMake(CGRectGetMidX(stretched), CGRectGetMidY(stretched)) isStretched:isStretched scale:MAX(1, layer.contentsScale) radius:&round];
        if (!isStretched && [borders containsObject:@""])
            borders = nil;

        known = @[picture, borders ?: @[], @(round)];
        objc_setAssociatedObject(layer, &kCountlySRPictureBorderKey, known, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    *radius = [known[2] doubleValue];
    return [known[1] count] ? known[1] : nil;
}

/// The borders an image paints along its edges, or nil when its middle is painted. A line is read where it crosses the
/// middle of its side, or close to that when it has a gap there.
- (NSArray<NSString *> *)bordersOfImage:(CGImageRef)image middle:(CGPoint)middle isStretched:(BOOL)isStretched scale:(CGFloat)scale radius:(CGFloat *)radius
{
    CGImageAlphaInfo alpha = CGImageGetAlphaInfo(image);
    NSInteger across = CGImageGetWidth(image), down = CGImageGetHeight(image), largest = kCountlySRLargestCoveredImage;
    if (across < 1 || down < 1 || across > largest || down > largest || alpha == kCGImageAlphaNone || alpha == kCGImageAlphaNoneSkipFirst || alpha == kCGImageAlphaNoneSkipLast)
        return nil;

    NSInteger middleX = MIN(across - 1, (NSInteger)(middle.x * across)), middleY = MIN(down - 1, (NSInteger)(middle.y * down));
    UIColor* inside = [self colorOfImage:image atX:middleX y:middleY];
    if (!inside || CGColorGetAlpha(inside.CGColor) > 0.05)
        return nil;

    NSMutableData* data = [NSMutableData dataWithLength:across * down];
    CGContextRef context = CGBitmapContextCreate(data.mutableBytes, across, down, 8, across, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
    if (!context)
        return nil;

    CGContextDrawImage(context, CGRectMake(0, 0, across, down), image);
    CGContextRelease(context);

    const uint8_t* pixels = data.bytes;
    const uint8_t clear = 12;
    NSMutableArray<NSString *>* borders = NSMutableArray.new;
    for (NSUInteger side = 0; side < 4; side++)
    {
        BOOL isLevel = side % 2 == 0, isFar = side == 1 || side == 2;
        NSInteger along = isLevel ? across : down, deep = isLevel ? down : across, start = isLevel ? middleX : middleY;
        NSInteger thickness = 0, found = start;
        BOOL hasGap = NO;
        // away from the middle a round corner leaves the edge, so only a place with no line near the edge is a gap
        NSInteger last = isStretched ? start : MIN(along - 1, MAX(start, along - along / 4)), reach = MAX(1, deep / 4);
        for (NSInteger place = start; place <= last && !(hasGap && thickness); place++)
        {
            NSInteger away = 0;
            while (away < reach && pixels[CountlySRPixelIndex(across, isLevel, isFar ? deep - 1 - away : away, place)] < clear)
                away++;

            hasGap = hasGap || away == reach;
            if (thickness || away > 1)
                continue;

            NSInteger depth = away;
            while (depth < deep && pixels[CountlySRPixelIndex(across, isLevel, isFar ? deep - 1 - depth : depth, place)] >= clear)
                depth++;

            thickness = depth - away;
            found = place;
        }

        NSInteger inLine = isFar ? deep - 1 - thickness / 2 : thickness / 2;
        UIColor* color = !thickness ? nil : [self colorOfImage:image atX:isLevel ? found : inLine y:isLevel ? inLine : found];
        CGFloat width = thickness / scale;
        // a line thinner than a point is fainter instead
        NSString* paint = CountlySRColor(color, nil, MIN(1, width));
        [borders addObject:paint.length ? [NSString stringWithFormat:@"%@ %@ %@", CountlySRPixels(MAX(1, width)), hasGap && !isStretched ? @"dashed" : @"solid", paint] : @""];
    }

    // the border starts further along the diagonal the rounder the corner is
    NSInteger start = 0;
    while (borders[0].length && borders[3].length && start < MIN(middleX, middleY) && pixels[start * across + start] < 128)
        start++;

    *radius = start >= MIN(middleX, middleY) ? 0 : start / (1 - M_SQRT1_2) / scale;
    return borders;
}

/// How round the corners of what an image covers are, as a share of its shorter side, and the part of the image it covers.
/// Zero for an image that is not a box, a circle or in between, or has no round corners.
- (CGFloat)roundnessOfImage:(CGImageRef)image covered:(CGRect *)covered
{
    size_t steps = kCountlySRShapeSteps;
    uint8_t pixels[kCountlySRShapeSteps * kCountlySRShapeSteps];
    memset(pixels, 0, sizeof(pixels));
    CGContextRef context = CGBitmapContextCreate(pixels, steps, steps, 8, steps, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
    if (!context)
        return 0;

    CGContextDrawImage(context, CGRectMake(0, 0, steps, steps), image);
    CGContextRelease(context);

    const uint8_t opaque = 160;
    size_t left = steps, right = 0, top = steps, bottom = 0;
    for (size_t y = 0; y < steps; y++)
    {
        for (size_t x = 0; x < steps; x++)
        {
            if (pixels[y * steps + x] < opaque)
                continue;

            left = MIN(left, x);
            right = MAX(right, x);
            top = MIN(top, y);
            bottom = MAX(bottom, y);
        }
    }

    if (left >= right || top >= bottom)
        return 0;

    *covered = CGRectMake((CGFloat)left / steps, (CGFloat)top / steps, (CGFloat)(right - left + 1) / steps, (CGFloat)(bottom - top + 1) / steps);
    size_t middleX = (left + right) / 2, middleY = (top + bottom) / 2;
    if (pixels[top * steps + middleX] < opaque || pixels[bottom * steps + middleX] < opaque || pixels[middleY * steps + left] < opaque || pixels[middleY * steps + right] < opaque)
        return 0;

    // what is covered starts further along the diagonal the rounder the corner is, and as far from every corner
    size_t side = MIN(right - left, bottom - top) + 1, least = side, most = 0;
    for (NSUInteger corner = 0; corner < 4; corner++)
    {
        size_t start = 0;
        while (start < side / 2 && pixels[(corner / 2 ? bottom - start : top + start) * steps + (corner % 2 ? right - start : left + start)] < opaque)
            start++;

        least = MIN(least, start);
        most = MAX(most, start);
    }

    if (!least || most - least > 1 || most > side / 4)
        return 0;

    // the few steps across a small circle leave it a little less round
    CGFloat roundness = (least + most) / 2.0 / (1 - M_SQRT1_2) / side;
    return roundness > 0.46 ? 0.5 : roundness;
}

/// Whether a view hosts SwiftUI content, found by its class name since the class is not public.
- (BOOL)isHostingView:(UIView *)view
{
    Class viewClass = view.class;
    NSNumber* known = _hostingClasses[viewClass];
    if (known == nil)
    {
        known = @([NSStringFromClass(viewClass) containsString:@"HostingView"]);
        _hostingClasses[(id<NSCopying>)viewClass] = known;
    }

    return known.boolValue;
}

/// Whether a view only cuts another one, as the system does to a back button in a transition, and is not drawn itself.
- (BOOL)isMaskOfSystem:(UIView *)view
{
    Class viewClass = view.class;
    NSNumber* known = _maskClasses[viewClass];
    if (known == nil)
    {
        NSString* name = NSStringFromClass(viewClass);
        known = @([name hasPrefix:@"_UI"] && [name hasSuffix:@"MaskView"]);
        _maskClasses[(id<NSCopying>)viewClass] = known;
    }

    return known.boolValue;
}

/// Whether a view is a blur. The system's bars do not tell their effect, so the view a blur is drawn by is looked for.
- (BOOL)isBlur:(UIVisualEffectView *)view
{
    if ([view.effect isKindOfClass:UIBlurEffect.class])
        return YES;

    for (UIView* subview in view.subviews)
    {
        if ([NSStringFromClass(subview.class) containsString:@"Backdrop"])
            return YES;
    }

    return NO;
}

/// Whether a view with nothing inside it drew itself or was given a picture, like a chart or a payment button. The classes of
/// UIKit are read for what they are instead.
- (BOOL)isDrawnByItself:(UIView *)view
{
    if (!view.layer.contents)
        return NO;

    for (UIView* subview in view.subviews)
    {
        if (!subview.isHidden && subview.alpha >= 0.01 && !CGRectIsEmpty(subview.frame))
            return NO;
    }

    Class viewClass = view.class;
    NSNumber* known = _drawingClasses[viewClass];
    if (known == nil)
    {
        NSString* name = NSStringFromClass(viewClass);
        known = @(![name hasPrefix:@"UI"] && ![name hasPrefix:@"_UI"] && ![view isKindOfClass:UILabel.class]);
        _drawingClasses[(id<NSCopying>)viewClass] = known;
    }

    return known.boolValue;
}

/// Whether a view that draws itself is see-through and drawn around another one: a view beside it, drawn before it, that
/// lies inside it. As a picture box it would cover that view.
- (BOOL)isDrawnAroundAnother:(UIView *)view
{
    if (view.layer.isOpaque || CGColorGetAlpha(view.layer.backgroundColor) > 0.01)
        return NO;

    NSArray<UIView *>* beside = view.superview.subviews;
    NSUInteger place = [beside indexOfObjectIdenticalTo:view];
    if (place == NSNotFound || place > kCountlySRMaxSiblingsCompared)
        return NO;

    return [self isAnyOf:[beside subarrayWithRange:NSMakeRange(0, place)] seenInside:view.frame depth:0];
}

/// Whether one of the views, or a view a few levels inside them, paints something inside a place of the view that holds
/// them, and takes up a good part of it.
- (BOOL)isAnyOf:(NSArray<UIView *> *)views seenInside:(CGRect)place depth:(NSUInteger)depth
{
    for (UIView* other in views)
    {
        CGRect frame = other.frame;
        if (other.isHidden || other.alpha < 0.01 || !CGRectIntersectsRect(place, frame))
            continue;

        BOOL isPainted = other.layer.contents || CGColorGetAlpha(other.layer.backgroundColor) > 0.01;
        if (isPainted && CGRectContainsRect(place, frame) && frame.size.width * frame.size.height >= place.size.width * place.size.height / 4)
            return YES;

        if (depth < 2 && other.subviews.count <= 20 && [self isAnyOf:other.subviews seenInside:CGRectOffset(place, other.bounds.origin.x - frame.origin.x, other.bounds.origin.y - frame.origin.y) depth:depth + 1])
            return YES;
    }

    return NO;
}

/// A gradient that runs along a line as the player reads it, or its first color when it runs in another way.
- (NSString *)fillOfGradient:(CAGradientLayer *)gradient
{
    NSUInteger count = gradient.colors.count;
    if (!count || count > kCountlySRMaxGradientStops)
        return @"";

    CGFloat width = gradient.bounds.size.width, height = gradient.bounds.size.height;
    CGFloat across = gradient.endPoint.x - gradient.startPoint.x, down = gradient.endPoint.y - gradient.startPoint.y;
    CGFloat length = across * across + down * down;
    BOOL isRadial = [gradient.type isEqualToString:kCAGradientLayerRadial] && across != 0 && down != 0;
    if (count == 1 || (!isRadial && ![gradient.type isEqualToString:kCAGradientLayerAxial]) || width <= 0 || height <= 0 || length <= 0)
        return CountlySRColor([UIColor colorWithCGColor:(__bridge CGColorRef)gradient.colors[0]], nil, 1);

    // the layer draws its gradient in a square and stretches it, so its lines are not square to the way it runs, while the
    // player's run from corner to corner along a direction: the direction is turned, and the stops are moved to match
    CGFloat angle = atan2(across * height, -down * width);
    CGFloat half = (fabs(width * sin(angle)) + fabs(height * cos(angle))) / 2;
    CGFloat (^shareAt)(CGFloat) = ^CGFloat(CGFloat distance) {
        CGFloat x = 0.5 + sin(angle) * distance / width, y = 0.5 - cos(angle) * distance / height;
        return ((x - gradient.startPoint.x) * across + (y - gradient.startPoint.y) * down) / length;
    };
    CGFloat first = isRadial ? 0 : shareAt(-half), last = isRadial ? 1 : shareAt(half);
    NSMutableArray<NSString *>* stops = NSMutableArray.new;
    BOOL hasLocations = gradient.locations.count == count;
    for (NSUInteger index = 0; index < count; index++)
    {
        NSString* color = CountlySRColor([UIColor colorWithCGColor:(__bridge CGColorRef)gradient.colors[index]], nil, 1);
        CGFloat location = hasLocations ? gradient.locations[index].doubleValue : (CGFloat)index / (count - 1);
        [stops addObject:[NSString stringWithFormat:@"%@ %ld%%", color.length ? color : @"rgba(0, 0, 0, 0)", lround((location - first) / (last - first) * 100)]];
    }

    if (isRadial)
        return [NSString stringWithFormat:@"radial-gradient(%ld%% %ld%% at %ld%% %ld%%, %@)", lround(fabs(across) * 100), lround(fabs(down) * 100), lround(gradient.startPoint.x * 100), lround(gradient.startPoint.y * 100), [stops componentsJoinedByString:@", "]];

    return [NSString stringWithFormat:@"linear-gradient(%lddeg, %@)", (lround(angle * 180 / M_PI) + 360) % 360, [stops componentsJoinedByString:@", "]];
}

/// The color a gradient or a shape layer is filled with, all its colors for a gradient, or an empty string for any
/// other layer. A shape counts only where its fill covers a box or an ellipse: that box, in the layer's own
/// coordinates, is given back, and how round its corners are. Without a place to give the box back, the fill has to cover
/// the whole layer.
- (NSString *)fillOfLayer:(CALayer *)layer box:(CGRect *)box radius:(CGFloat *)radius
{
    if ([layer isKindOfClass:CAGradientLayer.class])
        return [self fillOfGradient:(CAGradientLayer *)layer];

    if (![layer isKindOfClass:CAShapeLayer.class])
        return @"";

    CAShapeLayer* shape = (CAShapeLayer *)layer;
    if (shape.animationKeys.count && shape.presentationLayer)
        shape = shape.presentationLayer;

    CGPathRef path = shape.path;
    if (!shape.fillColor || !path)
        return @"";

    CGRect filled = CGPathGetBoundingBox(path);
    if (CGRectIsEmpty(filled) || CGRectIsInfinite(filled))
        return @"";

    bool evenOdd = [shape.fillRule isEqualToString:kCAFillRuleEvenOdd];
    CGFloat insetX = filled.size.width * 0.15, insetY = filled.size.height * 0.15;
    CGPoint inside[] = {
        CGPointMake(CGRectGetMidX(filled), CGRectGetMidY(filled)),
        CGPointMake(CGRectGetMinX(filled) + insetX, CGRectGetMidY(filled)),
        CGPointMake(CGRectGetMaxX(filled) - insetX, CGRectGetMidY(filled)),
        CGPointMake(CGRectGetMidX(filled), CGRectGetMinY(filled) + insetY),
        CGPointMake(CGRectGetMidX(filled), CGRectGetMaxY(filled) - insetY),
        // towards the corners, which a cross does not cover and an ellipse does
        CGPointMake(CGRectGetMinX(filled) + insetX * 1.8, CGRectGetMinY(filled) + insetY * 1.8),
        CGPointMake(CGRectGetMaxX(filled) - insetX * 1.8, CGRectGetMinY(filled) + insetY * 1.8),
        CGPointMake(CGRectGetMinX(filled) + insetX * 1.8, CGRectGetMaxY(filled) - insetY * 1.8),
        CGPointMake(CGRectGetMaxX(filled) - insetX * 1.8, CGRectGetMaxY(filled) - insetY * 1.8),
    };
    for (NSUInteger i = 0; i < sizeof(inside) / sizeof(inside[0]); i++)
        if (!CGPathContainsPoint(path, NULL, inside[i], evenOdd))
            return @"";

    if (box)
        *box = filled;
    else if (fabs(filled.origin.x - layer.bounds.origin.x) > 1 || fabs(filled.origin.y - layer.bounds.origin.y) > 1
        || fabs(filled.size.width - layer.bounds.size.width) > 1 || fabs(filled.size.height - layer.bounds.size.height) > 1)
        return @"";

    if (radius)
    {
        // the fill starts further along the diagonal the rounder the corner is; the roundest corner counts
        CGFloat side = MIN(filled.size.width, filled.size.height);
        CGFloat roundest = 0;
        for (NSUInteger corner = 0; corner < 4; corner++)
        {
            BOOL fromRight = corner % 2, fromBottom = corner / 2;
            CGFloat outside = 0, covered = side * 0.15;
            for (NSUInteger i = 0; i < 6; i++)
            {
                CGFloat middle = (outside + covered) / 2;
                CGPoint point = CGPointMake(fromRight ? CGRectGetMaxX(filled) - middle : CGRectGetMinX(filled) + middle, fromBottom ? CGRectGetMaxY(filled) - middle : CGRectGetMinY(filled) + middle);
                if (CGPathContainsPoint(path, NULL, point, evenOdd))
                    covered = middle;
                else
                    outside = middle;
            }

            roundest = MAX(roundest, covered);
        }

        CGFloat found = roundest / (1 - M_SQRT1_2);
        *radius = found < side * 0.02 ? 0 : MIN(found, side / 2);
    }

    return CountlySRColor([UIColor colorWithCGColor:shape.fillColor], nil, 1);
}

/// The line a shape layer draws, as a border around a box or an ellipse, or as a box where the line is straight up or
/// across: that box, in the layer's own coordinates, is given back, and how round its corners are. An empty string when
/// the layer draws no line, or another one.
- (NSString *)lineOfShape:(CALayer *)layer box:(CGRect *)box radius:(CGFloat *)radius isStraight:(BOOL *)isStraight
{
    if (![layer isKindOfClass:CAShapeLayer.class])
        return @"";

    CAShapeLayer* shape = (CAShapeLayer *)layer;
    if (shape.animationKeys.count && shape.presentationLayer)
        shape = shape.presentationLayer;

    CGFloat width = shape.lineWidth;
    if (!shape.path || !shape.strokeColor || width <= 0 || shape.strokeStart > 0.01 || shape.strokeEnd < 0.99 || CGPathIsEmpty(shape.path))
        return @"";

    NSString* color = CountlySRColor([UIColor colorWithCGColor:shape.strokeColor], nil, width >= 0.95 ? 1 : MAX(kCountlySRFaintestLine, width));
    if (!color.length)
        return @"";

    CGRect line = CGPathGetPathBoundingBox(shape.path);
    *isStraight = line.size.width < 0.01 || line.size.height < 0.01;
    if (*isStraight)
    {
        *box = CGRectInset(line, line.size.width < 0.01 ? -width / 2 : 0, line.size.height < 0.01 ? -width / 2 : 0);
        *radius = 0;
        return CGRectIsEmpty(*box) ? @"" : color;
    }

    // the line goes around a box when the box, filled, would be one
    CAShapeLayer* filled = [CAShapeLayer layer];
    filled.path = shape.path;
    filled.fillColor = UIColor.blackColor.CGColor;
    CGRect found = CGRectNull;
    if (![self fillOfLayer:filled box:&found radius:radius].length || CGRectIsNull(found))
        return @"";

    *box = CGRectInset(found, -width / 2, -width / 2);
    *radius = *radius > 0 ? *radius + width / 2 : 0;
    return [NSString stringWithFormat:@"%@ solid %@", CountlySRPixels(MAX(1, width)), color];
}

/// Whether a layer no view stands for was put in a view by the app, as a line, a border or a gradient is. What the system
/// puts in its own views is read from those views.
- (BOOL)isLayerOfApp:(CALayer *)layer in:(UIView *)view
{
    if (layer.delegate || (layer.class != CALayer.class && layer.class != CAShapeLayer.class && layer.class != CAGradientLayer.class))
        return NO;

    NSString* name = NSStringFromClass(view.class);
    return view.class == UIView.class || view.class == UIButton.class || [name isEqualToString:@"UITableViewCellContentView"] || (![name hasPrefix:@"UI"] && ![name hasPrefix:@"_UI"]);
}

/// The fill of a shape layer that is a part of a circle around the middle of the layer, such as a slice of a pie chart, as
/// the player reads it, or an empty string for any other layer.
- (NSString *)fillOfSector:(CALayer *)layer
{
    if (![layer isKindOfClass:CAShapeLayer.class])
        return @"";

    CAShapeLayer* shape = (CAShapeLayer *)layer;
    if (shape.animationKeys.count && shape.presentationLayer)
        shape = shape.presentationLayer;

    CGPathRef path = shape.path;
    NSString* color = shape.fillColor ? CountlySRColor([UIColor colorWithCGColor:shape.fillColor], nil, 1) : @"";
    CGRect bounds = layer.bounds;
    CGFloat radius = bounds.size.width / 2;
    if (!path || !color.length || radius < 4 || fabs(bounds.size.width - bounds.size.height) > 1 || !CGRectContainsRect(CGRectInset(bounds, -1, -1), CGPathGetPathBoundingBox(path)))
        return @"";

    bool evenOdd = [shape.fillRule isEqualToString:kCAFillRuleEvenOdd];
    BOOL (^covers)(CGFloat, CGFloat) = ^BOOL(CGFloat degrees, CGFloat share) {
        CGFloat angle = degrees * M_PI / 180;
        return CGPathContainsPoint(path, NULL, CGPointMake(CGRectGetMidX(bounds) + sin(angle) * radius * share, CGRectGetMidY(bounds) - cos(angle) * radius * share), evenOdd);
    };

    CGFloat step = 360.0 / kCountlySRSectorSteps, start = 0, end = 0;
    NSUInteger starts = 0, ends = 0;
    for (NSUInteger index = 0; index < kCountlySRSectorSteps; index++)
    {
        CGFloat from = index * step, to = from + step;
        // the last direction ends at the first one, not at the same one computed anew
        BOOL before = covers(from, 0.5), after = covers(index + 1 < kCountlySRSectorSteps ? to : 0, 0.5);
        // inside its edges the circle is covered from near its middle to near its rim, and nothing past it
        if (before && after && (!covers(from + step / 2, 0.15) || !covers(from + step / 2, 0.95) || covers(from + step / 2, 1.05)))
            return @"";

        if (before == after)
            continue;

        CGFloat outside = before ? to : from, inside = before ? from : to;
        for (NSUInteger i = 0; i < 5; i++)
        {
            CGFloat middle = (outside + inside) / 2;
            if (covers(middle, 0.5))
                inside = middle;
            else
                outside = middle;
        }

        if (after)
        {
            start = inside;
            starts++;
        }
        else
        {
            end = inside;
            ends++;
        }
    }

    if (starts != 1 || ends != 1)
        return @"";

    CGFloat turn = end > start ? end - start : end - start + 360;
    return [NSString stringWithFormat:@"conic-gradient(from %lddeg, %@ 0deg %lddeg, rgba(0, 0, 0, 0) %lddeg)", lround(start) % 360, color, lround(turn), lround(turn)];
}

/// How far a layer is blurred, in points, as SwiftUI blurs what is in it. A blur of what is behind the layer does not count.
- (CGFloat)blurOfLayer:(CALayer *)layer
{
    if (!layer.filters.count || [NSStringFromClass(layer.class) containsString:@"Backdrop"])
        return 0;

    for (id filter in layer.filters)
    {
        if (![[filter description] isEqualToString:@"gaussianBlur"])
            continue;

        @try
        {
            return MAX(0, [[filter valueForKey:@"inputRadius"] doubleValue]);
        }
        @catch (NSException* exception)
        {
            return kCountlySRUnreadableBlur;
        }
    }

    return 0;
}

/// How much of the color of a box is left in its middle once it is blurred, which spreads it past its edges.
static CGFloat CountlySRBlurStrength(CGFloat blur, CGSize size)
{
    return blur > 0 ? erf(size.width / (2 * M_SQRT2 * blur)) * erf(size.height / (2 * M_SQRT2 * blur)) : 1;
}

/// Whether a box in a slider is its knob, which is round or a capsule and higher than the track.
- (BOOL)isKnobOfSize:(CGSize)size radius:(CGFloat)radius
{
    CGFloat side = MIN(size.width, size.height);
    return _pictureKnobDepth && side >= kCountlySRSmallestKnob && radius >= side / 2 - 1;
}

/// How round the corners of the views or layers that fill a layer are. A layer that paints nothing itself has its shadow
/// around them.
- (CGFloat)radiusOfContentIn:(CALayer *)layer
{
    CGRect bounds = layer.bounds;
    for (NSUInteger depth = 0; depth < 4; depth++)
    {
        CALayer* filling = nil;
        for (CALayer* sublayer in layer.sublayers)
        {
            if (!sublayer.isHidden && fabs(sublayer.frame.size.width - bounds.size.width) < 1 && fabs(sublayer.frame.size.height - bounds.size.height) < 1)
            {
                filling = sublayer;
                break;
            }
        }

        CGFloat radius = filling ? CountlySRCornerRadius(filling) : 0;
        if (!filling || radius > 0)
            return radius;

        layer = filling;
    }

    return 0;
}

/// The tone a blur gives. How it is named tells whether it is light or dark whatever the screen is, and how much of what is
/// behind it shows through.
- (UIColor *)toneOfBlur:(UIVisualEffectView *)view dark:(BOOL)dark
{
    NSString* style = view.effect.description;
    if ([style hasSuffix:@"Dark"])
        dark = YES;
    else if ([style hasSuffix:@"Light"])
        dark = NO;

    CGFloat alpha = [style containsString:@"UltraThin"] ? 0.4 : [style containsString:@"ThinMaterial"] ? 0.6 : 0.94;
    return [UIColor colorWithWhite:dark ? 0.11 : 0.97 alpha:alpha];
}

/// The color an icon drawn as a free shape is shown in, a light tone of its fill as for an icon in a picture, or nil for
/// any other layer.
- (UIColor *)iconColorOfLayer:(CALayer *)layer
{
    CGSize size = layer.bounds.size;
    if (![layer isKindOfClass:CAShapeLayer.class] || layer.sublayers.count || MAX(size.width, size.height) > kCountlySRLargestDrawing)
        return nil;

    // a larger one is a drawing of its own only when it is about as wide as it is high, not a line of a chart
    if (MAX(size.width, size.height) > kCountlySRLargestIcon && MAX(size.width, size.height) > MIN(size.width, size.height) * 1.6)
        return nil;

    CAShapeLayer* shape = (CAShapeLayer *)layer;
    if (!shape.path || !shape.fillColor || CGPathIsEmpty(shape.path) || CGColorGetAlpha(shape.fillColor) < 0.05)
        return nil;

    return [[UIColor colorWithCGColor:shape.fillColor] colorWithAlphaComponent:CGColorGetAlpha(shape.fillColor) * 0.35];
}

/// The text with every visible character replaced by an asterisk, keeping spaces and line breaks.
- (NSString *)maskedText:(NSString *)text
{
    return [_visibleCharacters stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:@"*"];
}

/// The text cut to the longest text a node carries.
- (NSString *)cutText:(NSString *)text
{
    return [CountlySessionReplayRecorder text:text cutTo:kCountlySRMaxText];
}

/// Finds the markers in effect in the windows read now: the places on the screen whose texts they mask, the ones they
/// block and the ones they give a text for. A mask or a block that has no size yet, before its first layout, masks
/// every text of the frame instead.
- (void)collectMarkersInWindows:(NSArray<UIWindow *> *)windows
{
    NSMutableArray<NSValue *>* maskRects = NSMutableArray.new;
    NSMutableArray<NSValue *>* blockRects = NSMutableArray.new;
    NSMutableArray<NSValue *>* visibleBlockRects = NSMutableArray.new;
    NSMutableArray<CountlySessionReplayMarkerView *>* blockMarkers = NSMutableArray.new;
    NSMutableArray<NSValue *>* textRects = NSMutableArray.new;
    _hasMarkerNotLaidOut = NO;

    for (CountlySessionReplayMarkerView* marker in CountlySessionReplayMarkerView.markersInWindows)
    {
        UIWindow* window = marker.window;
        if (!marker.isActive || marker.isHidden || !window || ![windows containsObject:window])
            continue;

        BOOL givesText = marker.mode == CountlySessionReplayMarkerModeText;
        if (givesText && !marker.text.length)
            continue;

        CGRect inWindow = [marker convertRect:marker.bounds toView:nil];
        if (CGRectIsEmpty(inWindow))
        {
            // a text marker hides nothing, so one not laid out yet leaves the other texts of the frame as they are
            if (!givesText)
                _hasMarkerNotLaidOut = YES;
            continue;
        }

        CGRect onScreen = CGRectOffset(inWindow, window.frame.origin.x, window.frame.origin.y);
        if (givesText)
        {
            [textRects addObject:[NSValue valueWithCGRect:onScreen]];
        }
        else if (marker.mode == CountlySessionReplayMarkerModeBlock)
        {
            [blockRects addObject:[NSValue valueWithCGRect:onScreen]];
            [visibleBlockRects addObject:[NSValue valueWithCGRect:[self visibleRectOfView:marker onScreenIn:window]]];
            [blockMarkers addObject:marker];
        }
        else
        {
            [maskRects addObject:[NSValue valueWithCGRect:onScreen]];
        }
    }

    _maskRects = maskRects.copy;
    _blockRects = blockRects.copy;
    _visibleBlockRects = visibleBlockRects.copy;
    _blockMarkers = blockMarkers.copy;
    _textRects = textRects.copy;
}

/// Whether a text marker covers a layer of the window being read, so that what SwiftUI drew there is recorded as the
/// marker's text instead of a placeholder.
- (BOOL)isTextMarkerOverLayer:(CALayer *)layer
{
    if (!_textRects.count)
        return NO;

    CGRect inWindow = [layer convertRect:layer.bounds toLayer:_readWindow.layer];
    CGRect onScreen = CGRectOffset(inWindow, _readWindow.frame.origin.x, _readWindow.frame.origin.y);
    for (NSValue* text in _textRects)
    {
        // a little play, since SwiftUI draws a text a fraction past the frame its overlay gets
        if (CGRectContainsRect(CGRectInset(text.CGRectValue, -2, -2), onScreen))
            return YES;
    }

    return NO;
}

/// The system font at the largest size, up to a title's, that fits a text into a box. The recorder can not read the
/// font SwiftUI draws a text in, so a text a marker gives is drawn as large as its place allows.
- (UIFont *)fontFittingText:(NSString *)text inSize:(CGSize)size
{
    NSString* key = [NSString stringWithFormat:@"%ld %ld %@", lround(size.width), lround(size.height), text];
    UIFont* fitted = [_fittedFonts objectForKey:key];
    if (fitted)
        return fitted;

    NSInteger smallest = 8;
    NSInteger largest = MAX(smallest, MIN(34, (NSInteger)floor(size.height / 1.2)));
    while (smallest < largest)
    {
        NSInteger middle = (smallest + largest + 1) / 2;
        CGRect needed = [text boundingRectWithSize:CGSizeMake(size.width, CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:middle]} context:nil];
        if (ceil(needed.size.height) <= size.height)
            smallest = middle;
        else
            largest = middle - 1;
    }

    fitted = [UIFont systemFontOfSize:smallest];
    [_fittedFonts setObject:fitted forKey:key];
    return fitted;
}

/// The part of a view the views above it that clip leave visible, on the screen.
- (CGRect)visibleRectOfView:(UIView *)view onScreenIn:(UIWindow *)window
{
    CGRect visible = [view convertRect:view.bounds toView:nil];
    for (UIView* ancestor = view.superview; ancestor; ancestor = ancestor.superview)
    {
        if (ancestor.clipsToBounds)
            visible = CGRectIntersection(visible, [ancestor convertRect:ancestor.bounds toView:nil]);
    }

    return CGRectOffset(visible, window.frame.origin.x, window.frame.origin.y);
}

/// What the markers do to something read at this place on the screen: what lies within a blocked place is not read,
/// and what overlaps a masked or a blocked place has its texts masked.
- (CLYSRMarkerEffect)markerEffectOnRect:(CGRect)onScreen
{
    for (NSValue* block in _blockRects)
    {
        // a pixel of play, since content and its overlay are placed with fractions of a point
        if (CGRectContainsRect(CGRectInset(block.CGRectValue, -1, -1), onScreen))
            return CLYSRMarkerEffectBlock;
    }

    for (NSValue* block in _blockRects)
    {
        if (CGRectIntersectsRect(block.CGRectValue, onScreen))
            return CLYSRMarkerEffectMask;
    }

    for (NSValue* mask in _maskRects)
    {
        if (CGRectIntersectsRect(mask.CGRectValue, onScreen))
            return CLYSRMarkerEffectMask;
    }

    return CLYSRMarkerEffectNone;
}

/// What the markers do to a view of the window being read.
- (CLYSRMarkerEffect)markerEffectOnView:(UIView *)view
{
    if (!_maskRects.count && !_blockRects.count)
        return CLYSRMarkerEffectNone;

    CGRect inWindow = [view convertRect:view.bounds toView:nil];
    return [self markerEffectOnRect:CGRectOffset(inWindow, _readWindow.frame.origin.x, _readWindow.frame.origin.y)];
}

/// What the markers do to a layer of the window being read.
- (CLYSRMarkerEffect)markerEffectOnLayer:(CALayer *)layer
{
    if (!_maskRects.count && !_blockRects.count)
        return CLYSRMarkerEffectNone;

    CGRect inWindow = [layer convertRect:layer.bounds toLayer:_readWindow.layer];
    return [self markerEffectOnRect:CGRectOffset(inWindow, _readWindow.frame.origin.x, _readWindow.frame.origin.y)];
}

/// Whether a layer of the window being read is within what a marker masks.
- (BOOL)isLayerInMaskMarker:(CALayer *)layer
{
    if (!_maskRects.count)
        return NO;

    CGRect inWindow = [layer convertRect:layer.bounds toLayer:_readWindow.layer];
    CGRect onScreen = CGRectOffset(inWindow, _readWindow.frame.origin.x, _readWindow.frame.origin.y);
    for (NSValue* mask in _maskRects)
    {
        if (CGRectContainsRect(CGRectInset(mask.CGRectValue, -kCountlySRPressedShift, -kCountlySRPressedShift), onScreen))
            return YES;
    }

    return NO;
}

/// Notes the nodes read since a place in the scene as ones in something masked or blocked.
- (void)hideNodesOf:(NSArray<NSArray *> *)scene from:(NSUInteger)first
{
    for (NSUInteger index = first; index < scene.count; index++)
        [_hiddenNodes addObject:scene[index][kCountlySRNodeID]];
}

/// The box a layer's mask leaves visible, in the layer's own coordinates, and how round its corners are. Null when it
/// has no mask, or one that is not made of boxes. SwiftUI clips with a mask that holds every box to clip to.
- (CGRect)visibleBoxOfLayer:(CALayer *)layer radius:(CGFloat *)radius
{
    CALayer* mask = layer.mask;
    if (!mask)
        return CGRectNull;

    if (!mask.sublayers.count)
        return [self boxOfMask:mask radius:radius];

    if (![NSStringFromClass(mask.class) hasSuffix:@"MaskLayer"])
        return CGRectNull;

    CGRect visible = CGRectNull;
    CGFloat visibleRadius = 0;
    for (CALayer* part in mask.sublayers)
    {
        CGFloat partRadius = 0;
        CGRect box = [self boxOfMask:part radius:&partRadius];
        if (CGRectIsNull(box))
            return CGRectNull;

        box = CGRectOffset(box, mask.frame.origin.x - mask.bounds.origin.x, mask.frame.origin.y - mask.bounds.origin.y);
        CGRect both = CGRectIsNull(visible) ? box : CGRectIntersection(visible, box);
        // the corners are those of the box that is left whole
        if (CGRectEqualToRect(both, box))
            visibleRadius = CGRectEqualToRect(both, visible) ? MAX(visibleRadius, partRadius) : partRadius;
        else if (!CGRectEqualToRect(both, visible))
            visibleRadius = 0;

        visible = both;
        if (CGRectIsNull(visible))
            return CGRectZero;
    }

    *radius = visibleRadius;
    return visible;
}

/// The box one layer of a mask covers, where it is in the mask, or null when it is not a box.
- (CGRect)boxOfMask:(CALayer *)mask radius:(CGFloat *)radius
{
    if (mask.backgroundColor && CGColorGetAlpha(mask.backgroundColor) > 0.5)
    {
        *radius = CountlySRCornerRadius(mask);
        return mask.frame;
    }

    // an image made to be stretched is a mask in the shape of a bubble
    id view = mask.delegate;
    if ([view isKindOfClass:UIImageView.class] && ((UIImageView *)view).image)
    {
        UIEdgeInsets margins = UIEdgeInsetsZero;
        CGFloat found = 0;
        if (![self fillOfImage:((UIImageView *)view).image radius:&found margins:&margins])
            return CGRectNull;

        CGRect filled = UIEdgeInsetsInsetRect(mask.frame, margins);
        *radius = MIN(found, MIN(filled.size.width, filled.size.height) / 2);
        return filled;
    }

    CGRect box = CGRectNull;
    if (![mask isKindOfClass:CAShapeLayer.class] || ![self fillOfLayer:mask box:&box radius:radius].length || CGRectIsNull(box))
        return CGRectNull;

    return CGRectOffset(box, mask.frame.origin.x - mask.bounds.origin.x, mask.frame.origin.y - mask.bounds.origin.y);
}

/// A place among the views being read as the player gets it, in whole pixels of the screen. Its edges are rounded, not
/// its size, so that views beside each other keep the space between them.
- (CGRect)placeOnScreenOf:(CGRect)rect
{
    CGFloat width = rect.size.width * _scale.width;
    CGFloat height = rect.size.height * _scale.height;
    CGFloat left = rect.origin.x * _scale.width, top = rect.origin.y * _scale.height;
    // a line thinner than a pixel is in the pixel it starts in, and in the view that holds it when it starts there,
    // whose own size may have been rounded down
    if (width < 1)
        left = floor(left + 0.01) - (left < _holderSize.width - 0.01 && floor(left + 0.01) >= _holderPixels.width ? 1 : 0);

    if (height < 1)
        top = floor(top + 0.01) - (top < _holderSize.height - 0.01 && floor(top + 0.01) >= _holderPixels.height ? 1 : 0);

    return CGRectMake(lround(left), lround(top),
        width >= kCountlySRThinnestLine ? MAX(1, lround(left + width) - lround(left)) : 0, height >= kCountlySRThinnestLine ? MAX(1, lround(top + height) - lround(top)) : 0);
}

/// The object that stands for what a view draws in a part of itself, one for each view.
- (NSObject *)contentKeyOfView:(UIView *)view
{
    NSObject* key = objc_getAssociatedObject(view, &kCountlySRContentKey);
    if (!key)
    {
        key = NSObject.new;
        objc_setAssociatedObject(view, &kCountlySRContentKey, key, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    return key;
}

/// The color an image fills its place with when it is not a picture: a tiny image, or the middle of one made to be
/// stretched, which buttons and bubbles are drawn with. Gives back how round it is and how far the color stays from the
/// edges, where such an image often has a shadow. Nil for a picture.
- (UIColor *)fillOfImage:(UIImage *)image radius:(CGFloat *)radius margins:(UIEdgeInsets *)margins
{
    UIEdgeInsets caps = image.capInsets;
    BOOL isTiny = image.size.width <= kCountlySRLargestFillImage && image.size.height <= kCountlySRLargestFillImage;
    BOOL isStretched = !UIEdgeInsetsEqualToEdgeInsets(caps, UIEdgeInsetsZero);
    if (image.isSymbolImage || !image.CGImage || (!isTiny && !isStretched))
        return nil;

    NSArray* known = [_imageFills objectForKey:image];
    if (!known)
    {
        CGFloat across = image.CGImage ? CGImageGetWidth(image.CGImage) : 0, down = CGImageGetHeight(image.CGImage);
        CGFloat middleX = isStretched ? (caps.left + image.size.width - caps.right) / 2 * image.scale : across / 2;
        CGFloat middleY = isStretched ? (caps.top + image.size.height - caps.bottom) / 2 * image.scale : down / 2;
        UIColor* middle = [self colorOfImage:image.CGImage atX:MIN(middleX, across - 1) y:MIN(middleY, down - 1)];
        CGFloat around = 0;
        UIEdgeInsets edges = UIEdgeInsetsZero;
        if (isStretched && middle)
            [self readShapeOfImage:image asOpaqueAs:CGColorGetAlpha(middle.CGColor) radius:&around margins:&edges];

        // a middle that is clear is an outline, which is not a color; a tiny image can be the faint line above a bar
        known = middle && CGColorGetAlpha(middle.CGColor) > (isStretched ? 0.05 : 0.005) ? @[middle, @(around), [NSValue valueWithUIEdgeInsets:edges]] : @[];
        [_imageFills setObject:known forKey:image];
    }

    if (!known.count)
        return nil;

    *radius = [known[1] doubleValue];
    *margins = [known[2] UIEdgeInsetsValue];
    return known[0];
}

/// The color of the line at the edge of a bar. The system gives it as a faint white that it takes from what is behind the
/// line, which makes the line darker than the bar, and in dark mode lighter.
- (UIColor *)lineOfBar:(UIImageView *)view fill:(UIColor *)fill
{
    CGFloat white = 0, alpha = 0;
    if (![fill getWhite:&white alpha:&alpha] || white < 0.95 || alpha > 0.2)
        return fill;

    if (CGColorGetAlpha(view.tintColor.CGColor) <= 0)
        return UIColor.clearColor;

    return [UIColor colorWithWhite:view.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? 1 : 0 alpha:alpha];
}

/// Whether an image view is the arrow at the end of a table's row, which the system draws in a grey whatever its tint is.
- (BOOL)isAccessoryOfCell:(UIView *)view
{
    return [NSStringFromClass(view.superview.class) containsString:@"CellAccessory"] || [NSStringFromClass(view.superview.superview.class) containsString:@"CellAccessory"];
}

/// Whether an image view is the narrow shadow the system draws along a screen that slides in, which as a picture box
/// would be a stripe.
- (BOOL)isShadowBesideScreen:(UIView *)view
{
    return view.bounds.size.width <= 16 && view.bounds.size.height > view.bounds.size.width * 40;
}

/// Whether an image made to be stretched has nothing in its middle: a shadow or an outline around other views, which as
/// a picture box would cover them.
- (BOOL)paintsOnlyEdges:(UIImage *)image
{
    NSArray* known = [_imageFills objectForKey:image];
    return known && !known.count;
}

/// Whether an image is only a frame or a ring, with nothing in its middle, so that what is under it is seen.
- (BOOL)isHollow:(UIImage *)image
{
    NSNumber* known = [_hollowImages objectForKey:image];
    if (known != nil)
        return known.boolValue;

    BOOL isHollow = NO;
    CGImageRef picture = image.CGImage;
    CGImageAlphaInfo alpha = picture ? CGImageGetAlphaInfo(picture) : kCGImageAlphaNone;
    if (alpha != kCGImageAlphaNone && alpha != kCGImageAlphaNoneSkipFirst && alpha != kCGImageAlphaNoneSkipLast && CGImageGetWidth(picture) <= kCountlySRLargestShapeImage && CGImageGetHeight(picture) <= kCountlySRLargestShapeImage)
    {
        size_t steps = kCountlySRShapeSteps;
        uint8_t pixels[kCountlySRShapeSteps * kCountlySRShapeSteps];
        memset(pixels, 0, sizeof(pixels));
        CGContextRef context = CGBitmapContextCreate(pixels, steps, steps, 8, steps, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
        if (context)
        {
            CGContextDrawImage(context, CGRectMake(0, 0, steps, steps), picture);
            CGContextRelease(context);
            isHollow = YES;
            // a circle around the middle, as the corners of a box would reach a ring
            CGFloat middle = (steps - 1) / 2.0, reach = steps / 4.0;
            for (size_t y = 0; y < steps && isHollow; y++)
                for (size_t x = 0; x < steps && isHollow; x++)
                    isHollow = hypot(x - middle, y - middle) > reach || pixels[y * steps + x] < 16;
        }
    }

    [_hollowImages setObject:@(isHollow) forKey:image];
    return isHollow;
}

/// Finds the part of an image that is as opaque as its middle: how far it stays from the edges and how round it is.
- (void)readShapeOfImage:(UIImage *)image asOpaqueAs:(CGFloat)alpha radius:(CGFloat *)radius margins:(UIEdgeInsets *)margins
{
    size_t across = CGImageGetWidth(image.CGImage), down = CGImageGetHeight(image.CGImage);
    if (!across || !down || across > kCountlySRLargestShapeImage || down > kCountlySRLargestShapeImage)
        return;

    NSMutableData* data = [NSMutableData dataWithLength:across * down];
    CGContextRef context = CGBitmapContextCreate(data.mutableBytes, across, down, 8, across, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
    if (!context)
        return;

    CGContextDrawImage(context, CGRectMake(0, 0, across, down), image.CGImage);
    CGContextRelease(context);

    const uint8_t* pixels = data.bytes;
    uint8_t opaque = (uint8_t)(alpha * 0.9 * 255);
    size_t left = across, right = 0, top = down, bottom = 0;
    for (size_t y = 0; y < down; y++)
    {
        for (size_t x = 0; x < across; x++)
        {
            if (pixels[y * across + x] < opaque)
                continue;

            left = MIN(left, x);
            right = MAX(right, x);
            top = MIN(top, y);
            bottom = MAX(bottom, y);
        }
    }

    if (left > right || top > bottom)
        return;

    // the color starts further along the diagonal the rounder the corner is
    size_t side = MIN(right - left, bottom - top) + 1, start = 0;
    while (start < side / 2 && pixels[(top + start) * across + left + start] < opaque)
        start++;

    *radius = MIN(start / (1 - M_SQRT1_2), side / 2.0) / image.scale;
    *margins = UIEdgeInsetsMake(top / image.scale, left / image.scale, (down - 1 - bottom) / image.scale, (across - 1 - right) / image.scale);
}

/// The color of one pixel of an image, or nil when it can not be read.
- (UIColor *)colorOfImage:(CGImageRef)image atX:(CGFloat)x y:(CGFloat)y
{
    CGImageRef pixel = CGImageCreateWithImageInRect(image, CGRectMake(floor(MAX(0, x)), floor(MAX(0, y)), 1, 1));
    if (!pixel)
        return nil;

    uint8_t parts[4] = {0, 0, 0, 0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(parts, 1, 1, 8, 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (context)
    {
        CGContextDrawImage(context, CGRectMake(0, 0, 1, 1), pixel);
        CGContextRelease(context);
    }

    CGImageRelease(pixel);
    if (!context)
        return nil;

    CGFloat alpha = parts[3] / 255.0;
    if (alpha <= 0)
        return UIColor.clearColor;

    return [UIColor colorWithRed:MIN(1, parts[0] / 255.0 / alpha) green:MIN(1, parts[1] / 255.0 / alpha) blue:MIN(1, parts[2] / 255.0 / alpha) alpha:alpha];
}

/// The part of an image view its image is drawn in, in the view's own coordinates.
- (CGRect)placeOfImageIn:(UIImageView *)imageView
{
    CGRect bounds = imageView.bounds;
    CGSize size = imageView.image.size;
    if (size.width <= 0 || size.height <= 0)
        return bounds;

    CGFloat left = CGRectGetMinX(bounds), top = CGRectGetMinY(bounds);
    CGFloat right = CGRectGetMaxX(bounds) - size.width, bottom = CGRectGetMaxY(bounds) - size.height;
    CGFloat middleX = (left + right) / 2, middleY = (top + bottom) / 2;
    CGPoint origin;
    switch (imageView.contentMode)
    {
        case UIViewContentModeScaleAspectFit:
        {
            CGFloat fit = MIN(bounds.size.width / size.width, bounds.size.height / size.height);
            size = CGSizeMake(size.width * fit, size.height * fit);
            origin = CGPointMake(CGRectGetMidX(bounds) - size.width / 2, CGRectGetMidY(bounds) - size.height / 2);
            break;
        }
        case UIViewContentModeCenter: origin = CGPointMake(middleX, middleY); break;
        case UIViewContentModeTop: origin = CGPointMake(middleX, top); break;
        case UIViewContentModeBottom: origin = CGPointMake(middleX, bottom); break;
        case UIViewContentModeLeft: origin = CGPointMake(left, middleY); break;
        case UIViewContentModeRight: origin = CGPointMake(right, middleY); break;
        case UIViewContentModeTopLeft: origin = CGPointMake(left, top); break;
        case UIViewContentModeTopRight: origin = CGPointMake(right, top); break;
        case UIViewContentModeBottomLeft: origin = CGPointMake(left, bottom); break;
        case UIViewContentModeBottomRight: origin = CGPointMake(right, bottom); break;
        default: return bounds;
    }

    CGRect place = CGRectIntersection(CGRectMake(origin.x, origin.y, size.width, size.height), bounds);
    return CGRectIsEmpty(place) ? bounds : place;
}

/// How far apart the lines of a text in a font are, as its paragraph style asks for.
- (CGFloat)lineHeightOf:(UIFont *)font paragraph:(NSParagraphStyle *)paragraph
{
    CGFloat height = MAX(font.lineHeight * (paragraph.lineHeightMultiple > 0 ? paragraph.lineHeightMultiple : 1), paragraph.minimumLineHeight);
    if (paragraph.maximumLineHeight > 0)
        height = MIN(height, paragraph.maximumLineHeight);

    // the fonts of the system's text styles ask for more space between lines
    return height + font.leading + paragraph.lineSpacing;
}

/// Whether a label chooses where in itself it draws its text, as one that keeps a space around the text does.
- (BOOL)placesItsText:(UILabel *)label
{
    Class labelClass = label.class;
    NSNumber* known = _placingLabels[labelClass];
    if (known == nil)
    {
        BOOL isSystem = [NSStringFromClass(labelClass) hasPrefix:@"UI"] || [NSStringFromClass(labelClass) hasPrefix:@"_UI"];
        known = @(!isSystem && [labelClass instanceMethodForSelector:@selector(drawTextInRect:)] != [UILabel instanceMethodForSelector:@selector(drawTextInRect:)]);
        _placingLabels[(id<NSCopying>)labelClass] = known;
    }

    return known.boolValue;
}

/// The box around what is drawn into a place, or null when nothing is or the place is too large to look at.
- (CGRect)boxDrawnIn:(CGRect)bounds by:(void (^)(CGContextRef context))draw
{
    size_t across = (size_t)ceil(bounds.size.width), down = (size_t)ceil(bounds.size.height);
    if (!across || !down || across > kCountlySRLargestDrawnLabel || down > kCountlySRLargestDrawnLabel)
        return CGRectNull;

    NSMutableData* data = [NSMutableData dataWithLength:across * down];
    CGContextRef context = CGBitmapContextCreate(data.mutableBytes, across, down, 8, across, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
    if (!context)
        return CGRectNull;

    CGContextTranslateCTM(context, -bounds.origin.x, down + bounds.origin.y);
    CGContextScaleCTM(context, 1, -1);
    UIGraphicsPushContext(context);
    draw(context);
    UIGraphicsPopContext();
    CGContextRelease(context);

    const uint8_t* pixels = data.bytes;
    size_t left = across, right = 0, top = down, bottom = 0;
    for (size_t y = 0; y < down; y++)
    {
        for (size_t x = 0; x < across; x++)
        {
            if (pixels[y * across + x] < 32)
                continue;

            left = MIN(left, x);
            right = MAX(right, x);
            top = MIN(top, y);
            bottom = MAX(bottom, y);
        }
    }

    if (left > right || top > bottom)
        return CGRectNull;

    return CGRectMake(bounds.origin.x + left, bounds.origin.y + top, right - left + 1, bottom - top + 1);
}

/// Where a label that places its text itself draws it, or null when that can not be told. The label draws the text once
/// into memory for this, and only the box around it is kept, until the label changes.
- (CGRect)drawnTextBoxOf:(UILabel *)label font:(UIFont *)font
{
    CGRect bounds = label.bounds;
    NSArray* key = @[label.text, font, @(bounds.size.width), @(bounds.size.height), @(label.numberOfLines), @(label.textAlignment)];
    NSArray* known = objc_getAssociatedObject(label, &kCountlySRDrawnTextKey);
    if ([known.firstObject isEqual:key])
        return [known[1] CGRectValue];

    CGRect found = [self boxDrawnIn:bounds by:^(CGContextRef context) {
        [label drawTextInRect:bounds];
    }];
    objc_setAssociatedObject(label, &kCountlySRDrawnTextKey, @[key, [NSValue valueWithCGRect:found]], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return found;
}

/// The part of a label its lines are drawn in, in the middle of its height, and how far apart the lines are.
- (CGRect)placeOfTextIn:(UILabel *)label font:(UIFont *)font lineHeight:(CGFloat *)lineHeight
{
    CGRect bounds = label.bounds;
    CGFloat height = font.lineHeight;
    CGFloat pitch = height;
    CGRect drawn = [self placesItsText:label] ? [self drawnTextBoxOf:label font:font] : CGRectNull;
    if (!CGRectIsNull(drawn) && height > 0)
    {
        // letters fill a line only in part, so the lines are those the box reaches into
        pitch = height + font.leading;
        CGFloat lines = floor(drawn.size.height / pitch) + 1;
        height = pitch;
        *lineHeight = pitch;
        // a player's font can run a little wider, and would break the lines of a longer text earlier
        CGFloat play = lines > 1 ? drawn.size.width * 0.04 : 1;
        CGFloat start = label.textAlignment == NSTextAlignmentRight || (label.textAlignment == NSTextAlignmentNatural && [self startsRight:label]) ? drawn.origin.x - play : label.textAlignment == NSTextAlignmentCenter ? drawn.origin.x - play / 2 : drawn.origin.x;
        return CGRectMake(start, CGRectGetMidY(drawn) - lines * height / 2, drawn.size.width + play, lines * height);
    }

    if (bounds.size.height > height * 1.5)
    {
        // the text has to be laid out to know its lines, so what came out is kept until the label changes
        NSArray* key = @[label.text, label.font, @(bounds.size.width), @(bounds.size.height), @(label.numberOfLines)];
        NSArray* known = objc_getAssociatedObject(label, &kCountlySRTextPlaceKey);
        if (![known.firstObject isEqual:key])
        {
            CGFloat measured = [label textRectForBounds:bounds limitedToNumberOfLines:label.numberOfLines].size.height;
            NSParagraphStyle* paragraph = [label.attributedText attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL];
            CGFloat expected = [self lineHeightOf:font paragraph:paragraph];
            NSInteger lines = MAX(1, lround(measured / MAX(1, expected)));
            known = @[key, @(measured), @(measured / lines)];
            objc_setAssociatedObject(label, &kCountlySRTextPlaceKey, known, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        height = [known[1] doubleValue];
        pitch = [known[2] doubleValue];
    }

    // a label lower than its line has the letters in its middle, not at the top of the line
    if (pitch > 0)
        *lineHeight = height > bounds.size.height && bounds.size.height > 0 && pitch == font.lineHeight ? bounds.size.height : pitch;

    if (height <= 0 || height >= bounds.size.height)
        return bounds;

    return CGRectMake(bounds.origin.x, bounds.origin.y + (bounds.size.height - height) / 2, bounds.size.width, height);
}

/// The text of a React Native text view, or nil when it has none or can not tell it.
- (NSAttributedString *)textOfParagraph:(UIView *)paragraph
{
    if (![paragraph respondsToSelector:@selector(attributedText)])
        return nil;

    NSAttributedString* text = [(id)paragraph attributedText];
    return [text isKindOfClass:NSAttributedString.class] && text.length ? text : nil;
}

/// What a React Native text says, with room for the views between its words, which are read as views.
- (NSString *)wordsOfParagraph:(NSAttributedString *)text font:(UIFont *)font
{
    NSMutableString* words = [text.string mutableCopy];
    CGFloat space = [@"\u00A0" sizeWithAttributes:@{NSFontAttributeName: font}].width;
    [text enumerateAttribute:NSAttachmentAttributeName inRange:NSMakeRange(0, text.length) options:NSAttributedStringEnumerationReverse usingBlock:^(NSTextAttachment* attachment, NSRange range, BOOL* stop) {
        if (!attachment)
            return;

        NSUInteger spaces = space > 0 ? MIN(kCountlySRMaxText, (NSUInteger)lround(attachment.bounds.size.width / space)) : 1;
        [words replaceCharactersInRange:range withString:[@"" stringByPaddingToLength:spaces withString:@"\u00A0" startingAtIndex:0]];
    }];

    return words;
}

/// The part of a React Native text view its lines are in. The view does not tell the space it keeps around the text, so
/// that is taken from where the text is drawn, once until the text or the size changes.
- (CGRect)placeOfParagraph:(NSAttributedString *)text in:(UIView *)paragraph drawnBy:(UIView *)drawing alignment:(NSTextAlignment)alignment lineHeight:(CGFloat)lineHeight
{
    CGRect bounds = paragraph.bounds;
    // the view is drawn some time after its text is set, and is read again until then
    if (!drawing.layer.contents)
        return bounds;

    NSArray* key = @[text.string, @(bounds.size.width), @(bounds.size.height), @(lineHeight), @(alignment)];
    NSArray* known = objc_getAssociatedObject(paragraph, &kCountlySRParagraphKey);
    if ([known.firstObject isEqual:key])
        return [known[1] CGRectValue];

    CGRect place = bounds;
    CGRect drawn = [self boxDrawnIn:bounds by:^(CGContextRef context) {
        [drawing.layer renderInContext:context];
    }];
    if (!CGRectIsNull(drawn))
    {
        BOOL isMultiline = drawn.size.height > lineHeight * 1.2;
        CGFloat left = drawn.origin.x - bounds.origin.x, right = CGRectGetMaxX(bounds) - CGRectGetMaxX(drawn);
        // letters start a little inside their line, and a player's font can run a little wider
        CGFloat space = alignment == NSTextAlignmentCenter ? (isMultiline ? MIN(left, right) - drawn.size.width * 0.02 : 0) : (alignment == NSTextAlignmentRight ? right : left) - 1;
        if (space > 2)
            place = CGRectInset(place, space, 0);

        CGFloat height = isMultiline ? ceil(drawn.size.height / lineHeight) * lineHeight : lineHeight;
        if (bounds.size.height - height > 2)
        {
            place.origin.y = MIN(MAX(bounds.origin.y, round(CGRectGetMidY(drawn) - height / 2)), CGRectGetMaxY(bounds) - height);
            place.size.height = height;
        }
    }

    objc_setAssociatedObject(paragraph, &kCountlySRParagraphKey, @[key, [NSValue valueWithCGRect:place]], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return place;
}

/// The layers in a layer in the order they are drawn in.
- (NSArray<CALayer *> *)layersAsDrawn:(NSArray<CALayer *> *)layers
{
    for (CALayer* layer in layers)
    {
        if (layer.zPosition != layers.firstObject.zPosition)
        {
            return [layers sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(CALayer* first, CALayer* second) {
                return first.zPosition < second.zPosition ? NSOrderedAscending : first.zPosition > second.zPosition ? NSOrderedDescending : NSOrderedSame;
            }];
        }
    }

    return layers;
}

/// The views in a view in the order they are drawn in.
- (NSArray<UIView *> *)viewsAsDrawn:(NSArray<UIView *> *)views
{
    for (UIView* view in views)
    {
        if (view.layer.zPosition != views.firstObject.layer.zPosition)
        {
            return [views sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(UIView* first, UIView* second) {
                CGFloat before = first.layer.zPosition, after = second.layer.zPosition;
                return before < after ? NSOrderedAscending : before > after ? NSOrderedDescending : NSOrderedSame;
            }];
        }
    }

    return views;
}

/// Whether the app marked a view, or the text it gave a marker, to be shown where every text is masked.
- (BOOL)isMarkedAsShown:(UIView *)view
{
    return objc_getAssociatedObject(view, &kCountlySRShownKey) || ([view isKindOfClass:CountlySessionReplayMarkerView.class] && ((CountlySessionReplayMarkerView *)view).showsText);
}

/// Reads a view and the views inside it, and notes what is masked or blocked, whose look is held.
- (void)visit:(UIView *)view parent:(NSInteger)parentID offset:(CGPoint)offset clip:(CGRect)clip masked:(BOOL)masked scene:(NSMutableArray<NSArray *> *)scene
{
    NSUInteger first = scene.count;
    CLYSRHides hidesAround = _hidesHere;
    if (hidesAround != CLYSRHidesNothing && [self isMarkedAsShown:view])
        _hidesHere = self.hidesOfShownTexts;

    [self readView:view parent:parentID offset:offset clip:clip masked:masked scene:scene];
    _hidesHere = hidesAround;
    if (scene.count > first && (objc_getAssociatedObject(view, &kCountlySRMaskedKey) || objc_getAssociatedObject(view, &kCountlySRBlockedKey) || [self isLayerInMaskMarker:view.layer]))
        [self hideNodesOf:scene from:first];
}

/// Reads a view as a node when it draws something or has to hold the nodes below it, then reads the views inside it.
- (void)readView:(UIView *)view parent:(NSInteger)parentID offset:(CGPoint)offset clip:(CGRect)clip masked:(BOOL)masked scene:(NSMutableArray<NSArray *> *)scene
{
    if (scene.count >= kCountlySRMaxNodes || view.isHidden || [self isMaskOfSystem:view])
        return;

    // a view in an animation is read as it is drawn now, not as it will be
    CGRect frame = view.frame;
    CGFloat alpha = view.alpha;
    CGSize ownScale = CountlySRScale(view.layer);
    if (view.layer.animationKeys.count)
    {
        CALayer* shown = view.layer.presentationLayer;
        if (shown)
        {
            frame = shown.frame;
            ownScale = CountlySRScale(shown);
            alpha = shown.opacity;
        }
    }

    if (alpha < 0.01)
        return;

    if (frame.size.width <= 0 || frame.size.height <= 0 || ownScale.width < 0.001 || ownScale.height < 0.001)
        return;

    if (!CGRectIntersectsRect(CGRectInset(clip, -_cullBand.width, -_cullBand.height), frame))
        return;

    CLYSRMarkerEffect markerEffect = [self markerEffectOnView:view];
    if (markerEffect == CLYSRMarkerEffectBlock)
        return;

    CGRect bounds = view.bounds;
    UITraitCollection* traits = view.traitCollection;
    masked = masked || _hasMarkerNotLaidOut || objc_getAssociatedObject(view, &kCountlySRMaskedKey) != nil;
    CGFloat blur = [self blurOfLayer:view.layer];
    masked = masked || blur >= kCountlySRUnreadableBlur || [self isTypedIn:view] || [self isMenuOfHidden:view];
    // a marker masks only what overlaps it, so its effect is not passed on to the views inside
    BOOL masksText = masked || _hidesHere >= CLYSRHidesText || markerEffect == CLYSRMarkerEffectMask;
    // only a part of the text will show
    NSInteger partFlag = !masksText && _hidesHere == CLYSRHidesPart ? CLYSRFlagPart : 0;

    CLYSRKind kind = CLYSRKindSurface;
    NSInteger flags = 0;
    NSString* text = nil;
    UIFont* font = nil;
    UIColor* textColor = nil;
    NSTextAlignment alignment = NSTextAlignmentNatural;
    UIColor* background = view.backgroundColor;
    // a view can hand its color on to the views inside it and paint nothing itself; only a label, or a view that draws
    // itself, paints a color its layer does not have
    if (background && !view.layer.backgroundColor && !view.layer.contents && ![view isKindOfClass:UILabel.class])
        background = nil;

    if ([view.layer animationForKey:@"backgroundColor"] && view.layer.presentationLayer.backgroundColor)
        background = [UIColor colorWithCGColor:view.layer.presentationLayer.backgroundColor];

    CGFloat radius = CountlySRCornerRadius(view.layer);
    BOOL leaf = NO;
    BOOL isPictureControl = NO;
    BOOL isVibrant = NO;
    BOOL tintsPictures = NO;
    BOOL masksChildren = NO;
    BOOL isBlur = NO;
    NSString* padding = nil;
    NSArray<UIView *>* children = nil;
    // where in the view its text or its picture is, and the line height of the text
    CGRect place = bounds;
    CGFloat lineHeight = 0;
    UIColor* spinnerColor = nil;
    BOOL isHollow = NO;
    // the color of the picture, which is not the color of the view behind it
    UIColor* pictureColor = nil;
    CGFloat pictureRadius = 0;
    // the borders a layer in the view draws, when the view is read as that layer too
    NSArray<NSString *>* drawnBorders = nil;

    if (objc_getAssociatedObject(view, &kCountlySRBlockedKey))
    {
        kind = CLYSRKindBlocked;
        leaf = YES;
    }
    else if ([view isKindOfClass:CountlySessionReplayMarkerView.class] && ((CountlySessionReplayMarkerView *)view).mode == CountlySessionReplayMarkerModeText)
    {
        CountlySessionReplayMarkerView* marker = (CountlySessionReplayMarkerView *)view;
        leaf = YES;
        if (marker.isActive && marker.text.length)
        {
            kind = CLYSRKindText;
            flags |= CLYSRFlagClip;
            text = [self cutText:marker.text];
            font = [self fontFittingText:text inSize:bounds.size];
            textColor = UIColor.labelColor;
            flags |= partFlag;
            if (masksText)
            {
                text = [self maskedText:text];
                flags |= CLYSRFlagMasked;
            }
        }
    }
    else if ((kind = [self specialKindForView:view]) != CLYSRKindSurface)
    {
        leaf = YES;
        // a video need not fill its player
        place = [self placeOfVideoIn:view.layer];
    }
    else if (_hostingDepth && [self drawnContentOfLayer:view.layer] != CLYSRDrawnContentNone)
    {
        CLYSRDrawnContent content = [self drawnContentOfLayer:view.layer];
        if (content == CLYSRDrawnContentText && [self isTextMarkerOverLayer:view.layer])
            return;

        leaf = YES;
        kind = [self kindOfDrawnContent:content ofLayer:view.layer box:&place color:&pictureColor radius:&radius];
        if (CGRectIsNull(place))
            return;

        pictureRadius = radius;
    }
    else if ([view isKindOfClass:UITextField.class])
    {
        UITextField* field = (UITextField *)view;
        kind = CLYSRKindField;
        flags |= CLYSRFlagField | CLYSRFlagClip;
        // only the views the app put beside the text are read, with their texts hidden
        NSMutableArray<UIView *>* beside = NSMutableArray.new;
        if (field.leftView.superview)
            [beside addObject:field.leftView];

        if (field.rightView.superview)
            [beside addObject:field.rightView];

        children = beside;
        masksChildren = YES;
        if ([field isKindOfClass:UISearchTextField.class] && field.borderStyle == UITextBorderStyleRoundedRect && !background)
        {
            // the system paints its search field itself
            background = UIColor.tertiarySystemFillColor;
            radius = MIN(10, bounds.size.height / 2);
        }
        else if (field.borderStyle == UITextBorderStyleRoundedRect)
        {
            radius = MAX(radius, 5);
        }

        for (UIView* behind in background ? @[] : field.subviews)
        {
            // an image the app gave the field to be painted with
            UIImage* image = [behind isKindOfClass:UIImageView.class] && CGSizeEqualToSize(behind.bounds.size, bounds.size) ? ((UIImageView *)behind).image : nil;
            CGFloat fillRadius = 0;
            UIEdgeInsets margins = UIEdgeInsetsZero;
            UIColor* fill = image && !behind.isHidden ? [self fillOfImage:image radius:&fillRadius margins:&margins] : nil;
            if (!fill)
                continue;

            background = image.renderingMode == UIImageRenderingModeAlwaysTemplate ? [behind.tintColor colorWithAlphaComponent:CGColorGetAlpha(behind.tintColor.CGColor) * CGColorGetAlpha(fill.CGColor)] : fill;
            radius = MAX(radius, fillRadius);
            break;
        }

        CGRect textRect = field.isEditing ? [field editingRectForBounds:bounds] : [field textRectForBounds:bounds];
        if (!CGRectIsEmpty(textRect))
            padding = [NSString stringWithFormat:@"%ld %ld", lround(MAX(0, textRect.origin.x - bounds.origin.x) * _scale.width * ownScale.width), lround(MAX(0, CGRectGetMaxX(bounds) - CGRectGetMaxX(textRect)) * _scale.width * ownScale.width)];

        font = field.font;
        textColor = field.textColor;
        alignment = field.textAlignment;
        if (field.text.length)
        {
            // what was typed is never recorded, only how long it is, and not even that for a secret
            BOOL isSecret = [self isSecretField:field];
            NSUInteger shown = isSecret ? kCountlySRSecretMaskLength : MIN(field.text.length, kCountlySRMaxText);
            if (!isSecret && _hidesHere < CLYSRHidesText)
                [_sensitiveTexts noteTyped:field.text hint:field.textContentType];

            text = [@"" stringByPaddingToLength:shown withString:@"*" startingAtIndex:0];
            flags |= CLYSRFlagMasked;
        }
        else if (field.placeholder.length)
        {
            text = masksText ? [self maskedText:[self cutText:field.placeholder]] : [self cutText:field.placeholder];
            NSDictionary* look = [field.attributedPlaceholder attributesAtIndex:0 effectiveRange:NULL];
            textColor = look[NSForegroundColorAttributeName] ?: UIColor.placeholderTextColor;
            font = look[NSFontAttributeName] ?: font;
            flags |= partFlag;
            if (masksText)
                flags |= CLYSRFlagMasked;
        }
    }
    else if ([view isKindOfClass:UITextView.class])
    {
        UITextView* textView = (UITextView *)view;
        // of the views inside only a label the app put there as a hint is read, and only while nothing is typed
        NSMutableArray<UIView *>* hints = NSMutableArray.new;
        for (UIView* subview in textView.text.length ? @[] : textView.subviews)
        {
            if ([subview isKindOfClass:UILabel.class])
                [hints addObject:subview];
        }

        children = hints;
        font = textView.font;
        textColor = textView.textColor;
        alignment = textView.textAlignment;
        flags |= CLYSRFlagClip;
        if (textView.isEditable)
        {
            kind = CLYSRKindField;
            flags |= CLYSRFlagField;
            if (textView.text.length)
            {
                if (_hidesHere < CLYSRHidesText)
                    [_sensitiveTexts noteTyped:textView.text hint:textView.textContentType];

                text = [@"" stringByPaddingToLength:MIN(textView.text.length, kCountlySRMaxText) withString:@"*" startingAtIndex:0];
                flags |= CLYSRFlagMasked;
            }
        }
        else if (textView.text.length)
        {
            kind = CLYSRKindText;
            NSDictionary* first = [textView.textStorage attributesAtIndex:0 effectiveRange:NULL];
            font = first[NSFontAttributeName] ?: font;
            textColor = first[NSForegroundColorAttributeName] ?: textColor;
            lineHeight = [self lineHeightOf:font paragraph:first[NSParagraphStyleAttributeName]];
            // the text is in the content, inside its margins, which a scrolled view shows a part of
            UIEdgeInsets margins = textView.textContainerInset;
            margins.left += textView.textContainer.lineFragmentPadding;
            margins.right += textView.textContainer.lineFragmentPadding;
            CGRect filled = UIEdgeInsetsInsetRect(CGRectMake(0, 0, bounds.size.width, MAX(bounds.size.height, textView.contentSize.height)), margins);
            if (filled.size.width > 0 && filled.size.height > 0)
                place = filled;

            text = [self cutText:textView.text];
            flags |= partFlag;
            if (masksText)
            {
                text = [self maskedText:text];
                flags |= CLYSRFlagMasked;
            }
        }
    }
    else if ([view isKindOfClass:UISwitch.class])
    {
        // its track in the color of its state, with the knob on the side it is on
        UISwitch* control = (UISwitch *)view;
        BOOL startsRight = [self startsRight:control];
        CGFloat knob = MAX(0, bounds.size.height - 4);
        flags |= CLYSRFlagField;
        if (control.isOn)
            flags |= CLYSRFlagChecked;
        leaf = YES;
        background = control.isOn ? control.onTintColor ?: UIColor.systemGreenColor : UIColor.secondarySystemFillColor;
        radius = bounds.size.height / 2;
        pictureColor = control.thumbTintColor ?: UIColor.whiteColor;
        pictureRadius = knob / 2;
        place = CGRectMake(control.isOn != startsRight ? CGRectGetMaxX(bounds) - knob - 2 : CGRectGetMinX(bounds) + 2, CGRectGetMinY(bounds) + 2, knob, knob);
    }
    else if ([view isKindOfClass:UIProgressView.class])
    {
        // drawn from pictures, so it is read as its two colors and how far it is
        UIProgressView* progressView = (UIProgressView *)view;
        leaf = YES;
        background = progressView.trackTintColor ?: UIColor.systemFillColor;
        radius = progressView.progressViewStyle == UIProgressViewStyleBar ? radius : bounds.size.height / 2;
        pictureColor = progressView.progressTintColor ?: progressView.tintColor;
        pictureRadius = radius;
        CGFloat progress = MAX(0, MIN(1, progressView.progress));
        place.size.width = bounds.size.width * progress;
        if ([self startsRight:view])
            place.origin.x = CGRectGetMaxX(bounds) - place.size.width;
    }
    else if ([view isKindOfClass:UIActivityIndicatorView.class])
    {
        // drawn from pictures that turn, so it is read as a ring of dots in its color
        leaf = YES;
        CGSize size = view.intrinsicContentSize;
        CGFloat side = MIN(size.width > 0 ? size.width : 20, MIN(bounds.size.width, bounds.size.height));
        place = CGRectMake(CGRectGetMidX(bounds) - side / 2, CGRectGetMidY(bounds) - side / 2, side, side);
        spinnerColor = ((UIActivityIndicatorView *)view).color ?: UIColor.secondaryLabelColor;
    }
    else if ([view isKindOfClass:UIPickerView.class] || [view isKindOfClass:UIDatePicker.class])
    {
        // the chosen value can be personal, so the picker is a field without its content
        kind = CLYSRKindField;
        flags |= CLYSRFlagField;
        leaf = YES;
    }
    else if ([view isKindOfClass:UILabel.class] && ((UILabel *)view).text.length)
    {
        UILabel* label = (UILabel *)view;
        kind = CLYSRKindText;
        flags |= CLYSRFlagClip;
        leaf = YES;
        font = label.font;
        textColor = label.textColor;
        alignment = label.textAlignment;
        if ([self placesItsText:label])
        {
            // such a label can draw a styled text without taking over its font and color
            NSDictionary* first = [label.attributedText attributesAtIndex:0 effectiveRange:NULL];
            font = first[NSFontAttributeName] ?: font;
            textColor = first[NSForegroundColorAttributeName] ?: textColor;
        }
        else if (_alertActionClass && [label.superview.superview isKindOfClass:_alertActionClass] && [textColor isEqual:UIColor.labelColor])
        {
            // the system draws the buttons of an alert in the tint, which their labels do not say
            textColor = label.tintColor;
        }

        lineHeight = font.lineHeight;
        place = [self placeOfTextIn:label font:font lineHeight:&lineHeight];
        text = [self cutText:label.text];
        flags |= partFlag;
        if (masksText)
        {
            text = [self maskedText:text];
            flags |= CLYSRFlagMasked;
        }
    }
    else if (_paragraphClass && [view isKindOfClass:_paragraphClass])
    {
        UIView* drawing = nil;
        NSMutableArray<UIView *>* inside = NSMutableArray.new;
        for (UIView* subview in view.subviews)
        {
            if ([NSStringFromClass(subview.class) isEqualToString:@"RCTParagraphTextView"])
                drawing = subview;
            else
                [inside addObject:subview];
        }

        // the views React Native puts between the words
        children = inside;
        // its color and its borders can be in layers behind the text
        for (CALayer* sublayer in view.layer.sublayers)
        {
            if (![self isLayerOfApp:sublayer in:view])
                continue;

            CGFloat borderRadius = 0;
            NSArray<NSString *>* borders = [self bordersOfPictureIn:sublayer radius:&borderRadius];
            drawnBorders = borders ?: drawnBorders;
            if (sublayer.backgroundColor)
                background = [UIColor colorWithCGColor:sublayer.backgroundColor];

            radius = MAX(radius, MAX(borderRadius, CountlySRCornerRadius(sublayer)));
        }

        NSAttributedString* styled = [self textOfParagraph:view];
        if (styled)
        {
            kind = CLYSRKindText;
            flags |= CLYSRFlagClip;
            NSDictionary* first = [styled attributesAtIndex:0 effectiveRange:NULL];
            NSParagraphStyle* paragraph = first[NSParagraphStyleAttributeName];
            font = first[NSFontAttributeName] ?: [UIFont systemFontOfSize:14];
            textColor = first[NSForegroundColorAttributeName] ?: UIColor.blackColor;
            // with no alignment of its own it is on the side the screen starts on, whatever its language is
            alignment = paragraph ? paragraph.alignment : NSTextAlignmentNatural;
            if (alignment == NSTextAlignmentNatural)
                alignment = [self startsRight:view] ? NSTextAlignmentRight : NSTextAlignmentLeft;

            lineHeight = [self lineHeightOf:font paragraph:paragraph];
            place = [self placeOfParagraph:styled in:view drawnBy:drawing alignment:alignment lineHeight:lineHeight];
            text = [self cutText:[self wordsOfParagraph:styled font:font]];
            flags |= partFlag;
            if (masksText)
            {
                text = [self maskedText:text];
                flags |= CLYSRFlagMasked;
            }
        }
    }
    else if ([view isKindOfClass:UIImageView.class] && ((UIImageView *)view).image.size.width > 0 && ((UIImageView *)view).image.size.height > 0 && !_pictureControlDepth)
    {
        UIImageView* imageView = (UIImageView *)view;
        kind = CLYSRKindImage;
        leaf = !view.subviews.count;
        UIImage* image = imageView.image;
        BOOL isTinted = image.isSymbolImage || image.renderingMode == UIImageRenderingModeAlwaysTemplate || (_tintingDepth && image.renderingMode == UIImageRenderingModeAutomatic);
        CGFloat fillRadius = 0;
        UIEdgeInsets margins = UIEdgeInsetsZero;
        UIColor* fill = [self fillOfImage:image radius:&fillRadius margins:&margins];
        if (fill)
        {
            // an image that is one color to stretch is the color of the view
            kind = CLYSRKindSurface;
            if ([NSStringFromClass(view.class) containsString:@"BackgroundShadow"])
                fill = [self lineOfBar:imageView fill:fill];
            else if (isTinted)
                fill = [imageView.tintColor colorWithAlphaComponent:CGColorGetAlpha(imageView.tintColor.CGColor) * CGColorGetAlpha(fill.CGColor)];

            CGRect filled = UIEdgeInsetsInsetRect(bounds, margins);
            fillRadius = MIN(fillRadius, MIN(filled.size.width, filled.size.height) / 2);
            if (MAX(MAX(margins.left, margins.right), MAX(margins.top, margins.bottom)) < 1 || CGRectIsEmpty(filled) || filled.size.width < 0 || filled.size.height < 0)
            {
                background = fill;
                radius = MAX(radius, fillRadius);
            }
            else
            {
                place = filled;
                pictureColor = fill;
                pictureRadius = fillRadius;
            }
        }
        else if ([NSStringFromClass(view.superview.class) hasSuffix:@"BarBackground"])
        {
            // the image a bar is painted with, often a color that fades out, is the color of its middle
            kind = CLYSRKindSurface;
            background = image.CGImage ? [self colorOfImage:image.CGImage atX:CGImageGetWidth(image.CGImage) / 2 y:CGImageGetHeight(image.CGImage) / 2] : nil;
        }
        else if (!isTinted && MIN(bounds.size.width, bounds.size.height) > kCountlySRLargestIcon && [self isHollow:image])
        {
            // a frame around other views, which as a picture box would cover them
            kind = CLYSRKindSurface;
            isHollow = YES;
        }
        else if ([self paintsOnlyEdges:image] || [self isShadowBesideScreen:view])
        {
            kind = CLYSRKindSurface;
        }
        else
        {
            place = [self placeOfImageIn:imageView];
            pictureRadius = CGRectEqualToRect(place, bounds) ? radius : 0;
            // an icon is a light box in its tint color, any other picture is a box
            if (isTinted)
            {
                // vibrancy draws what is inside it in a tone of its own, not in its tint
                UIColor* tint = _vibrancyDepth ? UIColor.secondaryLabelColor : [self isAccessoryOfCell:view] ? UIColor.tertiaryLabelColor : imageView.tintColor;
                pictureColor = [[tint resolvedColorWithTraitCollection:traits] colorWithAlphaComponent:0.35];
                pictureRadius = MIN(place.size.width, place.size.height) / 4;
                // over a color of its own the icon leaves the edges free, or the color would look like another one
                if (background && CGColorGetAlpha(background.CGColor) > 0 && CGRectEqualToRect(place, bounds))
                    place = CGRectInset(place, place.size.width / 4, place.size.height / 4);
            }
        }
    }
    else if ([view isKindOfClass:UISegmentedControl.class])
    {
        // drawn from pictures, so it is read as the tone it has, with its labels and the chosen segment
        BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
        background = [UIColor colorWithRed:0.46 green:0.46 blue:0.5 alpha:dark ? 0.24 : 0.12];
        radius = 8;
        isPictureControl = YES;
    }
    else if ([view isKindOfClass:UIButton.class] && [self isDrawnByItself:view])
    {
        kind = CLYSRKindImage;
        leaf = YES;
        pictureRadius = radius;
    }
    else if ([view isKindOfClass:UIButton.class])
    {
        UIButton* button = (UIButton *)view;
        kind = CLYSRKindButton;
        tintsPictures = button.buttonType == UIButtonTypeSystem;
        UIButtonConfiguration* configuration = [button.configuration updatedConfigurationForButton:button];
        if (configuration)
        {
            if (configuration.background.backgroundColor)
                background = configuration.background.backgroundColor;

            radius = configuration.cornerStyle == UIButtonConfigurationCornerStyleCapsule ? bounds.size.height / 2 : configuration.background.cornerRadius;
        }
    }
    else if ([view isKindOfClass:UIVisualEffectView.class])
    {
        // a blur is drawn as the tone it gives, with what the app put on it; vibrancy and no effect draw nothing themselves
        isVibrant = [((UIVisualEffectView *)view).effect isKindOfClass:UIVibrancyEffect.class];
        if (!isVibrant && [self isBlur:(UIVisualEffectView *)view])
        {
            // the handle of a sheet is a blur in a tone of its own
            isBlur = ![NSStringFromClass(view.superview.class) hasSuffix:@"Grabber"];
            background = isBlur ? [self toneOfBlur:(UIVisualEffectView *)view dark:traits.userInterfaceStyle == UIUserInterfaceStyleDark] : UIColor.tertiaryLabelColor;
        }

        children = @[((UIVisualEffectView *)view).contentView];
    }
    else if ([view isKindOfClass:UIScrollView.class])
    {
        kind = CLYSRKindScroll;
        flags |= CLYSRFlagClip;
    }
    else if ([view isKindOfClass:UITabBar.class])
    {
        tintsPictures = YES;
    }
    else if ([self isDrawnByItself:view] && ![self isDrawnAroundAnother:view])
    {
        kind = CLYSRKindImage;
        leaf = YES;
        pictureRadius = radius;
    }

    BOOL clips = view.clipsToBounds || (flags & CLYSRFlagClip);
    if (clips)
        flags |= CLYSRFlagClip;

    // vibrancy draws a line inside it in the tone of a separator, not in the white it is given
    if (_vibrancyDepth && background && MIN(frame.size.width, frame.size.height) <= 1)
        background = UIColor.separatorColor;

    CGFloat strength = CountlySRLineStrength(frame.size, _scale) * CountlySRBlurStrength(blur, bounds.size);
    NSString* backgroundColor = CountlySRColor(background, traits, strength);
    if (!backgroundColor.length && view.layer.backgroundColor && !background)
        backgroundColor = CountlySRColor([UIColor colorWithCGColor:view.layer.backgroundColor], nil, strength);

    if (!backgroundColor.length && !background)
        backgroundColor = [self fillOfLayer:view.layer box:NULL radius:NULL];

    if (!backgroundColor.length && !background && kind == CLYSRKindSurface && !pictureColor && (backgroundColor = [self fillOfSector:view.layer]).length)
        radius = bounds.size.width / 2;

    if (!backgroundColor.length && !background && kind == CLYSRKindSurface && !pictureColor && (pictureColor = [self iconColorOfLayer:view.layer]))
    {
        kind = CLYSRKindImage;
        leaf = YES;
        pictureRadius = MIN(bounds.size.width, bounds.size.height) / 4;
    }

    if (!backgroundColor.length && view == _lowestWindow)
        backgroundColor = @"rgb(0, 0, 0)";

    if (!pictureColor && CGRectEqualToRect(place, bounds))
        pictureRadius = radius;

    // what a mask leaves of the view is read as the view
    CGRect box = bounds;
    CGFloat maskRadius = 0;
    CGRect visible = kind == CLYSRKindScroll || kind == CLYSRKindText || kind == CLYSRKindField ? CGRectNull : [self visibleBoxOfLayer:view.layer radius:&maskRadius];
    BOOL isMasked = !CGRectIsNull(visible);
    if (isMasked)
    {
        box = CGRectIntersection(visible, bounds);
        if (CGRectIsEmpty(box))
            return;

        place = CGRectIntersection(place, box);
        if (CGRectIsEmpty(place))
            place = box;

        radius = maskRadius;
        if (!pictureColor)
            pictureRadius = maskRadius;

        clips = YES;
        flags |= CLYSRFlagClip;
    }

    NSString* border = drawnBorders.firstObject ?: CountlySRBorder(view.layer);
    NSString* sides = [NSSet setWithArray:drawnBorders ?: @[]].count > 1 ? [drawnBorders componentsJoinedByString:@";"] : @"";
    if (isHollow && !border.length)
        border = CountlySRHollowBorder;

    NSString* contentBorder = @"";
    if (spinnerColor)
    {
        contentBorder = [NSString stringWithFormat:@"%@ dotted %@", CountlySRPixels(MAX(2, round(place.size.width / 8))), CountlySRColor(spinnerColor, traits, 1)];
        pictureRadius = place.size.width / 2;
    }

    // a player draws a field with a border unless it is told that the field has none
    if (!border.length && kind == CLYSRKindField && ([view isKindOfClass:UITextView.class] || [view isKindOfClass:UISearchTextField.class] || ([view isKindOfClass:UITextField.class] && ((UITextField *)view).borderStyle == UITextBorderStyleNone)))
        border = @"none";

    NSString* shadow = CountlySRShadow(view.layer);
    if (shadow.length && !backgroundColor.length && radius <= 0)
        radius = [self radiusOfContentIn:view.layer];

    // a knob that is a view and no image is as white, and its shadow is not one of its layer
    if (!shadow.length && kind == CLYSRKindSurface && !pictureColor && backgroundColor.length && [self isKnobOfSize:bounds.size radius:radius])
        shadow = kCountlySRKnobShadow;

    // the shadow of a picture is around what the picture covers, not around its margins
    if (kind == CLYSRKindImage && pictureRadius > 0 && !CGRectContainsRect(place, CGRectInset(bounds, 1, 1)) && !backgroundColor.length)
        shadow = @"";

    BOOL hasPaint = backgroundColor.length || border.length || sides.length || shadow.length;
    BOOL emitted = kind != CLYSRKindSurface || hasPaint || pictureColor || spinnerColor || parentID == 0 || clips || alpha < 0.999;

    // a view painted itself, or holding others, is a box with its text or picture inside it, any other is that text or
    // picture, in its place
    BOOL isPicture = kind == CLYSRKindImage || kind == CLYSRKindMedia || (pictureColor && kind == CLYSRKindSurface);
    BOOL movesText = kind == CLYSRKindText && (fabs(place.origin.y - bounds.origin.y) >= 1 || fabs(place.origin.x - bounds.origin.x) >= 1 || fabs(place.size.width - bounds.size.width) >= 1);
    // a text that goes on past the view is cut by it
    BOOL isCut = movesText && !CGRectContainsRect(CGRectInset(bounds, -1, -1), place);
    BOOL hasContent = spinnerColor || (isPicture && (hasPaint || !leaf)) || (movesText && (hasPaint || isCut || children.count));
    CLYSRKind contentKind = pictureColor && kind == CLYSRKindSurface ? CLYSRKindSurface : kind;
    CGRect nodeFrame = !isMasked ? frame : CGRectMake(frame.origin.x + (box.origin.x - bounds.origin.x) * ownScale.width, frame.origin.y + (box.origin.y - bounds.origin.y) * ownScale.height,
        box.size.width * ownScale.width, box.size.height * ownScale.height);
    // the shadow of a knob is a part of its image, and a white knob on white is seen by it alone
    BOOL isKnob = pictureColor && ((_pictureKnobDepth && fabs(place.size.width - place.size.height) < 2) || [self isKnobOfSize:place.size radius:pictureRadius]);
    NSString* knobShadow = isKnob ? kCountlySRKnobShadow : @"";
    if (hasContent)
    {
        kind = CLYSRKindSurface;
    }
    else if (isPicture || movesText)
    {
        nodeFrame = CGRectMake(frame.origin.x + (place.origin.x - bounds.origin.x) * ownScale.width, frame.origin.y + (place.origin.y - bounds.origin.y) * ownScale.height,
            place.size.width * ownScale.width, place.size.height * ownScale.height);
        backgroundColor = CountlySRColor(pictureColor, nil, 1);
        radius = pictureRadius;
        if (isKnob)
            shadow = knobShadow;

        if (_hostingDepth && kind == CLYSRKindSurface && place.size.height < bounds.size.height && [self drawnContentOfLayer:view.layer] == CLYSRDrawnContentText)
            backgroundColor = CountlySRDrawnLines(backgroundColor, bounds.size.height, _usualLine, _scale.height * ownScale.height);
    }

    CGSize parentScale = _scale;
    CGSize parentHolderSize = _holderSize, parentHolderPixels = _holderPixels;
    CGSize holderSize = _holderSize, holderPixels = _holderPixels;
    CGSize scale = CGSizeMake(parentScale.width * ownScale.width, parentScale.height * ownScale.height);
    CGFloat evenScale = MIN(scale.width, scale.height);
    // a text drawn in no color is not seen, and a player would draw it in a color of its own
    if (kind == CLYSRKindText && textColor && !CountlySRColor(textColor, traits, 1).length)
    {
        text = nil;
        font = nil;
        flags &= ~(CLYSRFlagMasked | CLYSRFlagPart);
    }

    // a text with no alignment of its own is on the side the screen starts on
    if (font && alignment == NSTextAlignmentNatural && [self startsRight:view])
        alignment = NSTextAlignmentRight;

    NSString* direction = font && text.length && [self runsFromRight:text] ? @"rtl" : @"";
    NSArray* textStyle = font ? @[
        CountlySRPixels(font.pointSize * evenScale), [self weightOfFont:font], [self familyOfFont:font], [self alignmentName:alignment],
        CountlySRPixels((lineHeight > 0 ? lineHeight : font.lineHeight) * evenScale),
    ] : @[@"", @"", @"", @"", @""];
    NSString* color = CountlySRColor(textColor, traits, 1);
    BOOL isItalic = font && (font.fontDescriptor.symbolicTraits & UIFontDescriptorTraitItalic);

    NSInteger nodeID = parentID;
    CGPoint childOffset = CGPointMake((offset.x + frame.origin.x) / ownScale.width - bounds.origin.x, (offset.y + frame.origin.y) / ownScale.height - bounds.origin.y);
    if (emitted)
    {
        NSArray* style =
        @[
            backgroundColor,
            hasContent ? @"" : color,
            border,
            CountlySRRadius(radius * evenScale, view.layer),
            hasContent ? @"" : textStyle[0],
            hasContent ? @"" : textStyle[1],
            hasContent ? @"" : textStyle[2],
            hasContent ? @"" : textStyle[3],
            alpha >= 0.999 ? @"1" : [NSString stringWithFormat:@"%.2f", alpha],
            shadow,
            hasContent ? @"" : textStyle[4],
        ];
        style = [style arrayByAddingObjectsFromArray:[self laterFields:@[isItalic && !hasContent ? @"italic" : @"", hasContent ? @"" : direction, sides, padding ?: @"", @"", isBlur ? @"blur(20px)" : @""]]];

        nodeID = [self nodeIDForObject:view].integerValue;
        CGRect nodeBox = [self placeOnScreenOf:CGRectOffset(nodeFrame, offset.x, offset.y)];
        // what is in a scroll view is placed in its content, which goes on past its edges
        BOOL scrolls = kind == CLYSRKindScroll;
        holderSize = scrolls ? CGSizeZero : CGSizeMake(nodeFrame.size.width * parentScale.width, nodeFrame.size.height * parentScale.height);
        holderPixels = scrolls ? CGSizeZero : nodeBox.size;
        NSInteger boxFlags = hasContent ? flags & ~(CLYSRFlagMasked | CLYSRFlagPart) : flags;
        NSMutableArray* node = [NSMutableArray arrayWithObjects:
            @(nodeID), @(parentID), @(kind),
            @(nodeBox.origin.x), @(nodeBox.origin.y), @(nodeBox.size.width), @(nodeBox.size.height),
            style, (hasContent ? nil : text) ?: NSNull.null, @(boxFlags), nil];

        if (kind == CLYSRKindScroll)
        {
            // children are placed in the content, and the node carries how far the content is scrolled
            [node addObject:@[@(lround(bounds.origin.x * scale.width)), @(lround(bounds.origin.y * scale.height))]];
            childOffset = CGPointZero;
        }
        else
        {
            childOffset = CGPointMake(-box.origin.x, -box.origin.y);
        }

        [scene addObject:node];

        _scale = scale;
        if (hasContent && place.size.width > 0 && scene.count < kCountlySRMaxNodes)
        {
            NSArray* contentStyle = @[CountlySRColor(pictureColor, traits, 1), color, contentBorder, pictureRadius > 0 ? CountlySRPixels(pictureRadius * evenScale) : @"",
                textStyle[0], textStyle[1], textStyle[2], textStyle[3], @"1", knobShadow, textStyle[4]];
            contentStyle = [contentStyle arrayByAddingObjectsFromArray:[self laterFields:@[isItalic ? @"italic" : @"", direction]]];

            CGRect contentBox = [self placeOnScreenOf:CGRectOffset(place, -box.origin.x, -box.origin.y)];
            [scene addObject:@[[self nodeIDForObject:[self contentKeyOfView:view]], @(nodeID), @(contentKind),
                @(contentBox.origin.x), @(contentBox.origin.y), @(contentBox.size.width), @(contentBox.size.height),
                contentStyle, text ?: NSNull.null, @(text ? flags : 0)]];
        }

        if (isPictureControl)
            [self addSelectionOfSegmentedControl:(UISegmentedControl *)view parent:nodeID scene:scene];

        _scale = parentScale;
    }

    if (leaf)
        return;

    CGRect childClip = CountlySRRectInside(clip, frame, bounds, ownScale);
    if (clips)
    {
        childClip = CGRectIntersection(childClip, box);
        if (CGRectIsEmpty(childClip))
            return;
    }

    CGSize cullBandAround = _cullBand;
    _cullBand = [self cullBandInside:view];

    _scale = scale;
    _holderSize = holderSize;
    _holderPixels = holderPixels;
    masked = masked || masksChildren;
    if (tintsPictures)
        _tintingDepth++;

    if (isPictureControl)
        _pictureControlDepth++;

    BOOL isSlider = [view isKindOfClass:UISlider.class];
    if (isSlider)
        _pictureKnobDepth++;

    if (isVibrant)
        _vibrancyDepth++;

    BOOL isHosting = [self isHostingView:view];
    if (isHosting)
        _hostingDepth++;

    // from iOS 26 SwiftUI draws into layers that have no view, so under a hosting view the layers are read, in the order
    // they are drawn
    if (_hostingDepth && !children)
    {
        [self visitSublayersOfLayer:view.layer parent:nodeID offset:childOffset clip:childClip masked:masked scene:scene];
    }
    else
    {
        // a video is often put in a view as a layer, which no view stands for, and so are lines and gradients
        BOOL hasLayers = NO;
        for (CALayer* sublayer in children ? @[] : view.layer.sublayers)
            hasLayers = hasLayers || [self isMediaLayer:sublayer] || [self isLayerOfApp:sublayer in:view];

        for (CALayer* sublayer in hasLayers ? [self layersAsDrawn:view.layer.sublayers] : @[])
        {
            if ([sublayer.delegate isKindOfClass:UIView.class])
                [self visit:(UIView *)sublayer.delegate parent:nodeID offset:childOffset clip:childClip masked:masked scene:scene];
            else if ([self isMediaLayer:sublayer] || [self isLayerOfApp:sublayer in:view])
                [self visitLayer:sublayer parent:nodeID offset:childOffset clip:childClip masked:masked scene:scene];
        }

        for (UIView* child in hasLayers ? @[] : children ?: [self viewsAsDrawn:view.subviews])
            [self visit:child parent:nodeID offset:childOffset clip:childClip masked:masked scene:scene];
    }

    _cullBand = cullBandAround;
    if (isHosting)
        _hostingDepth--;

    if (isPictureControl)
        _pictureControlDepth--;

    if (isSlider)
        _pictureKnobDepth--;

    if (isVibrant)
        _vibrancyDepth--;

    if (tintsPictures)
        _tintingDepth--;

    _scale = parentScale;
    _holderSize = parentHolderSize;
    _holderPixels = parentHolderPixels;
}

/// Whether a layer that is no view's own shows a video, a camera or a 3D scene.
- (BOOL)isMediaLayer:(CALayer *)layer
{
    if ([layer.delegate isKindOfClass:UIView.class])
        return NO;

    for (Class mediaClass in _mediaLayerClasses)
    {
        if ([layer isKindOfClass:mediaClass])
            return YES;
    }

    return NO;
}

/// The part of a video's layer the video fills, in the layer's own coordinates.
- (CGRect)placeOfVideoIn:(CALayer *)layer
{
    if (![NSStringFromClass(layer.class) isEqualToString:@"AVPlayerLayer"])
        return layer.bounds;

    CGRect video = CGRectIntersection([[layer valueForKey:@"videoRect"] CGRectValue], layer.bounds);
    return CGRectIsEmpty(video) ? layer.bounds : video;
}

/// Reads the layers inside a layer, in the order they are drawn: the layer of a view as that view, any other as a layer.
- (void)visitSublayersOfLayer:(CALayer *)layer parent:(NSInteger)parentID offset:(CGPoint)offset clip:(CGRect)clip masked:(BOOL)masked scene:(NSMutableArray<NSArray *> *)scene
{
    for (CALayer* sublayer in [self layersAsDrawn:layer.sublayers])
    {
        id delegate = sublayer.delegate;
        if ([delegate isKindOfClass:UIView.class])
            [self visit:(UIView *)delegate parent:parentID offset:offset clip:clip masked:masked scene:scene];
        else
            [self visitLayer:sublayer parent:parentID offset:offset clip:clip masked:masked scene:scene];
    }
}

/// Reads a layer and the layers inside it, and notes what a marker masks, whose look is held.
- (void)visitLayer:(CALayer *)layer parent:(NSInteger)parentID offset:(CGPoint)offset clip:(CGRect)clip masked:(BOOL)masked scene:(NSMutableArray<NSArray *> *)scene
{
    NSUInteger first = scene.count;
    [self readLayer:layer parent:parentID offset:offset clip:clip masked:masked scene:scene];
    if (scene.count > first && [self isLayerInMaskMarker:layer])
        [self hideNodesOf:scene from:first];
}

/// Reads a layer SwiftUI drew into, which has no view, as a node when it draws something or has to hold the nodes
/// below it, then the layers inside it. What it draws can not be read, only where it is and how it is painted.
- (void)readLayer:(CALayer *)layer parent:(NSInteger)parentID offset:(CGPoint)offset clip:(CGRect)clip masked:(BOOL)masked scene:(NSMutableArray<NSArray *> *)scene
{
    // a layer in an animation is read as it is drawn now
    CALayer* shown = layer.animationKeys.count ? layer.presentationLayer ?: layer : layer;
    if (scene.count >= kCountlySRMaxNodes || shown.isHidden || shown.opacity < 0.01)
        return;

    CGRect frame = shown.frame;
    CGRect bounds = layer.bounds;
    CGSize ownScale = CountlySRScale(shown);
    if (CGRectIsEmpty(bounds) && !shown.masksToBounds && [shown isKindOfClass:CAShapeLayer.class] && ((CAShapeLayer *)shown).path)
    {
        // a shape is drawn whatever the size of its layer, which apps often leave at zero
        CGFloat reach = ((CAShapeLayer *)shown).strokeColor ? ((CAShapeLayer *)shown).lineWidth / 2 : 0;
        CGRect drawn = CGPathGetPathBoundingBox(((CAShapeLayer *)shown).path);
        if (CGRectIsNull(drawn) || CGRectIsInfinite(drawn))
            return;

        bounds = CGRectInset(drawn, -reach, -reach);
        frame = CGRectMake(frame.origin.x + (bounds.origin.x - layer.bounds.origin.x) * ownScale.width, frame.origin.y + (bounds.origin.y - layer.bounds.origin.y) * ownScale.height,
            bounds.size.width * ownScale.width, bounds.size.height * ownScale.height);
    }

    if (frame.size.width <= 0 || frame.size.height <= 0 || ownScale.width < 0.001 || ownScale.height < 0.001)
        return;

    if (!CGRectIntersectsRect(CGRectInset(clip, -_cullBand.width, -_cullBand.height), frame))
        return;

    if ([self markerEffectOnLayer:layer] == CLYSRMarkerEffectBlock)
        return;

    CLYSRKind kind = CLYSRKindSurface;
    UIColor* background = shown.backgroundColor ? [UIColor colorWithCGColor:shown.backgroundColor] : nil;
    CGFloat radius = CountlySRCornerRadius(shown);
    CLYSRDrawnContent content = [self drawnContentOfLayer:layer];
    // a layer of an animation can have the same name, and holds its picture in a layer inside it
    if (content == CLYSRDrawnContentImage && layer.sublayers.count)
        content = CLYSRDrawnContentNone;

    if (content == CLYSRDrawnContentText && [self isTextMarkerOverLayer:layer])
        return;

    BOOL leaf = content != CLYSRDrawnContentNone;
    CGRect nodeFrame = frame;
    if (leaf)
    {
        CGRect box = bounds;
        kind = [self kindOfDrawnContent:content ofLayer:layer box:&box color:&background radius:&radius];
        if (CGRectIsNull(box))
            return;

        if (!CGRectEqualToRect(box, bounds))
            nodeFrame = CGRectMake(frame.origin.x + (box.origin.x - bounds.origin.x) * ownScale.width, frame.origin.y + (box.origin.y - bounds.origin.y) * ownScale.height, box.size.width * ownScale.width, box.size.height * ownScale.height);
    }

    CGFloat blur = [self blurOfLayer:layer];
    masked = masked || blur >= kCountlySRUnreadableBlur;
    NSString* backgroundColor = CountlySRColor(background, nil, CountlySRLineStrength(frame.size, _scale) * CountlySRBlurStrength(blur, bounds.size));
    if (content == CLYSRDrawnContentText && !CGRectEqualToRect(nodeFrame, frame))
        backgroundColor = CountlySRDrawnLines(backgroundColor, bounds.size.height, _usualLine, _scale.height * ownScale.height);

    NSString* shapeBorder = nil;
    NSString* sides = @"";
    CGFloat borderRadius = 0;
    NSArray<NSString *>* borders = leaf ? nil : [self bordersOfPictureIn:layer radius:&borderRadius];
    if (borders)
    {
        shapeBorder = borders[0];
        radius = MAX(radius, borderRadius);
        if ([NSSet setWithArray:borders].count > 1)
            sides = [borders componentsJoinedByString:@";"];
    }

    CGRect covered = leaf || borders || shown.backgroundColor ? CGRectNull : [self partCoveredByPictureIn:layer];
    if (!CGRectIsNull(covered))
    {
        kind = CLYSRKindImage;
        leaf = YES;
        nodeFrame = CGRectMake(frame.origin.x + covered.origin.x * frame.size.width, frame.origin.y + covered.origin.y * frame.size.height, covered.size.width * frame.size.width, covered.size.height * frame.size.height);
    }

    if (!leaf && [self isMediaLayer:layer])
    {
        kind = CLYSRKindMedia;
        leaf = YES;
        CGRect video = [self placeOfVideoIn:layer];
        nodeFrame = CGRectMake(frame.origin.x + (video.origin.x - bounds.origin.x) * ownScale.width, frame.origin.y + (video.origin.y - bounds.origin.y) * ownScale.height,
            video.size.width * ownScale.width, video.size.height * ownScale.height);
    }

    if (!backgroundColor.length && !leaf && !borders)
    {
        // a shape is painted where its path is, which need not be the whole layer
        BOOL alone = layer.sublayers.count == 0;
        CGRect box = CGRectNull;
        CGFloat shapeRadius = 0;
        backgroundColor = [self fillOfLayer:layer box:alone ? &box : NULL radius:&shapeRadius];
        if (backgroundColor.length && shapeRadius > 0)
            radius = shapeRadius;

        if (backgroundColor.length && !CGRectIsNull(box) && bounds.size.width > 0 && bounds.size.height > 0)
        {
            CGFloat scaleX = frame.size.width / bounds.size.width, scaleY = frame.size.height / bounds.size.height;
            nodeFrame = CGRectMake(frame.origin.x + (box.origin.x - bounds.origin.x) * scaleX, frame.origin.y + (box.origin.y - bounds.origin.y) * scaleY,
                box.size.width * scaleX, box.size.height * scaleY);
            // a turned layer does not tell its scale, which its frame does
            radius *= MIN(scaleX / ownScale.width, scaleY / ownScale.height);
        }

        if (!backgroundColor.length && (backgroundColor = [self fillOfSector:layer]).length)
            radius = bounds.size.width / 2;

        CGRect lineBox = CGRectNull;
        CGFloat lineRadius = 0;
        BOOL isStraight = NO;
        NSString* line = alone ? [self lineOfShape:layer box:&lineBox radius:&lineRadius isStraight:&isStraight] : @"";
        if (line.length && (!isStraight || !backgroundColor.length))
        {
            nodeFrame = CGRectMake(frame.origin.x + (lineBox.origin.x - bounds.origin.x) * ownScale.width, frame.origin.y + (lineBox.origin.y - bounds.origin.y) * ownScale.height,
                lineBox.size.width * ownScale.width, lineBox.size.height * ownScale.height);
            radius = lineRadius;
            if (isStraight)
                backgroundColor = line;
            else
                shapeBorder = line;
        }
    }

    CGRect inside = bounds;
    CGFloat maskRadius = 0;
    CGRect visible = [self visibleBoxOfLayer:layer radius:&maskRadius];
    BOOL isMasked = !CGRectIsNull(visible);
    if (isMasked)
    {
        inside = CGRectIntersection(visible, bounds);
        CGRect visibleFrame = CGRectMake(frame.origin.x + (inside.origin.x - bounds.origin.x) * ownScale.width, frame.origin.y + (inside.origin.y - bounds.origin.y) * ownScale.height,
            inside.size.width * ownScale.width, inside.size.height * ownScale.height);
        if (!CGRectEqualToRect(nodeFrame, frame))
            visibleFrame = CGRectIntersection(visibleFrame, nodeFrame);
        else
            radius = maskRadius;

        if (CGRectIsEmpty(inside) || CGRectIsEmpty(visibleFrame))
            return;

        nodeFrame = visibleFrame;
    }

    UIColor* iconColor = backgroundColor.length || shapeBorder || leaf ? nil : [self iconColorOfLayer:layer];
    if (iconColor)
    {
        kind = CLYSRKindImage;
        leaf = YES;
        backgroundColor = CountlySRColor(iconColor, nil, 1);
        radius = MIN(bounds.size.width, bounds.size.height) / 4;
    }

    NSString* border = shapeBorder ?: CountlySRBorder(layer);
    NSString* shadow = CountlySRShadow(layer);
    if (shadow.length && !backgroundColor.length && radius <= 0)
        radius = [self radiusOfContentIn:layer];
    if (!shadow.length && kind == CLYSRKindSurface && backgroundColor.length && [self isKnobOfSize:nodeFrame.size radius:radius])
        shadow = kCountlySRKnobShadow;

    BOOL clips = layer.masksToBounds || isMasked;
    BOOL hasPaint = backgroundColor.length || border.length || sides.length || shadow.length;
    BOOL emitted = kind != CLYSRKindSurface || hasPaint || clips || shown.opacity < 0.999;

    CGSize parentScale = _scale;
    CGSize scale = CGSizeMake(parentScale.width * ownScale.width, parentScale.height * ownScale.height);
    CGSize parentHolderSize = _holderSize, parentHolderPixels = _holderPixels;
    CGSize holderSize = _holderSize, holderPixels = _holderPixels;
    NSInteger nodeID = parentID;
    CGPoint childOffset = CGPointMake((offset.x + frame.origin.x) / ownScale.width - bounds.origin.x, (offset.y + frame.origin.y) / ownScale.height - bounds.origin.y);
    if (emitted)
    {
        NSArray* style = @[backgroundColor, @"", border, CountlySRRadius(radius * MIN(scale.width, scale.height), layer), @"", @"", @"", @"",
            shown.opacity >= 0.999 ? @"1" : [NSString stringWithFormat:@"%.2f", shown.opacity], shadow, @""];
        style = [style arrayByAddingObjectsFromArray:[self laterFields:@[@"", @"", sides]]];

        nodeID = [self nodeIDForObject:layer].integerValue;
        CGRect box = [self placeOnScreenOf:CGRectOffset(nodeFrame, offset.x, offset.y)];
        holderSize = CGSizeMake(nodeFrame.size.width * parentScale.width, nodeFrame.size.height * parentScale.height);
        holderPixels = box.size;
        [scene addObject:@[@(nodeID), @(parentID), @(kind),
            @(box.origin.x), @(box.origin.y), @(box.size.width), @(box.size.height),
            style, NSNull.null, @(clips ? CLYSRFlagClip : 0)]];
        childOffset = CGPointMake(-inside.origin.x, -inside.origin.y);
    }

    if (leaf)
        return;

    CGRect childClip = CountlySRRectInside(clip, frame, bounds, ownScale);
    if (clips)
    {
        childClip = CGRectIntersection(childClip, inside);
        if (CGRectIsEmpty(childClip))
            return;
    }

    _scale = scale;
    _holderSize = holderSize;
    _holderPixels = holderPixels;
    [self visitSublayersOfLayer:layer parent:nodeID offset:childOffset clip:childClip masked:masked scene:scene];
    _scale = parentScale;
    _holderSize = parentHolderSize;
    _holderPixels = parentHolderPixels;
}

/// The chosen segment of a segmented control, as a light box under its label.
- (void)addSelectionOfSegmentedControl:(UISegmentedControl *)control parent:(NSInteger)parentID scene:(NSMutableArray<NSArray *> *)scene
{
    NSInteger selected = control.selectedSegmentIndex;
    NSInteger count = control.numberOfSegments;
    if (selected < 0 || selected >= count || scene.count >= kCountlySRMaxNodes)
        return;

    NSObject* key = objc_getAssociatedObject(control, &kCountlySRSelectionKey);
    if (!key)
    {
        key = NSObject.new;
        objc_setAssociatedObject(control, &kCountlySRSelectionKey, key, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    CGFloat width = control.bounds.size.width / count;
    BOOL dark = control.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    NSArray* style = @[dark ? @"rgb(99, 99, 102)" : @"rgb(255, 255, 255)", @"", @"", @"7px", @"", @"", @"", @"", @"1", @"0px 1px 3px rgba(0, 0, 0, 0.12)", @""];
    NSInteger position = [self startsRight:control] ? count - 1 - selected : selected;
    CGRect box = [self placeOnScreenOf:CGRectMake(position * width + 2, 2, width - 4, control.bounds.size.height - 4)];
    [scene addObject:@[[self nodeIDForObject:key], @(parentID), @(CLYSRKindSurface), @(box.origin.x), @(box.origin.y), @(box.size.width), @(box.size.height), style, NSNull.null, @0]];
}

/// The CSS weight of a font.
- (NSString *)weightOfFont:(UIFont *)font
{
    NSDictionary* fontTraits = [font.fontDescriptor objectForKey:UIFontDescriptorTraitsAttribute];
    CGFloat weight = [fontTraits[UIFontWeightTrait] doubleValue];
    if (weight <= -0.7) return @"100";
    if (weight <= -0.5) return @"200";
    if (weight <= -0.3) return @"300";
    if (weight < 0.15) return @"400";
    if (weight < 0.27) return @"500";
    if (weight < 0.35) return @"600";
    if (weight < 0.5) return @"700";
    if (weight < 0.6) return @"800";
    return @"900";
}

/// A generic family, never the name of a font the app ships.
- (NSString *)familyOfFont:(UIFont *)font
{
    if (font.fontDescriptor.symbolicTraits & UIFontDescriptorTraitMonoSpace)
        return @"monospace";

    NSString* name = font.fontName;
    if ([name containsString:@"Rounded"])
        return @"ui-rounded";

    NSString* family = font.familyName;
    if ([family containsString:@"New York"] || [family containsString:@"Times"] || [family containsString:@"Georgia"] || [name containsString:@"Serif"])
        return @"serif";

    return @"system-ui";
}

/// Whether a view lays out what is inside it from right to left.
- (BOOL)startsRight:(UIView *)view
{
    return view.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
}

/// Whether a text runs from right to left, as its first letter does.
- (BOOL)runsFromRight:(NSString *)text
{
    NSRange letter = [text rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet];
    if (letter.location == NSNotFound)
        return NO;

    unichar first = [text characterAtIndex:letter.location];
    return (first >= 0x0590 && first <= 0x08FF) || (first >= 0xFB1D && first <= 0xFDFF) || (first >= 0xFE70 && first <= 0xFEFF);
}

/// The style fields that came after the first ones, without the empty ones at the end.
- (NSArray<NSString *> *)laterFields:(NSArray<NSString *> *)fields
{
    NSUInteger count = fields.count;
    while (count && !fields[count - 1].length)
        count--;

    return [fields subarrayWithRange:NSMakeRange(0, count)];
}

/// The CSS name of a text alignment.
- (NSString *)alignmentName:(NSTextAlignment)alignment
{
    switch (alignment)
    {
        case NSTextAlignmentCenter: return @"center";
        case NSTextAlignmentRight: return @"right";
        case NSTextAlignmentLeft: return @"left";
        case NSTextAlignmentJustified: return @"justify";
        default: return @"start";
    }
}

#pragma mark - The words on a tapped view

- (NSString *)wordsOnView:(UIView *)view at:(CGPoint)point
{
    NSMutableArray<NSString *>* texts = NSMutableArray.new;
    if ([CountlySessionReplayRecorder isTappedAsOne:view])
    {
        NSMutableSet<NSNumber *>* nodes = NSMutableSet.new;
        [self addNodesOf:view to:nodes];
        for (NSNumber* nodeID in _lastOrder)
        {
            NSArray* node = _lastScene[nodeID];
            if ([nodes containsObject:node[kCountlySRNodeParent]])
                [nodes addObject:nodeID];

            if ([nodes containsObject:nodeID] && node[8] != NSNull.null)
                [texts addObject:node[8]];
        }
    }
    else
    {
        UIView* shown = [self viewShownAt:point in:[self hostingViewOf:view] ?: view];
        NSArray* node = [self lastNodeOf:shown];
        // a text that is drawn in a part of its view has a node of its own
        if (shown)
            node = [self lastNodeOf:objc_getAssociatedObject(shown, &kCountlySRContentKey)] ?: node;

        if (node && node[8] != NSNull.null)
            [texts addObject:node[8]];
    }

    NSCharacterSet* spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    NSString* words = [texts componentsJoinedByString:@" "];
    words = [words stringByReplacingOccurrencesOfString:@"\\s+" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, words.length)];
    words = [CountlySessionReplayRecorder text:[words stringByTrimmingCharactersInSet:spaces] cutTo:kCountlySRMaxWordsLength];
    words = [words stringByTrimmingCharactersInSet:spaces];
    return [words rangeOfString:@"[^* ]" options:NSRegularExpressionSearch].location == NSNotFound ? nil : words;
}

/// The SwiftUI screen a view is a part of, or nil. SwiftUI can hand a touch to the view it draws a text into, and the words the
/// app gives for that text are beside it.
- (UIView *)hostingViewOf:(UIView *)view
{
    for (UIView* current = view; current; current = current.superview)
    {
        if ([self isHostingView:current])
            return current;
    }

    return nil;
}

/// Whether a tap on a view is one on all that is in it, as on a button, a row or a card. It is not on a background, also when
/// that takes taps to close the keyboard: a window, the view of a view controller, one that scrolls, or one that takes up half of
/// its window.
+ (BOOL)isTappedAsOne:(UIView *)view
{
    CGSize size = view.bounds.size, windowSize = view.window.bounds.size;
    if (view.window && 2 * size.width * size.height >= windowSize.width * windowSize.height)
        return NO;

    if ([view isKindOfClass:UIWindow.class] || [view isKindOfClass:UIScrollView.class] || [view.nextResponder isKindOfClass:UIViewController.class])
        return NO;

    // React Native has no controls, only views it marks for accessibility
    if ([view isKindOfClass:UIControl.class] || [view isKindOfClass:UITableViewCell.class] || [view isKindOfClass:UICollectionViewCell.class] || view.isAccessibilityElement)
        return YES;

    for (UIGestureRecognizer* recognizer in view.gestureRecognizers)
    {
        if ([recognizer isKindOfClass:UITapGestureRecognizer.class])
            return YES;
    }

    return NO;
}

/// The node of a view or a stand-in object in the scene read last.
- (NSArray *)lastNodeOf:(id)object
{
    NSNumber* nodeID = object ? [_ids objectForKey:object] : nil;
    return nodeID != nil ? _lastScene[nodeID] : nil;
}

/// Adds the node a view has in the scene read last, or those of the views in it when it has none of its own.
- (void)addNodesOf:(UIView *)view to:(NSMutableSet<NSNumber *> *)nodes
{
    NSArray* node = [self lastNodeOf:view];
    if (node)
        [nodes addObject:node[kCountlySRNodeID]];

    for (UIView* subview in node ? @[] : view.subviews)
        [self addNodesOf:subview to:nodes];
}

/// The topmost view at a place of its window that the scene read last shows, a view or one in it.
- (UIView *)viewShownAt:(CGPoint)point in:(UIView *)view
{
    BOOL isInside = CGRectContainsPoint(view.bounds, [view convertPoint:point fromView:nil]);
    if (!isInside && view.clipsToBounds)
        return nil;

    for (UIView* subview in [self viewsAsDrawn:view.subviews].reverseObjectEnumerator)
    {
        UIView* shown = [self viewShownAt:point in:subview];
        if (shown)
            return shown;
    }

    return isInside && [self lastNodeOf:view] ? view : nil;
}

@end
#endif
