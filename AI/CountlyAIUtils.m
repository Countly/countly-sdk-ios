// CountlyAIUtils.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyCommon.h"
#import "CountlyAIUtils.h"
#import <xlocale.h>

NSString* const kCountlyAIUnknown = @"unknown";
NSString* const kCountlyAINotReported = @"not_reported";
NSString* const kCountlyAITruncationMarker = @"\u2026";

static NSString* const kCountlyAINameComma = @"\uff0c";
/// What the log calls provider metadata when a limit cuts it.
static NSString* const kCountlyAIMetadata = @"AI provider metadata";

/// How deep a value or a JSON text may be nested, and how many digits a number in a JSON text may have.
/// Reading or writing more can exhaust the stack or block the app.
static const NSUInteger kCountlyAIJSONLevels = 100;
static const NSUInteger kCountlyAIJSONDigits = 100;

@implementation CountlyAICutText

- (instancetype)initWithText:(NSString *)text truncated:(BOOL)truncated
{
    if (self = [super init])
    {
        _text = [text copy];
        _truncated = truncated;
    }

    return self;
}

@end

@interface CountlyAIUsageSplit ()
@property (nonatomic) BOOL reported;
@property (nonatomic) BOOL clamped;
@property (nonatomic) NSNumber *input;
@property (nonatomic) NSNumber *output;
@property (nonatomic) double fresh;
@property (nonatomic) double outputText;
@property (nonatomic) NSMutableDictionary<NSString *, NSNumber *> *parts;
@end

@implementation CountlyAIUsageSplit

/// The input parts in the order they are cut from the input total.
+ (NSArray<NSString *> *)inputParts
{
    return @[@"cache_read", @"cache_write", @"input_audio", @"input_image"];
}

/// The output parts in the order they are cut from the output total.
+ (NSArray<NSString *> *)outputParts
{
    return @[@"reasoning", @"output_audio", @"output_image"];
}

- (instancetype)init
{
    if (self = [super init])
    {
        _parts = NSMutableDictionary.new;
    }

    return self;
}

- (double)part:(NSString *)name
{
    return self.parts[name].doubleValue;
}

- (NSDictionary<NSString *, NSNumber *> *)fields
{
    if (!self.reported)
        return @{};

    NSMutableDictionary<NSString *, NSNumber *>* fields = NSMutableDictionary.new;
    if (self.input != nil)
    {
        fields[@"usage_input"] = [CountlyAIUtils numberOfCount:self.input.doubleValue];
        fields[@"usage_input_fresh"] = [CountlyAIUtils numberOfCount:self.fresh];
    }
    if (self.output != nil)
    {
        fields[@"usage_output"] = [CountlyAIUtils numberOfCount:self.output.doubleValue];
        if (self.outputText != self.output.doubleValue)
            fields[@"usage_output_text"] = [CountlyAIUtils numberOfCount:self.outputText];
    }
    for (NSString* name in self.parts)
        fields[[@"usage_" stringByAppendingString:name]] = [CountlyAIUtils numberOfCount:self.parts[name].doubleValue];
    double total = self.input.doubleValue + self.output.doubleValue;
    if (isfinite(total))
        fields[@"usage_total"] = [CountlyAIUtils numberOfCount:total];
    return fields;
}

@end

@implementation CountlyAIUtils

/// The finish reasons of the providers and what each one means.
+ (NSDictionary<NSString *, NSString *> *)finishReasons
{
    static NSDictionary* reasons;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        reasons = @{
            @"stop": @"stop", @"end_turn": @"stop", @"stop_sequence": @"stop", @"complete": @"stop",
            @"length": @"length", @"max_tokens": @"length",
            @"tool_calls": @"tool_calls", @"tool_call": @"tool_calls", @"tool_use": @"tool_calls", @"function_call": @"tool_calls",
            @"content_filter": @"content_filter", @"safety": @"content_filter", @"recitation": @"content_filter",
            @"blocklist": @"content_filter", @"prohibited_content": @"content_filter", @"spii": @"content_filter",
            @"error": @"error", @"malformed_function_call": @"error",
        };
    });
    return reasons;
}

