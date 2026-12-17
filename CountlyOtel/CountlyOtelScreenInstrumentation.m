// CountlyOtelScreenInstrumentation.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelScreenInstrumentation.h"
#import "CountlyOtelEncoding.h"

static NSString* const kCountlyOtelScreenSpan = @"screen_change";
static NSString* const kCountlyOtelScreenName = @"screen.name";

@implementation CountlyOtelScreenInstrumentation

+ (void)recordScreen:(NSString *)name startTime:(uint64_t)startTime engine:(CountlyOtelEngine *)engine
{
    CountlyOtelSpanOptions* options = CountlyOtelSpanOptions.new;
    options.attributes = @{kCountlyOtelScreenName: name};
    options.startTimeMs = (long long)(startTime / NSEC_PER_MSEC);
    [[engine startSpan:kCountlyOtelScreenSpan options:options] end];
}

+ (NSString *)screenNameOfClass:(Class)viewControllerClass
{
    NSString* path = [NSBundle bundleForClass:viewControllerClass].bundlePath;
    if ([path containsString:@"/System/Library/"])
        return nil;

    NSString* name = NSStringFromClass(viewControllerClass);
    // what the SDK shows itself, such as a feedback widget, is no screen of the app
    if ([@[@"CLYInternalViewController", @"CountlyWebViewController"] containsObject:name])
        return nil;

    if ([name hasPrefix:@"_Tt"])
        return [self nameFromMangledName:name];

    // a Swift class name opens with its module
    return [name componentsSeparatedByString:@"."].lastObject;
}

/// The own name of a private or nested Swift class, which the runtime names "_TtC", the kinds of the types around it, and the length and text of each name. Nil for a generic class, such as a hosting controller of SwiftUI.
+ (NSString *)nameFromMangledName:(NSString *)mangledName
{
    NSScanner* scanner = [NSScanner scannerWithString:[mangledName substringFromIndex:3]];
    scanner.charactersToBeSkipped = nil;
    if (![scanner scanCharactersFromSet:[NSCharacterSet characterSetWithCharactersInString:@"CVO"] intoString:nil])
        return nil;

    NSString* name = nil;
    while (!scanner.isAtEnd)
    {
        // "P" opens the discriminator of a private type, which is written like a name
        BOOL isDiscriminator = [scanner scanString:@"P" intoString:nil];
        NSInteger length = 0;
        if (![scanner scanInteger:&length] || length <= 0 || (NSUInteger)length > scanner.string.length - scanner.scanLocation)
            return nil;

        NSString* part = [scanner.string substringWithRange:NSMakeRange(scanner.scanLocation, (NSUInteger)length)];
        scanner.scanLocation += (NSUInteger)length;
        name = isDiscriminator ? name : part;
    }

    return name;
}

#if (TARGET_OS_IOS || TARGET_OS_VISION || TARGET_OS_TV)
static char s_appearanceStartKey;

+ (void)install
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [self replace:@selector(viewWillAppear:) withBlockBefore:^(UIViewController* viewController)
        {
            objc_setAssociatedObject(viewController, &s_appearanceStartKey, @(CLYOtelNow()), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }];
        [self replace:@selector(viewDidAppear:) withBlockBefore:^(UIViewController* viewController)
        {
            NSNumber* startTime = objc_getAssociatedObject(viewController, &s_appearanceStartKey);
            objc_setAssociatedObject(viewController, &s_appearanceStartKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            NSString* name = [self screenNameOfClass:viewController.class];
            if (name)
                [self recordScreen:name startTime:startTime.unsignedLongLongValue engine:CLYOtelRunningEngine()];
        }];
        CLY_LOG_D(@"%s UIViewController instrumentation is installed", __FUNCTION__);
    });
}

/// Runs a block before a UIViewController appearance method while screens are recorded.
+ (void)replace:(SEL)selector withBlockBefore:(void (^)(UIViewController *))block
{
    Method method = class_getInstanceMethod(UIViewController.class, selector);
    IMP original = method_getImplementation(method);
    IMP replacement = imp_implementationWithBlock(^(UIViewController* viewController, BOOL isAnimated)
    {
        CountlyOtelConfig* config = CLYOtelRunningEngine().config;
        if (config.autoInstrument && config.instrumentScreens)
            block(viewController);
        ((void (*)(id, SEL, BOOL))original)(viewController, selector, isAnimated);
    });
    method_setImplementation(method, replacement);
}
#else
+ (void)install
{
    CLY_LOG_D(@"%s screens are not recorded automatically on this platform", __FUNCTION__);
}
#endif

@end
