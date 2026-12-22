// CountlyAICost.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyAICost.h"
#import "CountlyAIInternal.h"

/// A price of the table: the input and output rates, and the cache and reasoning rates where the model has them.
static CountlyAIModelPrice* CountlyAIPrice(NSNumber* input, NSNumber* output, NSNumber* cacheRead, NSNumber* cacheWrite, NSNumber* reasoning)
{
    CountlyAIModelPrice* price = CountlyAIModelPrice.new;
    price.inputPerMillion = input;
    price.outputPerMillion = output;
    price.cacheReadPerMillion = cacheRead;
    price.cacheWritePerMillion = cacheWrite;
    price.reasoningPerMillion = reasoning;
    return price;
}

@interface CountlyAICostResult ()
@property (nonatomic, copy) NSString *priced;
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *parts;
@end

@implementation CountlyAICostResult

/// Creates a cost result.
+ (instancetype)resultWithPriced:(NSString *)priced parts:(NSDictionary<NSString *, NSNumber *> *)parts
{
    CountlyAICostResult* result = CountlyAICostResult.new;
    result.priced = priced;
    result.parts = parts;
    return result;
}

- (NSDictionary<NSString *, NSNumber *> *)fields
{
    if (![self.priced isEqualToString:@"priced"] && ![self.priced isEqualToString:@"priced_modality_approx"])
        return @{};

    NSMutableDictionary<NSString *, NSNumber *>* fields = NSMutableDictionary.new;
    fields[@"cost_input"] = self.parts[@"cost_input"];
    fields[@"cost_output"] = self.parts[@"cost_output"];
    for (NSString* name in @[@"cost_cache_read", @"cost_cache_write", @"cost_reason", @"cost_cache_saved"])
    {
        if (self.parts[name].doubleValue > 0)
            fields[name] = self.parts[name];
    }
    fields[@"cost_total"] = self.parts[@"cost_total"];
    return fields;
}

@end

@implementation CountlyAICost

