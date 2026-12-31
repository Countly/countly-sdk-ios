// CountlySessionReplayInternal.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyCommon.h"
#import "CountlySessionReplayInternal.h"
#import "CountlySessionReplayRecorder.h"
#import "CountlySessionReplaySensitiveTexts.h"
#import "CountlySessionReplayUploader.h"

NSString* const kCountlySRSettingEnabled = @"enabled";
NSString* const kCountlySRSettingSampleRate = @"sampleRate";
NSString* const kCountlySRSettingWindow = @"window";
NSString* const kCountlySRSettingAfter = @"after";
NSString* const kCountlySRSettingMaxDuration = @"maxDuration";
NSString* const kCountlySRSettingMaxBytes = @"maxBytes";
NSString* const kCountlySRSettingMaxPerDay = @"maxPerDay";
NSString* const kCountlySRSettingCrashFatal = @"crashFatal";
NSString* const kCountlySRSettingCrashNonfatal = @"crashNonfatal";
NSString* const kCountlySRSettingEvents = @"events";
NSString* const kCountlySRSettingViews = @"views";
NSString* const kCountlySRSettingMaskAllText = @"maskAllText";
NSString* const kCountlySRSettingMaskSensitiveText = @"maskSensitiveText";
NSString* const kCountlySRSettingMaskTextPart = @"maskTextPart";
NSString* const kCountlySRSettingShowsEnd = @"showsEnd";
// the screens the project hides more of: [{v: a name with * for anything, m: what is hidden}]
NSString* const kCountlySRSettingHiddenScreens = @"hiddenScreens";
NSString* const kCountlySRSettingStudy = @"study";

#if (TARGET_OS_IOS)

static NSString* const kCountlySRPlatform = @"ios";
static NSString* const kCountlySRKindTriggered = @"triggered";
static NSString* const kCountlySRKindStudy = @"study";

static NSString* const kCountlySRTriggerCrash = @"crash";
static NSString* const kCountlySRTriggerEvent = @"event";
static NSString* const kCountlySRTriggerView = @"view";
static NSString* const kCountlySRTriggerAPI = @"api";

// how often the screen is read for changes, and how long a chunk is before the next one starts with a full scene
static const NSTimeInterval kCountlySRCaptureInterval = 0.25;
static const NSTimeInterval kCountlySRKeyframeInterval = 8.0;
// a turn of the device takes less than this, in seconds
static const NSTimeInterval kCountlySRTurnTime = 0.6;
// a screen can be drawn this much before or after the app names it, in milliseconds
static const long long kCountlySRScreenChangeMs = 1000;
const NSUInteger kCountlySRMaxHiddenScreens = 50;
static const long long kCountlySRPointerIntervalMs = 50;
// a study recording that reached its maximum duration starts again when the user was active this recently
static const long long kCountlySRRecentActivityMs = 60000;
// the longest trigger key the server accepts in a recording's meta
static const NSUInteger kCountlySRMaxTriggerKeyLength = 256;
// and the longest list of names in its settings, with names up to the same length
static const NSUInteger kCountlySRMostToldNames = 50;
static const NSUInteger kCountlySRMostClicksInChunk = 50;
/// Marks a click that only the recorder found, by @c kCountlySRClickSourceKey. The server keeps it out of the heatmaps.
static NSString* const kCountlySRClickSource = @"session-replay";
static NSString* const kCountlySRClickSourceKey = @"source";

typedef NS_ENUM(NSInteger, CLYSRPointerKind)
{
    CLYSRPointerTouchStart = 3,
    CLYSRPointerTouchMove = 4,
    CLYSRPointerTouchEnd = 5,
};

static long long CountlySRNow(void)
{
    return (long long)(NSDate.date.timeIntervalSince1970 * 1000);
}

// a recorder that fails this often records no more until the app starts it again
static const NSUInteger kCountlySRMostFailures = 10;

/// Today as the daily limit counts days, in UTC.
static NSString* CountlySRToday(void)
{
    NSDateFormatter* formatter = NSDateFormatter.new;
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    formatter.dateFormat = @"yyyy-MM-dd";
    return [formatter stringFromDate:NSDate.date];
}

@implementation CountlySessionReplayInternal
{
    BOOL _isEnabledByDeveloper;
    BOOL _isStopped;
    BOOL _isCapturing;
    BOOL _isBufferWanted;
    BOOL _isEnding;
    BOOL _studyEndedIdle;
    // what the app gave when it enabled Session Replay: its options, by the keys of the server, and what is wrong with them
    NSDictionary *_options;
    NSArray<NSString *> *_optionWarnings;
    NSDictionary *_settings;
    // the server takes all that names one stream for one user's, so each user has their own
    NSString *_stream;
    CountlySessionReplayRecorder *_recorder;
    CountlySessionReplayUploader *_uploader;
    dispatch_queue_t _packQueue;
    NSTimer *_captureTimer;
    NSTimer *_sealTimer;
    NSMutableDictionary *_currentChunk;
    NSMutableArray<NSDictionary *> *_buffer;
    NSMutableArray<NSMutableDictionary *> *_triggeredRecordings;
    NSMutableDictionary *_studyRecording;
    NSString *_lastRecordingID;
    NSString *_lastLocation;
    CGSize _lastScreenSize;
    // since when the screen shown hides less than the one before, whose rule holds a moment longer; 0 when it does not
    long long _hidesLessSince;
    // what the screen before hides, while recording starts on a new one
    CLYSRHides _hidesAtStart;
    // the name the app gave each view controller; the last one it gave: how many it had given, when, to which view
    // controller, and the name that one had
    NSMapTable<UIViewController *, NSString *> *_screenNames;
    NSUInteger _namedScreenCount;
    long long _namedAt;
    __weak UIViewController *_namedController;
    NSString *_nameBefore;
    // the app recorded for, and what is hidden, as the waiting chunks were last looked through for
    NSString *_capturedAppKey;
    NSDictionary *_followedPrivacy;
    // how often the screen could not be read
    NSUInteger _failures;
    // set while the last chunk of a study that is paused or deleted is sealed
    BOOL _isStudyOver;
    // the rules the frames read so far follow
    NSArray<NSDictionary *> *_hiddenScreensUsed;
    // what waits a moment before it is sent or recorded, in case it shows a screen that turns out to be hidden: its chunks and how to send them
    NSMutableArray<NSMutableDictionary *> *_waiting;
    long long _lastActivity;
    // a rage click that began before this is another user's, or can have words that are hidden by now
    long long _clicksSince;
    long long _lastPointerMove;
    // the one finger that is followed
    __weak UITouch *_trackedTouch;
    // the finger that went down on something hidden
    __weak UITouch *_hiddenTouch;
    NSUInteger _generation;
    // while the start of recording waits for the screen to be drawn
    CFRunLoopObserverRef _drawObserver;
    BOOL _isScreenDrawn;
    // the daily limit of the settings in use, also read off the main thread
    NSInteger _maxPerDay;
    // a reset halt asked for off the main thread that has not run yet, set and read under @synchronized
    BOOL _isResetPending;
    BOOL _resetClearsStorage;
}

+ (instancetype)sharedInstance
{
    static CountlySessionReplayInternal* s_sharedInstance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{s_sharedInstance = self.new;});
    return s_sharedInstance;
}

- (instancetype)init
{
    if (self = [super init])
    {
        _packQueue = dispatch_queue_create("ly.count.sessionreplay.pack", DISPATCH_QUEUE_SERIAL);
        _buffer = NSMutableArray.new;
        _triggeredRecordings = NSMutableArray.new;
        _waiting = NSMutableArray.new;
        _screenNames = [NSMapTable weakToStrongObjectsMapTable];
        _stream = [CountlySessionReplayInternal randomIDWithPrefix:@"s"];
    }

    return self;
}

#pragma mark - Helpers without state

+ (NSString *)randomIDWithPrefix:(NSString *)prefix
{
    NSMutableString* identifier = prefix.mutableCopy;
    for (NSUInteger index = 0; index < 3; index++)
        [identifier appendFormat:@"%08x", arc4random()];

    return identifier.copy;
}

+ (double)sampleUnitForDeviceID:(NSString *)deviceID
{
    uint32_t hash = 2166136261u;
    for (NSUInteger index = 0; index < deviceID.length; index++)
    {
        hash ^= [deviceID characterAtIndex:index];
        hash *= 16777619u;
    }

    return (double)hash / 4294967296.0;
}

/// "*" stands for anything. Read part by part: many "*" make a regular expression slow.
+ (BOOL)name:(NSString *)name matchesScopePattern:(NSString *)pattern
{
    NSArray<NSString *>* parts = [pattern componentsSeparatedByString:@"*"];
    if (parts.count == 1)
        return [name isEqualToString:pattern];

    NSUInteger at = 0;
    for (NSUInteger index = 0; index < parts.count - 1; index++)
    {
        NSString* part = parts[index];
        if (!part.length)
            continue;

        NSStringCompareOptions options = NSLiteralSearch | (index ? 0 : NSAnchoredSearch);
        NSRange found = [name rangeOfString:part options:options range:NSMakeRange(at, name.length - at)];
        if (found.location == NSNotFound)
            return NO;

        at = NSMaxRange(found);
    }

    NSString* last = parts.lastObject;
    return name.length >= at + last.length && [[name substringFromIndex:name.length - last.length] isEqualToString:last];
}

/// A path or a pattern without what says nothing of the screen: how it is encoded, and a "/" at its end.
+ (NSString *)plainPath:(NSString *)path
{
    NSString* plain = path.stringByRemovingPercentEncoding ?: path;
    return plain.length > 1 && [plain hasSuffix:@"/"] ? [plain substringToIndex:plain.length - 1] : plain;
}

/// What a screen can be called in a rule. An address: its path, and what follows its "#", also as the path it often is
/// ("/app#/pin"). Any other name: also without the module of its class ("MyApp.CardViewController").
+ (NSArray<NSString *> *)namesOfScreen:(NSString *)name
{
    if (![name hasPrefix:@"/"])
        return @[name, [name componentsSeparatedByString:@"."].lastObject];

    NSRange hash = [name rangeOfString:@"#"];
    if (hash.location == NSNotFound)
        return @[[self plainPath:name]];

    NSString* path = [self plainPath:[name substringToIndex:hash.location]];
    NSString* route = [name substringFromIndex:NSMaxRange(hash)];
    route = [self plainPath:[route hasPrefix:@"!"] ? [route substringFromIndex:1] : route];
    if (!route.length)
        return @[path];

    NSArray<NSString *>* names = @[path, [@"#" stringByAppendingString:route], [NSString stringWithFormat:@"%@#%@", path, route]];
    return [route hasPrefix:@"/"] ? [names arrayByAddingObject:route] : names;
}

