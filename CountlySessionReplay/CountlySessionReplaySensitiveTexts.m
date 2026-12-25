// CountlySessionReplaySensitiveTexts.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlySessionReplaySensitiveTexts.h"

#if (TARGET_OS_IOS)
#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, CLYSRSensitiveKind)
{
    CLYSRSensitiveKindEmail = 0,
    CLYSRSensitiveKindCard,
    CLYSRSensitiveKindIBAN,
    CLYSRSensitiveKindPhone,
    CLYSRSensitiveKindCount,
};

// where a node keeps what is read here, and its flags
static const NSUInteger kCountlySRSensitiveNodeID = 0;
static const NSUInteger kCountlySRSensitiveNodeParent = 1;
static const NSUInteger kCountlySRSensitiveNodeLeft = 3;
static const NSUInteger kCountlySRSensitiveNodeText = 8;
static const NSUInteger kCountlySRSensitiveNodeFlags = 9;
static const NSInteger kCountlySRSensitiveFlagMasked = 2;
static const NSInteger kCountlySRSensitiveFlagFound = 4096;
static const NSInteger kCountlySRSensitiveFlagPart = 8192;
// a shorter text is a name or a number more often than not: no part of it shows
static const NSUInteger kCountlySRPartLeastLength = 6;
static const NSUInteger kCountlySRPartMostShown = 10;

// the first character of a found text says its kind, the rest go on: characters no text holds, as many as it had
static const unichar kCountlySRSensitiveFirst = 0xFDD0;
static const unichar kCountlySRSensitiveRest = 0xFDDF;
static const unichar kCountlySRSensitiveEllipsis = 0x2026;
// the digits a number that was cut short needs for its start to be hidden
static const NSUInteger kCountlySRSensitiveCutDigits = 6;
// how far apart the parts of one number are at most, in heights of their text
static const CGFloat kCountlySRSensitiveMostGap = 2.5;
// all ten digits in order are the ones a rolling counter turns through
static NSString* const kCountlySRSensitiveCounter = @"0123456789";

static NSString* const kCountlySRSpaces = @" \\u00a0\\u2007\\u2009\\u202f";
static NSString* const kCountlySRDashes = @"\\-\\u2010-\\u2013";

// the first digits of a card number name its bank, no person
static const NSUInteger kCountlySRTypedLeastDigits = 9;
static const NSUInteger kCountlySRTypedLeastEmail = 3;
static const NSUInteger kCountlySRTypedLongest = 80;
// how long an IBAN is, by its country
static NSString* const kCountlySRIBANLengths = @"AD24AE23AL28AT20AZ28BA20BE16BG22BH22BR29BY28CH21CR22CY28CZ24DE22DK18DO28EE20EG29ES24FI18FO18FR27GB22GE22GI23GL18GR27GT28HR21HU28IE22IL23IQ23IS26IT27JO30KW30KZ20LB28LC32"
    @"LI21LT20LU20LV21LY25MC27MD24ME22MK19MR27MT31MU30NL18NO15PK24PL28PS29PT25QA29RO24RS22SA24SC31SE24SI19SK24SM27ST25SV28TN24TR26UA29VA22VG24XK20";

static BOOL CountlySRIsDigit(unichar c)
{
    return c >= '0' && c <= '9';
}

static BOOL CountlySRIsLetterOrDigit(unichar c)
{
    return CountlySRIsDigit(c) || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}

/// Whether a character shows nothing.
static BOOL CountlySRIsUnseen(unichar c)
{
    return c == 0x00AD || (c >= 0x200B && c <= 0x200F) || (c >= 0x202A && c <= 0x202E) || (c >= 0x2060 && c <= 0x2069) || c == 0xFEFF;
}

static BOOL CountlySRIsBlank(unichar c)
{
    return c == ' ' || c == 0x00A0 || c == 0x2007 || c == 0x2009 || c == 0x202F;
}

/// A digit of another script, or a sign of another width, as the usual one.
static unichar CountlySRPlain(unichar c)
{
    static const unichar zeros[] = { 0x0660, 0x06F0, 0x0966, 0x09E6, 0x0E50, 0xFF10 };
    for (NSUInteger index = 0; index < sizeof(zeros) / sizeof(zeros[0]); index++)
    {
        if (c >= zeros[index] && c <= zeros[index] + 9)
            return '0' + c - zeros[index];
    }

    return c >= 0xFF01 && c <= 0xFF5E ? c - 0xFEE0 : c;
}

/// Whether a character of a typed value says something: a letter, a digit or a sign of an email.
static BOOL CountlySRIsTyped(unichar c)
{
    return c == '@' || c == '.' || c == '_' || c == '+' || [NSCharacterSet.alphanumericCharacterSet characterIsMember:c];
}

