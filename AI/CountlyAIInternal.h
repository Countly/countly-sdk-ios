// CountlyAIInternal.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>
#import "CountlyAI.h"
#import "CountlyAIConfig.h"
#import "Resettable.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString* const kCountlyAIEventInteraction;
extern NSString* const kCountlyAIEventToolUsed;
extern NSString* const kCountlyAIEventToolParameter;
extern NSString* const kCountlyAIEventFeedback;

/**
 * What a timer measured and was started with, used for each value the app's interaction leaves unset.
 */
@interface CountlyAITimerValues : NSObject

/// The model the timer was started with.
@property (nonatomic, copy, nullable) NSString *model;
/// The provider the timer was started with.
@property (nonatomic, copy, nullable) NSString *provider;
/// The run that was open when the timer was started.
@property (nonatomic, copy) NSString *runID;
/// The measured latency, in milliseconds.
@property (nonatomic, copy) NSNumber *latencyMs;
/// The measured time to first token, in milliseconds, or nil when no first token was marked.
@property (nonatomic, copy, nullable) NSNumber *timeToFirstTokenMs;
/// The user mark when the timer was started, see CountlyAIInternal.
@property (nonatomic) NSUInteger userMark;

@end

@interface CountlyAIInteractionTimer ()

/**
 * Ends the timer and records its call as incomplete with what the timer knows; does nothing when the timer has ended.
 */
- (void)recordAsIncomplete;

@end

@interface CountlyAIModelPrice ()

/// The model name the app set the price for, or nil for a price of the table.
@property (nonatomic, copy, nullable) NSString *model;

@end

@interface CountlyAIPromptInfo ()

/**
 * Creates the IDs of a recorded call.
 * @param runID The run of the call
 * @param eventID The event of the call
 * @param generationIndex The position of the call in its run
 * @param provider The provider sent
 * @param model The model sent
 * @param status How the call ended
 * @param threadID The conversation of the call
 */
- (instancetype)initWithRunID:(NSString *)runID eventID:(NSString *)eventID generationIndex:(NSInteger)generationIndex provider:(NSString *)provider model:(NSString *)model status:(CLYAIStatus)status threadID:(nullable NSString *)threadID;

@end

@interface CountlyAIConfig ()

/// The observability level, 0 by default.
- (NSInteger)getObservabilityLevel;
/// The most characters of a text preview.
- (NSInteger)getTextPreviewLength;
/// The most characters of a tool argument value.
- (NSInteger)getParamValueLength;
/// The environment of every AI event.
- (NSString *)getEnvironment;
/// The source of every AI event.
- (NSString *)getSource;
/// The tags of every AI event.
- (NSArray<NSString *> *)getTags;
/// The prices the app set, in the order it set them.
- (NSArray<CountlyAIModelPrice *> *)getModelPrices;
/// The run ID provider.
- (nullable CLYAIRunIDProvider)getRunIDProvider;
/// The prompt callback.
- (nullable CLYAIPromptCallback)getPromptCallback;
/// The warnings of the invalid values the setters ignored, in their order.
- (NSArray<NSString *> *)getWarnings;

@end

/**
 * Builds the four AI events of model calls, tool calls and ratings, and records them through the event queue. Every event of one call gets the same time.
 */
@interface CountlyAIInternal : NSObject <Resettable>

/**
 * The AI module of the running SDK.
 * @return The module, or nil before the SDK starts
 */
+ (nullable instancetype)sharedInstance;

/**
 * Reads the AI options once, when the SDK starts, and logs a warning for each invalid value the setters ignored.
 * @param config The AI options
 */
- (void)applyConfig:(CountlyAIConfig *)config;

/// The observability level the module records at.
@property (nonatomic, readonly) NSInteger level;
/// The most characters of a text preview.
@property (nonatomic, readonly) NSInteger previewLength;
/// The most characters of a tool argument value.
@property (nonatomic, readonly) NSInteger paramLength;
/// The environment of every AI event.
@property (nonatomic, copy, readonly) NSString *environment;
/// The source of every AI event.
@property (nonatomic, copy, readonly) NSString *source;
/// The tags of every AI event.
@property (nonatomic, copy, readonly) NSArray<NSString *> *tags;
/// The prices the app set, in the order it set them.
@property (nonatomic, copy, readonly) NSArray<CountlyAIModelPrice *> *prices;

/**
 * The run of a model call that starts now and that the app gave no run ID: what the run ID provider of the app answers, else a new ID.
 * @param method The public method, for the log
 * @return The run ID
 */
- (NSString *)runIDForNewCall:(NSString *)method;

/**
 * Keeps a timer in the list of the open ones until it ends or the app drops it.
 * @param timer The timer that was started
 */
- (void)timerStarted:(CountlyAIInteractionTimer *)timer;

/**
 * Takes a timer out of the list of the open ones.
 * @param timer The timer that has ended
 */
- (void)timerEnded:(CountlyAIInteractionTimer *)timer;

/**
 * The timers that the app started, still holds and has not ended, in no order.
 */
- (NSArray<CountlyAIInteractionTimer *> *)openTimers;

/**
 * Records the call of every open timer as incomplete.
 * @discussion For the moments after which such a call can not be recorded any more: the SDK is halted, the app closes, or it changes to another user, who did not make the call.
 */
- (void)recordOpenTimers;

/**
 * A number that changes when another user comes, and when the user gives, removes or refuses the consent for events.
 * @discussion A call reads it when it begins and compares it before its events are stored, so that they never reach another user and hold nothing from a time without consent.
 */
+ (NSUInteger)userMark;

/**
 * Records one model call and the tool events its level allows, then tells the prompt callback.
 * @param interaction The call
 * @param method The public method, for the log
 * @param timer What a timer measured, or nil for a call the app recorded itself
 * @return The IDs of the recorded call, or nil when nothing was recorded
 */
- (nullable CountlyAIPromptInfo *)recordInteraction:(nullable CountlyAIInteraction *)interaction method:(NSString *)method timer:(nullable CountlyAITimerValues *)timer NS_SWIFT_NAME(recordInteraction(_:method:timer:));

/**
 * Records the tool calls of a run that called no model, with the run as their parent.
 * @param run The run
 * @param method The public method, for the log
 */
- (void)recordToolCalls:(nullable CountlyAIToolRun *)run method:(NSString *)method NS_SWIFT_NAME(recordToolCalls(_:method:));

/**
 * Records one rating of a run, or of one model call when a run ID different from the prompt ID is given.
 * @param feedback The rating
 * @param method The public method, for the log
 */
- (void)recordFeedback:(nullable CountlyAIFeedback *)feedback method:(NSString *)method NS_SWIFT_NAME(recordFeedback(_:method:));

/**
 * Records a thumbs up or thumbs down for the run of a recorded call, naming the model, provider and conversation of the call.
 * @param info The IDs of the call
 * @param rating The rating
 * @param method The public method, for the log
 */
- (void)recordFeedbackForPromptInfo:(nullable CountlyAIPromptInfo *)info rating:(CLYAIRating)rating method:(NSString *)method NS_SWIFT_NAME(recordFeedback(_:rating:method:));

/**
 * Logs a call to a timer that has already ended.
 * @param method The timer method that was called
 */
+ (void)warnTimerEndedTwice:(NSString *)method;

/**
 * Logs a call made while no SDK runs.
 * @param method The public method
 */
+ (void)warnNotStarted:(NSString *)method;

@end

NS_ASSUME_NONNULL_END
