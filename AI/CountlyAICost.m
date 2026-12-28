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

/// What so many tokens cost at a rate per 1,000,000 of them.
static NSNumber* CountlyAICostOf(double tokens, double rate)
{
    return @(tokens * rate / 1000000);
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
    // nil without an output count, which leaves the field out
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
        @"computer-use-preview": CountlyAIPrice(@3, @12, nil, nil, nil),
        @"gpt-3.5-turbo": CountlyAIPrice(@0.5, @1.5, nil, nil, nil),
        @"gpt-3.5-turbo-16k": CountlyAIPrice(@3, @4, nil, nil, nil),
        @"gpt-3.5-turbo-1106": CountlyAIPrice(@1, @2, nil, nil, nil),
        @"gpt-4": CountlyAIPrice(@30, @60, nil, nil, nil),
        @"gpt-4-0125-preview": CountlyAIPrice(@10, @30, nil, nil, nil),
        @"gpt-4-1106-preview": CountlyAIPrice(@10, @30, nil, nil, nil),
        @"gpt-4-turbo": CountlyAIPrice(@10, @30, nil, nil, nil),
        @"gpt-4.1": CountlyAIPrice(@2, @8, @0.5, nil, nil),
        @"gpt-4.1-mini": CountlyAIPrice(@0.4, @1.6, @0.1, nil, nil),
        @"gpt-4.1-nano": CountlyAIPrice(@0.1, @0.4, @0.025, nil, nil),
        @"gpt-4o": CountlyAIPrice(@2.5, @10, @1.25, nil, nil),
        @"gpt-4o-2024-05-13": CountlyAIPrice(@5, @15, nil, nil, nil),
        @"gpt-4o-audio-preview-2024-12-17": CountlyAIPrice(@2.5, @10, nil, nil, nil),
        @"gpt-4o-audio-preview-2025-06-03": CountlyAIPrice(@2.5, @10, nil, nil, nil),
        @"gpt-4o-mini": CountlyAIPrice(@0.15, @0.6, @0.075, nil, nil),
        @"gpt-4o-mini-audio-preview-2024-12-17": CountlyAIPrice(@0.15, @0.6, nil, nil, nil),
        @"gpt-5": CountlyAIPrice(@1.25, @10, @0.125, nil, nil),
        @"gpt-5-mini": CountlyAIPrice(@0.25, @2, @0.025, nil, nil),
        @"gpt-5-nano": CountlyAIPrice(@0.05, @0.4, @0.005, nil, nil),
        @"gpt-5-pro": CountlyAIPrice(@15, @120, nil, nil, nil),
        @"gpt-5.1": CountlyAIPrice(@1.25, @10, @0.125, nil, nil),
        @"gpt-5.1-codex-mini": CountlyAIPrice(@0.25, @2, @0.025, nil, nil),
        @"gpt-5.2": CountlyAIPrice(@1.75, @14, @0.175, nil, nil),
        @"gpt-5.2-pro": CountlyAIPrice(@21, @168, nil, nil, nil),
        @"gpt-5.3-chat-latest": CountlyAIPrice(@1.75, @14, @0.175, nil, nil),
        @"gpt-5.3-codex": CountlyAIPrice(@1.75, @14, @0.175, nil, nil),
        @"gpt-5.4": CountlyAIPrice(@2.5, @15, @0.25, nil, nil),
        @"gpt-5.4-mini": CountlyAIPrice(@0.75, @4.5, @0.075, nil, nil),
        @"gpt-5.4-nano": CountlyAIPrice(@0.2, @1.25, @0.02, nil, nil),
        @"gpt-5.4-pro": CountlyAIPrice(@30, @180, nil, nil, nil),
        @"gpt-5.5": CountlyAIPrice(@5, @30, @0.5, nil, nil),
        @"gpt-5.5-cyber": CountlyAIPrice(@12.5, @75, @1.25, nil, nil),
        @"gpt-5.5-pro": CountlyAIPrice(@30, @180, nil, nil, nil),
        @"gpt-5.6": CountlyAIPrice(@5, @30, @0.5, @6.25, nil),
        @"gpt-5.6-cyber": CountlyAIPrice(@12.5, @75, @1.25, @15.625, nil),
        @"gpt-5.6-luna": CountlyAIPrice(@0.2, @1.2, @0.02, @0.25, nil),
        @"gpt-5.6-sol": CountlyAIPrice(@5, @30, @0.5, @6.25, nil),
        @"gpt-5.6-terra": CountlyAIPrice(@2, @12, @0.2, @2.5, nil),
        @"gpt-6-astra": CountlyAIPrice(@10, @50, @1, @12.5, nil),
        @"gpt-6-astra-healthcare": CountlyAIPrice(@10, @50, @1, nil, nil),
        @"gpt-6-astra-law": CountlyAIPrice(@10, @50, @1, nil, nil),
        @"gpt-6-cyber": CountlyAIPrice(@20, @100, @2, @25, nil),
        @"gpt-6-luna": CountlyAIPrice(@0.1, @0.5, @0.01, @0.125, nil),
        @"gpt-6-luna-healthcare": CountlyAIPrice(@0.1, @0.5, @0.01, @0.125, nil),
        @"gpt-6-rosalind": CountlyAIPrice(@10, @50, @1, @12.5, nil),
        @"gpt-6-sol": CountlyAIPrice(@2, @10, @0.2, @2.5, nil),
        @"gpt-6.1-sol": CountlyAIPrice(@2, @10, @0.1, @2.5, nil),
        @"gpt-6.1-sol-healthcare": CountlyAIPrice(@2, @10, @0.1, nil, nil),
        @"gpt-6.1-terra": CountlyAIPrice(@1, @5, @0.05, @1.25, nil),
        @"gpt-6.1-terra-healthcare": CountlyAIPrice(@1, @5, @0.05, @1.25, nil),
        @"gpt-6.2-astra": CountlyAIPrice(@8, @40, @0.4, @10, nil),
        @"gpt-6.2-astra-healthcare": CountlyAIPrice(@8, @40, @0.4, @10, nil),
        @"gpt-6.2-astra-law": CountlyAIPrice(@8, @40, @0.4, @10, nil),
        @"gpt-6.2-cyber": CountlyAIPrice(@40, @200, @2, @50, nil),
        @"gpt-6.2-sol": CountlyAIPrice(@2, @10, @0.1, @2.5, nil),
        @"gpt-6.2-sol-healthcare": CountlyAIPrice(@2, @10, @0.1, @2.5, nil),
        @"gpt-6.3-astra": CountlyAIPrice(@8, @40, @0.4, @10, nil),
        @"gpt-6.3-astra-healthcare": CountlyAIPrice(@8, @40, @0.4, @10, nil),
        @"gpt-6.3-astra-law": CountlyAIPrice(@8, @40, @0.4, @10, nil),
        @"gpt-audio": CountlyAIPrice(@2.5, @10, nil, nil, nil),
        @"gpt-audio-1.5": CountlyAIPrice(@2.5, @10, nil, nil, nil),
        @"gpt-audio-mini": CountlyAIPrice(@0.6, @2.4, nil, nil, nil),
        @"gpt-rosalind-discovery": CountlyAIPrice(@5, @25, @0.5, nil, nil),
        @"gpt-rosalind-research": CountlyAIPrice(@5, @25, @0.5, nil, nil),
        @"o1": CountlyAIPrice(@15, @60, @7.5, nil, nil),
        @"o1-pro": CountlyAIPrice(@150, @600, nil, nil, nil),
        @"o3": CountlyAIPrice(@2, @8, @0.5, nil, nil),
        @"o3-deep-research": CountlyAIPrice(@10, @40, @2.5, nil, nil),
        @"o3-mini": CountlyAIPrice(@1.1, @4.4, @0.55, nil, nil),
        @"o3-pro": CountlyAIPrice(@20, @80, nil, nil, nil),
        @"o4-mini": CountlyAIPrice(@1.1, @4.4, @0.275, nil, nil),
        @"o4-mini-deep-research": CountlyAIPrice(@2, @8, @0.5, nil, nil),
        @"claude-3-7-sonnet-20250219": CountlyAIPrice(@3, @15, @0.3, @3.75, nil),
        @"claude-3-haiku-20240307": CountlyAIPrice(@0.25, @1.25, @0.03, @0.3, nil),
        @"claude-3-opus-20240229": CountlyAIPrice(@15, @75, @1.5, @18.75, nil),
        @"claude-fable-5": CountlyAIPrice(@10, @50, @1, @12.5, nil),
        @"claude-fable-5-1": CountlyAIPrice(@10, @50, @0.25, @12.5, nil),
        @"claude-fable-5-2": CountlyAIPrice(@8, @40, @0.2, @10, nil),
        @"claude-haiku-4-5": CountlyAIPrice(@1, @5, @0.1, @1.25, nil),
        @"claude-haiku-5-5": CountlyAIPrice(@0.1, @0.5, @0.01, @0.125, nil),
        @"claude-mythos-5": CountlyAIPrice(@10, @50, @1, @12.5, nil),
        @"claude-mythos-5-1": CountlyAIPrice(@10, @50, @0.25, @12.5, nil),
        @"claude-mythos-5-2": CountlyAIPrice(@8, @40, @0.2, @10, nil),
        @"claude-mythos-preview": CountlyAIPrice(@10, @50, @1, @12.5, nil),
        @"claude-opus-4-1": CountlyAIPrice(@15, @75, @1.5, @18.75, nil),
        @"claude-opus-4-5": CountlyAIPrice(@5, @25, @0.5, @6.25, nil),
        @"claude-opus-4-6": CountlyAIPrice(@5, @25, @0.5, @6.25, nil),
        @"claude-opus-4-7": CountlyAIPrice(@5, @25, @0.5, @6.25, nil),
        @"claude-opus-4-8": CountlyAIPrice(@5, @25, @0.5, @6.25, nil),
        @"claude-opus-4-20250514": CountlyAIPrice(@15, @75, @1.5, @18.75, nil),
        @"claude-opus-5": CountlyAIPrice(@5, @25, @0.5, @6.25, nil),
        @"claude-opus-5-5": CountlyAIPrice(@4, @20, @0.2, @5, nil),
        @"claude-opus-5-6": CountlyAIPrice(@4, @20, @0.2, @5, nil),
        @"claude-sonnet-4-5": CountlyAIPrice(@3, @15, @0.3, @3.75, nil),
        @"claude-sonnet-4-6": CountlyAIPrice(@3, @15, @0.3, @3.75, nil),
        @"claude-sonnet-4-20250514": CountlyAIPrice(@3, @15, @0.3, @3.75, nil),
        @"claude-sonnet-5": CountlyAIPrice(@2, @10, @0.2, @2.5, nil),
        @"claude-sonnet-5-5": CountlyAIPrice(@2, @10, @0.1, @2.5, nil),
        @"claude-sonnet-5-6": CountlyAIPrice(@2, @10, @0.1, @2.5, nil),
        @"deep-research-max-preview-04-2026": CountlyAIPrice(@2, @12, nil, nil, nil),
        @"deep-research-preview-04-2026": CountlyAIPrice(@2, @12, nil, nil, nil),
        @"deep-research-pro-preview-12-2025": CountlyAIPrice(@2, @12, nil, nil, nil),
        @"gemini-2.0-flash": CountlyAIPrice(@0.1, @0.4, @0.025, nil, nil),
        @"gemini-2.0-flash-lite": CountlyAIPrice(@0.075, @0.3, @0.01875, nil, nil),
        @"gemini-2.5-computer-use-preview-10-2025": CountlyAIPrice(@1.25, @10, nil, nil, nil),
        @"gemini-2.5-flash": CountlyAIPrice(@0.3, @2.5, @0.03, nil, @2.5),
        @"gemini-2.5-flash-lite": CountlyAIPrice(@0.1, @0.4, @0.01, nil, @0.4),
        @"gemini-2.5-pro": CountlyAIPrice(@1.25, @10, @0.125, nil, nil),
        @"gemini-3-flash-preview": CountlyAIPrice(@0.5, @3, @0.05, nil, @3),
        @"gemini-3-pro-preview": CountlyAIPrice(@2, @12, @0.2, nil, nil),
        @"gemini-3.1-flash-lite": CountlyAIPrice(@0.25, @1.5, @0.025, nil, @1.5),
        @"gemini-3.1-flash-lite-preview": CountlyAIPrice(@0.25, @1.5, @0.025, nil, @1.5),
        @"gemini-3.1-pro-preview": CountlyAIPrice(@2, @12, @0.2, nil, nil),
        @"gemini-3.5-flash": CountlyAIPrice(@1.5, @9, @0.15, nil, @9),
        @"gemini-3.5-flash-lite": CountlyAIPrice(@0.3, @2.5, @0.03, nil, @2.5),
        @"gemini-3.6-flash": CountlyAIPrice(@0.75, @3.75, @0.075, nil, @3.75),
        @"gemini-3.7-flash": CountlyAIPrice(@0.75, @3.75, @0.075, nil, @3.75),
        @"gemini-3.8-flash": CountlyAIPrice(@0.75, @3.75, @0.075, nil, @3.75),
        @"gemini-4-argon": CountlyAIPrice(@4, @20, @0.2, nil, @20),
        @"gemini-4-carbon": CountlyAIPrice(@4, @20, @0.2, nil, @20),
        @"gemini-4-hydrogen": CountlyAIPrice(@1.5, @7.5, @0.075, nil, @7.5),
        @"gemini-4-neon": CountlyAIPrice(@3, @15, @0.15, nil, @15),
        @"gemini-exp-1206": CountlyAIPrice(@0.3, @2.5, @0.03, nil, @2.5),
        @"gemini-helium": CountlyAIPrice(@1.5, @7.5, @0.075, nil, @7.5),
        @"gemini-omni-1.1-flash": CountlyAIPrice(@1.5, @9, nil, nil, @9),
        @"gemini-omni-1.2-flash": CountlyAIPrice(@1.5, @9, nil, nil, @9),
        @"gemini-omni-flash-preview": CountlyAIPrice(@1.5, @9, nil, nil, @9),
        @"gemini-robotics-er-2-preview": CountlyAIPrice(@1, @5, @0.1, nil, @5),
        @"gemini-robotics-er-2-streaming-preview": CountlyAIPrice(@1, @5, nil, nil, nil),
        @"command-a-03-2025": CountlyAIPrice(@2.5, @10, nil, nil, nil),
        @"command-r": CountlyAIPrice(@0.15, @0.6, nil, nil, nil),
        @"command-r7b-12-2024": CountlyAIPrice(@0.0375, @0.15, nil, nil, nil),
        @"command-r-plus": CountlyAIPrice(@2.5, @10, nil, nil, nil),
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
    if (usage.input == nil)
        return [CountlyAICostResult resultWithPriced:@"no_usage" parts:@{}];

    CountlyAIModelPrice* price = model ? [self priceOfModel:model overrides:overrides] : nil;
    if (!price)
        return [CountlyAICostResult resultWithPriced:@"unpriced_model" parts:@{}];

    double input = price.inputPerMillion.doubleValue;
    double cacheReadRate = price.cacheReadPerMillion != nil ? price.cacheReadPerMillion.doubleValue : input;
    double cacheWriteRate = price.cacheWritePerMillion != nil ? price.cacheWritePerMillion.doubleValue : input;
    double reasoningRate = price.reasoningPerMillion.doubleValue;
    // without a rate of its own reasoning costs the output rate; a rate of 0 is a rate
    double reasoning = price.reasoningPerMillion != nil ? [usage part:@"reasoning"] : 0;
    // the table has no audio or image rates, so those input tokens are billed at the text rate
    double textRateInput = usage.fresh + [usage part:@"input_audio"] + [usage part:@"input_image"];
    NSMutableDictionary<NSString *, NSNumber *>* parts = NSMutableDictionary.new;
    parts[@"cost_input"] = CountlyAICostOf(textRateInput, input);
    parts[@"cost_cache_read"] = CountlyAICostOf([usage part:@"cache_read"], cacheReadRate);
    parts[@"cost_cache_write"] = CountlyAICostOf([usage part:@"cache_write"], cacheWriteRate);
    if (usage.output != nil)
        parts[@"cost_output"] = CountlyAICostOf(usage.output.doubleValue - reasoning, price.outputPerMillion.doubleValue);
    parts[@"cost_reason"] = CountlyAICostOf(reasoning, reasoningRate);
    parts[@"cost_cache_saved"] = CountlyAICostOf([usage part:@"cache_read"], MAX(input - cacheReadRate, 0));
    parts[@"cost_total"] = @(parts[@"cost_input"].doubleValue + parts[@"cost_cache_read"].doubleValue + parts[@"cost_cache_write"].doubleValue + parts[@"cost_output"].doubleValue + parts[@"cost_reason"].doubleValue);
    for (NSNumber* part in parts.allValues)
    {
        if (!isfinite(part.doubleValue))
            return [CountlyAICostResult resultWithPriced:@"unpriced_model" parts:@{}];
    }

    double modality = [usage part:@"input_audio"] + [usage part:@"input_image"] + [usage part:@"output_audio"] + [usage part:@"output_image"];
    return [CountlyAICostResult resultWithPriced:modality > 0 ? @"priced_modality_approx" : @"priced" parts:parts];
}

@end
