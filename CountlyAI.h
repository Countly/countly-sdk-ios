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
 *
 * A call that is still open when the app closes, the SDK is halted or the device ID changes without merge is recorded then, as @c CLYAIStatusIncomplete. A timer that the app releases without ending it records nothing, and neither does one whose consent for events was given or removed since it started.
 */
@interface CountlyAIInteractionTimer : NSObject

/// Not available: start a timer with startInteractionWithModel:provider: on CountlyAI.
- (instancetype)init NS_UNAVAILABLE;
/// Not available: start a timer with startInteractionWithModel:provider: on CountlyAI.
+ (instancetype)new NS_UNAVAILABLE;

/**
 * Marks the moment the first token of the answer or of its reasoning arrived, for the time to first token. Only the first call counts.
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
 * AI observability: records the model calls, tool calls and answer ratings of the app as the events the server's AI analytics shows.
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
 * @discussion The tool calls a model asked for belong into the @c tools of its call: a tool call recorded both ways counts twice.
 * @param run The run and its tool calls
 */
- (void)recordToolCalls:(CountlyAIToolRun *)run NS_SWIFT_NAME(recordToolCalls(_:));

/**
 * Records a rating of an answer: of a whole run, or of one model call when the feedback names its run too.
 * @param feedback The rating
 */
- (void)recordFeedback:(CountlyAIFeedback *)feedback NS_SWIFT_NAME(recordFeedback(_:));

/**
 * Records a thumbs up or thumbs down for the answer of a recorded call. It rates the whole run of the call, and names the model, provider and conversation of the call.
 * @param info The IDs @c recordInteraction: or a timer returned
 * @param rating The rating
 */
- (void)recordFeedbackForPromptInfo:(CountlyAIPromptInfo *)info rating:(CLYAIRating)rating NS_SWIFT_NAME(recordFeedback(_:rating:));

/**
 * Records a thumbs up or thumbs down with the IDs a backend returned for a call it recorded.
 * @param promptID The run ID to rate the whole run, or the event ID of one call together with its run ID
 * @param runID The run ID of the call when @c promptID is its event ID, else nil
 * @param rating The rating
 */
- (void)recordFeedbackWithPromptID:(NSString *)promptID runID:(nullable NSString *)runID rating:(CLYAIRating)rating NS_SWIFT_NAME(recordFeedback(promptID:runID:rating:));

@end

NS_ASSUME_NONNULL_END