+ (BOOL)isScreenNamed:(NSString *)name inPattern:(NSString *)pattern
{
    NSRange origin = [pattern rangeOfString:@"^https?://[^/]+(?=/)" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch];
    NSString* plain = [self plainPath:origin.location == NSNotFound ? pattern : [pattern substringFromIndex:NSMaxRange(origin)]];
    NSString* root = [plain hasSuffix:@"/*"] ? [plain substringToIndex:plain.length - 2] : nil;
    for (NSString* one in [self namesOfScreen:name])
    {
        // "/checkout/*" is also "/checkout"
        if ([self name:one matchesScopePattern:plain] || (root && [one isEqualToString:root]))
            return YES;
    }

    return NO;
}

/// Whether a segmentation value meets a trigger condition: a plain value to equal, or operators ($eq, $ne, $lt, $lte, $gt, $gte) that all have to hold.
+ (BOOL)value:(id)value matchesCondition:(id)condition
{
    if (![condition isKindOfClass:NSDictionary.class])
        return [value isEqual:condition];

    for (NSString* operator in (NSDictionary *)condition)
    {
        id operand = ((NSDictionary *)condition)[operator];
        if ([operator isEqualToString:@"$eq"])
        {
            if (![value isEqual:operand])
                return NO;
        }
        else if ([operator isEqualToString:@"$ne"])
        {
            if ([value isEqual:operand])
                return NO;
        }
        else if ([@[@"$lt", @"$lte", @"$gt", @"$gte"] containsObject:operator])
        {
            if (![value isKindOfClass:NSNumber.class] || ![operand isKindOfClass:NSNumber.class])
                return NO;

            NSComparisonResult order = [(NSNumber *)value compare:(NSNumber *)operand];
            BOOL matches = ([operator isEqualToString:@"$lt"] && order == NSOrderedAscending) ||
                ([operator isEqualToString:@"$lte"] && order != NSOrderedDescending) ||
                ([operator isEqualToString:@"$gt"] && order == NSOrderedDescending) ||
                ([operator isEqualToString:@"$gte"] && order != NSOrderedAscending);
            if (!matches)
                return NO;
        }
        else
        {
            return NO;
        }
    }

    return YES;
}

+ (BOOL)eventWithKey:(NSString *)key segmentation:(NSDictionary *)segmentation matchesRule:(id)rule
{
    if ([rule isKindOfClass:NSString.class])
        return [key isEqualToString:rule];

    if (![rule isKindOfClass:NSDictionary.class] || ![key isEqual:((NSDictionary *)rule)[@"key"]])
        return NO;

    id conditions = ((NSDictionary *)rule)[@"sg"];
    if (!conditions)
        return YES;

    if (![conditions isKindOfClass:NSDictionary.class])
        return NO;

    for (NSString* name in (NSDictionary *)conditions)
    {
        id value = segmentation[name];
        if (!value || ![self value:value matchesCondition:((NSDictionary *)conditions)[name]])
            return NO;
    }

    return YES;
}

/// The screens the settings name as ones to hide more of. What is no rule is left out, and something to hide this version
/// does not know counts as all.
+ (NSArray<NSDictionary *> *)hiddenScreensOf:(id)value
{
    NSDictionary* levels = @{@"sensitive": @(CLYSRHidesSensitive), @"partial": @(CLYSRHidesPart), @"text": @(CLYSRHidesText)};
    NSMutableArray<NSDictionary *>* rules = NSMutableArray.new;
    for (NSDictionary* rule in [value isKindOfClass:NSArray.class] ? value : @[])
    {
        if (rules.count >= kCountlySRMaxHiddenScreens)
            break;

        if (![rule isKindOfClass:NSDictionary.class] || ![rule[@"v"] isKindOfClass:NSString.class] || ![rule[@"v"] length])
            continue;

        [rules addObject:@{@"v": rule[@"v"], @"m": levels[rule[@"m"] ?: @""] ?: @(CLYSRHidesAll)}];
    }

    return rules.copy;
}

/// The most a rule hides on a screen, which can go by several names. One without a name can be any of them, so what
/// they hide of texts is hidden.
+ (CLYSRHides)rules:(NSArray<NSDictionary *> *)rules hideOnScreenNamed:(NSArray<NSString *> *)names
{
    CLYSRHides most = CLYSRHidesNothing;
    for (NSDictionary* rule in rules)
    {
        if (!names.count)
            most = MAX(most, MIN([rule[@"m"] integerValue], CLYSRHidesText));

        for (NSString* name in names)
        {
            if ([rule[@"m"] integerValue] > most && [self isScreenNamed:name inPattern:rule[@"v"]])
                most = MAX(most, [rule[@"m"] integerValue]);
        }
    }

    return most;
}

/// Whether rules hide everything other ones do.
+ (BOOL)rules:(NSArray<NSDictionary *> *)rules hideAsMuchAs:(NSArray<NSDictionary *> *)others
{
    for (NSDictionary* other in others)
    {
        NSUInteger found = [rules indexOfObjectPassingTest:^BOOL(NSDictionary* rule, NSUInteger index, BOOL* stop)
        {
            return [rule[@"v"] isEqual:other[@"v"]] && [rule[@"m"] integerValue] >= [other[@"m"] integerValue];
        }];
        if (found == NSNotFound)
            return NO;
    }

    return YES;
}

+ (NSDictionary *)resolvedSettings:(NSDictionary *)behaviorSettings options:(NSDictionary *)options now:(long long)now
{
    NSMutableDictionary* settings = options ? [self resolvedSettings:options options:nil now:now].mutableCopy : @{
        kCountlySRSettingEnabled: @NO,
        kCountlySRSettingSampleRate: @1,
        kCountlySRSettingWindow: @40,
        kCountlySRSettingAfter: @10,
        kCountlySRSettingMaxDuration: @300,
        kCountlySRSettingMaxBytes: @2000000,
        kCountlySRSettingMaxPerDay: @10,
        kCountlySRSettingCrashFatal: @YES,
        kCountlySRSettingCrashNonfatal: @YES,
        kCountlySRSettingEvents: @[],
        kCountlySRSettingViews: @[],
        kCountlySRSettingMaskAllText: @NO,
        kCountlySRSettingMaskSensitiveText: @YES,
        kCountlySRSettingMaskTextPart: @NO,
        kCountlySRSettingShowsEnd: @NO,
        kCountlySRSettingHiddenScreens: @[],
    }.mutableCopy;

    NSDictionary<NSString *, NSString *>* numbers = @{
        @"rec_sr": kCountlySRSettingSampleRate, @"rec_w": kCountlySRSettingWindow, @"rec_a": kCountlySRSettingAfter,
        @"rec_md": kCountlySRSettingMaxDuration, @"rec_mb": kCountlySRSettingMaxBytes, @"rec_pd": kCountlySRSettingMaxPerDay,
    };
    [numbers enumerateKeysAndObjectsUsingBlock:^(NSString* serverKey, NSString* setting, BOOL* stop)
    {
        if ([behaviorSettings[serverKey] isKindOfClass:NSNumber.class])
            settings[setting] = behaviorSettings[serverKey];
    }];

    NSDictionary<NSString *, NSString *>* switches = @{@"rec": kCountlySRSettingEnabled, @"rec_tcf": kCountlySRSettingCrashFatal, @"rec_tcn": kCountlySRSettingCrashNonfatal};
    [switches enumerateKeysAndObjectsUsingBlock:^(NSString* serverKey, NSString* setting, BOOL* stop)
    {
        if ([behaviorSettings[serverKey] isKindOfClass:NSNumber.class])
            settings[setting] = @([behaviorSettings[serverKey] boolValue]);
    }];

    if ([behaviorSettings[@"rec_te"] isKindOfClass:NSArray.class])
        settings[kCountlySRSettingEvents] = behaviorSettings[@"rec_te"];

    if ([behaviorSettings[@"rec_tv"] isKindOfClass:NSArray.class])
        settings[kCountlySRSettingViews] = behaviorSettings[@"rec_tv"];

    NSString* level = behaviorSettings[@"rec_mask"];
    if ([level isKindOfClass:NSString.class])
    {
        // a level this version does not know may ask to hide every text, as "strict" does
        settings[kCountlySRSettingMaskAllText] = @(![@[@"inputs", @"sensitive", @"partial"] containsObject:level]);
        settings[kCountlySRSettingMaskSensitiveText] = @([level isEqualToString:@"sensitive"]);
        settings[kCountlySRSettingMaskTextPart] = @([level isEqualToString:@"partial"]);
    }

    NSString* part = behaviorSettings[@"rec_part"];
    if ([part isEqual:@"start"] || [part isEqual:@"end"])
        settings[kCountlySRSettingShowsEnd] = @([part isEqual:@"end"]);

    if ([behaviorSettings[@"rec_scr"] isKindOfClass:NSArray.class])
        settings[kCountlySRSettingHiddenScreens] = [self hiddenScreensOf:behaviorSettings[@"rec_scr"]];

    NSDictionary* study = behaviorSettings[@"rec_st"];
    if ([study isKindOfClass:NSDictionary.class] && [study[@"id"] isKindOfClass:NSString.class] && [study[@"until"] isKindOfClass:NSNumber.class] && [study[@"until"] longLongValue] > now)
        settings[kCountlySRSettingStudy] = study;

    return settings.copy;
}

#pragma mark - Start and stop

- (void)enableWithConfig:(CountlySessionReplayConfig *)config
{
    // read before the call returns, as what is set on the object later has no effect
    NSDictionary* options = config.getOptions;
    NSArray<NSString *>* warnings = config.getWarnings;
    CountlyRunOnMainThread(^
    {
        [self resetIfPending];
        if (self->_isEnabledByDeveloper)
        {
            CLY_LOG_W(@"%s omitting the call, session replay is already enabled", __FUNCTION__);
            return;
        }

        self->_isEnabledByDeveloper = YES;
        self->_options = options;
        self->_optionWarnings = warnings;
        self->_isStopped = NO;
        CLY_LOG_D(@"%s session replay is enabled", __FUNCTION__);
        CountlySessionReplayHooksRegister(self);

        // the SDK started before: prepare now what its start would have prepared
        if (CountlyCommon.sharedInstance.hasStarted)
        {
            [self prepareForRecording];
            [self applyCaptureState];
        }
    });
}

