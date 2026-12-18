// CountlyOtelEncoding.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelInternal.h"
#import "CountlyOtelEncoding.h"

NSString* const kCountlyOtelName = @"countly-otel-ios";

const NSUInteger kCountlyOtelNameLimit = 1024;
const NSUInteger kCountlyOtelLongTextLimit = 64 * 1024;

/// Deepest nesting of arrays and dictionaries in an attribute value, and most entries of one.
static const NSUInteger kCountlyOtelMaxValueDepth = 5;
static const NSUInteger kCountlyOtelMaxValueEntries = 128;

/// How much longer the export delays are in Low Power Mode.
static const NSTimeInterval kCountlyOtelLowPowerFactor = 4;

static NSString* const kCountlyOtelRedacted = @"REDACTED";

uint64_t CLYOtelNow(void)
{
    return clock_gettime_nsec_np(CLOCK_REALTIME);
}

uint64_t CLYOtelMonotonicNow(void)
{
    return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
}

NSTimeInterval CLYOtelExportDelay(NSUInteger milliseconds)
{
    NSTimeInterval delay = milliseconds / 1000.0;
    return NSProcessInfo.processInfo.isLowPowerModeEnabled ? delay * kCountlyOtelLowPowerFactor : delay;
}

/// Replaces every half of a surrogate pair that stands alone, which no encoding can carry: one would make JSON refuse the whole request.
static NSString* CLYOtelReplaceHalfCharacters(NSString* string)
{
    NSMutableString* result = nil;
    NSUInteger length = string.length;
    CFStringInlineBuffer buffer;
    CFStringInitInlineBuffer((__bridge CFStringRef)string, &buffer, CFRangeMake(0, (CFIndex)length));
    for (NSUInteger index = 0; index < length; index++)
    {
        UniChar character = CFStringGetCharacterFromInlineBuffer(&buffer, (CFIndex)index);
        if (!CFStringIsSurrogateHighCharacter(character) && !CFStringIsSurrogateLowCharacter(character))
            continue;

        UniChar next = index + 1 < length ? CFStringGetCharacterFromInlineBuffer(&buffer, (CFIndex)index + 1) : 0;
        if (CFStringIsSurrogateHighCharacter(character) && CFStringIsSurrogateLowCharacter(next))
        {
            index++;
            continue;
        }

        result = result ?: string.mutableCopy;
        [result replaceCharactersInRange:NSMakeRange(index, 1) withString:@"\uFFFD"];
    }

    return result.copy ?: string.copy;
}

NSString* CLYOtelCleanString(NSString* string, NSUInteger limit)
{
    NSString* result = string;
    if (result.length > limit)
        result = [result substringToIndex:[result rangeOfComposedCharacterSequenceAtIndex:limit].location];

    return CLYOtelReplaceHalfCharacters(result);
}

NSString* CLYOtelNanoString(uint64_t nanoseconds)
{
    return [NSString stringWithFormat:@"%llu", nanoseconds];
}

uint64_t CLYOtelNanosFromMillis(long long milliseconds)
{
    if (milliseconds <= 0)
        return 0;

    return MIN((uint64_t)milliseconds, INT64_MAX / NSEC_PER_MSEC) * NSEC_PER_MSEC;
}

NSString* CLYOtelRandomID(NSUInteger byteCount)
{
    uint8_t bytes[16];
    byteCount = MIN(byteCount, sizeof(bytes));
    BOOL isZero = YES;
    while (isZero)
    {
        arc4random_buf(bytes, byteCount);
        for (NSUInteger i = 0; i < byteCount; i++)
            isZero = isZero && bytes[i] == 0;
    }

    char digits[2 * sizeof(bytes) + 1];
    for (NSUInteger i = 0; i < byteCount; i++)
        snprintf(digits + 2 * i, 3, "%02x", bytes[i]);

    return @(digits);
}