/// How long an IBAN that starts with a country is, or 0 for none.
static NSUInteger CountlySRIBANLength(NSString* text)
{
    for (NSUInteger index = 0; text.length >= 2 && index < kCountlySRIBANLengths.length; index += 4)
    {
        if ([[kCountlySRIBANLengths substringWithRange:NSMakeRange(index, 2)] isEqualToString:[text substringToIndex:2]])
            return [kCountlySRIBANLengths substringWithRange:NSMakeRange(index + 2, 2)].integerValue;
    }

    return 0;
}

/// The characters of a text that pass a test.
static NSString* CountlySRKeeping(NSString* text, BOOL (*passes)(unichar))
{
    NSMutableString* kept = [NSMutableString stringWithCapacity:text.length];
    for (NSUInteger index = 0; index < text.length; index++)
    {
        unichar c = [text characterAtIndex:index];
        if (passes(c))
            [kept appendFormat:@"%C", c];
    }

    return kept;
}

@implementation CountlySessionReplaySensitiveTexts
{
    // the texts of the screen read last, with what was found in them marked
    NSDictionary<NSString *, NSString *> *_known;
    // what the fields of the screen being read hold that is sensitive: its kind, and its text without what is between its parts
    NSMutableArray<NSDictionary *> *_typed;
}

#pragma mark - Patterns

+ (NSRegularExpression *)pattern:(NSString *)pattern
{
    return [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
}

/// By the name of each; the forms of a phone number are under "phones".
+ (NSDictionary<NSString *, id> *)patterns
{
    static NSDictionary* patterns;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^
    {
        NSString* gap = [NSString stringWithFormat:@"(?:[%1$@]?[%2$@./][%1$@]?|[%1$@])", kCountlySRSpaces, kCountlySRDashes];
        NSString* ends = @"(?![\\p{L}\\p{N}@]|[.,:\\-]\\d)";
        NSArray<NSString *>* forms = @[
            // +90 532 123 45 67, +1 (555) 123-4567
            @"\\+[0-9](?:GAP?\\(?[0-9]\\)?){7,14}",
            // 0532 123 45 67, 0 (532) 123 45 67, 020 7946 0958
            @"0(?:[0-9]{2,4}GAP|GAP?\\([0-9]{2,4}\\)GAP?)[0-9]{2,4}(?:GAP[0-9]{2,4}){1,4}",
            // 01 42 68 53 00
            @"0[1-9](?:GAP[0-9]{2}){4}",
            // 8 (912) 345-67-89
            @"8GAP?\\(?[0-9]{3}\\)?GAP?[0-9]{3}GAP[0-9]{2}GAP[0-9]{2}",
            // (555) 123-4567, 555 123 45 67, 1-555-123-4567
            @"(?:1GAP)?(?:\\([2-9][0-9]{2}\\)GAP?|[2-9][0-9]{2}GAP)[0-9]{3}GAP[0-9]{2}GAP?[0-9]{2}",
            // 05321234567
            @"0[1-9][0-9]{8,9}",
            // 0171 2345678, 01632 960001
            @"0[1-9][0-9]{1,4}GAP[0-9]{5,8}",
            // (11) 98765-4321
            @"\\([0-9]{2}\\)GAP?[0-9]{4,5}GAP[0-9]{4}",
            // 98765 43210
            @"[6-9][0-9]{4}GAP[0-9]{5}",
            // 138 0013 8000
            @"1[3-9][0-9]GAP[0-9]{4}GAP[0-9]{4}",
            // 612 34 56 78
            @"[67][0-9]{2}(?:GAP[0-9]{2}){3}",
        ];
        // one that is still being typed, at the end of its text or before the marks for what is missing ("4111 1111 1••• ••••")
        NSString* restToType = @"(?=[\\s\\u2022\\u25cf\\u00b7*_#xX\\-]*\\z)";
        NSMutableArray* phones = NSMutableArray.new;
        for (NSString* form in forms)
            [phones addObject:[self pattern:[[form stringByReplacingOccurrencesOfString:@"GAP" withString:gap] stringByAppendingString:ends]]];

        patterns = @{
            // also one the app cut short ("jane@exam…")
            @"email": [self pattern:@"[\\p{L}\\p{N}._%+*'\\-]{0,63}[\\p{L}\\p{N}_*+\\-]@(?:(?:[\\p{L}\\p{N}\\-]{1,63}\\.){1,8}\\p{L}[\\p{L}\\p{N}\\-]{0,62}|[\\p{L}\\p{N}][\\p{L}\\p{N}.\\-]{0,63}(?=\\u2026|\\.\\.))"],
            @"iban": [self pattern:[NSString stringWithFormat:@"[A-Za-z]{2}[0-9]{2}(?:[%@%@\\n]?[A-Za-z0-9]){11,30}", kCountlySRSpaces, kCountlySRDashes]],
            @"numbers": [self pattern:[NSString stringWithFormat:@"[0-9]+(?:[%@%@.\\n][0-9]+)*", kCountlySRSpaces, kCountlySRDashes]],
            @"digits": [self pattern:@"[0-9]+"],
            // the numbers a card can start with
            @"cardStart": [self pattern:@"^(?:3[04-9]|4|5|6|2[2-7]|81|9792)"],
            @"phones": phones,
            @"typedCard": [self pattern:[@"(?:[0-9]{4}(?:[ \\-][0-9]{4}){1,2}[ \\-][0-9]{1,4}|3[47][0-9]{2}[ \\-][0-9]{6}(?:[ \\-][0-9]{1,4})?)" stringByAppendingString:restToType]],
            @"typedIBAN": [self pattern:[@"[A-Z]{2}[0-9]{2}(?: [A-Z0-9]{4})+(?: [A-Z0-9]{1,3})?" stringByAppendingString:restToType]],
            @"typedEmail": [self pattern:@"[\\p{L}\\p{N}._%+*'\\-]{0,63}[\\p{L}\\p{N}_*+\\-]@(?:\\p{L}[\\p{L}\\p{N}.\\-]{0,63})?\\z"],
            @"afterDigit": [self pattern:@"[0-9][ \\-]$"],
            // what a number or an IBAN can not come right after: it would be the end of something longer
            @"inWord": [self pattern:@"[\\p{L}\\p{N}]$"],
            @"inNumber": [self pattern:@"(?:[\\p{L}\\p{N}@#_]|[0-9][.,:\\-])$"],
            // +12.345.678: an amount
            @"grouped": [self pattern:@"^\\+?[0-9]{1,3}(?:([.,])[0-9]{3})(?:\\1[0-9]{3})*$"],
        };
    });

    return patterns;
}

