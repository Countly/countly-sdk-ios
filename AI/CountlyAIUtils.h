// CountlyAIUtils.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>
#import "CountlyAIValues.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString* const kCountlyAIUnknown;
extern NSString* const kCountlyAINotReported;
extern NSString* const kCountlyAITruncationMarker;

/**
 * A text after cutting, and whether it was cut.
 */
@interface CountlyAICutText : NSObject

/// The text.
@property (nonatomic, copy, readonly) NSString *text;
/// Whether the text was cut.
@property (nonatomic, readonly) BOOL truncated;

/**
 * Creates a cut text.
 * @param text The text
 * @param truncated Whether the text was cut
 */
- (instancetype)initWithText:(NSString *)text truncated:(BOOL)truncated;

@end

/**
 * Token counts split into parts that never overlap: each part is cut to what the earlier ones left. A total that was not reported is nil, and its parts are left out.
 */
@interface CountlyAIUsageSplit : NSObject

/// NO when the model reported no usage.
@property (nonatomic, readonly) BOOL reported;
/// Whether a part was cut, because the parts added up to more than their total.
@property (nonatomic, readonly) BOOL clamped;
/// Every input token, or nil when it was not reported.
@property (nonatomic, readonly, nullable) NSNumber *input;
/// Every output token, or nil when it was not reported.
@property (nonatomic, readonly, nullable) NSNumber *output;
/// The input tokens that are no part.
@property (nonatomic, readonly) double fresh;
/// The output tokens that are no part.
@property (nonatomic, readonly) double outputText;

/**
 * The count of one part after the cut.
 * @param name The part, such as "cache_read"
 * @return The count, 0 when the part was not reported
 */
- (double)part:(NSString *)name;

/**
 * The usage fields of an interaction event, without the total when no number can hold it.
 * @return The fields, none when the model reported no usage
 */
- (NSDictionary<NSString *, NSNumber *> *)fields;

@end

/**
 * Value rules of AI observability: names, endpoint kinds, token parts, cut text, previews and argument text. They follow the rules of the other Countly SDKs, so that every SDK sends the same values for the same call.
 */
@interface CountlyAIUtils : NSObject

/**
 * Normalizes the finish reason a model reported.
 * @param raw The reported reason
 * @param rawReason Set to the reported reason when it maps to "other", else to nil
 * @return The normalized reason
 */
+ (NSString *)normalizedFinishReason:(nullable NSString *)raw rawReason:(NSString * _Nullable * _Nullable)rawReason;

/**
 * The lower case root of a provider ID, up to its first "." or "/".
 * @param provider The provider ID
 * @return The root, or nil for no ID
 */
+ (nullable NSString *)normalizedProvider:(nullable NSString *)provider;

/**
 * A model ID without vendor and region prefixes or a version suffix, in lower case.
 * @discussion Of an ARN only the part after its last "/" is read. The Bedrock regions whose prices are higher keep their prefix, so that no price is found for them.
 * @param model The model ID
 * @return The model key
 */
+ (NSString *)normalizedModelKey:(NSString *)model;

/**
 * The vendor that the start of a model name names.
 * @param model The model ID
 * @return The vendor, or nil when the name names none
 */
+ (nullable NSString *)providerFromModel:(nullable NSString *)model;

/**
 * The kind of an endpoint and its host name, read from the base URL a call went to.
 * @param baseURL The base URL
 * @param host Set to the host name in lower case, or to nil when there is none
 * @return The kind of the endpoint
 */
+ (NSString *)apiHostTypeOfBaseURL:(nullable NSString *)baseURL host:(NSString * _Nullable * _Nullable)host;

/**
 * Cuts a text to at most cap characters, the marker included. Characters are counted as code points, so a character made of two UTF-16 units is never split.
 * @param text The text
 * @param cap The most characters to keep
 * @return The text, cut when it was longer
 */
+ (CountlyAICutText *)cutText:(NSString *)text cap:(NSInteger)cap;

/**
 * The length of a text in characters, counted as code points.
 * @param text The text
 * @return The length
 */
+ (NSUInteger)lengthOfText:(NSString *)text;

/**
 * The preview of a prompt or an answer: a JSON object or array trimmed, cut to the cap.
 * @discussion JSON nested deeper than 100 levels or with a number of more than 100 digits is a plain text, because reading it could exhaust the stack or block the app.
 * @param value The prompt or answer
 * @param cap The most characters to keep
 * @return The preview, or nil when there is no text
 */
+ (nullable CountlyAICutText *)previewOf:(nullable NSString *)value cap:(NSInteger)cap;

/**
 * A tool argument value as text: a string as it is, any other value as compact JSON with the fewest digits for each number.
 * @param value The value
 * @return The text, or nil when JSON can not hold the value
 */
+ (nullable NSString *)paramTextOf:(nullable id)value;

/**
 * Whether a value is a finite number. A boolean, which Foundation keeps as a number too, is none.
 * @param value The value
 * @return YES for a finite number
 */
+ (BOOL)isNumber:(nullable id)value;

/**
 * Whether JSON can hold a value, nested values included.
 * @param value The value
 * @return YES for a string, a finite number, a boolean, null, or a dictionary or array of such values nested at most 100 levels deep
 */
+ (BOOL)isJSONValue:(nullable id)value;

/**
 * An immutable copy of a value JSON can hold, nested values included, so a later change by the app does not reach it. A value nested deeper than 100 levels counts as one JSON can not hold, half of a character in its texts and keys is replaced.
 * @param value The value
 * @return The copy, or nil when JSON can not hold the value
 */
+ (nullable id)frozenJSONValueOf:(nullable id)value;

/**
 * How many values a JSON value is made of, itself and nested ones included.
 * @param value A value from @c frozenJSONValueOf:
 * @return The count, 1 for a value that holds no others
 */
+ (NSUInteger)countOfValuesIn:(id)value;

/**
 * The entries of a dictionary that fit into the places left, with names and texts cut to the SDK's limits for a segmentation.
 * @discussion The entries are read in the order of their names. Every value takes one place, nested ones included. A nested dictionary keeps the entries that fit, any other value fits as a whole or is left out, because a part of a list can say something else.
 * @param entries Values from @c frozenJSONValueOf:
 * @param places How many values fit; lowered by the ones that are kept
 * @return The entries that fit
 */
+ (NSMutableDictionary<NSString *, id> *)entriesOf:(NSDictionary<NSString *, id> *)entries places:(NSUInteger *)places;

/**
 * Joins names with commas, after replacing a comma inside a name, because the server splits at commas.
 * @param names The names, in their order
 * @return The joined names
 */
+ (NSString *)joinNames:(NSArray<NSString *> *)names;

/**
 * Splits reported token counts into parts that never add up to more than their total, and leaves out the parts of a total that was not reported. A count that is not a finite number of at least 0 counts as not reported.
 * @param usage The token counts, or nil
 * @return The split counts
 */
+ (CountlyAIUsageSplit *)splitUsage:(nullable CountlyAIUsage *)usage;

/**
 * A count as the events send it: a whole number without a fraction.
 * @param value The count
 * @return The number
 */
+ (NSNumber *)numberOfCount:(double)value;

@end

NS_ASSUME_NONNULL_END