NSString* CLYOtelValidID(NSString* ID, NSUInteger digitCount)
{
    if (![ID isKindOfClass:NSString.class] || ID.length != digitCount)
        return nil;

    NSString* lowercase = ID.lowercaseString;
    NSCharacterSet* others = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"].invertedSet;
    NSCharacterSet* nonZero = [NSCharacterSet characterSetWithCharactersInString:@"123456789abcdef"];
    if ([lowercase rangeOfCharacterFromSet:others].location != NSNotFound || [lowercase rangeOfCharacterFromSet:nonZero].location == NSNotFound)
        return nil;

    return lowercase;
}

/// Encodes a value that sits in the given number of arrays and dictionaries.
static NSDictionary* CLYOtelNestedAnyValue(id value, NSUInteger limit, NSUInteger depth)
{
    if ([value isKindOfClass:NSString.class])
        return @{@"stringValue": CLYOtelCleanString(value, limit)};

    if ([value isKindOfClass:NSNumber.class])
    {
        NSNumber* number = value;
        if (CFGetTypeID((__bridge CFTypeRef)number) == CFBooleanGetTypeID())
            return @{@"boolValue": number};

        BOOL isInteger = !CFNumberIsFloatType((__bridge CFNumberRef)number) && ![number isKindOfClass:NSDecimalNumber.class];
        // an unsigned number beyond the range of a signed one would turn negative
        if (isInteger && [number compare:@(LLONG_MAX)] != NSOrderedDescending)
            return @{@"intValue": [NSString stringWithFormat:@"%lld", number.longLongValue]};

        return isfinite(number.doubleValue) ? @{@"doubleValue": @(number.doubleValue)} : nil;
    }

    if (depth >= kCountlyOtelMaxValueDepth)
        return nil;

    if ([value isKindOfClass:NSArray.class])
    {
        NSMutableArray* values = NSMutableArray.new;
        for (id element in [value copy])
        {
            NSDictionary* encoded = CLYOtelNestedAnyValue(element, limit, depth + 1);
            if (encoded)
                [values addObject:encoded];
            if (values.count >= kCountlyOtelMaxValueEntries)
                break;
        }
        return @{@"arrayValue": @{@"values": values}};
    }

    if ([value isKindOfClass:NSDictionary.class])
    {
        NSMutableArray* values = NSMutableArray.new;
        [[value copy] enumerateKeysAndObjectsUsingBlock:^(id key, id element, BOOL* stop)
        {
            NSDictionary* encoded = [key isKindOfClass:NSString.class] ? CLYOtelNestedAnyValue(element, limit, depth + 1) : nil;
            if (encoded)
                [values addObject:@{@"key": CLYOtelCleanString(key, kCountlyOtelNameLimit), @"value": encoded}];
            *stop = values.count >= kCountlyOtelMaxValueEntries;
        }];
        return @{@"kvlistValue": @{@"values": values}};
    }

    return nil;
}

NSDictionary* CLYOtelAnyValue(id value, NSUInteger limit)
{
    return CLYOtelNestedAnyValue(value, limit, 0);
}

/// Whether a URL parameter usually holds a secret: by its whole name, or by how it ends, as in reset_token and x-api-key. Case, dashes, underscores and dots do not matter.
static BOOL CLYOtelIsSecretParameter(NSString* name)
{
    static NSSet<NSString*>* secretNames;
    static NSArray<NSString*>* secretEnds;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        secretNames = [NSSet setWithArray:@[@"auth", @"authorization", @"session", @"sid", @"key", @"sig", @"code", @"otp", @"pass", @"samlresponse", @"samlrequest"]];
        secretEnds = @[
            @"token", @"secret", @"password", @"passwd", @"pwd", @"passcode", @"passphrase", @"apikey", @"appkey", @"accesskey", @"accesskeyid",
            @"privatekey", @"secretkey", @"authkey", @"signature", @"credential", @"credentials", @"jwt", @"sessionid", @"tokenhint",
        ];
    });

    NSString* decoded = [name stringByReplacingOccurrencesOfString:@"+" withString:@" "];
    decoded = (decoded.stringByRemovingPercentEncoding ?: decoded).lowercaseString;
    decoded = [[decoded componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"-_. \t"]] componentsJoinedByString:@""];
    if ([secretNames containsObject:decoded])
        return YES;

    for (NSString* end in secretEnds)
    {
        if ([decoded hasSuffix:end])
            return YES;
    }

    return NO;
}