+ (NSDictionary<NSString *, CountlyAIModelPrice *> *)prices
{
    static NSDictionary* prices;
    static dispatch_once_t once;
    // US dollars per 1,000,000 tokens, from the LiteLLM model price list, the same table as the other Countly SDKs.
    dispatch_once(&once, ^{
        prices = @{
        @"gpt-4o": CountlyAIPrice(@2.5, @10, @1.25, nil, nil),
        @"gpt-4o-mini": CountlyAIPrice(@0.15, @0.6, @0.075, nil, nil),
        @"gpt-4.1": CountlyAIPrice(@2, @8, @0.5, nil, nil),
        @"gpt-4.1-mini": CountlyAIPrice(@0.4, @1.6, @0.1, nil, nil),
        @"gpt-4.1-nano": CountlyAIPrice(@0.1, @0.4, @0.025, nil, nil),
        @"gpt-4-turbo": CountlyAIPrice(@10, @30, nil, nil, nil),
        @"gpt-5": CountlyAIPrice(@1.25, @10, @0.125, nil, nil),
        @"gpt-5-mini": CountlyAIPrice(@0.25, @2, @0.025, nil, nil),
        @"gpt-5-nano": CountlyAIPrice(@0.05, @0.4, @0.005, nil, nil),
        @"gpt-5-pro": CountlyAIPrice(@15, @120, nil, nil, nil),
        @"gpt-5.1": CountlyAIPrice(@1.25, @10, @0.125, nil, nil),
        @"gpt-5.2": CountlyAIPrice(@1.75, @14, @0.175, nil, nil),
        @"gpt-5.2-pro": CountlyAIPrice(@21, @168, nil, nil, nil),
        @"gpt-5.4": CountlyAIPrice(@2.5, @15, @0.25, nil, nil),
        @"gpt-5.4-mini": CountlyAIPrice(@0.75, @4.5, @0.075, nil, nil),
        @"gpt-5.4-nano": CountlyAIPrice(@0.2, @1.25, @0.02, nil, nil),
        @"gpt-5.4-pro": CountlyAIPrice(@30, @180, @3, nil, nil),
        @"gpt-5.5": CountlyAIPrice(@5, @30, @0.5, nil, nil),
        @"gpt-5.5-pro": CountlyAIPrice(@30, @180, @3, nil, nil),
        @"o1": CountlyAIPrice(@15, @60, @7.5, nil, nil),
        @"o3": CountlyAIPrice(@2, @8, @0.5, nil, nil),
        @"o3-mini": CountlyAIPrice(@1.1, @4.4, @0.55, nil, nil),
        @"o3-pro": CountlyAIPrice(@20, @80, nil, nil, nil),
        @"o4-mini": CountlyAIPrice(@1.1, @4.4, @0.275, nil, nil),
        @"claude-3-haiku-20240307": CountlyAIPrice(@0.25, @1.25, @0.03, @0.3, nil),
        @"claude-3-opus-20240229": CountlyAIPrice(@15, @75, @1.5, @18.75, nil),
        @"claude-3-7-sonnet-20250219": CountlyAIPrice(@3, @15, @0.3, @3.75, nil),
        @"claude-sonnet-4-20250514": CountlyAIPrice(@3, @15, @0.3, @3.75, nil),
        @"claude-opus-4-20250514": CountlyAIPrice(@15, @75, @1.5, @18.75, nil),
        @"claude-opus-4-1": CountlyAIPrice(@15, @75, @1.5, @18.75, nil),
        @"claude-sonnet-4-5": CountlyAIPrice(@3, @15, @0.3, @3.75, nil),
        @"claude-haiku-4-5": CountlyAIPrice(@1, @5, @0.1, @1.25, nil),
        @"gemini-2.0-flash": CountlyAIPrice(@0.1, @0.4, @0.025, nil, nil),
        @"gemini-2.0-flash-lite": CountlyAIPrice(@0.075, @0.3, @0.01875, nil, nil),
        @"gemini-2.5-pro": CountlyAIPrice(@1.25, @10, @0.125, nil, nil),
        @"gemini-2.5-flash": CountlyAIPrice(@0.3, @2.5, @0.03, nil, @2.5),
        @"gemini-2.5-flash-lite": CountlyAIPrice(@0.1, @0.4, @0.01, nil, @0.4),
        @"gemini-3-flash-preview": CountlyAIPrice(@0.5, @3, @0.05, nil, @3),
        @"gemini-3-pro-preview": CountlyAIPrice(@2, @12, @0.2, nil, nil),
        @"gemini-3.1-flash-lite": CountlyAIPrice(@0.25, @1.5, @0.025, nil, @1.5),
        @"gemini-3.1-flash-lite-preview": CountlyAIPrice(@0.25, @1.5, @0.025, nil, @1.5),
        @"gemini-3.1-pro-preview": CountlyAIPrice(@2, @12, @0.2, nil, nil),
        @"gemini-3.5-flash": CountlyAIPrice(@1.5, @9, @0.15, nil, @9),
        @"command-r-plus": CountlyAIPrice(@2.5, @10, nil, nil, nil),
        @"command-r": CountlyAIPrice(@0.15, @0.6, nil, nil, nil),
        @"command-r7b-12-2024": CountlyAIPrice(@0.0375, @0.15, nil, nil, nil),
        @"command-a-03-2025": CountlyAIPrice(@2.5, @10, nil, nil, nil),
        };
    });
    return prices;
}

/// A price with the rates of the patch that are set over the rates of the base, which is free when there is none.
+ (CountlyAIModelPrice *)merge:(CountlyAIModelPrice *)base patch:(CountlyAIModelPrice *)patch
{
    CountlyAIModelPrice* price = CountlyAIPrice(base ? base.inputPerMillion : @0, base ? base.outputPerMillion : @0, base.cacheReadPerMillion, base.cacheWritePerMillion, base.reasoningPerMillion);
    if (patch.inputPerMillion != nil)
        price.inputPerMillion = patch.inputPerMillion;
    if (patch.outputPerMillion != nil)
        price.outputPerMillion = patch.outputPerMillion;
    if (patch.cacheReadPerMillion != nil)
        price.cacheReadPerMillion = patch.cacheReadPerMillion;
    if (patch.cacheWritePerMillion != nil)
        price.cacheWritePerMillion = patch.cacheWritePerMillion;
    if (patch.reasoningPerMillion != nil)
        price.reasoningPerMillion = patch.reasoningPerMillion;
    return price;
}

/// Whether the text that follows a name of the table is one or more versions or variants that cost the same as the model.
/// One or two digits alone are no version but the next model: claude-opus-5-7 is not claude-opus-5.
+ (BOOL)isVersion:(NSString *)rest
{
    static NSRegularExpression* version;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // each text can be read in only one way, or a long name that is no version is searched forever: 2024-08-06 is read as 2024 and 08-06
        NSString* pattern = @"(?:[-@](?:\\d\\d-\\d{4}|\\d\\d-\\d\\d|\\d{3,8}|v\\d+(?:[.:]\\d+)*|preview|exp|latest|codex|max|chat|search|api|audio|customtools))+\\z";
        version = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    });
    return [version firstMatchInString:rest options:NSMatchingAnchored range:NSMakeRange(0, rest.length)] != nil;
}