/// The vendors and the starts of their model names, in the order they are matched.
+ (NSArray<NSArray<NSString *> *> *)modelVendors
{
    return @[
        @[@"openai", @"gpt-", @"o1", @"o3", @"o4", @"chatgpt", @"davinci", @"babbage", @"text-embedding", @"text-davinci"],
        @[@"anthropic", @"claude"],
        @[@"google", @"gemini", @"palm", @"text-bison"],
        @[@"cohere", @"command", @"cohere", @"rerank"],
        @[@"mistral", @"mistral", @"mixtral", @"magistral", @"ministral", @"codestral"],
        @[@"meta", @"llama", @"meta-llama"],
        @[@"deepseek", @"deepseek"],
        @[@"xai", @"grok"],
        @[@"alibaba", @"qwen", @"qwq"],
    ];
}

/// The vendor and region prefixes a model ID can start with.
+ (NSSet<NSString *> *)modelIDPrefixes
{
    static NSSet* prefixes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        prefixes = [NSSet setWithArray:@[
            @"openai", @"azure", @"azure_ai", @"anthropic", @"bedrock", @"google", @"gemini", @"googleai", @"google_vertexai", @"vertex_ai", @"vertexai", @"models",
            @"cohere", @"mistral", @"mistralai", @"meta", @"deepseek", @"xai", @"alibaba", @"accounts", @"us", @"eu", @"apac", @"global",
        ]];
    });
    return prefixes;
}

/// The hosts of the model vendors' own APIs.
+ (NSSet<NSString *> *)vendorHosts
{
    static NSSet* hosts;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        hosts = [NSSet setWithArray:@[
            @"api.openai.com", @"api.anthropic.com", @"generativelanguage.googleapis.com", @"api.cohere.com", @"api.cohere.ai", @"api.mistral.ai", @"api.deepseek.com",
            @"api.x.ai", @"api.groq.com", @"api.perplexity.ai", @"api.voyageai.com", @"api.together.xyz", @"api.fireworks.ai",
        ]];
    });
    return hosts;
}

/// The text trimmed of white space and line breaks.
+ (NSString *)trimmed:(NSString *)text
{
    return [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

/// Whether the regular expression finds a match in the text.
+ (BOOL)text:(NSString *)text matches:(NSString *)pattern
{
    return [text rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound;
}

/// Whether the text ends with one of the suffixes.
+ (BOOL)text:(NSString *)text endsWithAny:(NSArray<NSString *> *)suffixes
{
    for (NSString* suffix in suffixes)
    {
        if ([text hasSuffix:suffix])
            return YES;
    }

    return NO;
}

+ (NSString *)normalizedFinishReason:(NSString *)raw rawReason:(NSString **)rawReason
{
    if (rawReason)
        *rawReason = nil;

    if (![raw isKindOfClass:NSString.class] || [self trimmed:raw].length == 0)
        return kCountlyAINotReported;

    NSString* key = [[self trimmed:raw] stringByReplacingOccurrencesOfString:@"-" withString:@"_"].lowercaseString;
    NSString* mapped = self.finishReasons[key];
    if (mapped)
        return mapped;

    if (rawReason)
        *rawReason = raw;
    return @"other";
}

+ (NSString *)normalizedProvider:(NSString *)provider
{
    if (![provider isKindOfClass:NSString.class])
        return nil;

    NSString* root = [[self trimmed:provider] componentsSeparatedByString:@"."].firstObject;
    root = [root componentsSeparatedByString:@"/"].firstObject.lowercaseString;
    return root.length ? root : nil;
}

+ (NSString *)normalizedModelKey:(NSString *)model
{
    NSString* key = [self trimmed:model].lowercaseString;
    while (YES)
    {
        if ([key hasPrefix:@"arn:"])
            key = [key componentsSeparatedByString:@"/"].lastObject;

        NSRange separator = [key rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"./"]];
        if (separator.location == NSNotFound || separator.location == 0 || ![self.modelIDPrefixes containsObject:[key substringToIndex:separator.location]])
            break;

        key = [key substringFromIndex:separator.location + 1];
    }

    key = [key stringByReplacingOccurrencesOfString:@"-v\\d+:\\d+$" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, key.length)];
    return [key stringByReplacingOccurrencesOfString:@":\\d+$" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, key.length)];
}

/// The vendor whose model names start like the name, or nil.
+ (NSString *)vendorOf:(NSString *)name
{
    for (NSArray<NSString *>* vendor in self.modelVendors)
    {
        for (NSUInteger i = 1; i < vendor.count; i++)
        {
            if ([name hasPrefix:vendor[i]])
                return vendor[0];
        }
    }

    return nil;
}

