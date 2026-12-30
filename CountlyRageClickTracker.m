// CountlyRageClickTracker.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyCommon.h"

#if (TARGET_OS_IOS)

static NSUInteger const kCountlyRageTapCount = 4;
static NSTimeInterval const kCountlyRageDuration = 1.0;
static CGFloat const kCountlyRageDistance = 30.0;
static NSUInteger const kCountlyMaxRageClicksPerView = 10;

//NOTE: The default limits of a long press gesture recognizer. A touch that moves further or stays longer is no tap.
static CGFloat const kCountlyTapMovement = 10.0;
static NSTimeInterval const kCountlyTapDuration = 0.5;

static NSUInteger const kCountlyElementNameLevels = 3;
static NSUInteger const kCountlyMaxElementNameLength = 128;

//NOTE: A view with this text in its accessibility identifier is tapped fast on purpose, so it and the views inside it are left out.
static NSString* const kCountlyFrustrationIgnore = @"cly_frustration_ignore";

@interface CountlyRageClickTracker ()
@property (nonatomic) BOOL isActive;

//NOTE: The touch that is followed, with what a tap records about the element the finger went down on.
@property (nonatomic) BOOL canBeTap;
//NOTE: Whether Session Replay asked for the touch from its start on, and whether a tap counts for rage clicks.
@property (nonatomic) BOOL isAskedFor;
@property (nonatomic) BOOL isForRageClicks;
@property (nonatomic) CGPoint touchDownPoint;
@property (nonatomic) NSTimeInterval touchDownTime;
@property (nonatomic, weak) UIView* touchDownElement;
@property (nonatomic) NSDictionary* touchDownSegmentation;
@property (nonatomic) NSString* touchDownStay;

//NOTE: The row of taps that is followed, with what its first tap records if the row becomes a rage click.
@property (nonatomic) NSMutableArray<NSNumber *>* lastTapTimes;
@property (nonatomic) BOOL isRowRecorded;
@property (nonatomic) CGPoint firstTapPoint;
@property (nonatomic) NSTimeInterval firstTapTimestamp;
@property (nonatomic) NSDictionary* firstTapSegmentation;
@property (nonatomic) NSString* firstTapStay;

@property (nonatomic) NSString* countedStay;
@property (nonatomic) NSUInteger countInStay;
@end

@interface UIApplication (CountlyRageClickTracker)
- (void)Countly_sendEvent:(UIEvent *)event;
@end

@implementation CountlyRageClickTracker

static CountlyRageClickTracker* s_sharedInstance = nil;
static dispatch_once_t onceToken;

+ (instancetype)sharedInstance
{
    if (!CountlyCommon.sharedInstance.hasStarted)
        return nil;

    dispatch_once(&onceToken, ^{s_sharedInstance = self.new;});
    return s_sharedInstance;
}

- (instancetype)init
{
    if (self = [super init])
    {
        self.lastTapTimes = NSMutableArray.new;
    }

    return self;
}

- (void)resetInstance
{
    CLY_LOG_I(@"%s", __FUNCTION__);
    onceToken = 0;
    s_sharedInstance = nil;
}

#pragma mark -

- (void)startRageClickTracking
{
    CLY_LOG_D(@"%s rage clicks will be recorded", __FUNCTION__);

    self.isActive = YES;
    [self startFollowingTouches];
}

- (void)startFollowingTouches
{
    static dispatch_once_t swizzleToken;
    dispatch_once(&swizzleToken, ^{
        Method O_method = class_getInstanceMethod(UIApplication.class, @selector(sendEvent:));
        Method C_method = class_getInstanceMethod(UIApplication.class, @selector(Countly_sendEvent:));
        method_exchangeImplementations(O_method, C_method);
    });
}

