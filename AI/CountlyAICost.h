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
 * Finds the price of a model under the name that matches the most of it, a name of the app before one of the table.
 * @discussion A name of the app also matches every longer name, a name of the table only its versions: another variant can cost many times more or less, so it has no price until the app sets one.
 * Names are compared as given and without their vendor prefix. The rates a price of the app leaves out come from the table.
 * @param model The model ID
 * @param overrides The prices the app set, in the order it set them
 * @return The price, or nil when no price matches
 */
+ (nullable CountlyAIModelPrice *)priceOfModel:(NSString *)model overrides:(NSArray<CountlyAIModelPrice *> *)overrides;

/**
 * Prices a call from its split token counts: every token is billed in exactly one cost part. Without an input count there is no cost, without an output count only the input is priced. A cost that no number can hold counts as no price.
 * @param model The model ID
 * @param usage The split token counts
 * @param overrides The prices the app set, in the order it set them
 * @return The cost
 */
+ (CountlyAICostResult *)costOfModel:(nullable NSString *)model usage:(CountlyAIUsageSplit *)usage overrides:(NSArray<CountlyAIModelPrice *> *)overrides;

@end

NS_ASSUME_NONNULL_END