+ (NSString *)providerFromModel:(NSString *)model
{
    if (![model isKindOfClass:NSString.class] || [self trimmed:model].length == 0)
        return nil;

    NSString* name = [self normalizedModelKey:model];
    for (NSString* region in @[@"jp.", @"au.", @"in.", @"ca.", @"us-gov."])
    {
        if ([name hasPrefix:region])
        {
            name = [self normalizedModelKey:[name substringFromIndex:region.length]];
            break;
        }
    }

    NSString* lastPart = [[self trimmed:model].lowercaseString componentsSeparatedByString:@"/"].lastObject;
    return [self vendorOf:lastPart] ?: [self vendorOf:name];
}

/// The host of the authority of a URL in lower case, read the way a URL parser splits a URL. Sets broken to YES for an
/// authority with an unclosed IPv6 bracket.
+ (NSString *)authorityHostOf:(NSString *)url broken:(BOOL *)broken
{
    NSString* rest = url;
    NSRange colon = [url rangeOfString:@":"];
    if (colon.location != NSNotFound && colon.location > 0 && [self text:[url substringToIndex:colon.location] matches:@"^[A-Za-z][A-Za-z0-9+.\\-]*$"])
        rest = [url substringFromIndex:colon.location + 1];

    if (![rest hasPrefix:@"//"])
        return nil;

    rest = [rest substringFromIndex:2];
    NSRange end = [rest rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/?#"]];
    NSString* authority = end.location == NSNotFound ? rest : [rest substringToIndex:end.location];
    if (([authority rangeOfString:@"["].location != NSNotFound) != ([authority rangeOfString:@"]"].location != NSNotFound))
    {
        *broken = YES;
        return nil;
    }

    NSString* hostPort = [authority componentsSeparatedByString:@"@"].lastObject;
    NSString* host;
    if ([hostPort hasPrefix:@"["])
    {
        NSRange close = [hostPort rangeOfString:@"]"];
        host = close.location != NSNotFound ? [hostPort substringWithRange:NSMakeRange(1, close.location - 1)] : @"";
    }
    else
    {
        host = [hostPort componentsSeparatedByString:@":"].firstObject;
    }

    return host.length ? host.lowercaseString : nil;
}

/// The host of a base URL in lower case, also when the URL has no scheme, or nil when there is none or the URL is broken.
+ (NSString *)hostOf:(NSString *)baseURL
{
    NSString* raw = [self trimmed:baseURL];
    if (raw.length == 0)
        return nil;

    BOOL broken = NO;
    NSString* host = [self authorityHostOf:raw broken:&broken];
    if (!host && !broken)
    {
        NSUInteger start = 0;
        while (start < raw.length && [raw characterAtIndex:start] == '/')
            start++;
        host = [self authorityHostOf:[@"http://" stringByAppendingString:[raw substringFromIndex:start]] broken:&broken];
    }

    return broken ? nil : host;
}

/// Whether a host is a loopback, private network or link local address, or has a local name.
+ (BOOL)isLocalHost:(NSString *)host
{
    if ([host isEqualToString:@"localhost"] || [self text:host endsWithAny:@[@".localhost", @".local", @".internal"]])
        return YES;

    if ([@[@"0.0.0.0", @"::", @"::1", @"0:0:0:0:0:0:0:1"] containsObject:host])
        return YES;

    if ([self text:host matches:@"^\\d{1,3}\\.\\d{1,3}\\.\\d{1,3}\\.\\d{1,3}$"])
    {
        NSArray<NSString *>* parts = [host componentsSeparatedByString:@"."];
        NSInteger a = parts[0].integerValue;
        NSInteger b = parts[1].integerValue;
        return a == 127 || a == 10 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31) || (a == 169 && b == 254);
    }

    return [self text:host matches:@"^f[cd][0-9a-f]{2}:"] || [self text:host matches:@"^fe[89ab][0-9a-f]:"];
}

/// Whether a host is one of a model vendor's own API.
+ (BOOL)isVendorHost:(NSString *)host
{
    if ([self.vendorHosts containsObject:host])
        return YES;

    if ([host hasSuffix:@".amazonaws.com"])
        return [host hasPrefix:@"bedrock"] || [host rangeOfString:@".sagemaker."].location != NSNotFound;

    return [self text:host endsWithAny:@[@".openai.com", @".anthropic.com", @".googleapis.com", @".cohere.com", @".cohere.ai", @".mistral.ai", @".deepseek.com", @".x.ai", @".groq.com"]];
}