- (void)followEvent:(UIEvent *)event
{
    if (event.type != UIEventTypeTouches)
        return;

    UITouch* touch = event.allTouches.anyObject;
    BOOL isAskedForNow = [CountlySessionReplayHooksCurrent() touchesReceived:event];
    self.isAskedFor = isAskedForNow && (self.isAskedFor || touch.phase == UITouchPhaseBegan);
    if (event.allTouches.count != 1 || (!self.isActive && !self.isAskedFor))
    {
        self.canBeTap = NO;
        return;
    }

    CGPoint point = [touch locationInView:nil];

    if (touch.phase == UITouchPhaseBegan)
    {
        self.canBeTap = [self startTouch:touch atPoint:point];
        return;
    }

    BOOL isInPlace = [self distanceFrom:self.touchDownPoint to:point] <= kCountlyTapMovement;
    BOOL isShort = touch.timestamp - self.touchDownTime < kCountlyTapDuration;
    self.canBeTap = self.canBeTap && isInPlace && isShort && touch.phase != UITouchPhaseCancelled;

    if (self.canBeTap && touch.phase == UITouchPhaseEnded)
        [self endTapAt:touch.timestamp];
}

/**
 * Keeps what a tap records about the element a finger went down on. The touch can have no view any more when it ends: the app can
 * replace the view meanwhile, and on iOS 27 the touch of a SwiftUI button loses it.
 * @param touch The touch that starts
 * @param point The place of the touch in its window
 * @return Whether the touch can be a tap that counts
 */
- (BOOL)startTouch:(UITouch *)touch atPoint:(CGPoint)point
{
    // a window above the normal level is no screen of the app, such as the keyboard or the content this SDK shows
    UIWindow* window = touch.window;
    if (!window || window.windowLevel != UIWindowLevelNormal)
        return NO;

    UIView* view = [self elementOfView:touch.view ?: window];
    self.isForRageClicks = CountlyConsentManager.sharedInstance.consentForClicks && ![self isIgnored:view];
    if (!self.isForRageClicks && !self.isAskedFor)
        return NO;

    self.touchDownPoint = point;
    self.touchDownTime = touch.timestamp;
    self.touchDownElement = view;
    self.touchDownSegmentation = [self segmentationForTapOnView:view inWindow:window atPoint:point];
    self.touchDownStay = [self stayOnScreenOfView:view];
    return YES;
}

/**
 * Tells Session Replay of the tap of the followed touch when it asked for it, and looks for a rage click when the tap counts for one.
 * What a rage click with this tap records gets the words Session Replay shows on the element.
 * @param time The time the touch ended, on the clock of touch events
 */
- (void)endTapAt:(NSTimeInterval)time
{
    NSTimeInterval timestamp = NSDate.date.timeIntervalSince1970 - (NSProcessInfo.processInfo.systemUptime - time);
    if (self.isAskedFor)
    {
        NSMutableDictionary* segmentation = self.touchDownSegmentation.mutableCopy;
        segmentation[@"txt"] = [CountlySessionReplayHooksCurrent() tapReceived:self.touchDownElement segmentation:self.touchDownSegmentation timestamp:timestamp];
        self.touchDownSegmentation = segmentation;
    }

    if (self.isForRageClicks)
        [self addTapEndedAt:time timestamp:timestamp];
}

/**
 * Adds the tap of the followed touch to the row of taps it continues, or starts a new row with it. A row is a rage click once its last
 * 4 taps fall within a second, which records it once.
 * @param time The time the touch ended, on the clock of touch events
 * @param timestamp The same time, in seconds since 1970
 */
