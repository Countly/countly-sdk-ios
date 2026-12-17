// CountlyOtelEncoding.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Longest span, event, metric and log event name, in characters.
extern const NSUInteger kCountlyOtelNameLimit;
/// Longest log body and stack trace, in characters.
extern const NSUInteger kCountlyOtelLongTextLimit;

/// The string cut to a number of characters without splitting one, and free of halves of characters that JSON cannot carry.
NSString* CLYOtelCleanString(NSString* string, NSUInteger limit);

/// A nanosecond timestamp as OTLP/JSON carries it: a decimal string, since a JSON number would lose its last digits.
NSString* CLYOtelNanoString(uint64_t nanoseconds);

/// Nanoseconds for a time in milliseconds since 1970.
uint64_t CLYOtelNanosFromMillis(long long milliseconds);

/// A random ID of the given number of bytes as lowercase hexadecimal digits, never all zeros.
NSString* CLYOtelRandomID(NSUInteger byteCount);

/// The ID in lowercase when it has exactly the given number of hexadecimal digits and is not all zeros, nil otherwise.
NSString* _Nullable CLYOtelValidID(NSString* _Nullable ID, NSUInteger digitCount);

/// A value as an OTLP AnyValue, with every string cut to the limit, or nil when its type is not supported.
NSDictionary* _Nullable CLYOtelAnyValue(id _Nullable value, NSUInteger limit);

/// A URL, or the query of one, with user information and the values of parameters that usually hold secrets replaced.
NSString* CLYOtelRedactedURL(NSString* URLString, BOOL isBareQuery);

/// A text such as an error message with the same replaced in every URL in it.
NSString* CLYOtelRedactedText(NSString* text);

/// The attributes OpenTelemetry describes an exception with: its name, reason and stack trace.
NSDictionary<NSString *, NSString *>* CLYOtelExceptionAttributes(NSException* exception);

/// Rough size of a JSON object in bytes.
NSUInteger CLYOtelEstimatedSize(id object);

/**
 * Attributes within the configured limits, encoded as they are set, so a value the app changes later does not matter.
 */
@interface CountlyOtelAttributes : NSObject

/// Number of attributes that did not fit.
@property (nonatomic, readonly) NSUInteger droppedCount;

/// Creates an empty set of attributes with the given limits.
- (instancetype)initWithCountLimit:(NSUInteger)countLimit valueLengthLimit:(NSUInteger)valueLengthLimit;

/// Encodes attributes without setting them. An empty key and an unsupported value are left out with a warning, so never call it while holding a lock: the app can read the warnings.
- (NSDictionary<NSString *, NSDictionary *> *)encodeAttributes:(NSDictionary<NSString *, id> * _Nullable)attributes;

/// Encodes one attribute the way @c encodeAttributes: does.
- (NSDictionary<NSString *, NSDictionary *> *)encodeValue:(id _Nullable)value forAttribute:(NSString * _Nullable)key;

/// Sets attributes that are already encoded.
- (void)addEncoded:(NSDictionary<NSString *, NSDictionary *> *)encoded;

/// Encodes and sets every attribute of a dictionary.
- (void)setAttributes:(NSDictionary<NSString *, id> * _Nullable)attributes;

/// The attributes as an OTLP list of key and value pairs, ordered by key.
- (NSArray<NSDictionary *> *)encoded;

@end

NS_ASSUME_NONNULL_END