/// Replaces "user:password@" in the authority of a URL.
static NSString* CLYOtelURLWithoutUserInfo(NSString* URLString)
{
    NSRange scheme = [URLString rangeOfString:@"://"];
    if (scheme.location == NSNotFound)
        return URLString;

    NSUInteger start = NSMaxRange(scheme);
    NSRange rest = NSMakeRange(start, URLString.length - start);
    NSRange authorityEnd = [URLString rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/?#"] options:0 range:rest];
    NSUInteger end = authorityEnd.location == NSNotFound ? URLString.length : authorityEnd.location;
    NSRange at = [URLString rangeOfString:@"@" options:NSBackwardsSearch range:NSMakeRange(start, end - start)];
    if (at.location == NSNotFound)
        return URLString;

    return [URLString stringByReplacingCharactersInRange:NSMakeRange(start, at.location - start) withString:kCountlyOtelRedacted];
}

NSString* CLYOtelRedactedURL(NSString* URLString, BOOL isBareQuery)
{
    NSString* string = isBareQuery ? URLString : CLYOtelURLWithoutUserInfo(URLString);
    NSUInteger start = 0;
    if (!isBareQuery)
    {
        NSRange first = [string rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"?#"]];
        if (first.location == NSNotFound)
            return string;
        start = first.location;
    }

    NSMutableString* result = [string substringToIndex:start].mutableCopy;
    // a fragment can carry parameters too, for example the tokens of an OAuth redirect, so it is read like a query
    NSCharacterSet* separators = [NSCharacterSet characterSetWithCharactersInString:@"?&;#"];
    NSUInteger index = start;
    while (index < string.length)
    {
        NSRange separator = [string rangeOfCharacterFromSet:separators options:0 range:NSMakeRange(index, string.length - index)];
        NSUInteger end = separator.location == NSNotFound ? string.length : separator.location;
        NSString* pair = [string substringWithRange:NSMakeRange(index, end - index)];
        NSRange equals = [pair rangeOfString:@"="];
        if (equals.location != NSNotFound && equals.location + 1 < pair.length && CLYOtelIsSecretParameter([pair substringToIndex:equals.location]))
            [result appendFormat:@"%@%@", [pair substringToIndex:equals.location + 1], kCountlyOtelRedacted];
        else
            [result appendString:pair];

        if (separator.location != NSNotFound)
            [result appendString:[string substringWithRange:separator]];
        index = end + 1;
    }

    return result.copy;
}

NSString* CLYOtelRedactedText(NSString* text)
{
    static NSRegularExpression* words;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // a run without spaces, quotes and brackets that has what a URL with a secret has: an authority, a query or a fragment
        words = [NSRegularExpression regularExpressionWithPattern:@"[^\\s\"'`<>()\\[\\]{}|]+" options:0 error:nil];
    });

    NSMutableString* result = nil;
    NSCharacterSet* marks = [NSCharacterSet characterSetWithCharactersInString:@"?#@"];
    for (NSTextCheckingResult* match in [words matchesInString:text options:0 range:NSMakeRange(0, text.length)].reverseObjectEnumerator)
    {
        NSString* word = [text substringWithRange:match.range];
        if ([word rangeOfCharacterFromSet:marks].location == NSNotFound)
            continue;

        NSString* redacted = CLYOtelRedactedURL(word, NO);
        if ([redacted isEqualToString:word])
            continue;

        result = result ?: text.mutableCopy;
        [result replaceCharactersInRange:match.range withString:redacted];
    }

    return result.copy ?: text;
}

NSDictionary<NSString *, NSString *>* CLYOtelExceptionAttributes(NSException* exception)
{
    NSArray<NSString *>* symbols = exception.callStackSymbols;
    NSMutableDictionary* attributes = NSMutableDictionary.new;
    attributes[@"exception.type"] = exception.name;
    attributes[@"exception.message"] = exception.reason;
    attributes[@"exception.stacktrace"] = symbols.count ? [symbols componentsJoinedByString:@"\n"] : nil;
    return attributes.copy;
}