- (void)addTapEndedAt:(NSTimeInterval)time timestamp:(NSTimeInterval)timestamp
{
    BOOL continuesRow = self.lastTapTimes.count > 0
    && time - self.lastTapTimes.lastObject.doubleValue <= kCountlyRageDuration
    && [self distanceFrom:self.firstTapPoint to:self.touchDownPoint] <= kCountlyRageDistance;

    if (!continuesRow)
    {
        [self.lastTapTimes removeAllObjects];
        self.isRowRecorded = NO;
        self.firstTapPoint = self.touchDownPoint;
        self.firstTapTimestamp = timestamp;
        self.firstTapSegmentation = self.touchDownSegmentation;
        self.firstTapStay = self.touchDownStay;
    }

    [self.lastTapTimes addObject:@(time)];
    if (self.lastTapTimes.count > kCountlyRageTapCount)
        [self.lastTapTimes removeObjectAtIndex:0];

    if (self.isRowRecorded
        || self.lastTapTimes.count < kCountlyRageTapCount
        || time - self.lastTapTimes.firstObject.doubleValue > kCountlyRageDuration)
        return;

    self.isRowRecorded = YES;
    [self recordRageClick];
}

/// Records the row of taps as a rage click, with the time, place and element of its first tap, at most 10 in one stay on a view.
/// One in an app that did not turn them on is left to Session Replay, which asked for its taps.
- (void)recordRageClick
{
    if (![self.firstTapStay isEqualToString:self.countedStay])
    {
        self.countedStay = self.firstTapStay;
        self.countInStay = 0;
    }

    if (self.countInStay >= kCountlyMaxRageClicksPerView)
    {
        CLY_LOG_D(@"%s the rage click is not recorded, this stay on the view has the most already: [%lu]", __FUNCTION__, (unsigned long)kCountlyMaxRageClicksPerView);
        return;
    }

    self.countInStay++;

    CLY_LOG_I(@"%s recording a rage click, element: [%@]", __FUNCTION__, self.firstTapSegmentation[@"sel"]);

    NSMutableDictionary* segmentation = self.firstTapSegmentation.mutableCopy;
    segmentation[@"type"] = @"rage_click";
    if (self.isAskedFor)
        [CountlySessionReplayHooksCurrent() rageClickReceived:segmentation timestamp:self.firstTapTimestamp isRecordedBySDK:self.isActive];
    else
        segmentation[@"txt"] = nil;

    if (!self.isActive)
        return;

    [Countly.sharedInstance recordReservedEvent:kCountlyReservedEventAction segmentation:segmentation count:1 sum:0 duration:0 ID:CountlyCommon.sharedInstance.randomEventID timestamp:self.firstTapTimestamp];
}

#pragma mark -

/**
 * What a click event says about a tap.
 * @param view The tapped element
 * @param window The window it is in
 * @param point The place of the tap in the window
 * @return The segmentation, with sizes and places in points and without the view name when the app records no views
 */
- (NSDictionary *)segmentationForTapOnView:(UIView *)view inWindow:(UIWindow *)window atPoint:(CGPoint)point
{
    NSMutableDictionary* segmentation = NSMutableDictionary.new;
    segmentation[@"x"] = @(lround(point.x));
    segmentation[@"y"] = @(lround(point.y));
    segmentation[@"width"] = @(lround(window.bounds.size.width));
    segmentation[@"height"] = @(lround(window.bounds.size.height));
    segmentation[@"sel"] = [self nameOfView:view];

    NSString* viewName = CountlyViewTrackingInternal.sharedInstance.currentViewName;
    if (viewName.length)
        segmentation[@"view"] = viewName;

    return segmentation;
}

/// Names one stay on a screen: the ID of the current view or, in an app that records no views, the view controller of the screen.
- (NSString *)stayOnScreenOfView:(UIView *)view
{
    NSString* viewID = CountlyViewTrackingInternal.sharedInstance.currentViewID;
    if (viewID.length)
        return viewID;

    UIResponder* responder = view;
    while (responder && ![responder isKindOfClass:UIViewController.class])
        responder = responder.nextResponder;

    return [NSString stringWithFormat:@"%p", responder];
}

