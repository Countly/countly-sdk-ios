// CountlySessionReplayConfig.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlySessionReplayConfig.h"
#import "CountlySessionReplayInternal.h"

@interface CountlySessionReplayConfig ()
#if (TARGET_OS_IOS)
@property (nonatomic) NSMutableDictionary<NSString *, id> *options;
@property (nonatomic) NSMutableArray<NSString *> *warnings;
#endif
@end

@implementation CountlySessionReplayConfig

#if (TARGET_OS_IOS)
- (instancetype)init
{
    if (self = [super init])
    {
        _options = NSMutableDictionary.new;
        _warnings = NSMutableArray.new;
    }

    return self;
}

/// A masking level as the server names it, nil for one that does not exist.
+ (NSString *)nameOfLevel:(CountlySessionReplayMaskingLevel)level
{
    NSArray<NSString *>* names = @[@"inputs", @"sensitive", @"partial", @"strict"];
    return level >= 0 && level < (NSInteger)names.count ? names[(NSUInteger)level] : nil;
}

/// Keeps an option, by the key of the setting on the server.
- (void)setOption:(id)value forKey:(NSString *)key
{
    @synchronized (self) { self.options[key] = value; }
}

/// Keeps what the log says of a value once the SDK starts.
- (void)addWarning:(NSString *)warning
{
    @synchronized (self) { [self.warnings addObject:warning]; }
}

/// Keeps a value that is not valid out of the options.
- (void)ignoreValue:(id)value caller:(NSString *)caller reason:(NSString *)reason
{
    [self addWarning:[NSString stringWithFormat:@"%@, omitting the call, %@, value: [%@]", caller, reason, value]];
}

/// Keeps a number that is in the range the server allows for the same setting, which NaN never is.
- (void)setNumber:(NSNumber *)number forKey:(NSString *)key from:(NSInteger)least to:(NSInteger)most caller:(NSString *)caller
{
    if (number.doubleValue >= least && number.doubleValue <= most)
        [self setOption:number forKey:key];
    else
        [self ignoreValue:number caller:caller reason:[NSString stringWithFormat:@"the value has to be from %ld to %ld", (long)least, (long)most]];
}

/// Keeps the names of triggers, without those that are empty.
- (void)setNames:(NSArray<NSString *> *)names forKey:(NSString *)key caller:(NSString *)caller
{
    if (![names isKindOfClass:NSArray.class])
    {
        [self ignoreValue:names caller:caller reason:@"the value is no list"];
        return;
    }

    NSMutableArray<NSString *>* kept = NSMutableArray.new;
    for (NSString* name in names)
    {
        if ([name isKindOfClass:NSString.class] && name.length)
            [kept addObject:name.copy];
    }

    if (kept.count < names.count)
        [self addWarning:[NSString stringWithFormat:@"%@, empty names are left out, count: [%lu]", caller, (unsigned long)(names.count - kept.count)]];

    [self setOption:kept.copy forKey:key];
}

/// Names one more screen that hides more.
- (void)addScreen:(NSString *)screen hiding:(NSString *)hides caller:(NSString *)caller
{
    @synchronized (self)
    {
        NSArray<NSDictionary *>* screens = self.options[@"rec_scr"] ?: @[];
        if (![screen isKindOfClass:NSString.class] || !screen.length)
            [self ignoreValue:screen caller:caller reason:@"the screen has no name"];
        else if (screens.count >= kCountlySRMaxHiddenScreens)
            [self ignoreValue:screen caller:caller reason:[NSString stringWithFormat:@"at most %lu screens can be named", (unsigned long)kCountlySRMaxHiddenScreens]];
        else
            self.options[@"rec_scr"] = [screens arrayByAddingObject:@{@"v": screen.copy, @"m": hides}];
    }
}

- (void)enableRecording
{
    [self setOption:@YES forKey:@"rec"];
}

- (void)setMaskingLevel:(CountlySessionReplayMaskingLevel)level
{
    NSString* name = [CountlySessionReplayConfig nameOfLevel:level];
    if (!name)
        [self addWarning:[NSString stringWithFormat:@"setMaskingLevel, the level does not exist, so every text is hidden, value: [%ld]", (long)level]];

    [self setOption:name ?: @"strict" forKey:@"rec_mask"];
}

- (void)setShownPart:(CountlySessionReplayShownPart)part
{
    if (part == CountlySessionReplayShownPartStart || part == CountlySessionReplayShownPartEnd)
        [self setOption:part == CountlySessionReplayShownPartEnd ? @"end" : @"start" forKey:@"rec_part"];
    else
        [self ignoreValue:@(part) caller:@"setShownPart" reason:@"the part does not exist"];
}

- (void)maskScreen:(NSString *)screen level:(CountlySessionReplayMaskingLevel)level
{
    if (level == CountlySessionReplayMaskingLevelInputs)
    {
        [self ignoreValue:screen caller:@"maskScreen" reason:@"the level hides nothing more on a screen"];
        return;
    }

    NSString* name = [CountlySessionReplayConfig nameOfLevel:level];
    if (!name)
    {
        [self addWarning:[NSString stringWithFormat:@"maskScreen, the level does not exist, so the screen is blocked, value: [%ld]", (long)level]];
        [self blockScreen:screen];
        return;
    }

    // the server has another name for the level that hides every text when it is the one of a screen
    [self addScreen:screen hiding:level == CountlySessionReplayMaskingLevelStrict ? @"text" : name caller:@"maskScreen"];
}

- (void)blockScreen:(NSString *)screen
{
    [self addScreen:screen hiding:@"all" caller:@"blockScreen"];
}

- (void)setSampleRate:(double)share
{
    [self setNumber:@(share) forKey:@"rec_sr" from:0 to:1 caller:@"setSampleRate"];
}

- (void)setSecondsBeforeTrigger:(NSInteger)seconds
{
    [self setNumber:@(seconds) forKey:@"rec_w" from:5 to:600 caller:@"setSecondsBeforeTrigger"];
}

- (void)setSecondsAfterTrigger:(NSInteger)seconds
{
    [self setNumber:@(seconds) forKey:@"rec_a" from:0 to:600 caller:@"setSecondsAfterTrigger"];
}

- (void)setMaxDuration:(NSInteger)seconds
{
    [self setNumber:@(seconds) forKey:@"rec_md" from:10 to:3600 caller:@"setMaxDuration"];
}

- (void)setMaxBytes:(NSInteger)bytes
{
    [self setNumber:@(bytes) forKey:@"rec_mb" from:100000 to:50000000 caller:@"setMaxBytes"];
}

- (void)setMaxPerDay:(NSInteger)recordings
{
    [self setNumber:@(recordings) forKey:@"rec_pd" from:1 to:1000 caller:@"setMaxPerDay"];
}

- (void)setTriggerCrashesFatal:(BOOL)fatal nonfatal:(BOOL)nonfatal
{
    [self setOption:@(fatal) forKey:@"rec_tcf"];
    [self setOption:@(nonfatal) forKey:@"rec_tcn"];
}

- (void)setTriggerEvents:(NSArray<NSString *> *)keys
{
    [self setNames:keys forKey:@"rec_te" caller:@"setTriggerEvents"];
}

- (void)setTriggerViews:(NSArray<NSString *> *)names
{
    [self setNames:names forKey:@"rec_tv" caller:@"setTriggerViews"];
}

- (NSDictionary<NSString *, id> *)getOptions
{
    @synchronized (self) { return self.options.copy; }
}

- (NSArray<NSString *> *)getWarnings
{
    @synchronized (self) { return self.warnings.copy; }
}
#endif

@end