+ (BOOL)text:(NSString *)text matches:(NSString *)name
{
    return [(NSRegularExpression *)self.patterns[name] firstMatchInString:text options:0 range:NSMakeRange(0, text.length)] != nil;
}

/// The matches of a pattern that do not come right after what the other one names.
+ (NSArray<NSValue *> *)rangesOf:(NSRegularExpression *)pattern notAfter:(NSString *)after inText:(NSString *)text
{
    NSMutableArray<NSValue *>* ranges = NSMutableArray.new;
    NSUInteger from = 0;
    while (from < text.length)
    {
        NSRange match = [pattern rangeOfFirstMatchInString:text options:0 range:NSMakeRange(from, text.length - from)];
        if (match.location == NSNotFound || !match.length)
            break;

        NSUInteger before = MIN(match.location, 2);
        if (after && [self text:[text substringWithRange:NSMakeRange(match.location - before, before)] matches:after])
        {
            from = match.location + 1;
            continue;
        }

        [ranges addObject:[NSValue valueWithRange:match]];
        from = NSMaxRange(match);
    }

    return ranges;
}

#pragma mark - Finding

/// Whether the last digit of a card number checks the others (Luhn).
+ (BOOL)checksAsCard:(NSString *)digits
{
    NSInteger sum = 0;
    for (NSUInteger index = 0; index < digits.length; index++)
    {
        NSInteger digit = [digits characterAtIndex:digits.length - 1 - index] - '0';
        NSInteger twice = digit * 2;
        sum += index % 2 == 0 ? digit : twice > 9 ? twice - 9 : twice;
    }

    return sum % 10 == 0;
}

/// Whether the two check digits of an IBAN are right.
+ (BOOL)checksAsIBAN:(NSString *)text
{
    NSString* turned = [[text substringFromIndex:4] stringByAppendingString:[text substringToIndex:4]].uppercaseString;
    NSInteger rest = 0;
    for (NSUInteger index = 0; index < turned.length; index++)
    {
        unichar c = [turned characterAtIndex:index];
        NSInteger value = CountlySRIsDigit(c) ? c - '0' : c - 'A' + 10;
        rest = (rest * (value > 9 ? 100 : 10) + value) % 97;
    }

    return rest == 1;
}

/// Adds a part of a text to hide, unless it is over one found before.
+ (void)add:(NSRange)range kind:(CLYSRSensitiveKind)kind to:(NSMutableArray<NSDictionary *> *)found
{
    for (NSDictionary* other in found)
    {
        if (NSIntersectionRange(range, [other[@"range"] rangeValue]).length)
            return;
    }

    [found addObject:@{@"kind": @(kind), @"range": [NSValue valueWithRange:range]}];
}

