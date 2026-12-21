// CountlyAIValues.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * How a model call or a tool call ended.
 */
typedef NS_ENUM(NSInteger, CLYAIStatus)
{
    /// Not known: the default, sent as "unknown".
    CLYAIStatusUnknown = 0,
    /// The call succeeded.
    CLYAIStatusSuccess,
    /// The call failed.
    CLYAIStatusError,
    /// The call started but never ended, such as a streamed answer the app stopped reading. Model calls only.
    CLYAIStatusIncomplete,
};

/**
 * The kind of a tool call.
 */
typedef NS_ENUM(NSInteger, CLYAIToolType)
{
    /// A function the model asked the app to run: the default.
    CLYAIToolTypeFunctionCall = 0,
    /// A tool of an MCP server.
    CLYAIToolTypeMCPToolCall,
    /// A search in documents or a knowledge base.
    CLYAIToolTypeRetrieval,
    /// Code the model ran.
    CLYAIToolTypeCodeInterpreter,
};

/**
 * Token counts of one model call, as the provider reported them.
 * @discussion @c input counts every input token, cache reads and cache writes included; @c output counts every output token, reasoning included. The other counts are parts of those two.
 */
@interface CountlyAIUsage : NSObject

/**
 * Creates token counts with the input and output totals.
 * @param input Every input token of the call
 * @param output Every output token of the call
 */
- (instancetype)initWithInput:(NSInteger)input output:(NSInteger)output;

/// Every input token, cache reads and cache writes included.
@property (nonatomic, copy, nullable) NSNumber *input;
/// Every output token, reasoning included.
@property (nonatomic, copy, nullable) NSNumber *output;
/// The input tokens read from the provider's cache.
@property (nonatomic, copy, nullable) NSNumber *cacheRead;
/// The input tokens written to the provider's cache.
@property (nonatomic, copy, nullable) NSNumber *cacheWrite;
/// The output tokens the model spent on reasoning.
@property (nonatomic, copy, nullable) NSNumber *reasoning;
/// The input tokens of audio.
@property (nonatomic, copy, nullable) NSNumber *inputAudio;
/// The input tokens of images.
@property (nonatomic, copy, nullable) NSNumber *inputImage;
/// The output tokens of audio.
@property (nonatomic, copy, nullable) NSNumber *outputAudio;
/// The output tokens of images.
@property (nonatomic, copy, nullable) NSNumber *outputImage;

@end

/**
 * The settings a model call was made with.
 */
@interface CountlyAIRequestConfig : NSObject

/// The sampling temperature.
@property (nonatomic, copy, nullable) NSNumber *temperature;
/// The nucleus sampling value.
@property (nonatomic, copy, nullable) NSNumber *topP;
/// The most output tokens the call could produce.
@property (nonatomic, copy, nullable) NSNumber *maxTokens;
/// The frequency penalty.
@property (nonatomic, copy, nullable) NSNumber *frequencyPenalty;
/// The presence penalty.
@property (nonatomic, copy, nullable) NSNumber *presencePenalty;
/// Whether the answer was streamed, a boolean.
@property (nonatomic, copy, nullable) NSNumber *stream;

@end

/**
 * One tool call: one the model asked for, or one a run made.
 */
@interface CountlyAIToolCall : NSObject

/**
 * Creates a tool call of the type @c CLYAIToolTypeFunctionCall.
 * @param name The name of the tool, required
 */
- (instancetype)initWithName:(NSString *)name;

/// Not available: a tool call needs a name, use initWithName:.
- (instancetype)init NS_UNAVAILABLE;
/// Not available: a tool call needs a name, use initWithName:.
+ (instancetype)new NS_UNAVAILABLE;