/// The name of the table for a normalized model name: the longest one that nothing but a version follows, or nil.
+ (NSString *)tableNameOf:(NSString *)name
{
    NSDictionary<NSString *, CountlyAIModelPrice *>* table = self.prices;
    if (table[name])
        return name;

    NSString* found = nil;
    for (NSString* key in table)
    {
        if (key.length > found.length && [name hasPrefix:key] && [self isVersion:[name substringFromIndex:key.length]])
            found = key;
    }

    return found;
}

+ (CountlyAIModelPrice *)priceOfModel:(NSString *)model overrides:(NSArray<CountlyAIModelPrice *> *)overrides
{
    NSString* name = [CountlyAIUtils normalizedModelKey:model];
    NSString* tableName = [self tableNameOf:name];
    CountlyAIModelPrice* own = nil;
    NSUInteger longest = 0;
    NSUInteger longestTyped = 0;
    for (CountlyAIModelPrice* price in overrides)
    {
        NSString* key = [CountlyAIUtils normalizedModelKey:price.model];
        NSUInteger length = [name hasPrefix:key] ? key.length : 0;
        NSUInteger typed = [model hasPrefix:price.model] ? price.model.length : 0;
        if (length > longest || (length == longest && typed > longestTyped))
        {
            own = price;
            longest = length;
            longestTyped = typed;
        }
    }

    if (!own || tableName.length > longest)
        return tableName ? self.prices[tableName] : nil;

    NSString* base = [self tableNameOf:[CountlyAIUtils normalizedModelKey:own.model]] ?: tableName;
    return [self merge:base ? self.prices[base] : nil patch:own];
}

+ (CountlyAICostResult *)costOfModel:(NSString *)model usage:(CountlyAIUsageSplit *)usage overrides:(NSArray<CountlyAIModelPrice *> *)overrides
{
    if (!usage.reported)
        return [CountlyAICostResult resultWithPriced:@"no_usage" parts:@{}];

    CountlyAIModelPrice* price = model ? [self priceOfModel:model overrides:overrides] : nil;
    if (!price)
        return [CountlyAICostResult resultWithPriced:@"unpriced_model" parts:@{}];

    double input = price.inputPerMillion.doubleValue;
    double cacheReadRate = price.cacheReadPerMillion != nil ? price.cacheReadPerMillion.doubleValue : input;
    double cacheWriteRate = price.cacheWritePerMillion != nil ? price.cacheWritePerMillion.doubleValue : input;
    double reasoningRate = price.reasoningPerMillion.doubleValue;
    double reasoning = reasoningRate ? [usage part:@"reasoning"] : 0;
    // the table has no audio or image rates, so those input tokens are billed at the text rate
    double textRateInput = usage.fresh + [usage part:@"input_audio"] + [usage part:@"input_image"];
    double perToken = 1000000;
    NSMutableDictionary<NSString *, NSNumber *>* parts = NSMutableDictionary.new;
    parts[@"cost_input"] = @(textRateInput * input / perToken);
    parts[@"cost_cache_read"] = @([usage part:@"cache_read"] * cacheReadRate / perToken);
    parts[@"cost_cache_write"] = @([usage part:@"cache_write"] * cacheWriteRate / perToken);
    parts[@"cost_output"] = @(MAX(usage.output - reasoning, 0) * price.outputPerMillion.doubleValue / perToken);
    parts[@"cost_reason"] = @(reasoning * reasoningRate / perToken);
    parts[@"cost_cache_saved"] = @([usage part:@"cache_read"] * MAX(input - cacheReadRate, 0) / perToken);
    parts[@"cost_total"] = @(parts[@"cost_input"].doubleValue + parts[@"cost_cache_read"].doubleValue + parts[@"cost_cache_write"].doubleValue + parts[@"cost_output"].doubleValue + parts[@"cost_reason"].doubleValue);
    double modality = [usage part:@"input_audio"] + [usage part:@"input_image"] + [usage part:@"output_audio"] + [usage part:@"output_image"];
    return [CountlyAICostResult resultWithPriced:modality > 0 ? @"priced_modality_approx" : @"priced" parts:parts];
}

@end