+ (void)findIBANsIn:(NSString *)text found:(NSMutableArray<NSDictionary *> *)found
{
    for (NSValue* match in [self rangesOf:self.patterns[@"iban"] notAfter:@"inWord" inText:text])
    {
        // it can run on into the words after it: the longest part that checks
        for (NSRange range = match.rangeValue; range.length >= 15; range.length--)
        {
            NSUInteger end = NSMaxRange(range);
            if (!CountlySRIsLetterOrDigit([text characterAtIndex:end - 1]) || (end < text.length && CountlySRIsLetterOrDigit([text characterAtIndex:end])))
                continue;

            NSString* plain = CountlySRKeeping([text substringWithRange:range], CountlySRIsLetterOrDigit);
            if (plain.length >= 15 && CountlySRKeeping(plain, CountlySRIsDigit).length >= 10 && [self checksAsIBAN:plain])
            {
                [self add:range kind:CLYSRSensitiveKindIBAN to:found];
                break;
            }
        }
    }
}

/// Finds the card numbers in the runs of digits: each on its own, or in groups of which the first has four.
+ (void)findCardsIn:(NSString *)text found:(NSMutableArray<NSDictionary *> *)found
{
    for (NSValue* run in [self rangesOf:self.patterns[@"numbers"] notAfter:nil inText:text])
    {
        NSArray<NSTextCheckingResult *>* groups = [(NSRegularExpression *)self.patterns[@"digits"] matchesInString:text options:0 range:run.rangeValue];
        for (NSUInteger first = 0; first < groups.count; first++)
        {
            NSUInteger last = [self lastGroupOfCardIn:text groups:groups first:first];
            if (last == NSNotFound)
                continue;

            [self add:NSUnionRange(groups[first].range, groups[last].range) kind:CLYSRSensitiveKindCard to:found];
            first = last;
        }
    }
}

/// The last group of the card number that starts with a group.
+ (NSUInteger)lastGroupOfCardIn:(NSString *)text groups:(NSArray<NSTextCheckingResult *> *)groups first:(NSUInteger)first
{
    NSRange start = groups[first].range;
    if (start.length < 4 || ![self text:[text substringWithRange:start] matches:@"cardStart"])
        return NSNotFound;

    NSMutableString* all = NSMutableString.new;
    for (NSUInteger index = first; index < groups.count && all.length < 19; index++)
    {
        // in groups, only the last can be short
        if (index > first && (start.length > 6 || (index > first + 1 && groups[index - 1].range.length < 4)))
            break;

        [all appendString:[text substringWithRange:groups[index].range]];
        // (what comes after it can check too)
        if (all.length >= 13 && all.length <= 19 && [self checksAsCard:all])
            return index;
    }

    return NSNotFound;
}

/// Finds the start of a card number, an IBAN or an email that is still being typed.
+ (void)findTypedIn:(NSString *)text found:(NSMutableArray<NSDictionary *> *)found
{
    NSUInteger start = text.length > kCountlySRTypedLongest ? text.length - kCountlySRTypedLongest : 0;
    NSArray<NSArray *>* forms = @[@[@"typedCard", @(CLYSRSensitiveKindCard)], @[@"typedIBAN", @(CLYSRSensitiveKindIBAN)], @[@"typedEmail", @(CLYSRSensitiveKindEmail)]];
    for (NSArray* form in forms)
    {
        NSRange range = [(NSRegularExpression *)self.patterns[form[0]] rangeOfFirstMatchInString:text options:0 range:NSMakeRange(start, text.length - start)];
        if (range.location == NSNotFound)
            continue;

        NSString* match = [text substringWithRange:range];
        NSUInteger before = MIN(range.location, 2);
        NSString* ahead = [text substringWithRange:NSMakeRange(range.location - before, before)];
        BOOL isOne = ![self text:ahead matches:@"inWord"];
        if ([form[1] integerValue] == CLYSRSensitiveKindCard)
        {
            NSUInteger digits = CountlySRKeeping(match, CountlySRIsDigit).length;
            isOne = isOne && digits >= kCountlySRTypedLeastDigits && digits < 16 && [self text:match matches:@"cardStart"] && ![self text:ahead matches:@"afterDigit"];
        }
        else if ([form[1] integerValue] == CLYSRSensitiveKindIBAN)
        {
            isOne = isOne && CountlySRKeeping(match, CountlySRIsLetterOrDigit).length < CountlySRIBANLength(match);
        }

        if (!isOne)
            continue;

        [self add:range kind:[form[1] integerValue] to:found];
        return;
    }
}

+ (void)findPhonesIn:(NSString *)text found:(NSMutableArray<NSDictionary *> *)found
{
    for (NSRegularExpression* form in self.patterns[@"phones"])
    {
        for (NSValue* match in [self rangesOf:form notAfter:@"inNumber" inText:text])
        {
            NSString* number = [text substringWithRange:match.rangeValue];
            NSUInteger digits = CountlySRKeeping(number, CountlySRIsDigit).length;
            if (digits >= 8 && digits <= 15 && ![self text:number matches:@"grouped"] && ![number isEqualToString:kCountlySRSensitiveCounter])
                [self add:match.rangeValue kind:CLYSRSensitiveKindPhone to:found];
        }
    }
}