/// The control or the cell a touched view is part of, or the touched view itself.
- (UIView *)elementOfView:(UIView *)view
{
    for (UIView* current = view; current; current = current.superview)
    {
        if ([current isKindOfClass:UIControl.class] || [current isKindOfClass:UITableViewCell.class] || [current isKindOfClass:UICollectionViewCell.class])
            return current;
    }

    return view;
}

/// Whether a view is left out: it is a stepper, marked by the app as tapped fast on purpose or a page of this SDK, or it is inside one.
- (BOOL)isIgnored:(UIView *)view
{
    for (UIView* current = view; current; current = current.superview)
    {
        if ([current isKindOfClass:UIStepper.class]
            || [current.accessibilityIdentifier containsString:kCountlyFrustrationIgnore]
            || [current.nextResponder isKindOfClass:CLYInternalViewController.class])
            return YES;
    }

    return NO;
}

/// Names a view by its class and ID, such as "UIButton#pay", or without an ID after up to two views it is in, such as "CartView > UIImageView".
- (NSString *)nameOfView:(UIView *)view
{
    NSMutableArray<NSString *>* names = NSMutableArray.new;
    for (UIView* current = view; current && names.count < kCountlyElementNameLevels; current = current.superview)
    {
        NSString* name = [self nameOfClass:current.class];
        NSString* identifier = current.accessibilityIdentifier;
        BOOL hasID = [self isStableIdentifier:identifier];
        [names insertObject:hasID ? [NSString stringWithFormat:@"%@#%@", name, identifier] : name atIndex:0];
        if (hasID)
            break;
    }

    NSString* name = [names componentsJoinedByString:@" > "];
    if (name.length <= kCountlyMaxElementNameLength)
        return name;

    return [name substringToIndex:[name rangeOfComposedCharacterSequenceAtIndex:kCountlyMaxElementNameLength].location];
}

/**
 * Whether an accessibility identifier names the same view for every user and in every release. One with white space can be a text the
 * user sees, and one with 3 digits in a row looks generated.
 */
- (BOOL)isStableIdentifier:(NSString *)identifier
{
    if (!identifier.length)
        return NO;

    return [identifier rangeOfString:@"^(?!.*[0-9]{3})[A-Za-z0-9_.-]+$" options:NSRegularExpressionSearch].location != NSNotFound;
}

/**
 * The name of a class without its module. The runtime names a generic, nested or private Swift class in a form that has the length of
 * each name before it, such as "_TtGC7SwiftUI14_UIHostingViewV5MyApp11ContentView_", where the class is the last name in the first row of names.
 */
- (NSString *)nameOfClass:(Class)viewClass
{
    NSString* runtimeName = NSStringFromClass(viewClass);
    if (![runtimeName hasPrefix:@"_Tt"])
        return [runtimeName componentsSeparatedByString:@"."].lastObject;

    NSString* className = runtimeName;
    NSScanner* scanner = [NSScanner scannerWithString:runtimeName];
    scanner.charactersToBeSkipped = nil;
    [scanner scanUpToCharactersFromSet:NSCharacterSet.decimalDigitCharacterSet intoString:nil];

    while (!scanner.isAtEnd)
    {
        // a private class has a name that only identifies its file between the module and the class
        BOOL isFileName = [scanner scanString:@"P" intoString:nil];
        NSInteger length = 0;
        if (![scanner scanInteger:&length] || length <= 0 || scanner.scanLocation + length > runtimeName.length)
            break;

        if (!isFileName)
            className = [runtimeName substringWithRange:NSMakeRange(scanner.scanLocation, length)];
        scanner.scanLocation += length;
    }

    return className;
}

- (CGFloat)distanceFrom:(CGPoint)start to:(CGPoint)end
{
    return hypot(end.x - start.x, end.y - start.y);
}

@end


@implementation UIApplication (CountlyRageClickTracker)

- (void)Countly_sendEvent:(UIEvent *)event
{
    [CountlyRageClickTracker.sharedInstance followEvent:event];

    [self Countly_sendEvent:event];
}

@end

#endif
