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
static const NSUInteger kCountlySRMaxSiblingsCompared = 200;
// a field that holds a secret is recorded with this many placeholders whatever its length, so a length never tells
static const NSUInteger kCountlySRSecretMaskLength = 8;
// views this far outside the visible area are still read, so a scroll does not uncover blanks between two reads
static const CGFloat kCountlySRCullBand = 100.0;

static const char kCountlySRMaskedKey;
static const char kCountlySRBlockedKey;
static const char kCountlySRSelectionKey;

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

/// A layer's border as the player reads it, or an empty string when it has none.
static NSString* CountlySRBorder(CALayer *layer)
{
    if (layer.borderWidth <= 0 || !layer.borderColor)
        return @"";

    return [NSString stringWithFormat:@"%@ solid %@", CountlySRPixels(layer.borderWidth), CountlySRColor([UIColor colorWithCGColor:layer.borderColor], nil, 1)];
}

/// A layer's shadow as the player reads it, or an empty string when it has none.
static NSString* CountlySRShadow(CALayer *layer)
{
    if (layer.shadowOpacity <= 0 || !layer.shadowColor)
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
        _mediaViewClasses = [self existingClasses:@[@"MKMapView", @"SCNView", @"SKView", @"ARSCNView", @"ARSKView", @"GLKView", @"MTKView", @"PKCanvasView"]];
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
    NSMutableArray<UIWindow *>* windows = NSMutableArray.new;
    if (self.windowsOverride)
        [windows addObjectsFromArray:self.windowsOverride];

    for (UIScene* windowScene in self.windowsOverride ? @[] : UIApplication.sharedApplication.connectedScenes.allObjects)
    {
        if (![windowScene isKindOfClass:UIWindowScene.class])
            continue;

        if (windowScene.activationState == UISceneActivationStateBackground || windowScene.activationState == UISceneActivationStateUnattached)
            continue;

        [windows addObjectsFromArray:((UIWindowScene *)windowScene).windows];
    }

    [windows sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(UIWindow* first, UIWindow* second)
    {
        if (first.windowLevel == second.windowLevel)
            return NSOrderedSame;

        return first.windowLevel < second.windowLevel ? NSOrderedAscending : NSOrderedDescending;
    }];

    CGSize screen = [CountlySessionReplayRecorder screenSize];
    CGRect screenRect = CGRectMake(0, 0, screen.width, screen.height);
    [self collectMarkersInWindows:windows];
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

/// The kind of a node SwiftUI drew content into, and its look: a light box in the place of a text, a picture box, or a
/// media box for a canvas, a chart or a drawing group.
- (CLYSRKind)kindOfDrawnContent:(CLYSRDrawnContent)content frame:(CGRect)frame background:(UIColor **)background radius:(CGFloat *)radius
{
    if (content == CLYSRDrawnContentText)
    {
        *background = [UIColor colorWithWhite:0.5 alpha:0.22];
        *radius = MIN(frame.size.height / 2, 4);
        return CLYSRKindSurface;
    }

    return content == CLYSRDrawnContentImage ? CLYSRKindImage : CLYSRKindMedia;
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

/// The color a gradient or a shape layer is filled with, its first color for a gradient, or an empty string for any
/// other layer. A shape counts only where its fill covers a box or an ellipse: that box, in the layer's own
/// coordinates, is given back, and whether it is round. Without a place to give the box back, the fill has to cover
/// the whole layer.
- (NSString *)fillOfLayer:(CALayer *)layer box:(CGRect *)box round:(BOOL *)round
{
    if ([layer isKindOfClass:CAGradientLayer.class])
    {
        id first = ((CAGradientLayer *)layer).colors.firstObject;
        return first ? CountlySRColor([UIColor colorWithCGColor:(__bridge CGColorRef)first], nil, 1) : @"";
    }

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
    };
    for (NSUInteger i = 0; i < 5; i++)
        if (!CGPathContainsPoint(path, NULL, inside[i], evenOdd))
            return @"";

    if (box)
        *box = filled;
    else if (fabs(filled.origin.x - layer.bounds.origin.x) > 1 || fabs(filled.origin.y - layer.bounds.origin.y) > 1
        || fabs(filled.size.width - layer.bounds.size.width) > 1 || fabs(filled.size.height - layer.bounds.size.height) > 1)
        return @"";

    if (round)
    {
        CGPoint corner = CGPointMake(CGRectGetMinX(filled) + filled.size.width * 0.08, CGRectGetMinY(filled) + filled.size.height * 0.08);
        *round = !CGPathContainsPoint(path, NULL, corner, evenOdd);
    }

    return CountlySRColor([UIColor colorWithCGColor:shape.fillColor], nil, 1);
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

/// Reads a view as a node when it draws something or has to hold the nodes below it, then reads the views inside it.
- (void)visit:(UIView *)view parent:(NSInteger)parentID offset:(CGPoint)offset clip:(CGRect)clip masked:(BOOL)masked scene:(NSMutableArray<NSArray *> *)scene
{
    if (scene.count >= kCountlySRMaxNodes || view.isHidden || view.alpha < 0.01)
        return;

    // a view in an animation is read where it is drawn now, not where it is headed
    CGRect frame = view.frame;
    if (view.layer.animationKeys.count)
    {
        CALayer* shown = view.layer.presentationLayer;
        if (shown)
            frame = shown.frame;
    }

    if (frame.size.width <= 0 || frame.size.height <= 0)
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
    CGFloat radius = view.layer.cornerRadius;
    BOOL leaf = NO;
    BOOL isPictureControl = NO;
    NSArray<UIView *>* children = nil;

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
            font = [self fontFittingText:text inSize:frame.size];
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
    }
    else if (_hostingDepth && [self drawnContentOfLayer:view.layer] != CLYSRDrawnContentNone)
    {
        CLYSRDrawnContent content = [self drawnContentOfLayer:view.layer];
        if (content == CLYSRDrawnContentText && [self isTextMarkerOverLayer:view.layer])
            return;

        leaf = YES;
        kind = [self kindOfDrawnContent:content frame:frame background:&background radius:&radius];
    }
    else if ([view isKindOfClass:UITextField.class])
    {
        UITextField* field = (UITextField *)view;
        kind = CLYSRKindField;
        flags |= CLYSRFlagField | CLYSRFlagClip;
        leaf = YES;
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
        leaf = YES;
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
        kind = CLYSRKindField;
        flags |= CLYSRFlagField;
        if (((UISwitch *)view).isOn)
            flags |= CLYSRFlagChecked;
        leaf = YES;
        radius = frame.size.height / 2;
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
        // an icon is a light box in its tint color, any other picture is a box
        UIImage* image = imageView.image;
        if (image.isSymbolImage || image.renderingMode == UIImageRenderingModeAlwaysTemplate)
        {
            background = [imageView.tintColor colorWithAlphaComponent:0.35];
            radius = MIN(frame.size.width, frame.size.height) / 4;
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
    else if ([view isKindOfClass:UIButton.class])
    {
        UIButton* button = (UIButton *)view;
        kind = CLYSRKindButton;
        UIButtonConfiguration* configuration = [button.configuration updatedConfigurationForButton:button];
        if (configuration)
        {
            if (configuration.background.backgroundColor)
                background = configuration.background.backgroundColor;

            radius = configuration.cornerStyle == UIButtonConfigurationCornerStyleCapsule ? frame.size.height / 2 : configuration.background.cornerRadius;
        }
    }
    else if ([view isKindOfClass:UIVisualEffectView.class])
    {
        // a blur is drawn as the tone it gives, with what the app put on it
        BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
        background = dark ? [UIColor colorWithWhite:0.11 alpha:0.94] : [UIColor colorWithWhite:0.97 alpha:0.94];
        children = @[((UIVisualEffectView *)view).contentView];
    }
    else if ([view isKindOfClass:UIScrollView.class])
    {
        kind = CLYSRKindScroll;
        flags |= CLYSRFlagClip;
    }

    BOOL clips = view.clipsToBounds || (flags & CLYSRFlagClip);
    if (clips)
        flags |= CLYSRFlagClip;

    NSString* backgroundColor = CountlySRColor(background, traits, 1);
    if (!backgroundColor.length && view.layer.backgroundColor && !background)
        backgroundColor = CountlySRColor([UIColor colorWithCGColor:view.layer.backgroundColor], nil, 1);

    if (!backgroundColor.length && !background)
        backgroundColor = [self fillOfLayer:view.layer box:NULL round:NULL];

    NSString* border = CountlySRBorder(view.layer);
    NSString* shadow = CountlySRShadow(view.layer);
    BOOL hasPaint = backgroundColor.length || border.length || shadow.length;
    BOOL emitted = kind != CLYSRKindSurface || hasPaint || parentID == 0 || clips || view.alpha < 0.999;

    NSInteger nodeID = parentID;
    CGPoint childOffset = CGPointMake(offset.x + frame.origin.x - bounds.origin.x, offset.y + frame.origin.y - bounds.origin.y);
    if (emitted)
    {
        NSArray* style =
        @[
            backgroundColor,
            CountlySRColor(textColor, traits, 1),
            border,
            radius > 0 ? CountlySRPixels(radius) : @"",
            font ? CountlySRPixels(font.pointSize) : @"",
            font ? [self weightOfFont:font] : @"",
            font ? [self familyOfFont:font] : @"",
            font ? [self alignmentName:alignment] : @"",
            view.alpha >= 0.999 ? @"1" : [NSString stringWithFormat:@"%.2f", view.alpha],
            shadow,
            font ? CountlySRPixels(font.lineHeight) : @"",
        ];

        nodeID = [self nodeIDForObject:view].integerValue;
        NSMutableArray* node = [NSMutableArray arrayWithObjects:
            @(nodeID), @(parentID), @(kind),
            @(lround(offset.x + frame.origin.x)), @(lround(offset.y + frame.origin.y)), @(lround(frame.size.width)), @(lround(frame.size.height)),
            style, text ?: NSNull.null, @(flags), nil];

        if (kind == CLYSRKindScroll)
        {
            // children are placed in the content, and the node carries how far the content is scrolled
            [node addObject:@[@(lround(bounds.origin.x)), @(lround(bounds.origin.y))]];
            childOffset = CGPointZero;
        }
        else
        {
            childOffset = CGPointMake(-bounds.origin.x, -bounds.origin.y);
        }

        [scene addObject:node];

        if (isPictureControl)
            [self addSelectionOfSegmentedControl:(UISegmentedControl *)view parent:nodeID scene:scene];
    }

    if (leaf)
        return;

    CGRect childClip = CGRectOffset(clip, bounds.origin.x - frame.origin.x, bounds.origin.y - frame.origin.y);
    if (clips)
    {
        childClip = CGRectIntersection(childClip, bounds);
        if (CGRectIsEmpty(childClip))
            return;
    }

    if (isPictureControl)
        _pictureControlDepth++;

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
        for (UIView* child in children ?: view.subviews)
            [self visit:child parent:nodeID offset:childOffset clip:childClip masked:masked scene:scene];
    }

    if (isHosting)
        _hostingDepth--;

    if (isPictureControl)
        _pictureControlDepth--;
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
    if (scene.count >= kCountlySRMaxNodes || layer.isHidden || layer.opacity < 0.01)
        return;

    CGRect frame = layer.frame;
    if (layer.animationKeys.count)
    {
        CALayer* shown = layer.presentationLayer;
        if (shown)
            frame = shown.frame;
    }

    if (frame.size.width <= 0 || frame.size.height <= 0)
        return;

    if (!CGRectIntersectsRect(CGRectInset(clip, -kCountlySRCullBand, -kCountlySRCullBand), frame))
        return;

    if ([self markerEffectOnLayer:layer] == CLYSRMarkerEffectBlock)
        return;

    CGRect bounds = layer.bounds;
    CLYSRKind kind = CLYSRKindSurface;
    UIColor* background = layer.backgroundColor ? [UIColor colorWithCGColor:layer.backgroundColor] : nil;
    CGFloat radius = layer.cornerRadius;
    CLYSRDrawnContent content = [self drawnContentOfLayer:layer];
    if (content == CLYSRDrawnContentText && [self isTextMarkerOverLayer:layer])
        return;

    BOOL leaf = content != CLYSRDrawnContentNone;
    if (leaf)
        kind = [self kindOfDrawnContent:content frame:frame background:&background radius:&radius];

    NSString* backgroundColor = CountlySRColor(background, nil, 1);
    CGRect nodeFrame = frame;
    if (!backgroundColor.length && !leaf)
    {
        // a shape is painted where its path is, which need not be the whole layer
        BOOL alone = layer.sublayers.count == 0;
        CGRect box = CGRectNull;
        BOOL round = NO;
        backgroundColor = [self fillOfLayer:layer box:alone ? &box : NULL round:&round];
        if (backgroundColor.length && !CGRectIsNull(box) && bounds.size.width > 0 && bounds.size.height > 0)
        {
            CGFloat scaleX = frame.size.width / bounds.size.width, scaleY = frame.size.height / bounds.size.height;
            nodeFrame = CGRectMake(frame.origin.x + (box.origin.x - bounds.origin.x) * scaleX, frame.origin.y + (box.origin.y - bounds.origin.y) * scaleY,
                box.size.width * scaleX, box.size.height * scaleY);
            if (round)
                radius = MIN(nodeFrame.size.width, nodeFrame.size.height) / 2;
        }
    }

    NSString* border = CountlySRBorder(layer);
    NSString* shadow = CountlySRShadow(layer);
    BOOL clips = layer.masksToBounds;
    BOOL hasPaint = backgroundColor.length || border.length || shadow.length;
    BOOL emitted = kind != CLYSRKindSurface || hasPaint || clips || layer.opacity < 0.999;

    NSInteger nodeID = parentID;
    CGPoint childOffset = CGPointMake(offset.x + frame.origin.x - bounds.origin.x, offset.y + frame.origin.y - bounds.origin.y);
    if (emitted)
    {
        NSArray* style = @[backgroundColor, @"", border, radius > 0 ? CountlySRPixels(radius) : @"", @"", @"", @"", @"",
            layer.opacity >= 0.999 ? @"1" : [NSString stringWithFormat:@"%.2f", layer.opacity], shadow, @""];

        nodeID = [self nodeIDForObject:layer].integerValue;
        [scene addObject:@[@(nodeID), @(parentID), @(kind),
            @(lround(offset.x + nodeFrame.origin.x)), @(lround(offset.y + nodeFrame.origin.y)), @(lround(nodeFrame.size.width)), @(lround(nodeFrame.size.height)),
            style, NSNull.null, @(clips ? CLYSRFlagClip : 0)]];
        childOffset = CGPointMake(-bounds.origin.x, -bounds.origin.y);
    }

    if (leaf)
        return;

    CGRect childClip = CGRectOffset(clip, bounds.origin.x - frame.origin.x, bounds.origin.y - frame.origin.y);
    if (clips)
    {
        childClip = CGRectIntersection(childClip, bounds);
        if (CGRectIsEmpty(childClip))
            return;
    }

    [self visitSublayersOfLayer:layer parent:nodeID offset:childOffset clip:childClip masked:masked scene:scene];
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
    [scene addObject:@[[self nodeIDForObject:key], @(parentID), @(CLYSRKindSurface), @(lround(selected * width + 2)), @2, @(lround(width - 4)), @(lround(control.bounds.size.height - 4)), style, NSNull.null, @0]];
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