#pragma mark - Hiding

/// The text with its line breaks as spaces.
+ (NSString *)onOneLine:(NSString *)text
{
    NSMutableString* line = text.mutableCopy;
    for (NSString* white in @[@"\n", @"\r", @"\t", @"\f"])
        [line replaceOccurrencesOfString:white withString:@" " options:NSLiteralSearch range:NSMakeRange(0, line.length)];

    return line;
}

/// A text as it reads: no characters that show nothing, one space for several, and digits and signs of other scripts and
/// widths as the usual ones. Gives where in the text each of its characters is, or nil when nothing changed.
+ (NSString *)textAsRead:(NSString *)text places:(NSData **)places
{
    NSMutableData* at = [NSMutableData dataWithLength:text.length * sizeof(NSUInteger)];
    NSUInteger* place = at.mutableBytes;
    NSMutableString* read = [NSMutableString stringWithCapacity:text.length];
    BOOL isChanged = NO;
    unichar last = 0;
    for (NSUInteger index = 0; index < text.length; index++)
    {
        unichar c = [text characterAtIndex:index];
        if (CountlySRIsUnseen(c) || (CountlySRIsBlank(c) && CountlySRIsBlank(last)))
        {
            isChanged = YES;
            continue;
        }

        last = CountlySRPlain(c);
        isChanged = isChanged || last != c;
        place[read.length] = index;
        CFStringAppendCharacters((__bridge CFMutableStringRef)read, &last, 1);
    }

    *places = isChanged ? at : nil;
    return isChanged ? read : text;
}

/// Where in a text a part of it as it reads is.
+ (NSRange)rangeOf:(NSRange)range places:(NSData *)places
{
    if (!places || !range.length)
        return range;

    const NSUInteger* place = places.bytes;
    return NSMakeRange(place[range.location], place[NSMaxRange(range) - 1] + 1 - place[range.location]);
}

/// Puts characters no text holds in place of what was found, as many as it had.
+ (void)mark:(NSRange)range kind:(CLYSRSensitiveKind)kind goesOn:(BOOL)goesOn inText:(NSMutableString *)text
{
    NSMutableString* marks = [NSMutableString stringWithCapacity:range.length];
    for (NSUInteger index = 0; index < range.length; index++)
        [marks appendFormat:@"%C", (unichar)(index == 0 && !goesOn ? kCountlySRSensitiveFirst + kind : kCountlySRSensitiveRest)];

    [text replaceCharactersInRange:range withString:marks];
}

+ (NSString *)markedText:(NSString *)text
{
    static NSCharacterSet* needed;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ needed = [NSCharacterSet characterSetWithCharactersInString:@"@0123456789"]; });
    NSData* places = nil;
    NSString* line = [self textAsRead:[self onOneLine:text] places:&places];
    if ([line rangeOfCharacterFromSet:needed].location == NSNotFound)
        return text;

    NSMutableArray<NSDictionary *>* found = NSMutableArray.new;
    if ([line containsString:@"@"])
    {
        for (NSValue* match in [self rangesOf:self.patterns[@"email"] notAfter:nil inText:line])
            [self add:match.rangeValue kind:CLYSRSensitiveKindEmail to:found];
    }

    [self findIBANsIn:line found:found];
    [self findCardsIn:line found:found];
    [self findTypedIn:line found:found];
    [self findPhonesIn:line found:found];
    NSMutableString* marked = text.mutableCopy;
    for (NSDictionary* part in found)
        [self mark:[self rangeOf:[part[@"range"] rangeValue] places:places] kind:[part[@"kind"] integerValue] goesOn:NO inText:marked];

    return marked;
}

/// The marked text as it is recorded: each part found as its kind, once. Says whether there is one.
+ (NSString *)labelledText:(NSString *)marked hasLabel:(BOOL *)hasLabel
{
    NSArray<NSString *>* labels = @[@"[email]", @"[card]", @"[iban]", @"[phone]"];
    NSMutableString* text = NSMutableString.new;
    NSUInteger open = 0;
    for (NSUInteger index = 0; index <= marked.length; index++)
    {
        unichar c = index < marked.length ? [marked characterAtIndex:index] : kCountlySRSensitiveRest;
        BOOL isFirst = c >= kCountlySRSensitiveFirst && c < kCountlySRSensitiveFirst + CLYSRSensitiveKindCount;
        if (!isFirst && c != kCountlySRSensitiveRest)
            continue;

        [text appendString:[marked substringWithRange:NSMakeRange(open, index - open)]];
        open = index + 1;
        if (isFirst)
        {
            [text appendString:labels[c - kCountlySRSensitiveFirst]];
            if (hasLabel)
                *hasLabel = YES;
        }
    }

    return text;
}