- (void)sdkDidStart
{
    CountlyRunOnMainThread(^
    {
        [self resetIfPending];
        if (self->_isEnabledByDeveloper)
            [self prepareForRecording];
    });
}

/// Makes what recording needs while the SDK runs: the uploader, which also sends the chunks an earlier run left, and
/// the app state observers. Main thread only.
- (void)prepareForRecording
{
    if (_uploader)
        return;

    // the SDK does not log yet when an app sets its options
    for (NSString* warning in _optionWarnings)
        CLY_LOG_W(@"%s session replay config, %@", __FUNCTION__, warning);

    NSURL* directory = [[CountlyPersistency.sharedInstance storageDirectoryURL] URLByAppendingPathComponent:@"CountlySessionReplay" isDirectory:YES];
    _uploader = [CountlySessionReplayUploader.alloc initWithDirectory:directory];

    NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(applicationDidEnterBackground:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(applicationDidBecomeActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [center addObserver:self selector:@selector(applicationWillTerminate:) name:UIApplicationWillTerminateNotification object:nil];
}

- (void)resetInstance:(BOOL)clearStorage
{
    CLY_LOG_I(@"%s resetting the session replay state, clearStorage: [%@]", __FUNCTION__, clearStorage ? @"YES" : @"NO");
    [NSNotificationCenter.defaultCenter removeObserver:self];
    @synchronized (self)
    {
        _isResetPending = YES;
        _resetClearsStorage = _resetClearsStorage || clearStorage;
    }

    CountlyRunOnMainThread(^
    {
        [self resetIfPending];
    });
}

/// Runs the reset halt asked for, unless it ran already. Halt called off the main thread leaves it for the main thread,
/// so an enable or a start that follows it runs it first instead of being undone by it later. Main thread only.
- (void)resetIfPending
{
    BOOL clearStorage = NO;
    @synchronized (self)
    {
        if (!_isResetPending)
            return;

        _isResetPending = NO;
        clearStorage = _resetClearsStorage;
        _resetClearsStorage = NO;
    }

    [self stopCapture];
    _isEnabledByDeveloper = NO;
    _options = nil;
    _optionWarnings = nil;
    _isStopped = NO;
    _studyEndedIdle = NO;
    _settings = nil;
    _followedPrivacy = nil;
    _lastRecordingID = nil;
    _stream = [CountlySessionReplayInternal randomIDWithPrefix:@"s"];
    [_uploader stopRemovingChunks:clearStorage];
    _uploader = nil;
    if (CountlySessionReplayHooksCurrent() == self)
        CountlySessionReplayHooksRegister(nil);
}

- (void)start
{
    CountlyRunOnMainThread(^
    {
        self->_isStopped = NO;
        self->_failures = 0;
        [self applyCaptureState];
    });
}

- (void)stop
{
    CountlyRunOnMainThread(^
    {
        self->_isStopped = YES;
        [self closeOpenRecordings];
        [self stopCapture];
    });
}

- (void)consentChanged:(BOOL)given
{
    CountlyRunOnMainThread(^
    {
        if (!given)
        {
            // nothing more is recorded, and what was recorded with the consent is still sent
            [self closeOpenRecordings];
            [self stopCapture];
        }

        [self applyCaptureState];
    });
}

- (void)deviceIDMerged:(NSString *)oldDeviceID into:(NSString *)newDeviceID
{
    NSUInteger newDeviceIDType = CountlyDeviceInfo.sharedInstance.deviceIDTypeValue;
    CountlyRunOnMainThread(^
    {
        // through the pack queue, as the chunks go, so that they keep their order
        CountlySessionReplayUploader* uploader = self->_uploader;
        dispatch_async(self->_packQueue, ^
        {
            [uploader mergeDeviceID:oldDeviceID into:newDeviceID type:newDeviceIDType];
        });
    });
}

- (void)deviceIDChangedWithoutMerge:(BOOL)withoutMerge
{
    NSString* deviceID = CountlyDeviceInfo.sharedInstance.isDeviceIDTemporary ? nil : CountlyDeviceInfo.sharedInstance.deviceID;
    CountlyRunOnMainThread(^
    {
        if (withoutMerge)
        {
            // what is open belongs to the user before: it is sent for them, and nothing else is kept
            [self closeOpenRecordings];
            [self stopCapture];
            self->_studyEndedIdle = NO;
            self->_stream = [CountlySessionReplayInternal randomIDWithPrefix:@"s"];
        }

        if (deviceID)
        {
            // through the pack queue, as a merge, so that what was recorded before goes first
            CountlySessionReplayUploader* uploader = self->_uploader;
            dispatch_async(self->_packQueue, ^{ [uploader useDeviceID:deviceID]; });
        }

        [self applyCaptureState];
    });
}

- (void)ensureCapture
{
    CountlyRunOnMainThread(^{ [self applyCaptureState]; });
}

/// The name of the screen shown now: the current view's name, else the top view controller's title or class name.
- (NSString *)currentViewName
{
    NSString* name = CountlyViewTrackingInternal.sharedInstance.currentViewName;
    if (name.length)
        return name;

    UIViewController* top = CountlyCommon.sharedInstance.topViewController;
    if (!top)
        return @"";

    return top.title.length ? top.title : NSStringFromClass(top.class);
}

/// The name of the screen as a recording carries it. While every text is masked it is never a screen's title, which can
/// hold a name or a subject: only a name the developer gave, else the class name.
- (NSString *)recordedViewName
{
    CLYSRHides hides = [self hidesOfTexts];
    if (hides < CLYSRHidesPart)
        return hides == CLYSRHidesSensitive ? [CountlySessionReplaySensitiveTexts textHidingSensitiveIn:[self currentViewName]] : [self currentViewName];

    // views tracked automatically are named after their titles
    CountlyViewTrackingInternal* views = CountlyViewTrackingInternal.sharedInstance;
    if (!views.isAutoViewTrackingActive && views.currentViewName.length)
        return views.currentViewName;

    UIViewController* top = CountlyCommon.sharedInstance.topViewController;
    return top ? NSStringFromClass(top.class) : @"";
}

/// What settings hide of the texts of every screen.
+ (CLYSRHides)hidesEverywhereOf:(NSDictionary *)settings
{
    if ([settings[kCountlySRSettingMaskAllText] boolValue])
        return CLYSRHidesText;

    if ([settings[kCountlySRSettingMaskTextPart] boolValue])
        return CLYSRHidesPart;

    return [settings[kCountlySRSettingMaskSensitiveText] boolValue] ? CLYSRHidesSensitive : CLYSRHidesNothing;
}

/// Whether settings show a part of the texts, on some screen at least.
+ (BOOL)showsParts:(NSDictionary *)settings
{
    for (NSDictionary* rule in settings[kCountlySRSettingHiddenScreens])
    {
        if ([rule[@"m"] integerValue] == CLYSRHidesPart)
            return YES;
    }

    return [settings[kCountlySRSettingMaskTextPart] boolValue];
}

/// A name as a recording can tell it to the server. Half of an emoji has no form in JSON, and would lose the recording.
+ (NSString *)toldName:(NSString *)name
{
    return [CountlySessionReplayRecorder text:name.cly_withoutHalfCharacters cutTo:kCountlySRMaxTriggerKeyLength];
}

/// The names in a list of triggers, without the conditions one can have, as far as the server takes them.
+ (NSArray<NSString *> *)namesOfTriggers:(NSArray *)triggers
{
    NSMutableArray<NSString *>* names = NSMutableArray.new;
    for (id trigger in triggers)
    {
        id name = [trigger isKindOfClass:NSDictionary.class] ? ((NSDictionary *)trigger)[@"key"] : trigger;
        if ([name isKindOfClass:NSString.class] && names.count < kCountlySRMostToldNames)
            [names addObject:[self toldName:name]];
    }

    return names;
}

/// All settings, by the keys and with the values they have on the server, where a share is in percent. They are sent with a
/// recording: the server shows what it was made with, and names no screen and no element by a text it hides.
/// @param at when the server gave the settings in use, in milliseconds, 0 when it gave none
+ (NSDictionary *)toldSettings:(NSDictionary *)settings at:(long long)at
{
    NSArray<NSString *>* levelsOfScreens = @[@"", @"sensitive", @"partial", @"text", @"all"];
    NSMutableArray<NSDictionary *>* screens = NSMutableArray.new;
    for (NSDictionary* rule in settings[kCountlySRSettingHiddenScreens])
        [screens addObject:@{@"v": [self toldName:rule[@"v"]], @"m": levelsOfScreens[[rule[@"m"] unsignedIntegerValue]]}];

    NSArray<NSString *>* levels = @[@"inputs", @"sensitive", @"partial", @"strict"];
    NSDictionary* values = @{
        @"rec": settings[kCountlySRSettingEnabled],
        @"rec_mask": levels[(NSUInteger)[self hidesEverywhereOf:settings]],
        @"rec_part": [settings[kCountlySRSettingShowsEnd] boolValue] ? @"end" : @"start",
        @"rec_scr": screens,
        @"rec_sr": @(round([settings[kCountlySRSettingSampleRate] doubleValue] * 10000) / 100),
        @"rec_w": settings[kCountlySRSettingWindow],
        @"rec_a": settings[kCountlySRSettingAfter],
        @"rec_md": settings[kCountlySRSettingMaxDuration],
        @"rec_mb": settings[kCountlySRSettingMaxBytes],
        @"rec_pd": settings[kCountlySRSettingMaxPerDay],
        @"rec_tcf": settings[kCountlySRSettingCrashFatal],
        @"rec_tcn": settings[kCountlySRSettingCrashNonfatal],
        @"rec_te": [self namesOfTriggers:settings[kCountlySRSettingEvents]],
        @"rec_tv": [self namesOfTriggers:settings[kCountlySRSettingViews]],
    };
    return at > 0 ? @{@"at": @(at), @"values": values} : @{@"values": values};
}

/// What is hidden of the texts of the screen shown now.
- (CLYSRHides)hidesOfTexts
{
    return MAX(_recorder.hidesOfTexts, [CountlySessionReplayInternal hidesEverywhereOf:_settings]);
}

/// Adds a view controller and those in it, or presented over it, that are on the screen.
+ (void)addControllersShownIn:(UIViewController *)controller to:(NSMutableArray<UIViewController *> *)shown
{
    if (!controller || [shown containsObject:controller])
        return;

    UIView* view = controller.viewIfLoaded;
    if (view.window && !view.isHidden)
        [shown addObject:controller];

    for (UIViewController* child in controller.childViewControllers)
        [self addControllersShownIn:child to:shown];

    [self addControllersShownIn:controller.presentedViewController to:shown];
}

/// The name the app gave goes to the view controller on top, which keeps it for as long as it is there: what comes up over
/// a screen can have a name of its own.
- (void)followNamedScreen:(UIViewController *)top at:(long long)now
{
    CountlyViewTrackingInternal* views = CountlyViewTrackingInternal.sharedInstance;
    BOOL isNew = views.namedScreenCount != _namedScreenCount;
    if (!isNew && (!top || top == _namedController || now - _namedAt >= kCountlySRScreenChangeMs || [_screenNames objectForKey:top]))
        return;

    if (isNew)
    {
        _namedScreenCount = views.namedScreenCount;
        _namedAt = now;
    }
    else if (_namedController)
    {
        // it was named a moment before it came up: the one below it has the name it had
        if (_nameBefore)
            [_screenNames setObject:_nameBefore forKey:_namedController];
        else
            [_screenNames removeObjectForKey:_namedController];
    }

    _namedController = top;
    _nameBefore = top ? [_screenNames objectForKey:top] : nil;
    if (top && views.namedScreen.length)
        [_screenNames setObject:views.namedScreen forKey:top];
}

/// The names of what is on the screen: for each view controller the one the app gave it, its title and its class name.
- (NSArray<NSString *> *)namesShownAt:(long long)now
{
    CountlyViewTrackingInternal* views = CountlyViewTrackingInternal.sharedInstance;
    NSMutableArray<UIViewController *>* shown = NSMutableArray.new;
    for (UIWindow* window in _recorder.windows)
    {
        if (!window.isHidden)
            [CountlySessionReplayInternal addControllersShownIn:window.rootViewController to:shown];
    }

    // without a key window, the one that came up last
    UIViewController* top = CountlyCommon.sharedInstance.topViewController ?: shown.lastObject;
    if (top && ![shown containsObject:top])
        [shown addObject:top];

    [self followNamedScreen:top at:now];
    NSMutableOrderedSet<NSString *>* names = NSMutableOrderedSet.new;
    if (!top && views.namedScreen.length)
        [names addObject:views.namedScreen];

    for (UIViewController* controller in shown)
    {
        NSString* given = [_screenNames objectForKey:controller];
        if (given)
            [names addObject:given];

        NSString* title = [views titleForViewController:controller];
        if (title.length)
            [names addObject:title];

        [names addObject:NSStringFromClass(controller.class)];
    }

    return names.array;
}

/// What the project hides on the screen shown now. More is hidden at once, less only a moment later, as the screen left
/// behind can still be there.
- (CLYSRHides)hidesNow:(long long)now
{
    NSArray<NSDictionary *>* rules = _settings[kCountlySRSettingHiddenScreens];
    if (!rules.count && _recorder.hides == CLYSRHidesNothing)
        return CLYSRHidesNothing;

    CLYSRHides hides = [CountlySessionReplayInternal rules:rules hideOnScreenNamed:[self namesShownAt:now]];
    if (hides >= _recorder.hides || (_hidesLessSince && now - _hidesLessSince >= kCountlySRScreenChangeMs))
    {
        _hidesLessSince = 0;
        return hides;
    }

    if (!_hidesLessSince)
        _hidesLessSince = now;

    return _recorder.hides;
}

/// Looks at whether the screen shown now is one the project hides. When it hides more than the one before, what was read
/// since a moment before is dropped, as the screen can have been drawn before the app named it.
- (void)followHiddenScreens
{
    if (!_isCapturing || !_currentChunk)
        return;

    long long now = CountlySRNow();
    CLYSRHides before = _recorder.hides;
    _recorder.hides = [self hidesNow:now];
    if (_recorder.hides <= before)
        return;

    CLY_LOG_D(@"%s the screen is one the project hides, hides: [%ld]", __FUNCTION__, (long)_recorder.hides);
    long long since = now - kCountlySRScreenChangeMs;
    _clicksSince = now;
    [self hideChunksIn:_buffer since:since];
    for (NSDictionary* recording in [_triggeredRecordings arrayByAddingObjectsFromArray:_waiting])
        [self hideChunksIn:recording[@"chunks"] since:since];

    [self dropClicks:_currentChunk[@"clicks"] since:since];
    NSPredicate* isBefore = [NSPredicate predicateWithBlock:^BOOL(NSArray* entry, NSDictionary* bindings) { return [entry[0] longLongValue] <= since; }];
    [(NSMutableArray *)_currentChunk[@"frames"] filterUsingPredicate:isBefore];
    [(NSMutableArray *)_currentChunk[@"pointer"] filterUsingPredicate:isBefore];
    if ([_currentChunk[@"frames"] count])
        [self seal];
    else
        [self beginChunk];
}

/// Drops what chunks show since a time. One left with nothing shows a hidden screen instead, so that its recording has no gap.
- (void)hideChunksIn:(NSMutableArray<NSDictionary *> *)chunks since:(long long)since
{
    NSPredicate* isBefore = [NSPredicate predicateWithBlock:^BOOL(NSArray* entry, NSDictionary* bindings) { return [entry[0] longLongValue] <= since; }];
    for (NSUInteger index = 0; index < chunks.count; index++)
    {
        NSDictionary* chunk = chunks[index];
        if ([chunk[@"t1"] longLongValue] <= since)
            continue;

        [self dropClicks:chunk[@"clicks"] since:since];
        NSMutableDictionary* shorter = chunk.mutableCopy;
        NSArray* frames = [chunk[@"data"][@"frames"] filteredArrayUsingPredicate:isBefore];
        if (frames.count)
        {
            NSMutableDictionary* data = [chunk[@"data"] mutableCopy];
            data[@"frames"] = frames;
            shorter[@"data"] = data;
        }
        else
        {
            shorter[@"data"] = [_recorder packChunk:@[[_recorder hiddenFrameAt:[chunk[@"t0"] longLongValue]]]];
        }

        NSMutableDictionary* overlay = [chunk[@"overlay"] mutableCopy];
        overlay[@"pointer"] = [overlay[@"pointer"] filteredArrayUsingPredicate:isBefore];
        shorter[@"overlay"] = overlay;
        chunks[index] = shorter;
    }
}

/// Drops the clicks kept since a time, also the ones that wait to be recorded.
- (void)dropClicks:(NSArray<NSMutableDictionary *> *)clicks since:(long long)since
{
    for (NSMutableDictionary* click in clicks)
    {
        if ([click[@"keptAt"] longLongValue] > since)
            click[@"isDone"] = @YES;
    }
}

/// Sends chunks, or records clicks: at once, or after a moment while the project hides screens, so that what turns out to show one can
/// still be dropped.
- (void)sendSoon:(NSArray<NSDictionary *> *)chunks with:(void (^)(NSArray<NSDictionary *> *chunks))send
{
    if (_isEnding || ![_settings[kCountlySRSettingHiddenScreens] count])
    {
        [self sendWaiting];
        send(chunks);
        return;
    }

    NSMutableDictionary* later = @{@"chunks": chunks.mutableCopy, @"send": [send copy]}.mutableCopy;
    [_waiting addObject:later];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kCountlySRScreenChangeMs * (int64_t)NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self sendWaitingEntry:later]; });
}