+ (NSString *)apiHostTypeOfBaseURL:(NSString *)baseURL host:(NSString **)host
{
    NSString* found = [baseURL isKindOfClass:NSString.class] ? [self hostOf:baseURL] : nil;
    if (host)
        *host = found;

    if (!found)
        return kCountlyAIUnknown;

    if ([self isLocalHost:found])
        return @"local_infra";

    if ([self text:found endsWithAny:@[@".openai.azure.com", @".cognitiveservices.azure.com", @".services.ai.azure.com"]])
        return @"azure_openai";

    return [self isVendorHost:found] ? @"vendor_direct" : @"gateway";
}

/// The index in UTF-16 units after the first count code points of the text.
+ (NSUInteger)indexAfterCodePoints:(NSUInteger)count inText:(NSString *)text
{
    NSUInteger index = 0;
    NSUInteger seen = 0;
    NSUInteger length = text.length;
    while (index < length && seen < count)
    {
        unichar unit = [text characterAtIndex:index];
        BOOL pair = CFStringIsSurrogateHighCharacter(unit) && index + 1 < length && CFStringIsSurrogateLowCharacter([text characterAtIndex:index + 1]);
        index += pair ? 2 : 1;
        seen++;
    }

    return index;
}

+ (NSUInteger)lengthOfText:(NSString *)text
{
    NSUInteger count = 0;
    NSUInteger length = text.length;
    for (NSUInteger index = 0; index < length; index++)
    {
        if (!CFStringIsSurrogateLowCharacter([text characterAtIndex:index]) || index == 0 || !CFStringIsSurrogateHighCharacter([text characterAtIndex:index - 1]))
            count++;
    }

    return count;
}

+ (CountlyAICutText *)cutText:(NSString *)text cap:(NSInteger)cap
{
    if (cap >= 0 && [self lengthOfText:text] <= (NSUInteger)cap)
        return [CountlyAICutText.alloc initWithText:text truncated:NO];

    if (cap <= 1)
        return [CountlyAICutText.alloc initWithText:cap == 1 ? kCountlyAITruncationMarker : @"" truncated:YES];

    NSString* kept = [text substringToIndex:[self indexAfterCodePoints:(NSUInteger)cap - 1 inText:text]];
    return [CountlyAICutText.alloc initWithText:[kept stringByAppendingString:kCountlyAITruncationMarker] truncated:YES];
}

/// Whether a JSON text in UTF-8 is nested at most 100 levels deep and holds no number of more than 100 digits.
+ (BOOL)isWithinJSONLimits:(NSData *)json
{
    const char* bytes = json.bytes;
    NSUInteger length = json.length;
    NSUInteger levels = 0;
    NSUInteger digits = 0;
    BOOL inString = NO;
    for (NSUInteger index = 0; index < length; index++)
    {
        char byte = bytes[index];
        if (inString)
        {
            if (byte == '\\')
                index++;
            else if (byte == '"')
                inString = NO;
        }
        else if (byte >= '0' && byte <= '9')
        {
            if (++digits > kCountlyAIJSONDigits)
                return NO;
        }
        else if (byte != '.' && byte != 'e' && byte != 'E' && byte != '+' && byte != '-')
        {
            digits = 0;
            if (byte == '"')
                inString = YES;
            else if ((byte == '[' || byte == '{') && ++levels > kCountlyAIJSONLevels)
                return NO;
            else if ((byte == ']' || byte == '}') && levels > 0)
                levels--;
        }
    }

    return YES;
}

/// Whether the whole text is one JSON object or array, nested at most 100 levels deep and without a number of more than 100 digits.
+ (BOOL)isJSONContainer:(NSString *)text
{
    if (![text hasPrefix:@"{"] && ![text hasPrefix:@"["])
        return NO;

    NSData* data = [text cly_dataUTF8];
    id parsed = [self isWithinJSONLimits:data] ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [parsed isKindOfClass:NSDictionary.class] || [parsed isKindOfClass:NSArray.class];
}

+ (CountlyAICutText *)previewOf:(NSString *)value cap:(NSInteger)cap
{
    if (![value isKindOfClass:NSString.class] || value.length == 0)
        return nil;

    NSString* trimmed = [self trimmed:value];
    return [self cutText:[self isJSONContainer:trimmed] ? trimmed : value cap:cap];
}