NSUInteger CLYOtelEstimatedSize(id object)
{
    if ([object isKindOfClass:NSString.class])
        return ((NSString *)object).length + 3;

    __block NSUInteger size = 2;
    if ([object isKindOfClass:NSDictionary.class])
    {
        [object enumerateKeysAndObjectsUsingBlock:^(NSString* key, id value, BOOL* stop)
        {
            size += key.length + 4 + CLYOtelEstimatedSize(value);
        }];
        return size;
    }

    if ([object isKindOfClass:NSArray.class])
    {
        for (id element in object)
            size += 1 + CLYOtelEstimatedSize(element);
        return size;
    }

    return 8;
}

@implementation CountlyOtelAttributes
{
    NSUInteger _countLimit;
    NSUInteger _valueLengthLimit;
    NSMutableDictionary<NSString *, NSDictionary *>* _values;
}

- (instancetype)initWithCountLimit:(NSUInteger)countLimit valueLengthLimit:(NSUInteger)valueLengthLimit
{
    if (self = [super init])
    {
        _countLimit = countLimit;
        _valueLengthLimit = valueLengthLimit;
        _values = NSMutableDictionary.new;
    }

    return self;
}

- (NSDictionary<NSString *, NSDictionary *> *)encodeValue:(id)value forAttribute:(NSString *)key
{
    if (![key isKindOfClass:NSString.class] || !key.length)
    {
        CLY_LOG_W(@"%s leaving out an attribute whose key is empty or not a string", __FUNCTION__);
        return @{};
    }

    if ([value isKindOfClass:NSString.class])
    {
        if ([@[@"url.full", @"url.original", @"http.url", @"http.target"] containsObject:key])
            value = CLYOtelRedactedURL(value, NO);
        else if ([key isEqualToString:@"url.query"])
            value = CLYOtelRedactedURL(value, YES);
        else if ([@[@"exception.message", @"exception.stacktrace"] containsObject:key])
            value = CLYOtelRedactedText(value);
    }

    NSUInteger limit = [key isEqualToString:@"exception.stacktrace"] ? kCountlyOtelLongTextLimit : _valueLengthLimit;
    NSDictionary* encoded = CLYOtelAnyValue(value, limit);
    if (!encoded)
    {
        CLY_LOG_W(@"%s leaving out an attribute whose value is not a finite number, a string, a boolean, an array or a dictionary, type: [%@]", __FUNCTION__, [value class]);
        return @{};
    }

    return @{CLYOtelCleanString(key, kCountlyOtelNameLimit): encoded};
}

- (NSDictionary<NSString *, NSDictionary *> *)encodeAttributes:(NSDictionary<NSString *, id> *)attributes
{
    if (attributes && ![attributes isKindOfClass:NSDictionary.class])
    {
        CLY_LOG_W(@"%s leaving out attributes that are not a dictionary", __FUNCTION__);
        return @{};
    }

    NSMutableDictionary* encoded = NSMutableDictionary.new;
    NSDictionary* snapshot = attributes.copy;
    for (id key in snapshot)
        [encoded addEntriesFromDictionary:[self encodeValue:snapshot[key] forAttribute:key]];

    return encoded;
}

- (void)addEncoded:(NSDictionary<NSString *, NSDictionary *> *)encoded
{
    // ordered, so which attributes are kept when they do not all fit does not change from call to call
    for (NSString* key in [encoded.allKeys sortedArrayUsingSelector:@selector(compare:)])
    {
        if (_values[key] || _values.count < _countLimit)
            _values[key] = encoded[key];
        else
            _droppedCount++;
    }
}

- (void)setAttributes:(NSDictionary<NSString *, id> *)attributes
{
    [self addEncoded:[self encodeAttributes:attributes]];
}

- (NSArray<NSDictionary *> *)encoded
{
    NSMutableArray* encoded = [NSMutableArray arrayWithCapacity:_values.count];
    for (NSString* key in [_values.allKeys sortedArrayUsingSelector:@selector(compare:)])
        [encoded addObject:@{@"key": key, @"value": _values[key]}];

    return encoded.copy;
}

@end