/// The name of the tool.
@property (nonatomic, copy, readonly) NSString *name;
/// The kind of the tool, @c CLYAIToolTypeFunctionCall by default.
@property (nonatomic) CLYAIToolType type;
/**
 * The arguments of the call: a dictionary of argument names and values, or one value that is sent under the name "input".
 * @discussion They are sent only at observability level 2, each value as text: a string as it is, any other value (number, boolean, dictionary, array, null) as JSON.
 */
@property (nonatomic, copy, nullable) id arguments;
/// How the tool call ended, when the app saw its outcome: @c CLYAIStatusSuccess or @c CLYAIStatusError.
@property (nonatomic) CLYAIStatus status;
/// The error of a failed tool call.
@property (nonatomic, copy, nullable) NSString *error;
/// How long the tool call took, in milliseconds.
@property (nonatomic, copy, nullable) NSNumber *latencyMs;
/// The ID the model gave the tool call.
@property (nonatomic, copy, nullable) NSString *callID;

@end

/**
 * The tool calls of a run that called no model, such as a workflow step that ran tools only.
 */
@interface CountlyAIToolRun : NSObject

/**
 * Creates a run with its tool calls.
 * @param runID The ID of the run, required
 * @param tools The tool calls of the run, at least one
 */
- (instancetype)initWithRunID:(NSString *)runID tools:(NSArray<CountlyAIToolCall *> *)tools;

/// Not available: a run needs an ID and tool calls, use initWithRunID:tools:.
- (instancetype)init NS_UNAVAILABLE;
/// Not available: a run needs an ID and tool calls, use initWithRunID:tools:.
+ (instancetype)new NS_UNAVAILABLE;

/// The ID of the run.
@property (nonatomic, copy, readonly) NSString *runID;
/// The tool calls of the run.
@property (nonatomic, copy, readonly) NSArray<CountlyAIToolCall *> *tools;
/// The conversation the run belongs to.
@property (nonatomic, copy, nullable) NSString *threadID;
/// The agent that made the run.
@property (nonatomic, copy, nullable) NSString *agentName;
/// The workflow the run belongs to.
@property (nonatomic, copy, nullable) NSString *workflowName;
/// The trace the run belongs to.
@property (nonatomic, copy, nullable) NSString *traceID;
/// When the run ended; the time of recording when not set.
@property (nonatomic, copy, nullable) NSDate *endedAt;

@end

/**
 * One model call.
 */
@interface CountlyAIInteraction : NSObject

