// CountlyAIConfig.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>
#import "CountlyAIValues.h"

NS_ASSUME_NONNULL_BEGIN

/**
 * Returns the app's own ID of the current run, or nil to have the SDK generate one.
 */
typedef NSString * _Nullable (^CLYAIRunIDProvider)(void);

/**
 * Gets the IDs of each recorded model call, for example to rate its answer later.
 */
typedef void (^CLYAIPromptCallback)(CountlyAIPromptInfo *info);

/**
 * Options of AI observability, reached through @c ai on @c CountlyConfig.
 * @discussion The SDK reads them once, when it starts. An invalid value is ignored and the previous one stays; the SDK logs a warning for it when it starts.
 */
@interface CountlyAIConfig : NSObject

/**
 * Sets what leaves the app: 0 (default) the model calls only, 1 adds one event for each tool call, 2 adds the argument values and error texts of tools and the text previews of prompts, answers and reasoning.
 * @discussion The error text of a model call, the names of the tools it asked for, its provider metadata and the comment of a rating are sent at every level.
 * @param level 0, 1 or 2
 */
- (void)setObservabilityLevel:(NSInteger)level;

/**
 * Sets the most characters a text preview keeps, the cut marker included.
 * @param length 1 to 8192, 200 by default; a larger value is lowered to 8192
 */
- (void)setTextPreviewLength:(NSInteger)length;

/**
 * Sets the most characters one tool argument value keeps, the cut marker included.
 * @discussion One large argument can make a request the server refuses, with every event in it.
 * @param length 1 to 8192, 1024 by default; a larger value is lowered to 8192
 */
- (void)setParamValueLength:(NSInteger)length;

/**
 * Labels every AI event with the deployment.
 * @param environment For example "production" (default) or "staging"
 */
- (void)setEnvironment:(NSString *)environment;

/**
 * Labels every AI event with the kind of traffic.
 * @param source For example "api" (default), "chat" or "agent"
 */
- (void)setSource:(NSString *)source;

/**
 * Labels every AI event with tags, for example for cost attribution. An empty tag is left out.
 * @param tags The tags
 */
- (void)setTags:(NSArray<NSString *> *)tags;

/**
 * Adds or changes the price of a model.
 * @discussion The name also covers every longer name, such as a dated version of the model. For a model in the SDK's price table, the rates given replace the table's; for another model, a rate not given is 0.
 *
 * The table has the public list prices, so the cost is an estimate: discounts, batch prices, service tiers, regional prices, tool fees and the higher rates of some models for long prompts are not in it. A model that is neither in the table nor set here has no cost.
 * @param price The rates, at least one, each a number of at least 0
 * @param model The model name
 */
- (void)setModelPrice:(CountlyAIModelPrice *)price forModel:(NSString *)model NS_SWIFT_NAME(setModelPrice(_:forModel:));

/**
 * Sets the provider of the app's own ID of the current run.
 * @discussion The SDK asks it once for each model call recorded without a run ID, for a timer when the timer starts; nil or an empty answer makes the SDK generate one.
 * @param provider The run ID provider
 */
- (void)setRunIDProvider:(CLYAIRunIDProvider)provider NS_SWIFT_NAME(setRunIDProvider(_:));

/**
 * Sets a callback that gets the IDs of each recorded model call, for example to rate its answer later.
 * @discussion It is called on the thread that recorded the call.
 * @param callback The prompt callback
 */
- (void)setPromptCallback:(CLYAIPromptCallback)callback NS_SWIFT_NAME(setPromptCallback(_:));

@end

NS_ASSUME_NONNULL_END