+ (BOOL)isNumber:(id)value
{
    return [value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID() && isfinite([value doubleValue]);
}

+ (BOOL)isJSONValue:(id)value
{
    return [self frozenJSONValueOf:value] != nil;
}

+ (id)frozenJSONValueOf:(id)value
{
    return [self frozenJSONValueOf:value levels:kCountlyAIJSONLevels];
}

/// An immutable copy of a JSON value that is nested at most so many levels deep, or nil for any other value.
+ (id)frozenJSONValueOf:(id)value levels:(NSUInteger)levels
{
    if ([value isKindOfClass:NSString.class])
        return [[value cly_withoutHalfCharacters] copy];

    if ([value isKindOfClass:NSNull.class])
        return value;

    if ([value isKindOfClass:NSNumber.class])
        return isfinite([value doubleValue]) ? value : nil;

    if (levels == 0)
        return nil;

    if ([value isKindOfClass:NSArray.class])
    {
        NSMutableArray* items = NSMutableArray.new;
        for (id item in [value copy])
        {
            id frozen = [self frozenJSONValueOf:item levels:levels - 1];
            if (!frozen)
                return nil;

            [items addObject:frozen];
        }
        return items.copy;
    }

    if ([value isKindOfClass:NSDictionary.class])
    {
        NSMutableDictionary* fields = NSMutableDictionary.new;
        NSDictionary* given = [value copy];
        for (id key in given)
        {
            id frozen = [key isKindOfClass:NSString.class] ? [self frozenJSONValueOf:given[key] levels:levels - 1] : nil;
            if (!frozen)
                return nil;

            fields[[key cly_withoutHalfCharacters]] = frozen;
        }
        return fields.copy;
    }

    return nil;
}

+ (NSMutableDictionary<NSString *, id> *)entriesOf:(NSDictionary<NSString *, id> *)entries places:(NSUInteger *)places
{
    NSMutableDictionary<NSString *, id>* kept = NSMutableDictionary.new;
    for (NSString* name in [entries.allKeys sortedArrayUsingSelector:@selector(compare:)])
    {
        id value = entries[name];
        BOOL isDictionary = [value isKindOfClass:NSDictionary.class];
        NSUInteger needed = isDictionary ? 1 : [self countOfValuesIn:value];
        if (needed > *places)
            continue;

        *places -= needed;
        kept[[name cly_truncatedKey:kCountlyAIMetadata]] = isDictionary ? [self entriesOf:value places:places] : [self cutTextsIn:value];
    }

    return kept;
}

+ (NSUInteger)countOfValuesIn:(id)value
{
    NSUInteger count = 1;
    if ([value isKindOfClass:NSDictionary.class])
        value = [value allValues];
    if ([value isKindOfClass:NSArray.class])
        for (id item in value)
            count += [self countOfValuesIn:item];

    return count;
}

/// The JSON value with its texts and names, nested ones included, cut to the limits of a segmentation.
+ (id)cutTextsIn:(id)value
{
    if ([value isKindOfClass:NSString.class])
        return [value cly_truncatedValue:kCountlyAIMetadata];

    if ([value isKindOfClass:NSArray.class])
    {
        NSMutableArray* items = NSMutableArray.new;
        for (id item in value)
            [items addObject:[self cutTextsIn:item]];

        return items;
    }

    if ([value isKindOfClass:NSDictionary.class])
    {
        NSMutableDictionary* fields = NSMutableDictionary.new;
        for (NSString* name in value)
            fields[[name cly_truncatedKey:kCountlyAIMetadata]] = [self cutTextsIn:value[name]];

        return fields;
    }

    return value;
}

/// The number as the decimal number with the fewest digits that read back as the same number.
+ (NSNumber *)shortestNumberOf:(NSNumber *)number
{
    double value = number.doubleValue;
    // a decimal number holds no exponent below -128
    if (value == floor(value) || fabs(value) < 1e-100 || [number isKindOfClass:NSDecimalNumber.class])
        return number;

    BOOL isFloat = strcmp(number.objCType, @encode(float)) == 0;
    char text[32];
    for (int digits = 1; digits <= 17; digits++)
    {
        // a nil locale is the C one, so the text has a decimal point whatever locale the app sets
        snprintf_l(text, sizeof(text), NULL, "%.*g", digits, value);
        if (isFloat ? strtof_l(text, NULL, NULL) == number.floatValue : strtod_l(text, NULL, NULL) == value)
            break;
    }

    return [NSDecimalNumber decimalNumberWithString:@(text) locale:[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]];
}

/// The JSON value with its shortest numbers, nested ones too: JSON text gets 17 digits otherwise, 19.989999999999998 for 19.99.
+ (id)shortestNumbersIn:(id)value
{
    if ([value isKindOfClass:NSNumber.class])
        return [self shortestNumberOf:value];

    if ([value isKindOfClass:NSArray.class])
    {
        NSMutableArray* items = NSMutableArray.new;
        for (id item in value)
            [items addObject:[self shortestNumbersIn:item]];
        return items;
    }

    if ([value isKindOfClass:NSDictionary.class])
    {
        NSMutableDictionary* fields = NSMutableDictionary.new;
        for (id key in value)
            fields[key] = [self shortestNumbersIn:value[key]];
        return fields;
    }

    return value;
}

+ (NSString *)paramTextOf:(id)value
{
    if ([value isKindOfClass:NSString.class])
        return value;

    if (!value || [value isKindOfClass:NSNull.class])
        return @"null";

    id frozen = [self frozenJSONValueOf:value];
    if (!frozen)
        return nil;

    // sorted keys give every SDK run the same text for the same dictionary, whose order Foundation does not keep
    NSJSONWritingOptions options = NSJSONWritingFragmentsAllowed | NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes;
    NSData* data = [NSJSONSerialization dataWithJSONObject:[self shortestNumbersIn:frozen] options:options error:nil];
    return data ? [NSString.alloc initWithData:data encoding:NSUTF8StringEncoding] : nil;
}

+ (NSString *)joinNames:(NSArray<NSString *> *)names
{
    NSMutableArray<NSString *>* safe = NSMutableArray.new;
    for (NSString* name in names)
        [safe addObject:[name stringByReplacingOccurrencesOfString:@"," withString:kCountlyAINameComma]];

    return [safe componentsJoinedByString:@","];
}

/// A reported token count as a number, or -1 when it is not a finite number of at least 0.
+ (double)countOf:(id)value
{
    return [self isNumber:value] && [value doubleValue] >= 0 ? [value doubleValue] : -1;
}

/// Cuts each reported part to what the earlier parts left of the total, and returns what is left; adds the reported
/// counts before the cut to claimed.
+ (double)take:(double)total names:(NSArray<NSString *> *)names usage:(CountlyAIUsage *)usage into:(CountlyAIUsageSplit *)split claimed:(double *)claimed
{
    double left = total;
    for (NSString* name in names)
    {
        double value = [self countOf:[usage valueForKey:[self propertyOfPart:name]]];
        if (value < 0)
            continue;

        *claimed += value;
        double part = MIN(value, left);
        split.parts[name] = @(part);
        left -= part;
    }

    return left;
}

/// The property of CountlyAIUsage that holds a part.
+ (NSString *)propertyOfPart:(NSString *)name
{
    static NSDictionary* properties;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        properties = @{@"cache_read": @"cacheRead", @"cache_write": @"cacheWrite", @"input_audio": @"inputAudio", @"input_image": @"inputImage", @"reasoning": @"reasoning", @"output_audio": @"outputAudio", @"output_image": @"outputImage"};
    });
    return properties[name];
}

+ (CountlyAIUsageSplit *)splitUsage:(CountlyAIUsage *)usage
{
    CountlyAIUsageSplit* split = CountlyAIUsageSplit.new;
    double input = usage ? [self countOf:usage.input] : -1;
    double output = usage ? [self countOf:usage.output] : -1;
    if (input < 0 && output < 0)
        return split;

    split.reported = YES;
    if (input >= 0)
    {
        double claimed = 0;
        split.input = @(input);
        split.fresh = [self take:input names:CountlyAIUsageSplit.inputParts usage:usage into:split claimed:&claimed];
        split.clamped = claimed > input;
    }
    if (output >= 0)
    {
        double claimed = 0;
        split.output = @(output);
        split.outputText = [self take:output names:CountlyAIUsageSplit.outputParts usage:usage into:split claimed:&claimed];
        split.clamped = split.clamped || claimed > output;
    }
    return split;
}

+ (NSNumber *)numberOfCount:(double)value
{
    if (value == floor(value) && fabs(value) < 9007199254740992.0)
        return @((long long)value);

    return @(value);
}

@end