/// Sends one entry of what waits, unless it was sent or dropped meanwhile.
- (void)sendWaitingEntry:(NSMutableDictionary *)entry
{
    NSUInteger index = [_waiting indexOfObjectIdenticalTo:entry];
    if (index == NSNotFound)
        return;

    [_waiting removeObjectAtIndex:index];
    ((void (^)(NSArray<NSDictionary *> *))entry[@"send"])([entry[@"chunks"] copy]);
}

/// Sends what waits to be sent now.
- (void)sendWaiting
{
    for (NSMutableDictionary* entry in _waiting.copy)
        [self sendWaitingEntry:entry];
}

/// The study this user records for now: the one the server answered with, when the screen is in its scope.
- (NSDictionary *)studyInScope
{
    NSDictionary* study = _settings[kCountlySRSettingStudy];
    NSArray* scope = study[@"scope"];
    if (!study || ![scope isKindOfClass:NSArray.class] || !scope.count)
        return study;

    NSString* viewName = [self currentViewName];
    for (id pattern in scope)
    {
        if ([pattern isKindOfClass:NSString.class] && [CountlySessionReplayInternal name:viewName matchesScopePattern:pattern])
            return study;
    }

    return nil;
}

/// Whether a chunk was made with all hidden that is hidden now, by the "privacy" it was kept with.
+ (BOOL)privacy:(NSDictionary *)privacy hidesAsMuchAs:(NSDictionary *)wanted
{
    CLYSRHides hides = [privacy[@"hides"] integerValue];
    BOOL showsOther = hides < CLYSRHidesText && [privacy[@"parts"] boolValue] && [wanted[@"parts"] boolValue] && [privacy[@"end"] boolValue] != [wanted[@"end"] boolValue];
    NSArray* rules = [privacy[@"rules"] isKindOfClass:NSArray.class] ? privacy[@"rules"] : @[];
    return hides >= [wanted[@"hides"] integerValue] && !showsOther && [self rules:rules hideAsMuchAs:wanted[@"rules"]];
}

