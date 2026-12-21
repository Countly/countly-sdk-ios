// CountlyAI.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>
#import "CountlyAIValues.h"

NS_ASSUME_NONNULL_BEGIN

/**
 * Times one model call, from @c startInteractionWithModel:provider: to an end or fail call, and records it then.
 * @discussion It measures on a clock that a change of the device time does not move, like the timed events. A timer ends once; its methods can be called from any thread.
 */
@interface CountlyAIInteractionTimer : NSObject

/// Not available: start a timer with startInteractionWithModel:provider: on CountlyAI.
- (instancetype)init NS_UNAVAILABLE;
/// Not available: start a timer with startInteractionWithModel:provider: on CountlyAI.
+ (instancetype)new NS_UNAVAILABLE;

/**
 * Marks the moment the first token of the answer arrived, for the time to first token. Only the first call counts.
 */
- (void)firstToken;

/**
 * Ends the timer and records the call with its token counts and status.
 * @param usage The token counts of the call, or nil when the model reported none
 * @param status How the call ended
 * @return The IDs of the recorded call, to rate its answer later; nil when nothing was recorded or the timer had ended
 */
- (nullable CountlyAIPromptInfo *)endWithUsage:(nullable CountlyAIUsage *)usage status:(CLYAIStatus)status NS_SWIFT_NAME(end(usage:status:));

/**
 * Ends the timer and records the call with every value the interaction gives: finish reason, tools, text, conversation.
 * @discussion A value the interaction leaves unset comes from the timer: the model and provider it was started with, the latency and the time to first token it measured.
 * @param interaction The values of the call
 * @return The IDs of the recorded call, to rate its answer later; nil when nothing was recorded or the timer had ended
 */
- (nullable CountlyAIPromptInfo *)endWithInteraction:(nullable CountlyAIInteraction *)interaction NS_SWIFT_NAME(end(_:));

/**
 * Ends the timer and records the call as failed.
 * @param error The error of the call, or nil when there is no text
 * @return The IDs of the recorded call; nil when nothing was recorded or the timer had ended
 */
- (nullable CountlyAIPromptInfo *)failWithError:(nullable NSString *)error NS_SWIFT_NAME(fail(error:));

@end

/**
 * AI observability: records the model calls and tool calls of the app as the events the server's AI analytics shows.
 * @discussion The events need the consent for @c CLYConsentEvents, and nothing is recorded while the server turns tracking off. Calls made before the SDK starts are ignored.
 */
@interface CountlyAI : NSObject

/**
 * The AI interface of the SDK, also reached through @c ai on @c Countly.sharedInstance.
 */
+ (instancetype)sharedInstance;

/**
 * Records one model call, and from observability level 1 its tool calls. The prompt callback of the config gets the IDs of the call.
 * @param interaction The call
 * @return The IDs of the recorded call, to rate its answer later; nil when nothing was recorded (no consent, the server turned tracking off, the SDK has not started, or the call was invalid)
 */
- (nullable CountlyAIPromptInfo *)recordInteraction:(CountlyAIInteraction *)interaction NS_SWIFT_NAME(recordInteraction(_:));

/**
 * Starts timing a model call.
 * @discussion End the timer with @c endWithUsage:status:, or with @c failWithError: when the call failed; mark the first token of a streamed answer with @c firstToken.
 * @param model The model that is called, for example "gemini-2.5-flash"
 * @param provider The provider of the model, for example "google", or nil to read it from the model name
 * @return The timer of the call
 */
- (CountlyAIInteractionTimer *)startInteractionWithModel:(nullable NSString *)model provider:(nullable NSString *)provider NS_SWIFT_NAME(startInteraction(model:provider:));

/**
 * Records the tool calls of a run that called no model. Observability level 0 records none.
 * @param run The run and its tool calls
 */
- (void)recordToolCalls:(CountlyAIToolRun *)run NS_SWIFT_NAME(recordToolCalls(_:));

@end

NS_ASSUME_NONNULL_END
