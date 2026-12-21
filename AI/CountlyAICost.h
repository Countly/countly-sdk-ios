// CountlyAICost.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>
#import "CountlyAIValues.h"
#import "CountlyAIUtils.h"

NS_ASSUME_NONNULL_BEGIN

/**
 * The cost parts of one call in US dollars, and the marker that says whether and how it was priced.
 */
@interface CountlyAICostResult : NSObject

/// "priced", "priced_modality_approx", "unpriced_model" or "no_usage".
@property (nonatomic, copy, readonly) NSString *priced;

/**
 * The cost fields of an interaction event.
 * @return The fields, none unless the call was priced
 */
- (NSDictionary<NSString *, NSNumber *> *)fields;

@end

/**
 * Cost of a model call: the SDK's price table and the formula that bills each token once.
 */
@interface CountlyAICost : NSObject

/**
 * The SDK's price table, in US dollars per 1,000,000 tokens.
 * @return The prices by model key
 */
+ (NSDictionary<NSString *, CountlyAIModelPrice *> *)prices;

/**
 * Finds the price of a model: an exact match first, then the longest key the model name starts with.
 * @param model The model ID
 * @param overrides The prices the app set, by model name
 * @return The price, or nil when no price matches
 */
+ (nullable CountlyAIModelPrice *)priceOfModel:(NSString *)model overrides:(NSDictionary<NSString *, CountlyAIModelPrice *> *)overrides;

/**
 * Prices a call from its split token counts: every token is billed in exactly one cost part.
 * @param model The model ID
 * @param usage The split token counts
 * @param overrides The prices the app set, by model name
 * @return The cost
 */
+ (CountlyAICostResult *)costOfModel:(nullable NSString *)model usage:(CountlyAIUsageSplit *)usage overrides:(NSDictionary<NSString *, CountlyAIModelPrice *> *)overrides;

@end

NS_ASSUME_NONNULL_END