/// Has the chunks that come say what is hidden in them, and drops the waiting ones that hide less.
- (void)followPrivacy
{
    NSDictionary* privacy = @{
        @"hides": @([CountlySessionReplayInternal hidesEverywhereOf:_settings]),
        @"parts": @([CountlySessionReplayInternal showsParts:_settings]),
        @"end": @([_settings[kCountlySRSettingShowsEnd] boolValue]),
        @"rules": _settings[kCountlySRSettingHiddenScreens] ?: @[],
    };
    if ([privacy isEqual:_followedPrivacy])
        return;

    _followedPrivacy = privacy;
    CountlySessionReplayUploader* uploader = _uploader;
    // through the pack queue, so that what is still being packed is looked at too
    dispatch_async(_packQueue, ^
    {
        [uploader keepChunksHidingEnough:^BOOL(NSDictionary* had) { return [CountlySessionReplayInternal privacy:had hidesAsMuchAs:privacy]; }];
    });
}

/// Starts or stops recording, and starts a study recording, to match the consent, the behavior settings, the developer's stop and the app state. Main thread only.
- (void)applyCaptureState
{
    if (!_isEnabledByDeveloper || !CountlyCommon.sharedInstance.hasStarted)
        return;

    _settings = [CountlySessionReplayInternal resolvedSettings:CountlyServerConfig.sharedInstance.sessionReplaySettings options:_options now:CountlySRNow()];
    _maxPerDay = [_settings[kCountlySRSettingMaxPerDay] integerValue];

    NSString* deviceID = CountlyDeviceInfo.sharedInstance.deviceID;
    BOOL isAllowed = !_isStopped && CountlyConsentManager.sharedInstance.consentForSessionReplay && CountlyServerConfig.sharedInstance.trackingEnabled &&
        deviceID.length && !CountlyDeviceInfo.sharedInstance.isDeviceIDTemporary && UIApplication.sharedApplication.applicationState != UIApplicationStateBackground;
    if (!isAllowed)
    {
        [self stopCapture];
        [self followPrivacy];
        return;
    }

    NSString* appKey = CountlyConnectionManager.sharedInstance.appKey;
    if (_isCapturing && ![appKey isEqualToString:_capturedAppKey])
    {
        // what is recorded so far belongs to the app before
        [self closeOpenRecordings];
        [self stopCapture];
    }

    _capturedAppKey = appKey.copy;
    [self followPrivacy];
    _isBufferWanted = [_settings[kCountlySRSettingEnabled] boolValue] && [CountlySessionReplayInternal sampleUnitForDeviceID:deviceID] < [_settings[kCountlySRSettingSampleRate] doubleValue];
    if (_studyRecording && ![_settings[kCountlySRSettingStudy][@"id"] isEqual:_studyRecording[@"study"]])
    {
        _isStudyOver = YES;
        [self seal];
        _isStudyOver = NO;
    }

    NSDictionary* study = _studyEndedIdle ? nil : [self studyInScope];
    if (!_isBufferWanted && !study && !_studyRecording)
    {
        [self stopCapture];
        return;
    }

    if (!_isCapturing)
    {
        // at launch the views are there before they are laid out, which is a screen the user never sees
        if (!_isScreenDrawn && [CountlySessionReplayRecorder isScreenWaitingForLayout])
        {
            [self applyCaptureStateOnceDrawn];
            return;
        }

        [self startCapture];
    }

    CLYSRHides hidesEverywhere = [CountlySessionReplayInternal hidesEverywhereOf:_settings];
    BOOL showsEnd = [_settings[kCountlySRSettingShowsEnd] boolValue];
    BOOL showsOther = _recorder.hidesEverywhere < CLYSRHidesText && showsEnd != _recorder.showsEnd && [CountlySessionReplayInternal showsParts:_settings];
    BOOL hidesMore = hidesEverywhere > _recorder.hidesEverywhere || showsOther;
    _recorder.hidesEverywhere = hidesEverywhere;
    _recorder.showsEnd = showsEnd;
    if (hidesMore || ![CountlySessionReplayInternal rules:_hiddenScreensUsed hideAsMuchAs:_settings[kCountlySRSettingHiddenScreens]])
        [self dropFramesRead];

    _hiddenScreensUsed = _settings[kCountlySRSettingHiddenScreens];
    if (!_isBufferWanted)
        [_buffer removeAllObjects];

    if (study && !_studyRecording)
        [self startStudyRecording:study];
}

/// Starts recording after the screen is laid out and drawn, which the run loop does right before it waits. Requests
/// made until then already carry the stream.
- (void)applyCaptureStateOnceDrawn
{
    CountlyConnectionManager.sharedInstance.recordingStreamID = _stream;
    if (_drawObserver)
        return;

    __weak typeof(self) weakSelf = self;
    // the system draws at the order 2000000, and this comes after it
    _drawObserver = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, false, 2000001, ^(CFRunLoopObserverRef observer, CFRunLoopActivity activity)
    {
        [weakSelf onScreenDrawn];
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), _drawObserver, kCFRunLoopCommonModes);
}

/// Goes on with the start of recording, whatever still waits for its layout.
- (void)onScreenDrawn
{
    CFRelease(_drawObserver);
    _drawObserver = NULL;
    _isScreenDrawn = YES;
    [self applyCaptureState];
    _isScreenDrawn = NO;
}

/// Starts reading the screen: a new recorder, the stream on requests, the touches, the first chunk and the timers.
- (void)startCapture
{
    CLY_LOG_D(@"%s recording the screen starts, bufferWanted: [%@], study: [%@]", __FUNCTION__, _isBufferWanted ? @"YES" : @"NO", _settings[kCountlySRSettingStudy] ? @"YES" : @"NO");

    _isCapturing = YES;
    _isEnding = NO;
    _generation++;
    _recorder = CountlySessionReplayRecorder.new;
    _recorder.hidesEverywhere = [CountlySessionReplayInternal hidesEverywhereOf:_settings];
    _recorder.showsEnd = [_settings[kCountlySRSettingShowsEnd] boolValue];
    _hiddenScreensUsed = _settings[kCountlySRSettingHiddenScreens];
    _recorder.hides = _hidesAtStart;
    _hidesLessSince = 0;
    _lastActivity = CountlySRNow();
    _clicksSince = _lastActivity;
    _lastLocation = nil;
    CountlyConnectionManager.sharedInstance.recordingStreamID = _stream;
    [CountlyRageClickTracker.sharedInstance startFollowingTouches];

    [self beginChunk];
    [self addOverlayEntry:@[@(CountlySRNow()), @1] toTrack:@"visibility"];

    _captureTimer = [NSTimer timerWithTimeInterval:kCountlySRCaptureInterval target:self selector:@selector(onCaptureTimer:) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:_captureTimer forMode:NSRunLoopCommonModes];
    _sealTimer = [NSTimer timerWithTimeInterval:kCountlySRKeyframeInterval target:self selector:@selector(onSealTimer:) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:_sealTimer forMode:NSRunLoopCommonModes];
}

/// Drops every frame read so far: the kept chunks, the chunks of the open triggered recordings and the current chunk,
/// which starts again with a keyframe.
- (void)dropFramesRead
{
    CLY_LOG_D(@"%s more is hidden from now on, the frames read before are dropped, keptChunkCount: [%lu], openRecordingCount: [%lu]", __FUNCTION__, (unsigned long)_buffer.count, (unsigned long)_triggeredRecordings.count);

    [_waiting removeAllObjects];
    [_buffer removeAllObjects];
    NSDictionary* told = [CountlySessionReplayInternal toldSettings:_settings at:CountlyServerConfig.sharedInstance.timestamp];
    _studyRecording[@"settings"] = told;
    for (NSMutableDictionary* recording in _triggeredRecordings)
    {
        [(NSMutableArray *)recording[@"chunks"] removeAllObjects];
        recording[@"settings"] = told;
    }

    _clicksSince = CountlySRNow();
    [self beginChunk];
}

/// Stops reading the screen and drops what is kept in memory: the buffer, the open recordings and the current chunk.
- (void)stopCapture
{
    if (_isCapturing)
        CLY_LOG_D(@"%s recording the screen stops", __FUNCTION__);

    _isCapturing = NO;
    _generation++;
    [_captureTimer invalidate];
    _captureTimer = nil;
    [_sealTimer invalidate];
    _sealTimer = nil;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(seal) object:nil];
    _recorder = nil;
    _currentChunk = nil;
    _studyRecording = nil;
    [_buffer removeAllObjects];
    [_triggeredRecordings removeAllObjects];
    [_waiting removeAllObjects];
    CountlyConnectionManager.sharedInstance.recordingStreamID = nil;
}

/// Sends what the open recordings hold: every triggered recording as it is, and the last chunk of a study recording.
- (void)closeOpenRecordings
{
    if (!_isCapturing)
        return;

    _isEnding = YES;
    [self sendWaiting];
    [self seal];
    for (NSMutableDictionary* recording in _triggeredRecordings.copy)
        [self sendTriggeredRecording:recording];

    _isEnding = NO;
}

#pragma mark - App state

/// Sends the open recordings and stops reading the screen while the app is in the background.
- (void)applicationDidEnterBackground:(NSNotification *)notification
{
    if (!_isCapturing)
        return;

    [self addOverlayEntry:@[@(CountlySRNow()), @0] toTrack:@"visibility"];
    [self closeOpenRecordings];
    [_captureTimer invalidate];
    _captureTimer = nil;
    [_sealTimer invalidate];
    _sealTimer = nil;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(seal) object:nil];
    _isCapturing = NO;
    _currentChunk = nil;
    _recorder = nil;
    _studyRecording = nil;
    // nothing is recorded in the background, so the requests made there name no stream; it is named again on return
    CountlyConnectionManager.sharedInstance.recordingStreamID = nil;
}

/// Starts recording again when the app comes back, when it is allowed to.
- (void)applicationDidBecomeActive:(NSNotification *)notification
{
    [self applyCaptureState];
}

/// Sends the open recordings before the app ends.
- (void)applicationWillTerminate:(NSNotification *)notification
{
    [self closeOpenRecordings];
}

#pragma mark - Chunks

/// The screen a recording is drawn on: its size in points and its scale.
- (NSDictionary *)screen
{
    CGSize size = [CountlySessionReplayRecorder screenSize];
    return @{@"w": @(lround(size.width)), @"h": @(lround(size.height)), @"dpr": @(UIScreen.mainScreen.scale)};
}

/// Adds an entry to one of the overlay tracks of the current chunk.
- (void)addOverlayEntry:(NSArray *)entry toTrack:(NSString *)track
{
    [(NSMutableArray *)_currentChunk[track] addObject:entry];
}

