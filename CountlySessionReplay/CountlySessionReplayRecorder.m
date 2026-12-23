// CountlySessionReplayRecorder.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyCommon.h"
#import "CountlySessionReplayRecorder.h"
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
};

static const NSUInteger kCountlySRMaxNodes = 1500;
static const NSUInteger kCountlySRMaxText = 300;
static const NSUInteger kCountlySRMaxGradientStops = 12;
static const NSUInteger kCountlySRMaxSiblingsCompared = 200;
// a field that holds a secret is recorded with this many placeholders whatever its length, so a length never tells
static const NSUInteger kCountlySRSecretMaskLength = 8;
// views this far outside the visible area are still read, so a scroll does not uncover blanks between two reads
static const CGFloat kCountlySRCullBand = 100.0;

static const char kCountlySRMaskedKey;
static const char kCountlySRBlockedKey;
static const char kCountlySRSelectionKey;
static const char kCountlySRContentKey;
static const char kCountlySRTextPlaceKey;
static const char kCountlySRDrawnTextKey;
// a line thinner than a pixel is still drawn as one, down to this
static const CGFloat kCountlySRThinnestLine = 0.2;
// an image up to this size, in points, is a color to stretch and not a picture
static const CGFloat kCountlySRLargestFillImage = 4.0;
// an image to stretch with a side longer than this, in pixels, is not looked through for its shape
static const size_t kCountlySRLargestShapeImage = 1024;
// a label with a side longer than this, in points, is not drawn to find its text
static const size_t kCountlySRLargestDrawnLabel = 1024;
// a free shape up to this size, in points, is an icon
static const CGFloat kCountlySRLargestIcon = 48.0;

// positions of a node's fields
static const NSUInteger kCountlySRNodeID = 0;
static const NSUInteger kCountlySRNodeParent = 1;
static const NSUInteger kCountlySRNodeStyle = 7;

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

/// A layer's border as the player reads it, or an empty string when it has none.
static NSString* CountlySRBorder(CALayer *layer)
{
    if (layer.borderWidth <= 0 || !layer.borderColor)
        return @"";

    NSString* borderColor = CountlySRColor([UIColor colorWithCGColor:layer.borderColor], nil, 1);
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
    CGRect _keyboardFrame;
    // above zero while the views of a control drawn from pictures are read
    NSUInteger _pictureControlDepth;
    NSMutableDictionary<Class, NSNumber *> *_drawnContents;
    NSMutableDictionary<Class, NSNumber *> *_hostingClasses;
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
    // how much the views above the one being read scale it
    CGSize _scale;
    // the size of the node that holds the views being read, as it is and as the player gets it
    CGSize _holderSize;
    CGSize _holderPixels;
    // above zero while what is inside a vibrancy effect is read
    NSUInteger _vibrancyDepth;
    // above zero while what is inside a control that draws its pictures in its tint is read
    NSUInteger _tintingDepth;
    // the window under all others, which is black where the app paints nothing
    __weak UIWindow *_lowestWindow;
    Class _alertActionClass;
    // whether labels of a class choose where in themselves they draw their text
    NSMutableDictionary<Class, NSNumber *> *_placingLabels;
    // whether views of a class draw themselves
    NSMutableDictionary<Class, NSNumber *> *_drawingClasses;
    // the color of the images that only fill a place with one, and null for the pictures
    NSMapTable<UIImage *, id> *_imageFills;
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
        _fittedFonts = NSCache.new;
        _fittedFonts.countLimit = 256;
        _scale = CGSizeMake(1, 1);
        _drawingClasses = NSMutableDictionary.new;
        _alertActionClass = NSClassFromString(@"_UIAlertControllerActionView");
        _placingLabels = NSMutableDictionary.new;
        _imageFills = [NSMapTable weakToStrongObjectsMapTable];
        _mediaViewClasses = [self existingClasses:@[@"SCNView", @"SKView", @"ARSCNView", @"ARSKView", @"GLKView", @"MTKView"]];
        _pictureViewClasses = [self existingClasses:@[@"MKMapView", @"PKCanvasView"]];
        _mediaLayerClasses = [self existingClasses:@[@"CAMetalLayer", @"CAEAGLLayer", @"AVPlayerLayer", @"AVCaptureVideoPreviewLayer", @"AVSampleBufferDisplayLayer"]];
        _visibleCharacters = [NSRegularExpression regularExpressionWithPattern:@"\\S" options:0 error:nil];
        _keyboardKey = NSObject.new;
        _keyboardFrame = CGRectZero;

        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardWillChangeFrame:) name:UIKeyboardWillChangeFrameNotification object:nil];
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