+ (NSString *)textHidingSensitiveIn:(NSString *)text
{
    return [self labelledText:[self markedText:text] hasLabel:NULL];
}

/// A text of which only the start or the end shows: at most a third of it and ten characters, no digits, and nothing of a
/// short one. What was found in it is still marked, and it is as long as it was.
+ (NSString *)partOfMarked:(NSString *)marked fromEnd:(BOOL)fromEnd
{
    static NSCharacterSet* spaces = nil;
    static NSCharacterSet* numbers = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^
    {
        spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
        numbers = NSCharacterSet.decimalDigitCharacterSet;
    });

    // (a character of two code units counts as one)
    NSUInteger length = 0;
    for (NSUInteger index = 0; index < marked.length; index++)
    {
        unichar c = [marked characterAtIndex:index];
        length += [spaces characterIsMember:c] || CFStringIsSurrogateLowCharacter(c) ? 0 : 1;
    }

    NSUInteger shown = length < kCountlySRPartLeastLength ? 0 : MIN(kCountlySRPartMostShown, length / 3);
    NSUInteger from = fromEnd ? length - shown : 0;
    NSMutableString* text = NSMutableString.new;
    NSUInteger at = 0;
    for (NSUInteger index = 0; index < marked.length; index++)
    {
        unichar c = [marked characterAtIndex:index];
        if ([spaces characterIsMember:c] || (c >= kCountlySRSensitiveFirst && c <= kCountlySRSensitiveRest))
        {
            [text appendFormat:@"%C", c];
            at += [spaces characterIsMember:c] ? 0 : 1;
            continue;
        }

        BOOL isPair = CFStringIsSurrogateHighCharacter(c) && index + 1 < marked.length;
        NSString* character = [marked substringWithRange:NSMakeRange(index, isPair ? 2 : 1)];
        BOOL isShown = at >= from && at < from + shown && ![numbers longCharacterIsMember:isPair ? CFStringGetLongCharacterForSurrogatePair(c, [marked characterAtIndex:index + 1]) : c];
        [text appendString:isShown ? character : isPair ? @"**" : @"*"];
        index += isPair ? 1 : 0;
        at++;
    }

    return text;
}

+ (NSString *)partOfText:(NSString *)text fromEnd:(BOOL)fromEnd
{
    return [self labelledText:[self partOfMarked:[self markedText:text] fromEnd:fromEnd] hasLabel:NULL];
}

/// A text that was cut, to its longest or with an ellipsis, without what can be the start of something sensitive.
+ (NSString *)withoutCutEnd:(NSString *)text longestText:(NSUInteger)longest
{
    BOOL hasEllipsis = text.length && [text characterAtIndex:text.length - 1] == kCountlySRSensitiveEllipsis;
    // (one cut before an emoji of several characters is a little shorter)
    if (!hasEllipsis && text.length + 12 < longest)
        return text;

    NSUInteger limit = hasEllipsis ? text.length - 1 : text.length;
    NSUInteger end = limit;
    NSUInteger digits = 0;
    while (end > 0)
    {
        NSRange space = [text rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet options:NSBackwardsSearch range:NSMakeRange(0, end)];
        NSUInteger start = space.location == NSNotFound ? 0 : NSMaxRange(space);
        NSUInteger inWord = CountlySRKeeping([text substringWithRange:NSMakeRange(start, end - start)], CountlySRIsDigit).length;
        BOOL isCutWord = end == limit && !hasEllipsis;
        if (start < end && !inWord && !isCutWord)
            break;

        digits += inWord;
        end = start > 0 ? start - 1 : 0;
    }

    if (hasEllipsis && digits < kCountlySRSensitiveCutDigits)
        return text;

    return [[text substringToIndex:end] stringByAppendingString:hasEllipsis ? @"\u2026" : @""];
}

- (void)begin
{
    _typed = NSMutableArray.new;
}

- (void)noteTyped:(NSString *)value hint:(NSString *)hint
{
    Class own = CountlySessionReplaySensitiveTexts.class;
    NSData* places = nil;
    NSString* start = value.length > kCountlySRTypedLongest ? [value substringToIndex:kCountlySRTypedLongest] : value;
    NSString* text = CountlySRKeeping([own textAsRead:start places:&places], CountlySRIsTyped).lowercaseString;
    NSUInteger digits = CountlySRKeeping(text, CountlySRIsDigit).length;
    NSUInteger signs = [text componentsSeparatedByString:@"+"].count - 1;
    BOOL isNumber = digits >= kCountlySRTypedLeastDigits && digits + signs == text.length;
    BOOL isCardStart = isNumber && [own text:text matches:@"cardStart"];
    BOOL isPhone = [hint isEqualToString:UITextContentTypeTelephoneNumber];
    NSUInteger at = [text rangeOfString:@"@"].location;
    NSInteger kind = -1;
    if ([hint isEqualToString:UITextContentTypeEmailAddress] || (at != NSNotFound && at > 0))
        kind = CLYSRSensitiveKindEmail;
    else if ([hint isEqualToString:UITextContentTypeCreditCardNumber] || (isCardStart && !isPhone))
        kind = CLYSRSensitiveKindCard;
    else if (isPhone || isNumber)
        kind = CLYSRSensitiveKindPhone;
    else if (digits >= kCountlySRTypedLeastDigits && CountlySRIBANLength(text.uppercaseString) && CountlySRIsDigit([text characterAtIndex:2]) && CountlySRIsDigit([text characterAtIndex:3]))
        kind = CLYSRSensitiveKindIBAN;

    // the first few characters say nothing yet, and are in many texts
    if (kind >= 0 && text.length >= (kind == CLYSRSensitiveKindEmail ? kCountlySRTypedLeastEmail : kCountlySRTypedLeastDigits))
        [_typed addObject:@{@"kind": @(kind), @"text": text}];
}