/// Reads the screen. What goes wrong there does not end the app, and a recorder that keeps failing stops.
- (NSArray *)readFrame:(BOOL)keyframe at:(long long)now
{
    @try
    {
        return [_recorder captureFrame:keyframe timestamp:now];
    }
    @catch (NSException* exception)
    {
        _failures++;
        CLY_LOG_W(@"%s the screen could not be read, count: [%lu], exception: [%@]", __FUNCTION__, (unsigned long)_failures, exception.name);
        if (_failures == kCountlySRMostFailures)
        {
            _isStopped = YES;
            dispatch_async(dispatch_get_main_queue(), ^{ [self stopCapture]; });
        }

        return nil;
    }
}

/// Starts a chunk with the whole screen, so that it plays on its own.
- (void)beginChunk
{
    long long now = CountlySRNow();
    _currentChunk = @{
        @"stream": _stream,
        @"t0": @(now),
        @"screen": [self screen],
        @"frames": NSMutableArray.new,
        @"pointer": NSMutableArray.new,
        @"viewport": NSMutableArray.new,
        @"visibility": NSMutableArray.new,
        @"location": NSMutableArray.new,
        @"clicks": NSMutableArray.new,
    }.mutableCopy;

    // whose screen it shows, as another user can go on before it is packed and sent
    if (!CountlyDeviceInfo.sharedInstance.isDeviceIDTemporary)
    {
        _currentChunk[@"deviceID"] = CountlyDeviceInfo.sharedInstance.deviceID;
        _currentChunk[@"deviceIDType"] = @(CountlyDeviceInfo.sharedInstance.deviceIDTypeValue);
    }

    _lastScreenSize = [CountlySessionReplayRecorder screenSize];
    // a chunk says where it starts, as a turn of the screen between two chunks is in neither
    [self addOverlayEntry:@[@(now), @(lround(_lastScreenSize.width)), @(lround(_lastScreenSize.height))] toTrack:@"viewport"];
    _recorder.hides = [self hidesNow:now];
    NSArray* keyframe = [self readFrame:YES at:now];
    if (keyframe)
        [(NSMutableArray *)_currentChunk[@"frames"] addObject:keyframe];

    _lastLocation = [self recordedViewName];
    [self addOverlayEntry:@[@(now), _lastLocation] toTrack:@"location"];
}

/// Reads what changed on the screen since the last read, and the screen size and view name when they change.
- (void)onCaptureTimer:(NSTimer *)timer
{
    // half way through a turn the views are placed for a screen of the other size
    if (!_isCapturing || !_currentChunk || [CountlySessionReplayRecorder isScreenTurning])
        return;

    // on the way from one screen to another both show, and one can be hidden
    if ([_settings[kCountlySRSettingHiddenScreens] count] && [CountlySessionReplayRecorder isScreenChanging])
        return;

    if (![CountlyConnectionManager.sharedInstance.appKey isEqualToString:_capturedAppKey])
    {
        [self applyCaptureState];
        return;
    }

    [self followHiddenScreens];
    long long now = CountlySRNow();
    CGSize screenSize = [CountlySessionReplayRecorder screenSize];
    if (!CGSizeEqualToSize(screenSize, _lastScreenSize))
    {
        _lastScreenSize = screenSize;
        [self addOverlayEntry:@[@(now), @(lround(screenSize.width)), @(lround(screenSize.height))] toTrack:@"viewport"];
    }

    NSString* location = [self recordedViewName];
    if (![location isEqualToString:_lastLocation])
    {
        _lastLocation = location;
        [self addOverlayEntry:@[@(now), location] toTrack:@"location"];
    }

    NSArray* frame = [self readFrame:NO at:now];
    if (frame)
        [(NSMutableArray *)_currentChunk[@"frames"] addObject:frame];
}

/// Closes the current chunk at every keyframe interval.
- (void)onSealTimer:(NSTimer *)timer
{
    // the next chunk starts with the whole screen, which has to be one the user got to see
    BOOL isChanging = [_settings[kCountlySRSettingHiddenScreens] count] && [CountlySessionReplayRecorder isScreenChanging];
    if ([CountlySessionReplayRecorder isScreenTurning] || isChanging)
        [self performSelector:@selector(seal) withObject:nil afterDelay:kCountlySRTurnTime inModes:@[NSRunLoopCommonModes]];
    else
        [self sealOnTime];
}

/// Closes the current chunk and starts the next one, after a look at the screen, which more can be hidden of.
- (void)sealOnTime
{
    [self followHiddenScreens];
    [self seal];
}

/// Closes the current chunk and starts the next one.
- (void)seal
{
    if (!_isCapturing || !_currentChunk)
        return;

    NSMutableDictionary* finished = _currentChunk;
    NSArray<NSArray *>* frames = finished[@"frames"];
    long long sealedAt = CountlySRNow();
    // packed before the next chunk's keyframe is read, so that its reading time counts for the next chunk
    NSDictionary* data = frames.count ? [_recorder packChunk:frames] : nil;
    [self beginChunk];

    if (!data)
        return;

    long long start = [finished[@"t0"] longLongValue];
    long long end = MAX(sealedAt, [frames.lastObject[0] longLongValue]);
    NSDictionary* chunk = @{
        @"stream": finished[@"stream"],
        @"deviceID": finished[@"deviceID"] ?: @"",
        @"deviceIDType": finished[@"deviceIDType"] ?: @0,
        @"t0": @(start),
        @"t1": @(end),
        @"screen": finished[@"screen"],
        @"overlay": @{
            @"pointer": finished[@"pointer"],
            @"scroll": @[],
            @"viewport": finished[@"viewport"],
            @"visibility": finished[@"visibility"],
            @"location": finished[@"location"],
        },
        @"clicks": finished[@"clicks"],
        @"data": data,
    };

    [self onChunk:chunk];
}

/// Hands a closed chunk to what wants it: the buffer, the triggered recordings still recording, and the study recording, which sends it at once and may end with it.
- (void)onChunk:(NSDictionary *)chunk
{
    long long chunkEnd = [chunk[@"t1"] longLongValue];
    if (_isBufferWanted)
    {
        [_buffer addObject:chunk];
        // the chunk that reaches past the start of the window is kept whole
        long long windowStart = chunkEnd - [_settings[kCountlySRSettingWindow] longLongValue] * 1000;
        while (_buffer.count > 1 && [_buffer[1][@"t0"] longLongValue] <= windowStart)
            [_buffer removeObjectAtIndex:0];
    }

    for (NSMutableDictionary* recording in _triggeredRecordings)
        [(NSMutableArray *)recording[@"chunks"] addObject:chunk];

    if (!_studyRecording)
        return;

    NSMutableDictionary* recording = _studyRecording;
    NSString* ending = _isEnding ? @"closed" : _isStudyOver ? @"study ended" : [self endOfStudyRecording:recording chunk:chunk];
    NSInteger sequence = [recording[@"seq"] integerValue];
    recording[@"seq"] = @(sequence + 1);
    [self sendSoon:@[chunk] with:^(NSArray<NSDictionary *>* chunks) { [self sendChunk:chunks.firstObject recording:recording sequence:sequence isFinal:ending != nil]; }];

    if (!ending)
        return;

    CLY_LOG_D(@"%s the study recording ended, reason: [%@], chunkCount: [%ld]", __FUNCTION__, ending, (long)sequence + 1);
    _studyRecording = nil;
    if ([ending isEqualToString:@"idle"])
        _studyEndedIdle = YES;

    NSDictionary* study = [self studyInScope];
    if ([ending isEqualToString:@"max duration"] && study && chunkEnd - _lastActivity < kCountlySRRecentActivityMs)
        [self startStudyRecording:study];
    else if (!_isBufferWanted && !_isEnding)
    {
        [self sendWaiting];
        [self stopCapture];
    }
}

/// Why a study recording ends with this chunk, or nil when it goes on.
- (NSString *)endOfStudyRecording:(NSDictionary *)recording chunk:(NSDictionary *)chunk
{
    NSDictionary* study = recording[@"studyAnswer"];
    long long chunkEnd = [chunk[@"t1"] longLongValue];
    if (chunkEnd >= [study[@"until"] longLongValue])
        return @"study ended";

    long long maxDuration = [study[@"md"] isKindOfClass:NSNumber.class] ? [study[@"md"] longLongValue] : 300;
    if (chunkEnd - [recording[@"t0"] longLongValue] >= maxDuration * 1000)
        return @"max duration";

    long long idle = [study[@"idle"] isKindOfClass:NSNumber.class] ? [study[@"idle"] longLongValue] : 300;
    if (chunkEnd - _lastActivity >= idle * 1000)
        return @"idle";

    return nil;
}

#pragma mark - Recordings

/// Records the recording start event of a recording, placed at the time the recording starts.
- (void)recordStartOfRecording:(NSDictionary *)recording
{
    NSMutableDictionary* segmentation = @{
        @"rid": recording[@"rid"],
        @"kind": recording[@"kind"],
        @"fmt": kCountlySRFormat,
        @"rec_v": [NSString stringWithFormat:@"%@@%@", kCountlySRRecorderName, kCountlySRRecorderVersion],
    }.mutableCopy;

    if (recording[@"study"])
        segmentation[@"study"] = recording[@"study"];

    NSDictionary* trigger = recording[@"trigger"];
    if (trigger)
    {
        segmentation[@"trigger"] = trigger[@"type"];
        if (trigger[@"key"])
            segmentation[@"trigger_key"] = trigger[@"key"];
    }

    // the event is placed where the recording starts, which for a triggered one is before now
    [Countly.sharedInstance recordReservedEvent:kCountlyReservedEventRecordingStart segmentation:segmentation count:1 sum:0 duration:0 ID:CountlyCommon.sharedInstance.randomEventID timestamp:[recording[@"t0"] longLongValue] / 1000.0];
}

/// Starts a study recording from the current chunk on.
- (void)startStudyRecording:(NSDictionary *)study
{
    _studyRecording = @{
        @"rid": [CountlySessionReplayInternal randomIDWithPrefix:@"r"],
        @"kind": kCountlySRKindStudy,
        @"study": study[@"id"],
        @"studyAnswer": study,
        @"settings": [CountlySessionReplayInternal toldSettings:_settings at:CountlyServerConfig.sharedInstance.timestamp],
        @"t0": _currentChunk[@"t0"] ?: @(CountlySRNow()),
        @"seq": @0,
    }.mutableCopy;

    _lastRecordingID = _studyRecording[@"rid"];
    CLY_LOG_D(@"%s a study recording starts, study: [%@], recording: [%@]", __FUNCTION__, study[@"id"], _lastRecordingID);
    [self recordStartOfRecording:_studyRecording];
}