+ (BOOL)isViewMasked:(UIView *)view
{
    for (UIView* current = view; current; current = current.superview)
    {
        if (objc_getAssociatedObject(current, &kCountlySRMaskedKey) || objc_getAssociatedObject(current, &kCountlySRBlockedKey))
            return YES;
    }

    return NO;
}

+ (BOOL)holdsHiddenText:(UIView *)view
{
    NSMutableArray<UIView *>* pending = view ? [NSMutableArray arrayWithObject:view] : NSMutableArray.new;
    NSUInteger visited = 0;
    while (pending.count)
    {
        // a view holding too many to look through is taken to hold hidden text
        if (++visited > kCountlySRMaxNodes)
            return YES;

        UIView* current = pending.lastObject;
        [pending removeLastObject];
        if (objc_getAssociatedObject(current, &kCountlySRMaskedKey) || objc_getAssociatedObject(current, &kCountlySRBlockedKey) ||
            [current isKindOfClass:UITextField.class] || [current isKindOfClass:UITextView.class])
            return YES;

        [pending addObjectsFromArray:current.subviews];
    }

    return NO;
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

+ (BOOL)isScreenWaitingForLayout
{
    return [self isLayoutPendingInViews:[self appWindows]];
}

+ (BOOL)isScreenTurning
{
    return [self isTurningAnyOf:[self appWindows]];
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

- (NSArray *)captureFrame:(BOOL)keyframe timestamp:(long long)timestamp
{
    CFTimeInterval started = CACurrentMediaTime();

    NSMutableArray<NSArray *>* scene = NSMutableArray.new;
    [self readWindowsInto:scene];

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
        if (!from)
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

- (NSInteger)nodeIDForView:(UIView *)view
{
    for (UIView* current = view; current; current = current.superview)
    {
        NSNumber* nodeID = [_ids objectForKey:current];
        if (nodeID != nil && _lastScene[nodeID])
            return nodeID.integerValue;
    }

    return 0;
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
    NSMutableArray<UIWindow *>* windows = (self.windowsOverride ?: [CountlySessionReplayRecorder appWindows]).mutableCopy;
    [windows sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(UIWindow* first, UIWindow* second)
    {
        if (first.windowLevel == second.windowLevel)
            return NSOrderedSame;

        return first.windowLevel < second.windowLevel ? NSOrderedAscending : NSOrderedDescending;
    }];

    CGSize screen = [CountlySessionReplayRecorder screenSize];
    CGRect screenRect = CGRectMake(0, 0, screen.width, screen.height);
    [self collectMarkersInWindows:windows];
    _lowestWindow = nil;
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
        // the system's own windows hold the keyboard, which is recorded as a box below
        NSString* className = NSStringFromClass(window.class);
        if ([className hasPrefix:@"UIRemoteKeyboard"] || [className hasPrefix:@"UITextEffects"])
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

/// The kind of a node SwiftUI drew content into, and its look: a light box in the place of a text, or a picture box,
/// also for a canvas, a chart or a drawing group.
- (CLYSRKind)kindOfDrawnContent:(CLYSRDrawnContent)content frame:(CGRect)frame background:(UIColor **)background radius:(CGFloat *)radius
{
    if (content == CLYSRDrawnContentText)
    {
        *background = [UIColor colorWithWhite:0.5 alpha:0.22];
        *radius = MIN(frame.size.height / 2, 4);
        return CLYSRKindSurface;
    }

    return CLYSRKindImage;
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

/// A gradient that runs along a line as the player reads it, or its first color when it runs in another way.
- (NSString *)fillOfGradient:(CAGradientLayer *)gradient
{
    NSMutableArray<NSString *>* stops = NSMutableArray.new;
    NSUInteger count = gradient.colors.count;
    BOOL hasLocations = gradient.locations.count == count;
    for (NSUInteger index = 0; index < count; index++)
    {
        NSString* color = CountlySRColor([UIColor colorWithCGColor:(__bridge CGColorRef)gradient.colors[index]], nil, 1);
        CGFloat location = hasLocations ? gradient.locations[index].doubleValue : count > 1 ? (CGFloat)index / (count - 1) : 0;
        [stops addObject:[NSString stringWithFormat:@"%@ %ld%%", color.length ? color : @"rgba(0, 0, 0, 0)", lround(location * 100)]];
        if (index == 0 && (count == 1 || ![gradient.type isEqualToString:kCAGradientLayerAxial]))
            return color;
    }

    if (!count || count > kCountlySRMaxGradientStops)
        return @"";

    CGFloat across = (gradient.endPoint.x - gradient.startPoint.x) * gradient.bounds.size.width;
    CGFloat down = (gradient.endPoint.y - gradient.startPoint.y) * gradient.bounds.size.height;
    long degrees = lround(atan2(across, -down) * 180 / M_PI);
    return [NSString stringWithFormat:@"linear-gradient(%lddeg, %@)", (degrees + 360) % 360, [stops componentsJoinedByString:@", "]];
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

/// The color an icon drawn as a free shape is shown in, a light tone of its fill as for an icon in a picture, or nil for
/// any other layer.
- (UIColor *)iconColorOfLayer:(CALayer *)layer
{
    if (![layer isKindOfClass:CAShapeLayer.class] || layer.sublayers.count || layer.bounds.size.width > kCountlySRLargestIcon || layer.bounds.size.height > kCountlySRLargestIcon)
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

- (BOOL)isViewUnderMarker:(UIView *)view
{
    UIWindow* window = view.window;
    if (!window || (!_maskRects.count && !_blockRects.count))
        return NO;

    CGRect inWindow = [view convertRect:view.bounds toView:nil];
    return [self markerEffectOnRect:CGRectOffset(inWindow, window.frame.origin.x, window.frame.origin.y)] != CLYSRMarkerEffectNone;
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
        *radius = mask.cornerRadius;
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

        // a middle that is clear is an outline, which is not a color
        known = middle && CGColorGetAlpha(middle.CGColor) > 0.05 ? @[middle, @(around), [NSValue valueWithUIEdgeInsets:edges]] : @[];
        [_imageFills setObject:known forKey:image];
    }

    if (!known.count)
        return nil;

    *radius = [known[1] doubleValue];
    *margins = [known[2] UIEdgeInsetsValue];
    return known[0];
}

/// Whether an image made to be stretched has nothing in its middle: a shadow or an outline around other views, which as
/// a picture box would cover them.
- (BOOL)paintsOnlyEdges:(UIImage *)image
{
    NSArray* known = [_imageFills objectForKey:image];
    return known && !known.count;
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

/// Where a label that places its text itself draws it, or null when that can not be told. The label draws the text once
/// into memory for this, and only the box around it is kept, until the label changes.
- (CGRect)drawnTextBoxOf:(UILabel *)label font:(UIFont *)font
{
    CGRect bounds = label.bounds;
    size_t across = (size_t)ceil(bounds.size.width), down = (size_t)ceil(bounds.size.height);
    if (!across || !down || across > kCountlySRLargestDrawnLabel || down > kCountlySRLargestDrawnLabel)
        return CGRectNull;

    NSArray* key = @[label.text, font, @(bounds.size.width), @(bounds.size.height), @(label.numberOfLines), @(label.textAlignment)];
    NSArray* known = objc_getAssociatedObject(label, &kCountlySRDrawnTextKey);
    if ([known.firstObject isEqual:key])
        return [known[1] CGRectValue];

    CGRect found = CGRectNull;
    NSMutableData* data = [NSMutableData dataWithLength:across * down];
    CGContextRef context = CGBitmapContextCreate(data.mutableBytes, across, down, 8, across, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
    if (context)
    {
        CGContextTranslateCTM(context, -bounds.origin.x, down + bounds.origin.y);
        CGContextScaleCTM(context, 1, -1);
        UIGraphicsPushContext(context);
        [label drawTextInRect:bounds];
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

        if (left <= right && top <= bottom)
            found = CGRectMake(bounds.origin.x + left, bounds.origin.y + top, right - left + 1, bottom - top + 1);
    }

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

    if (pitch > 0)
        *lineHeight = pitch;

    if (height <= 0 || height >= bounds.size.height)
        return bounds;

    return CGRectMake(bounds.origin.x, bounds.origin.y + (bounds.size.height - height) / 2, bounds.size.width, height);
}

/// Reads a view as a node when it draws something or has to hold the nodes below it, then reads the views inside it.
- (void)visit:(UIView *)view parent:(NSInteger)parentID offset:(CGPoint)offset clip:(CGRect)clip masked:(BOOL)masked scene:(NSMutableArray<NSArray *> *)scene
{
    if (scene.count >= kCountlySRMaxNodes || view.isHidden || view.alpha < 0.01)
        return;

    // a view in an animation is read where it is drawn now, not where it is headed
    CGRect frame = view.frame;
    CGSize ownScale = CountlySRScale(view.layer);
    if (view.layer.animationKeys.count)
    {
        CALayer* shown = view.layer.presentationLayer;
        if (shown)
        {
            frame = shown.frame;
            ownScale = CountlySRScale(shown);
        }
    }

    if (frame.size.width <= 0 || frame.size.height <= 0 || ownScale.width < 0.001 || ownScale.height < 0.001)
        return;

    if (!CGRectIntersectsRect(CGRectInset(clip, -kCountlySRCullBand, -kCountlySRCullBand), frame))
        return;

    CLYSRMarkerEffect markerEffect = [self markerEffectOnView:view];
    if (markerEffect == CLYSRMarkerEffectBlock)
        return;

    CGRect bounds = view.bounds;
    UITraitCollection* traits = view.traitCollection;
    masked = masked || self.maskAllText || _hasMarkerNotLaidOut || objc_getAssociatedObject(view, &kCountlySRMaskedKey) != nil;
    // a marker masks only what overlaps it, so its effect is not passed on to the views inside
    BOOL masksText = masked || markerEffect == CLYSRMarkerEffectMask;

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

    CGFloat radius = view.layer.cornerRadius;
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
    // the color of the picture, which is not the color of the view behind it
    UIColor* pictureColor = nil;
    CGFloat pictureRadius = 0;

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
        kind = [self kindOfDrawnContent:content frame:bounds background:&background radius:&radius];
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

        CGRect textRect = field.isEditing ? [field editingRectForBounds:bounds] : [field textRectForBounds:bounds];
        if (!CGRectIsEmpty(textRect))
            padding = [NSString stringWithFormat:@"%ld %ld", lround(MAX(0, textRect.origin.x - bounds.origin.x) * _scale.width * ownScale.width), lround(MAX(0, CGRectGetMaxX(bounds) - CGRectGetMaxX(textRect)) * _scale.width * ownScale.width)];

        font = field.font;
        textColor = field.textColor;
        alignment = field.textAlignment;
        if (field.text.length)
        {
            // what was typed is never read, only how long it is, and not even that for a secret
            NSUInteger shown = [self isSecretField:field] ? kCountlySRSecretMaskLength : MIN(field.text.length, kCountlySRMaxText);
            text = [@"" stringByPaddingToLength:shown withString:@"*" startingAtIndex:0];
            flags |= CLYSRFlagMasked;
        }
        else if (field.placeholder.length)
        {
            text = masksText ? [self maskedText:[self cutText:field.placeholder]] : [self cutText:field.placeholder];
            textColor = UIColor.placeholderTextColor;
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
        if (masksText)
        {
            text = [self maskedText:text];
            flags |= CLYSRFlagMasked;
        }
    }
    else if ([view isKindOfClass:UIImageView.class] && ((UIImageView *)view).image && !_pictureControlDepth)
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
            if (isTinted)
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
        else if ([self paintsOnlyEdges:image])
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
                UIColor* tint = _vibrancyDepth ? UIColor.secondaryLabelColor : imageView.tintColor;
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
            isBlur = YES;
            BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
            background = dark ? [UIColor colorWithWhite:0.11 alpha:0.94] : [UIColor colorWithWhite:0.97 alpha:0.94];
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
    else if ([self isDrawnByItself:view])
    {
        kind = CLYSRKindImage;
        leaf = YES;
        pictureRadius = radius;
    }

    BOOL clips = view.clipsToBounds || (flags & CLYSRFlagClip);
    if (clips)
        flags |= CLYSRFlagClip;

    NSString* backgroundColor = CountlySRColor(background, traits, 1);
    if (!backgroundColor.length && view.layer.backgroundColor && !background)
        backgroundColor = CountlySRColor([UIColor colorWithCGColor:view.layer.backgroundColor], nil, 1);

    if (!backgroundColor.length && !background)
        backgroundColor = [self fillOfLayer:view.layer box:NULL radius:NULL];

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

    NSString* border = CountlySRBorder(view.layer);
    // a player draws a field with a border unless it is told that the field has none
    if (!border.length && kind == CLYSRKindField && ([view isKindOfClass:UITextView.class] || [view isKindOfClass:UISearchTextField.class] || ([view isKindOfClass:UITextField.class] && ((UITextField *)view).borderStyle == UITextBorderStyleNone)))
        border = @"none";

    NSString* shadow = CountlySRShadow(view.layer);
    BOOL hasPaint = backgroundColor.length || border.length || shadow.length;
    BOOL emitted = kind != CLYSRKindSurface || hasPaint || pictureColor || parentID == 0 || clips || view.alpha < 0.999;

    // a view painted itself, or holding others, is a box with its text or picture inside it, any other is that text or
    // picture, in its place
    BOOL isPicture = kind == CLYSRKindImage || kind == CLYSRKindMedia || (pictureColor && kind == CLYSRKindSurface);
    BOOL movesText = kind == CLYSRKindText && (fabs(place.origin.y - bounds.origin.y) >= 1 || fabs(place.origin.x - bounds.origin.x) >= 1 || fabs(place.size.width - bounds.size.width) >= 1);
    // a text that goes on past the view is cut by it
    BOOL isCut = movesText && !CGRectContainsRect(CGRectInset(bounds, -1, -1), place);
    BOOL hasContent = (isPicture && (hasPaint || !leaf)) || (movesText && (hasPaint || isCut));
    CLYSRKind contentKind = pictureColor && kind == CLYSRKindSurface ? CLYSRKindSurface : kind;
    CGRect nodeFrame = !isMasked ? frame : CGRectMake(frame.origin.x + (box.origin.x - bounds.origin.x) * ownScale.width, frame.origin.y + (box.origin.y - bounds.origin.y) * ownScale.height,
        box.size.width * ownScale.width, box.size.height * ownScale.height);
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
        flags &= ~CLYSRFlagMasked;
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
            view.alpha >= 0.999 ? @"1" : [NSString stringWithFormat:@"%.2f", view.alpha],
            shadow,
            hasContent ? @"" : textStyle[4],
        ];
        style = [style arrayByAddingObjectsFromArray:[self laterFields:@[isItalic && !hasContent ? @"italic" : @"", hasContent ? @"" : direction, @"", padding ?: @"", @"", isBlur ? @"blur(20px)" : @""]]];

        nodeID = [self nodeIDForObject:view].integerValue;
        CGRect nodeBox = [self placeOnScreenOf:CGRectOffset(nodeFrame, offset.x, offset.y)];
        // what is in a scroll view is placed in its content, which goes on past its edges
        BOOL scrolls = kind == CLYSRKindScroll;
        holderSize = scrolls ? CGSizeZero : CGSizeMake(nodeFrame.size.width * parentScale.width, nodeFrame.size.height * parentScale.height);
        holderPixels = scrolls ? CGSizeZero : nodeBox.size;
        NSInteger boxFlags = hasContent ? flags & ~CLYSRFlagMasked : flags;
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
            NSArray* contentStyle = @[CountlySRColor(pictureColor, traits, 1), color, @"", pictureRadius > 0 ? CountlySRPixels(pictureRadius * evenScale) : @"",
                textStyle[0], textStyle[1], textStyle[2], textStyle[3], @"1", @"", textStyle[4]];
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

    _scale = scale;
    _holderSize = holderSize;
    _holderPixels = holderPixels;
    masked = masked || masksChildren;
    if (tintsPictures)
        _tintingDepth++;

    if (isPictureControl)
        _pictureControlDepth++;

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
        // a video is often put in a view as a layer, which no view stands for
        for (CALayer* sublayer in children ? @[] : view.layer.sublayers)
        {
            if ([self isMediaLayer:sublayer])
                [self visitLayer:sublayer parent:nodeID offset:childOffset clip:childClip masked:masked scene:scene];
        }

        for (UIView* child in children ?: view.subviews)
            [self visit:child parent:nodeID offset:childOffset clip:childClip masked:masked scene:scene];
    }

    if (isHosting)
        _hostingDepth--;

    if (isPictureControl)
        _pictureControlDepth--;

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
    for (CALayer* sublayer in layer.sublayers)
    {
        id delegate = sublayer.delegate;
        if ([delegate isKindOfClass:UIView.class])
            [self visit:(UIView *)delegate parent:parentID offset:offset clip:clip masked:masked scene:scene];
        else
            [self visitLayer:sublayer parent:parentID offset:offset clip:clip masked:masked scene:scene];
    }
}

/// Reads a layer SwiftUI drew into, which has no view, as a node when it draws something or has to hold the nodes
/// below it, then the layers inside it. What it draws can not be read, only where it is and how it is painted.
- (void)visitLayer:(CALayer *)layer parent:(NSInteger)parentID offset:(CGPoint)offset clip:(CGRect)clip masked:(BOOL)masked scene:(NSMutableArray<NSArray *> *)scene
{
    // a layer in an animation is read as it is drawn now
    CALayer* shown = layer.animationKeys.count ? layer.presentationLayer ?: layer : layer;
    if (scene.count >= kCountlySRMaxNodes || shown.isHidden || shown.opacity < 0.01)
        return;

    CGRect frame = shown.frame;
    CGSize ownScale = CountlySRScale(shown);
    if (frame.size.width <= 0 || frame.size.height <= 0 || ownScale.width < 0.001 || ownScale.height < 0.001)
        return;

    if (!CGRectIntersectsRect(CGRectInset(clip, -kCountlySRCullBand, -kCountlySRCullBand), frame))
        return;

    if ([self markerEffectOnLayer:layer] == CLYSRMarkerEffectBlock)
        return;

    CGRect bounds = layer.bounds;
    CLYSRKind kind = CLYSRKindSurface;
    UIColor* background = shown.backgroundColor ? [UIColor colorWithCGColor:shown.backgroundColor] : nil;
    CGFloat radius = shown.cornerRadius;
    CLYSRDrawnContent content = [self drawnContentOfLayer:layer];
    if (content == CLYSRDrawnContentText && [self isTextMarkerOverLayer:layer])
        return;

    BOOL leaf = content != CLYSRDrawnContentNone;
    if (leaf)
        kind = [self kindOfDrawnContent:content frame:bounds background:&background radius:&radius];

    NSString* backgroundColor = CountlySRColor(background, nil, 1);
    CGRect nodeFrame = frame;
    if (!leaf && [self isMediaLayer:layer])
    {
        kind = CLYSRKindMedia;
        leaf = YES;
        CGRect video = [self placeOfVideoIn:layer];
        nodeFrame = CGRectMake(frame.origin.x + (video.origin.x - bounds.origin.x) * ownScale.width, frame.origin.y + (video.origin.y - bounds.origin.y) * ownScale.height,
            video.size.width * ownScale.width, video.size.height * ownScale.height);
    }

    if (!backgroundColor.length && !leaf)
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

    UIColor* iconColor = backgroundColor.length || leaf ? nil : [self iconColorOfLayer:layer];
    if (iconColor)
    {
        kind = CLYSRKindImage;
        leaf = YES;
        backgroundColor = CountlySRColor(iconColor, nil, 1);
        radius = MIN(bounds.size.width, bounds.size.height) / 4;
    }

    NSString* border = CountlySRBorder(layer);
    NSString* shadow = CountlySRShadow(layer);
    BOOL clips = layer.masksToBounds || isMasked;
    BOOL hasPaint = backgroundColor.length || border.length || shadow.length;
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

@end
#endif