/// Marks what is a copy of what was typed in a text: whole, or as one of its parts ("1111").
- (void)markTypedIn:(NSMutableString *)text
{
    Class own = CountlySessionReplaySensitiveTexts.class;
    NSData* places = nil;
    NSString* read = [own textAsRead:text places:&places];
    NSMutableString* all = NSMutableString.new;
    NSMutableArray<NSNumber *>* at = NSMutableArray.new;
    for (NSUInteger index = 0; index < read.length; index++)
    {
        unichar c = [read characterAtIndex:index];
        NSString* lower = CountlySRIsTyped(c) ? [NSString stringWithCharacters:&c length:1].lowercaseString : @"";
        if (lower.length != 1)
            continue;

        [all appendString:lower];
        [at addObject:@([own rangeOf:NSMakeRange(index, 1) places:places].location)];
    }

    NSCharacterSet* letters = NSCharacterSet.alphanumericCharacterSet;
    BOOL isPart = all.length >= 4 && CountlySRKeeping(all, CountlySRIsDigit).length == all.length;
    for (NSDictionary* one in _typed)
    {
        CLYSRSensitiveKind kind = [one[@"kind"] integerValue];
        NSString* typed = one[@"text"];
        if (isPart && kind != CLYSRSensitiveKindEmail && [typed containsString:all])
        {
            NSUInteger start = at.firstObject.unsignedIntegerValue;
            [own mark:NSMakeRange(start, at.lastObject.unsignedIntegerValue + 1 - start) kind:kind goesOn:NO inText:text];
            return;
        }

        NSRange found = [all rangeOfString:typed options:NSLiteralSearch];
        while (found.location != NSNotFound)
        {
            NSUInteger start = at[found.location].unsignedIntegerValue;
            NSUInteger end = at[NSMaxRange(found) - 1].unsignedIntegerValue + 1;
            BOOL isInWord = (start > 0 && [letters characterIsMember:[text characterAtIndex:start - 1]]) || (end < text.length && [letters characterIsMember:[text characterAtIndex:end]]);
            if (!isInWord)
                [own mark:NSMakeRange(start, end - start) kind:kind goesOn:NO inText:text];

            found = [all rangeOfString:typed options:NSLiteralSearch range:NSMakeRange(NSMaxRange(found), all.length - NSMaxRange(found))];
        }
    }
}

- (void)hideInScene:(NSMutableArray<NSArray *> *)scene longestText:(NSUInteger)longest showsEnd:(BOOL)showsEnd
{
    NSMutableDictionary<NSString *, NSString *>* read = NSMutableDictionary.new;
    NSMutableArray<NSNumber *>* places = NSMutableArray.new;
    NSMutableArray<NSMutableString *>* texts = NSMutableArray.new;
    [scene enumerateObjectsUsingBlock:^(NSArray* node, NSUInteger index, BOOL* stop)
    {
        NSString* text = node[kCountlySRSensitiveNodeText];
        // what is masked already says nothing
        if (![text isKindOfClass:NSString.class] || [node[kCountlySRSensitiveNodeFlags] integerValue] & kCountlySRSensitiveFlagMasked)
            return;

        Class own = CountlySessionReplaySensitiveTexts.class;
        NSString* marked = self->_known[text] ?: [own withoutCutEnd:[own markedText:text] longestText:longest];
        read[text] = marked;
        [places addObject:@(index)];
        [texts addObject:marked.mutableCopy];
    }];
    _known = read;
    for (NSMutableString* text in _typed.count ? texts : @[])
        [self markTypedIn:text];

    [self hideAcross:texts places:places scene:scene];
    [texts enumerateObjectsUsingBlock:^(NSMutableString* marked, NSUInteger index, BOOL* stop)
    {
        NSUInteger place = places[index].unsignedIntegerValue;
        BOOL hasLabel = NO;
        BOOL showsPart = ([scene[place][kCountlySRSensitiveNodeFlags] integerValue] & kCountlySRSensitiveFlagPart) != 0;
        NSString* recorded = showsPart ? [CountlySessionReplaySensitiveTexts partOfMarked:marked fromEnd:showsEnd] : marked;
        NSString* text = [CountlySessionReplaySensitiveTexts labelledText:recorded hasLabel:&hasLabel];
        if ([text isEqualToString:scene[place][kCountlySRSensitiveNodeText]])
            return;

        NSMutableArray* node = scene[place].mutableCopy;
        node[kCountlySRSensitiveNodeText] = text.length ? text : NSNull.null;
        if (hasLabel)
            node[kCountlySRSensitiveNodeFlags] = @([node[kCountlySRSensitiveNodeFlags] integerValue] | kCountlySRSensitiveFlagFound);

        scene[place] = node;
    }];
}