/// Counts one triggered recording against the daily limit. NO when the limit is already reached.
- (BOOL)takeDailyRecording
{
    NSInteger count = [self recordingsMadeToday];
    if (count >= _maxPerDay)
        return NO;

    [CountlyPersistency.sharedInstance storeSessionReplayDay:@{@"day": CountlySRToday(), @"n": @(count + 1)}];
    return YES;
}

/// How many triggered recordings were made today. Can be called on any thread.
- (NSInteger)recordingsMadeToday
{
    NSDictionary* stored = [CountlyPersistency.sharedInstance retrieveSessionReplayDay];
    return [stored[@"day"] isEqual:CountlySRToday()] ? [stored[@"n"] integerValue] : 0;
}

- (NSString *)sendRecordingWithReason:(NSString *)reason
{
    NSString* key = reason.length ? reason : kCountlySRTriggerAPI;
    if (NSThread.isMainThread)
        return [self triggerWithType:kCountlySRTriggerAPI key:key recordingID:nil];

    // the recording is made on the main thread, so its ID is chosen here to hand it to the caller at once; the checks
    // are made again there, and a recording stopped meanwhile leaves the ID unused
    if (!_isCapturing || !_isBufferWanted || [self recordingsMadeToday] >= _maxPerDay)
    {
        CLY_LOG_D(@"%s no recording is made, the screen is not being kept or the daily limit is reached", __FUNCTION__);
        return nil;
    }

    NSString* recordingID = [CountlySessionReplayInternal randomIDWithPrefix:@"r"];
    dispatch_async(dispatch_get_main_queue(), ^
    {
        [self triggerWithType:kCountlySRTriggerAPI key:key recordingID:recordingID];
    });

    return recordingID;
}

/// Makes a recording of the last seconds, which goes on for a while and is then sent, under the given ID or a new one.
/// Main thread only.
- (NSString *)triggerWithType:(NSString *)type key:(NSString *)key recordingID:(NSString *)recordingID
{
    if (!_isCapturing || !_isBufferWanted)
    {
        CLY_LOG_D(@"%s no recording is made, the screen is not being kept, trigger: [%@]", __FUNCTION__, type);
        return nil;
    }

    if (![self takeDailyRecording])
    {
        CLY_LOG_D(@"%s no recording is made, the daily limit is reached, trigger: [%@]", __FUNCTION__, type);
        return nil;
    }

    [self sealOnTime];

    long long now = CountlySRNow();
    NSMutableDictionary* trigger = @{@"type": type, @"ts": @(now)}.mutableCopy;
    if (key.length > kCountlySRMaxTriggerKeyLength)
    {
        CLY_LOG_W(@"%s the trigger key exceeds the recording's limit and will be truncated, trigger: [%@], keyLength: [%lu], truncatedTo: [%lu]", __FUNCTION__, type, (unsigned long)key.length, (unsigned long)kCountlySRMaxTriggerKeyLength);
        key = [CountlySessionReplayRecorder text:key cutTo:kCountlySRMaxTriggerKeyLength];
    }

    if (key.length)
        trigger[@"key"] = key;

    NSMutableDictionary* recording = @{
        @"rid": recordingID ?: [CountlySessionReplayInternal randomIDWithPrefix:@"r"],
        @"kind": kCountlySRKindTriggered,
        @"trigger": trigger,
        @"settings": [CountlySessionReplayInternal toldSettings:_settings at:CountlyServerConfig.sharedInstance.timestamp],
        @"t0": _buffer.firstObject[@"t0"] ?: @(now),
        @"chunks": _buffer.mutableCopy,
    }.mutableCopy;

    [_triggeredRecordings addObject:recording];
    _lastRecordingID = recording[@"rid"];
    CLY_LOG_D(@"%s a recording was triggered, trigger: [%@], recording: [%@], keptChunkCount: [%lu]", __FUNCTION__, type, _lastRecordingID, (unsigned long)_buffer.count);
    [self recordStartOfRecording:recording];
    for (NSDictionary* chunk in recording[@"chunks"])
        [self recordClicks:chunk[@"clicks"]];

    NSTimeInterval after = MIN([_settings[kCountlySRSettingAfter] doubleValue], [_settings[kCountlySRSettingMaxDuration] doubleValue]);
    NSUInteger generation = _generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(0, after) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^
    {
        if (generation != self->_generation || ![self->_triggeredRecordings containsObject:recording])
            return;

        [self sealOnTime];
        [self sendTriggeredRecording:recording];
    });

    return _lastRecordingID;
}

/// Sends a triggered recording: its newest chunks up to the size limit, the oldest ones are left out. Choosing them
/// means encoding each one to measure it, so it is done on the pack queue.
- (void)sendTriggeredRecording:(NSMutableDictionary *)recording
{
    [_triggeredRecordings removeObject:recording];
    [self sendSoon:recording[@"chunks"] with:^(NSArray<NSDictionary *>* chunks) { [self sendChunks:chunks ofTriggeredRecording:recording]; }];
}

- (void)sendChunks:(NSArray<NSDictionary *> *)chunks ofTriggeredRecording:(NSDictionary *)recording
{
    chunks = chunks.copy;
    NSUInteger maxBytes = [_settings[kCountlySRSettingMaxBytes] unsignedIntegerValue];
    NSDictionary* upload = [self uploadOfRecording:recording];
    dispatch_async(_packQueue, ^
    {
        NSUInteger total = 0;
        NSUInteger first = chunks.count;
        while (first > 0)
        {
            NSData* data = [NSJSONSerialization dataWithJSONObject:chunks[first - 1][@"data"] options:0 error:nil];
            if (first < chunks.count && total + data.length > maxBytes)
                break;

            total += data.length;
            first--;
        }

        NSArray<NSDictionary *>* kept = [chunks subarrayWithRange:NSMakeRange(first, chunks.count - first)];
        if (kept.count)
            upload[@"meta"][@"t0"] = kept.firstObject[@"t0"];

        [kept enumerateObjectsUsingBlock:^(NSDictionary* chunk, NSUInteger index, BOOL* stop)
        {
            [self queueChunk:chunk upload:upload sequence:(NSInteger)index isFinal:index == kept.count - 1];
        }];
    });
}

/// Sends one chunk of a recording: packs it on the pack queue and queues it for upload.
- (void)sendChunk:(NSDictionary *)chunk recording:(NSDictionary *)recording sequence:(NSInteger)sequence isFinal:(BOOL)isFinal
{
    NSDictionary* upload = [self uploadOfRecording:recording];
    dispatch_async(_packQueue, ^
    {
        [self queueChunk:chunk upload:upload sequence:sequence isFinal:isFinal];
    });
}

/// What every chunk of a recording is sent with: its ID, the uploader and the recording's meta, which can still be
/// changed. Read here because they change on the main thread. Main thread only.
- (NSDictionary *)uploadOfRecording:(NSDictionary *)recording
{
    NSMutableDictionary* meta = @{
        @"kind": recording[@"kind"],
        @"format": kCountlySRFormat,
        @"recorder": @{@"name": kCountlySRRecorderName, @"version": kCountlySRRecorderVersion},
        @"sdk": @{@"name": CountlyCommon.sharedInstance.SDKName ?: kCountlySDKName, @"version": CountlyCommon.sharedInstance.SDKVersion ?: kCountlySDKVersion},
        @"platform": kCountlySRPlatform,
        @"screen": [self screen],
        @"settings": recording[@"settings"],
        @"t0": recording[@"t0"],
    }.mutableCopy;

    if (CountlyDeviceInfo.appVersion.length)
        meta[@"app_version"] = CountlyDeviceInfo.appVersion;

    NSMutableDictionary* device = NSMutableDictionary.new;
    device[@"os"] = CountlyDeviceInfo.osName;
    device[@"os_version"] = CountlyDeviceInfo.osVersion;
    device[@"model"] = CountlyDeviceInfo.device;
    if (device.count)
        meta[@"device"] = device;

    if (recording[@"study"])
        meta[@"study"] = recording[@"study"];

    if (recording[@"trigger"])
        meta[@"trigger"] = recording[@"trigger"];

    NSMutableDictionary* upload = @{@"rid": recording[@"rid"], @"meta": meta}.mutableCopy;
    if (_uploader)
        upload[@"uploader"] = _uploader;

    if (_capturedAppKey && _followedPrivacy)
        upload[@"owner"] = @{@"app_key": _capturedAppKey, @"privacy": _followedPrivacy};

    return upload;
}

/// Packs a chunk with its envelope and queues it for upload. Reads nothing of the instance, so it runs on the pack queue.
- (void)queueChunk:(NSDictionary *)chunk upload:(NSDictionary *)upload sequence:(NSInteger)sequence isFinal:(BOOL)isFinal
{
    NSDictionary* envelope = @{
        @"v": @1,
        @"rid": upload[@"rid"],
        @"stream": chunk[@"stream"],
        @"seq": @(sequence),
        @"format": kCountlySRFormat,
        @"recorder": upload[@"meta"][@"recorder"],
        @"t0": chunk[@"t0"],
        @"t1": chunk[@"t1"],
        @"keyframe": @YES,
        @"screen": chunk[@"screen"],
        @"overlay": chunk[@"overlay"],
        @"data": chunk[@"data"],
    };

    NSData* packed = [[NSJSONSerialization dataWithJSONObject:envelope options:0 error:nil] cly_gzipCompressed];
    if (!packed)
    {
        CLY_LOG_W(@"%s a recording chunk could not be packed and is dropped, sequence: [%ld]", __FUNCTION__, (long)sequence);
        return;
    }

    // the screen named with a chunk is the one it starts on, not the one it is sent on
    NSDictionary* meta = upload[@"meta"];
    if (chunk[@"screen"])
    {
        NSMutableDictionary* ownMeta = meta.mutableCopy;
        ownMeta[@"screen"] = chunk[@"screen"];
        meta = ownMeta;
    }

    [upload[@"uploader"] addChunk:packed deviceID:chunk[@"deviceID"] deviceIDType:[chunk[@"deviceIDType"] unsignedIntegerValue] recordingID:upload[@"rid"] stream:chunk[@"stream"] sequence:sequence isFinal:isFinal chunkStart:[chunk[@"t0"] longLongValue] chunkEnd:[chunk[@"t1"] longLongValue] meta:meta owner:upload[@"owner"]];
}

