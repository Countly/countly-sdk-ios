// CountlyAIConfig.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyAIConfig.h"
#import "CountlyAIInternal.h"

static const NSInteger kCountlyAIMaxTextLength = 8192;

@interface CountlyAIConfig ()
@property (nonatomic) NSInteger level;
@property (nonatomic) NSInteger previewLength;
@property (nonatomic) NSInteger paramLength;
@property (nonatomic, copy) NSString *environmentValue;
@property (nonatomic, copy) NSString *sourceValue;
@property (nonatomic, copy) NSArray<NSString *> *tagValues;
@property (nonatomic) NSMutableArray<CountlyAIModelPrice *> *prices;
@property (nonatomic, copy) CLYAIRunIDProvider runIDProviderValue;
@property (nonatomic, copy) CLYAIPromptCallback promptCallbackValue;
@property (nonatomic) NSMutableArray<NSString *> *warnings;
@end

@implementation CountlyAIConfig

- (instancetype)init
{
    if (self = [super init])
    {
        _level = 0;
        _previewLength = 200;
        _paramLength = 1024;
        _environmentValue = @"production";
        _sourceValue = @"api";
        _tagValues = @[];
        _prices = NSMutableArray.new;
        _warnings = NSMutableArray.new;
    }

    return self;
}

/// Whether the value is a string with a character that is not white space.
+ (BOOL)isNonEmpty:(id)value
{
    return [value isKindOfClass:NSString.class] && [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
}

/// The length to use for a text cap, or -1 when the given one is ignored; keeps a warning for a value that is not used as it is.
- (NSInteger)checkedLength:(NSInteger)length method:(NSString *)method
{
    if (length < 1)
    {
        [self.warnings addObject:[NSString stringWithFormat:@"%@, the length must be at least 1, [%ld] is ignored", method, (long)length]];
        return -1;
    }

    if (length > kCountlyAIMaxTextLength)
    {
        [self.warnings addObject:[NSString stringWithFormat:@"%@, the length is above %ld, that maximum is used", method, (long)kCountlyAIMaxTextLength]];
        return kCountlyAIMaxTextLength;
    }

    return length;
}

- (void)setObservabilityLevel:(NSInteger)level
{
    @synchronized (self)
    {
        if (level >= 0 && level <= 2)
            self.level = level;
        else
            [self.warnings addObject:[NSString stringWithFormat:@"setObservabilityLevel, the level must be 0, 1 or 2, [%ld] is ignored", (long)level]];
    }
}

- (void)setTextPreviewLength:(NSInteger)length
{
    @synchronized (self)
    {
        NSInteger checked = [self checkedLength:length method:@"setTextPreviewLength"];
        if (checked > 0)
            self.previewLength = checked;
    }
}

- (void)setParamValueLength:(NSInteger)length
{
    @synchronized (self)
    {
        NSInteger checked = [self checkedLength:length method:@"setParamValueLength"];
        if (checked > 0)
            self.paramLength = checked;
    }
}

- (void)setEnvironment:(NSString *)environment
{
    @synchronized (self)
    {
        if ([CountlyAIConfig isNonEmpty:environment])
            self.environmentValue = environment;
        else
            [self.warnings addObject:@"setEnvironment, the value must be a non-empty string, it is ignored"];
    }
}

- (void)setSource:(NSString *)source
{
    @synchronized (self)
    {
        if ([CountlyAIConfig isNonEmpty:source])
            self.sourceValue = source;
        else
            [self.warnings addObject:@"setSource, the value must be a non-empty string, it is ignored"];
    }
}

- (void)setTags:(NSArray<NSString *> *)tags
{
    @synchronized (self)
    {
        if (![tags isKindOfClass:NSArray.class])
        {
            [self.warnings addObject:@"setTags, the tags must be an array of strings, the value is ignored"];
            return;
        }

        NSMutableArray<NSString *>* valid = NSMutableArray.new;
        for (id tag in tags)
        {
            if ([CountlyAIConfig isNonEmpty:tag])
                [valid addObject:tag];
        }

        if (valid.count < tags.count)
            [self.warnings addObject:@"setTags, a tag that is not a non-empty string is left out"];

        self.tagValues = valid;
    }
}

- (void)setModelPrice:(CountlyAIModelPrice *)price forModel:(NSString *)model
{
    @synchronized (self)
    {
        if (![CountlyAIConfig isNonEmpty:model])
        {
            [self.warnings addObject:@"setModelPrice, the model must be a non-empty string, the price is ignored"];
            return;
        }

        if (![price isKindOfClass:CountlyAIModelPrice.class] || ![CountlyAIConfig isValidPrice:price])
        {
            [self.warnings addObject:@"setModelPrice, the price needs at least one rate, each a number of at least 0, it is ignored"];
            return;
        }

        CountlyAIModelPrice* copy = CountlyAIModelPrice.new;
        copy.model = model;
        copy.inputPerMillion = price.inputPerMillion;
        copy.outputPerMillion = price.outputPerMillion;
        copy.cacheReadPerMillion = price.cacheReadPerMillion;
        copy.cacheWritePerMillion = price.cacheWritePerMillion;
        copy.reasoningPerMillion = price.reasoningPerMillion;
        NSUInteger earlier = [[self.prices valueForKey:@"model"] indexOfObject:model];
        if (earlier == NSNotFound)
            [self.prices addObject:copy];
        else
            self.prices[earlier] = copy;
    }
}

/// Whether at least one rate is set and every rate set is a finite number of at least 0.
+ (BOOL)isValidPrice:(CountlyAIModelPrice *)price
{
    BOOL given = NO;
    for (id rate in @[price.inputPerMillion ?: NSNull.null, price.outputPerMillion ?: NSNull.null, price.cacheReadPerMillion ?: NSNull.null, price.cacheWritePerMillion ?: NSNull.null, price.reasoningPerMillion ?: NSNull.null])
    {
        if (rate == NSNull.null)
            continue;

        if (![rate isKindOfClass:NSNumber.class] || !isfinite([rate doubleValue]) || [rate doubleValue] < 0)
            return NO;

        given = YES;
    }

    return given;
}

- (void)setRunIDProvider:(CLYAIRunIDProvider)provider
{
    @synchronized (self)
    {
        if (provider)
            self.runIDProviderValue = provider;
        else
            [self.warnings addObject:@"setRunIDProvider, the provider is nil, it is ignored"];
    }
}

- (void)setPromptCallback:(CLYAIPromptCallback)callback
{
    @synchronized (self)
    {
        if (callback)
            self.promptCallbackValue = callback;
        else
            [self.warnings addObject:@"setPromptCallback, the callback is nil, it is ignored"];
    }
}

- (NSInteger)getObservabilityLevel
{
    @synchronized (self) { return self.level; }
}

- (NSInteger)getTextPreviewLength
{
    @synchronized (self) { return self.previewLength; }
}

- (NSInteger)getParamValueLength
{
    @synchronized (self) { return self.paramLength; }
}

- (NSString *)getEnvironment
{
    @synchronized (self) { return self.environmentValue; }
}

- (NSString *)getSource
{
    @synchronized (self) { return self.sourceValue; }
}

- (NSArray<NSString *> *)getTags
{
    @synchronized (self) { return self.tagValues; }
}

- (NSArray<CountlyAIModelPrice *> *)getModelPrices
{
    @synchronized (self) { return self.prices.copy; }
}

- (CLYAIRunIDProvider)getRunIDProvider
{
    @synchronized (self) { return self.runIDProviderValue; }
}

- (CLYAIPromptCallback)getPromptCallback
{
    @synchronized (self) { return self.promptCallbackValue; }
}

- (NSArray<NSString *> *)getWarnings
{
    @synchronized (self) { return self.warnings.copy; }
}

@end