/// Finds the card numbers and IBANs that go on over several texts.
- (void)hideAcross:(NSArray<NSMutableString *> *)texts places:(NSArray<NSNumber *> *)places scene:(NSArray<NSArray *> *)scene
{
    NSMutableString* all = NSMutableString.new;
    NSMutableArray<NSNumber *>* starts = NSMutableArray.new;
    for (NSString* text in texts)
    {
        [starts addObject:@(all.length)];
        [all appendFormat:@"%@\n", [CountlySessionReplaySensitiveTexts onOneLine:text]];
    }

    NSMutableArray<NSDictionary *>* found = NSMutableArray.new;
    NSData* readPlaces = nil;
    NSString* read = [CountlySessionReplaySensitiveTexts textAsRead:all places:&readPlaces];
    [CountlySessionReplaySensitiveTexts findIBANsIn:read found:found];
    [CountlySessionReplaySensitiveTexts findCardsIn:read found:found];
    for (NSDictionary* part in found)
    {
        NSRange range = [CountlySessionReplaySensitiveTexts rangeOf:[part[@"range"] rangeValue] places:readPlaces];
        NSMutableIndexSet* over = NSMutableIndexSet.new;
        for (NSUInteger index = 0; index < texts.count; index++)
        {
            if (NSIntersectionRange(range, NSMakeRange(starts[index].unsignedIntegerValue, texts[index].length)).length)
                [over addIndex:index];
        }

        if (over.count < 2)
            continue;

        // the parts are texts of their own, with nothing else in them
        NSUInteger end = starts[over.lastIndex].unsignedIntegerValue + texts[over.lastIndex].length;
        if (range.location != starts[over.firstIndex].unsignedIntegerValue || NSMaxRange(range) != end || ![self areOneNumber:[places objectsAtIndexes:over] scene:scene])
            continue;

        [over enumerateIndexesUsingBlock:^(NSUInteger index, BOOL* stop)
        {
            NSUInteger start = starts[index].unsignedIntegerValue;
            NSRange inText = NSIntersectionRange(range, NSMakeRange(start, texts[index].length));
            inText.location -= start;
            [CountlySessionReplaySensitiveTexts mark:inText kind:[part[@"kind"] integerValue] goesOn:index != over.firstIndex inText:texts[index]];
        }];
    }
}

/// Whether texts stand beside each other as the parts of one number do, not as the cells of a table. The view around them
/// does not tell: one that shows nothing itself is no node.
- (BOOL)areOneNumber:(NSArray<NSNumber *> *)places scene:(NSArray<NSArray *> *)scene
{
    NSMutableDictionary<NSNumber *, NSArray *>* nodes = NSMutableDictionary.new;
    for (NSArray* node in scene)
        nodes[node[kCountlySRSensitiveNodeID]] = node;

    CGRect before = CGRectNull;
    for (NSNumber* place in places)
    {
        // where it is on the screen, but for how far it is scrolled
        NSArray* node = scene[place.unsignedIntegerValue];
        CGRect box = CGRectMake(0, 0, [node[kCountlySRSensitiveNodeLeft + 2] doubleValue], [node[kCountlySRSensitiveNodeLeft + 3] doubleValue]);
        for (NSArray* current = node; current; current = nodes[current[kCountlySRSensitiveNodeParent]])
            box = CGRectOffset(box, [current[kCountlySRSensitiveNodeLeft] doubleValue], [current[kCountlySRSensitiveNodeLeft + 1] doubleValue]);

        if (!CGRectIsNull(before))
        {
            CGFloat height = MAX(before.size.height, box.size.height);
            CGFloat gap = MAX(CGRectGetMinX(box) - CGRectGetMaxX(before), CGRectGetMinX(before) - CGRectGetMaxX(box));
            if (fabs(CGRectGetMidY(before) - CGRectGetMidY(box)) > height / 2 || gap > height * kCountlySRSensitiveMostGap)
                return NO;
        }

        before = box;
    }

    return YES;
}

@end
#endif