#pragma mark - Triggers

- (void)eventRecorded:(NSString *)key segmentation:(NSDictionary *)segmentation
{
    // what the recorder records itself starts no recording
    BOOL isOwnClick = [key isEqualToString:kCountlyReservedEventAction] && [segmentation[kCountlySRClickSourceKey] isEqual:kCountlySRClickSource];
    if (!_isEnabledByDeveloper || isOwnClick || [key isEqualToString:kCountlyReservedEventRecordingStart])
        return;

    dispatch_async(dispatch_get_main_queue(), ^
    {
        if (!self->_isCapturing && !self->_settings[kCountlySRSettingStudy])
            return;

        if ([key isEqualToString:kCountlyReservedEventView])
        {
            // only the event that starts a view counts, not the one that ends it
            NSString* viewName = segmentation[kCountlyVTKeyName];
            if (!segmentation[kCountlyVTKeyVisit] || ![viewName isKindOfClass:NSString.class])
                return;

            [self followHiddenScreens];
            // a study scoped to some screens starts when one of them is reached
            if (!self->_studyRecording)
            {
                // the screen left behind can still be there when recording starts
                NSString* before = CountlyViewTrackingInternal.sharedInstance.previousViewName;
                self->_hidesAtStart = before.length ? [CountlySessionReplayInternal rules:self->_settings[kCountlySRSettingHiddenScreens] hideOnScreenNamed:@[before]] : CLYSRHidesNothing;
                [self applyCaptureState];
                self->_hidesAtStart = CLYSRHidesNothing;
            }

            if ([self->_settings[kCountlySRSettingViews] containsObject:viewName])
                [self triggerWithType:kCountlySRTriggerView key:viewName recordingID:nil];

            return;
        }

        for (id rule in (NSArray *)self->_settings[kCountlySRSettingEvents])
        {
            if ([CountlySessionReplayInternal eventWithKey:key segmentation:segmentation matchesRule:rule])
            {
                [self triggerWithType:kCountlySRTriggerEvent key:key recordingID:nil];
                return;
            }
        }
    });
}

- (void)errorRecorded:(BOOL)isFatal
{
    if (!_isEnabledByDeveloper)
        return;

    dispatch_async(dispatch_get_main_queue(), ^
    {
        if (![self->_settings[isFatal ? kCountlySRSettingCrashFatal : kCountlySRSettingCrashNonfatal] boolValue])
            return;

        [self triggerWithType:kCountlySRTriggerCrash key:isFatal ? @"fatal" : @"nonfatal" recordingID:nil];
    });
}

#pragma mark - Touches

- (BOOL)touchesReceived:(UIEvent *)event
{
    @try
    {
        return [self followTouches:event.allTouches];
    }
    @catch (NSException* exception)
    {
        CLY_LOG_W(@"%s a touch could not be read, exception: [%@]", __FUNCTION__, exception.name);
        return NO;
    }
}

/// Follows the first finger for the pointer track; a touch also restarts a study recording that ended idle. Returns
/// whether the SDK should look for a tap and for rage clicks with the touches, as what the user does is recorded. Main thread only.
- (BOOL)followTouches:(NSSet<UITouch *> *)touches
{
    if (_studyEndedIdle)
    {
        // a study recording that ended while the user was idle starts again with the next touch
        _studyEndedIdle = NO;
        [self applyCaptureState];
    }

    if (!_isCapturing)
        return NO;

    long long now = CountlySRNow();
    _lastActivity = now;
    [self followHiddenScreens];
    if (_recorder.hides == CLYSRHidesAll)
    {
        // where a finger goes can tell what the screen shows
        _trackedTouch = nil;
        return NO;
    }

    for (UITouch* touch in touches)
    {
        if (touch.phase == UITouchPhaseBegan && !_trackedTouch)
        {
            // where a finger goes on something hidden, such as a keypad, can tell what is entered
            UIWindow* window = touch.window;
            if (!window || [CountlySessionReplayRecorder hidesTouchAt:[touch locationInView:window] onView:touch.view inWindow:window])
            {
                _hiddenTouch = touch;
                continue;
            }

            if (touch == _hiddenTouch)
                _hiddenTouch = nil;

            _trackedTouch = touch;
            [self addPointer:[self screenPointOfTouch:touch] kind:CLYSRPointerTouchStart at:now];
            continue;
        }

        if (touch != _trackedTouch)
            continue;

        CGPoint point = [self screenPointOfTouch:touch];
        if (touch.phase == UITouchPhaseMoved)
        {
            if (now - _lastPointerMove >= kCountlySRPointerIntervalMs)
            {
                _lastPointerMove = now;
                [self addPointer:point kind:CLYSRPointerTouchMove at:now];
            }
        }
        else if (touch.phase == UITouchPhaseEnded || touch.phase == UITouchPhaseCancelled)
        {
            [self addPointer:point kind:CLYSRPointerTouchEnd at:now];
            _trackedTouch = nil;
        }
    }

    UITouch* hiddenTouch = _hiddenTouch;
    if (hiddenTouch && [touches containsObject:hiddenTouch])
    {
        _recorder.hiddenTouchAt = now;
        return NO;
    }

    return _isBufferWanted || [self isStudyCollectingInteractions];
}

/// Whether a study that collects what the user does is recorded.
- (BOOL)isStudyCollectingInteractions
{
    id collectsInteractions = _studyRecording[@"studyAnswer"][@"ia"];
    return [collectsInteractions isKindOfClass:NSNumber.class] && [collectsInteractions boolValue];
}

- (NSString *)tapReceived:(UIView *)element segmentation:(NSDictionary *)segmentation timestamp:(NSTimeInterval)timestamp
{
    NSMutableDictionary* told = segmentation.mutableCopy;
    told[@"type"] = @"click";
    @try
    {
        // while the screen can not be read, the scene read last can show what is hidden since then
        if ([_currentChunk[@"frames"] count])
            told[@"txt"] = [_recorder wordsOnView:element at:CGPointMake([segmentation[@"x"] doubleValue], [segmentation[@"y"] doubleValue])];
    }
    @catch (NSException* exception)
    {
        CLY_LOG_W(@"%s the words on a tapped view could not be read, exception: [%@]", __FUNCTION__, exception.name);
    }

    [self addClick:told at:timestamp];
    return told[@"txt"];
}

- (void)rageClickReceived:(NSMutableDictionary *)segmentation timestamp:(NSTimeInterval)timestamp isRecordedBySDK:(BOOL)isRecordedBySDK
{
    BOOL mayBeTold = timestamp * 1000 >= _clicksSince;
    if (!isRecordedBySDK)
    {
        if (mayBeTold)
            [self addClick:segmentation at:timestamp];
        return;
    }

    // the SDK records it at once, when the screen can still turn out to be one the project hides
    if (!mayBeTold || [_settings[kCountlySRSettingHiddenScreens] count])
        segmentation[@"txt"] = nil;
}

/// Keeps a click that only the recorder found with the current chunk, and records it at once while a recording wants it.
/// One made without the consent for clicks is never recorded, also when a trigger comes after that consent.
- (void)addClick:(NSDictionary *)segmentation at:(NSTimeInterval)timestamp
{
    NSMutableArray<NSMutableDictionary *>* clicks = _currentChunk[@"clicks"];
    if (!clicks || clicks.count >= kCountlySRMostClicksInChunk || !CountlyConsentManager.sharedInstance.consentForClicks)
        return;

    NSMutableDictionary* told = segmentation.mutableCopy;
    told[kCountlySRClickSourceKey] = kCountlySRClickSource;
    // a rage click is kept at its last tap, and has the time of its first one
    NSMutableDictionary* click = @{@"segmentation": told, @"ts": @(timestamp), @"keptAt": @(CountlySRNow()), @"owner": [self ownerOfClicks]}.mutableCopy;
    [clicks addObject:click];
    if (_triggeredRecordings.count || [self isStudyCollectingInteractions])
        [self recordClicks:@[click]];
}

/// Whose clicks are made now: another one's after a change of the device ID without a merge, or of the app key.
- (NSString *)ownerOfClicks
{
    return [NSString stringWithFormat:@"%lu %@", (unsigned long)CountlyCommon.sharedInstance.deviceIDChangeWithoutMergeCount, CountlyConnectionManager.sharedInstance.appKey];
}

/// Records the clicks that are not recorded yet, when chunks can be sent: with the consents of Session Replay and of clicks, and
/// only for the user who made them.
- (void)recordClicks:(NSArray<NSMutableDictionary *> *)clicks
{
    [self sendSoon:@[] with:^(NSArray<NSDictionary *>* chunks)
    {
        if (!CountlyConsentManager.sharedInstance.consentForSessionReplay || !CountlyConsentManager.sharedInstance.consentForClicks)
            return;

        for (NSMutableDictionary* click in clicks)
        {
            if (click[@"isDone"] || ![click[@"owner"] isEqual:[self ownerOfClicks]])
                continue;

            click[@"isDone"] = @YES;
            [Countly.sharedInstance recordReservedEvent:kCountlyReservedEventAction segmentation:click[@"segmentation"] count:1 sum:0 duration:0 ID:CountlyCommon.sharedInstance.randomEventID timestamp:[click[@"ts"] doubleValue]];
        }
    }];
}

/// Where a touch is on the screen, in points.
- (CGPoint)screenPointOfTouch:(UITouch *)touch
{
    UIWindow* window = touch.window;
    CGPoint inWindow = [touch locationInView:window];
    return CGPointMake(inWindow.x + window.frame.origin.x, inWindow.y + window.frame.origin.y);
}

/// Adds a touch position to the pointer track.
- (void)addPointer:(CGPoint)point kind:(CLYSRPointerKind)kind at:(long long)timestamp
{
    [self addOverlayEntry:@[@(timestamp), @(lround(point.x)), @(lround(point.y)), @(kind)] toTrack:@"pointer"];
}

@end

#else

@implementation CountlySessionReplayInternal
@end

#endif