/// The model that answered, for example "gpt-4o-mini-2024-07-18".
@property (nonatomic, copy, nullable) NSString *model;
/// The model the app asked for, when it differs from the one that answered.
@property (nonatomic, copy, nullable) NSString *modelRequested;
/// The provider of the model, for example "openai"; read from the model name when not set.
@property (nonatomic, copy, nullable) NSString *provider;
/// The base URL the call went to, which tells the kind of endpoint, for example "https://api.openai.com/v1".
@property (nonatomic, copy, nullable) NSString *apiBaseURL;
/// The kind of endpoint, overriding the one read from @c apiBaseURL: "vendor_direct", "azure_openai", "gateway", "local_infra" or "unknown".
@property (nonatomic, copy, nullable) NSString *apiHostType;
/// How the call ended.
@property (nonatomic) CLYAIStatus status;
/// The finish reason the provider reported, for example "stop".
@property (nonatomic, copy, nullable) NSString *finishReason;
/// The error of a failed call.
@property (nonatomic, copy, nullable) NSString *error;
/// The token counts of the call.
@property (nonatomic, strong, nullable) CountlyAIUsage *usage;
/// How long the call took, in milliseconds.
@property (nonatomic, copy, nullable) NSNumber *latencyMs;
/// How long the first token of the answer took, in milliseconds.
@property (nonatomic, copy, nullable) NSNumber *timeToFirstTokenMs;
/// How long the whole run took, in milliseconds; the latency of the call when not set.
@property (nonatomic, copy, nullable) NSNumber *runLatencyMs;
/// When the call ended; the time of recording when not set.
@property (nonatomic, copy, nullable) NSDate *endedAt;
/// The ID of the run the call belongs to; the run ID provider's answer or a new ID when not set.
@property (nonatomic, copy, nullable) NSString *runID;
/// The position of the call in its run, 0 by default.
@property (nonatomic, copy, nullable) NSNumber *generationIndex;
/// The conversation the call belongs to.
@property (nonatomic, copy, nullable) NSString *threadID;
/// The ID of the run that started this run.
@property (nonatomic, copy, nullable) NSString *parentRunID;
/// The agent that made the call.
@property (nonatomic, copy, nullable) NSString *agentName;
/// The workflow the call belongs to.
@property (nonatomic, copy, nullable) NSString *workflowName;
/// The number of steps of the run.
@property (nonatomic, copy, nullable) NSNumber *stepCount;
/// The trace the call belongs to.
@property (nonatomic, copy, nullable) NSString *traceID;
/// The span of the call.
@property (nonatomic, copy, nullable) NSString *spanID;
/// The span the call's span belongs to.
@property (nonatomic, copy, nullable) NSString *parentSpanID;
/// The ID the provider gave the answer.
@property (nonatomic, copy, nullable) NSString *responseID;
/// The model the provider's answer names.
@property (nonatomic, copy, nullable) NSString *responseModel;
/// The settings the call was made with.
@property (nonatomic, strong, nullable) CountlyAIRequestConfig *requestConfig;
/// The tool calls the model asked for.
@property (nonatomic, copy, nullable) NSArray<CountlyAIToolCall *> *tools;
/// The prompt, sent as a preview only at observability level 2.
@property (nonatomic, copy, nullable) NSString *textInput;
/// The answer, sent as a preview only at observability level 2.
@property (nonatomic, copy, nullable) NSString *textOutput;
/// The reasoning of the model, sent as a preview only at observability level 2.
@property (nonatomic, copy, nullable) NSString *textReasoning;
/// Other values of the provider, each a value JSON can hold.
@property (nonatomic, copy, nullable) NSDictionary<NSString *, id> *providerMetadata;

@end

/**
 * The IDs of a recorded model call. Keep them with the answer to rate it later.
 */
@interface CountlyAIPromptInfo : NSObject

/// Not available: the SDK creates the IDs of each call it records.
- (instancetype)init NS_UNAVAILABLE;
/// Not available: the SDK creates the IDs of each call it records.
+ (instancetype)new NS_UNAVAILABLE;

/// The ID of the run of the call.
@property (nonatomic, copy, readonly) NSString *runID;
/// The ID of the call's event.
@property (nonatomic, copy, readonly) NSString *eventID;
/// The position of the call in its run.
@property (nonatomic, readonly) NSInteger generationIndex;
/// The provider of the model, "unknown" when it is not known.
@property (nonatomic, copy, readonly) NSString *provider;
/// The model, "unknown" when it is not known.
@property (nonatomic, copy, readonly) NSString *model;
/// How the call ended.
@property (nonatomic, readonly) CLYAIStatus status;
/// The conversation of the call.
@property (nonatomic, copy, readonly, nullable) NSString *threadID;

@end

/**
 * Prices of a model in US dollars per 1,000,000 tokens. A rate left unset keeps the SDK's rate.
 */
@interface CountlyAIModelPrice : NSObject

/// The price of input tokens.
@property (nonatomic, copy, nullable) NSNumber *inputPerMillion;
/// The price of output tokens.
@property (nonatomic, copy, nullable) NSNumber *outputPerMillion;
/// The price of input tokens read from the cache.
@property (nonatomic, copy, nullable) NSNumber *cacheReadPerMillion;
/// The price of input tokens written to the cache.
@property (nonatomic, copy, nullable) NSNumber *cacheWritePerMillion;
/// The price of reasoning tokens.
@property (nonatomic, copy, nullable) NSNumber *reasoningPerMillion;

@end

NS_ASSUME_NONNULL_END
