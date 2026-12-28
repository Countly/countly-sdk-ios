// CountlyAIInternal.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyCommon.h"
#import "CountlyAIInternal.h"
#import "CountlyAIUtils.h"
#import "CountlyAICost.h"

NSString* const kCountlyAIEventInteraction = @"[CLY]_llm_interaction";
NSString* const kCountlyAIEventToolUsed = @"[CLY]_llm_tool_used";
NSString* const kCountlyAIEventToolParameter = @"[CLY]_llm_tool_usage_parameter";
NSString* const kCountlyAIEventFeedback = @"[CLY]_llm_interaction_feedback";

static NSString* const kCountlyAIParentRun = @"run";
static NSString* const kCountlyAIAdapterManual = @"manual";
static const NSInteger kCountlyAISchemaVersion = 2;
/// The first second of the year 10000. A later time is taken for a mistake, such as milliseconds given as seconds.
static const NSTimeInterval kCountlyAIFirstTimeOutOfRange = 253402300800;

@implementation CountlyAITimerValues
@end

/// What every event of one call shares.
@interface CountlyAICall : NSObject
/// The public method, for the log.
@property (nonatomic, copy) NSString *method;
/// The time of every event of the call, in milliseconds.
@property (nonatomic) long long timestampMs;
/// The run of the call.
@property (nonatomic, copy) NSString *runID;
/// The conversation of the call.
@property (nonatomic, copy) NSString *threadID;
@end

@implementation CountlyAICall
@end

@interface CountlyAIInternal ()
{
    NSHashTable<CountlyAIInteractionTimer *>* _openTimers;
}
@property (nonatomic) NSInteger level;
@property (nonatomic) NSInteger previewLength;
@property (nonatomic) NSInteger paramLength;
@property (nonatomic, copy) NSString *environment;
@property (nonatomic, copy) NSString *source;
@property (nonatomic, copy) NSArray<NSString *> *tags;
@property (nonatomic, copy) NSArray<CountlyAIModelPrice *> *prices;
@property (nonatomic, copy) CLYAIRunIDProvider runIDProvider;
@property (nonatomic, copy) CLYAIPromptCallback promptCallback;
@end

static CountlyAIInternal* s_sharedInstance = nil;
static dispatch_once_t onceToken;

@implementation CountlyAIInternal

+ (instancetype)sharedInstance
{
    if (!CountlyCommon.sharedInstance.hasStarted)
        return nil;

    dispatch_once(&onceToken, ^{s_sharedInstance = self.new;});
    return s_sharedInstance;
}

/// Creates the module with the default options, which the config replaces when the SDK starts.
- (instancetype)init
{
    if (self = [super init])
    {
        _openTimers = NSHashTable.weakObjectsHashTable;
        [self takeOptionsOf:CountlyAIConfig.new];
    }

    return self;
}

/// Drops the module, so the next start creates a new one and the timers of this one record nothing.
- (void)resetInstance
{
    CLY_LOG_I(@"%s", __FUNCTION__);
    onceToken = 0;
    s_sharedInstance = nil;
}

/// Takes the options of the config as they are now.
- (void)takeOptionsOf:(CountlyAIConfig *)config
{
    self.level = config.getObservabilityLevel;
    self.previewLength = config.getTextPreviewLength;
    self.paramLength = config.getParamValueLength;
    self.environment = config.getEnvironment;
    self.source = config.getSource;
    self.tags = config.getTags;
    self.prices = config.getModelPrices;
    self.runIDProvider = config.getRunIDProvider;
    self.promptCallback = config.getPromptCallback;
}

- (void)applyConfig:(CountlyAIConfig *)config
{
    [self takeOptionsOf:config];
    for (NSString* warning in config.getWarnings)
    {
        CLY_LOG_W(@"%s ai config, %@", __FUNCTION__, warning);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w121"];
    }
    CLY_LOG_I(@"%s ai options are applied, observabilityLevel: [%ld], textPreviewLength: [%ld], paramValueLength: [%ld], environment: [%@], source: [%@], tagCount: [%lu], modelPriceCount: [%lu], runIDProviderProvided: [%@], promptCallbackProvided: [%@]", __FUNCTION__, (long)self.level, (long)self.previewLength, (long)self.paramLength, self.environment, self.source, (unsigned long)self.tags.count, (unsigned long)self.prices.count, self.runIDProvider ? @"YES" : @"NO", self.promptCallback ? @"YES" : @"NO");
}

#pragma mark - Calls

- (CountlyAIPromptInfo *)recordInteraction:(CountlyAIInteraction *)interaction method:(NSString *)method timer:(CountlyAITimerValues *)timer
{
    if (![interaction isKindOfClass:CountlyAIInteraction.class])
    {
        [self warn:method reason:@"the interaction is missing, the call is ignored" code:@"w700"];
        return nil;
    }

    NSUInteger userMark = timer ? timer.userMark : CountlyAIInternal.userMark;
    if (![self mayRecord:method])
        return nil;

    NSString* runID = [self rawText:interaction.runID name:@"runID" method:method] ?: timer.runID ?: [self runIDForNewCall:method];
    CountlyAIPromptInfo* info = [self storeInteraction:interaction runID:runID method:method timer:timer userMark:userMark];
    if (info && self.promptCallback)
        self.promptCallback(info);

    return info;
}

/// Records the events of a model call and returns its IDs, or nil when the call is not wanted any more, because the consent for events
/// or the user changed or the SDK was halted since the user mark was read. The app's run ID provider runs before and its prompt callback
/// after, so no lock is held while they do.
- (CountlyAIPromptInfo *)storeInteraction:(CountlyAIInteraction *)interaction runID:(NSString *)runID method:(NSString *)method timer:(CountlyAITimerValues *)timer userMark:(NSUInteger)userMark
{
    CLY_HOLD_CONSENT_CHANGES();
    if (userMark != CountlyAIInternal.userMark)
    {
        CLY_LOG_D(@"%s %@, the consent for events or the user changed since the call began, it is not recorded", __FUNCTION__, method);
        return nil;
    }

    // asked again, as the answer can have changed while the run ID provider ran
    if (![self mayRecord:method])
        return nil;

    CountlyAICall* call = [self callOf:method endedAt:interaction.endedAt runID:runID threadID:interaction.threadID];
    NSArray<CountlyAIToolCall *>* tools = [self validTools:interaction.tools method:method];
    NSMutableDictionary<NSString *, id>* fields = [self interactionFields:interaction call:call tools:tools timer:timer];
    [self emit:kCountlyAIEventInteraction fields:fields call:call];
    NSDictionary* context = [self contextWithAgent:interaction.agentName workflow:interaction.workflowName trace:interaction.traceID method:method];
    [self toolEvents:tools call:call parentID:fields[@"event_id"] parentKey:kCountlyAIEventInteraction context:context];

    CLYAIStatus status = [CountlyAIInternal statusValue:interaction.status] ? interaction.status : CLYAIStatusUnknown;
    return [CountlyAIPromptInfo.alloc initWithRunID:runID eventID:fields[@"event_id"] generationIndex:[fields[@"generation_index"] integerValue] provider:fields[@"provider"] model:fields[@"model"] status:status threadID:call.threadID];
}

- (void)recordToolCalls:(CountlyAIToolRun *)run method:(NSString *)method
{
    CLY_HOLD_CONSENT_CHANGES();
    if (![run isKindOfClass:CountlyAIToolRun.class])
    {
        [self warn:method reason:@"the run is missing, the call is ignored" code:@"w700"];
        return;
    }

    NSString* runID = [self rawText:run.runID name:@"runID" method:method];
    NSArray<CountlyAIToolCall *>* tools = [self validTools:run.tools method:method];
    if (!runID || tools.count == 0)
    {
        [self warn:method reason:@"a run ID and at least one tool are required, the call is ignored" code:@"w700"];
        return;
    }

    if (self.level < 1)
    {
        CLY_LOG_D(@"%s %@, observability level 0 records no tool events", __FUNCTION__, method);
        return;
    }

    if (![self mayRecord:method])
        return;

    CountlyAICall* call = [self callOf:method endedAt:run.endedAt runID:runID threadID:run.threadID];
    NSDictionary* context = [self contextWithAgent:run.agentName workflow:run.workflowName trace:run.traceID method:method];
    [self toolEvents:tools call:call parentID:runID parentKey:kCountlyAIParentRun context:context];
}

- (void)recordFeedback:(CountlyAIFeedback *)feedback method:(NSString *)method
{
    CLY_HOLD_CONSENT_CHANGES();
    if (![feedback isKindOfClass:CountlyAIFeedback.class])
    {
        [self warn:method reason:@"the feedback is missing, the call is ignored" code:@"w700"];
        return;
    }

    NSString* promptID = [self rawText:feedback.promptID name:@"promptID" method:method];
    NSString* rating = [self text:feedback.rating method:method];
    if (!promptID || !rating)
    {
        [self warn:method reason:@"a prompt ID and a rating are required, the call is ignored" code:@"w700"];
        return;
    }

    if (![self mayRecord:method])
        return;

    NSString* runID = [self rawText:feedback.runID name:@"runID" method:method] ?: promptID;
    CountlyAICall* call = [self callOf:method endedAt:nil runID:runID threadID:feedback.threadID];
    NSMutableDictionary<NSString *, id>* fields = [self envelope:call];
    fields[@"prompt_id"] = promptID;
    fields[@"parent_event_key"] = [runID isEqualToString:promptID] ? kCountlyAIParentRun : kCountlyAIEventInteraction;
    fields[@"rating"] = rating;
    NSNumber* score = feedback.score;
    if (score && ![CountlyAIUtils isNumber:score])
    {
        [self warn:method reason:@"the score must be a finite number, it is ignored" code:@"w750"];
        score = nil;
    }

    NSString* category = [self text:feedback.category method:method];
    if ([rating isEqualToString:@"thumbs_up"] || [rating isEqualToString:@"thumbs_down"])
        fields[@"rating_kind"] = @"binary";
    else if (score != nil)
        fields[@"rating_kind"] = @"score";
    else
        fields[@"rating_kind"] = category ? @"category" : @"other";

    fields[@"score"] = score;
    fields[@"category"] = category;
    fields[@"comment"] = [self text:feedback.comment method:method];
    fields[@"model"] = [self text:feedback.model method:method];
    fields[@"provider"] = [CountlyAIUtils normalizedProvider:[self text:feedback.provider method:method]];
    [fields addEntriesFromDictionary:[self contextWithAgent:feedback.agentName workflow:feedback.workflowName trace:feedback.traceID method:method]];
    [self emit:kCountlyAIEventFeedback fields:fields call:call];
}

- (void)recordFeedbackForPromptInfo:(CountlyAIPromptInfo *)info rating:(CLYAIRating)rating method:(NSString *)method
{
    if (![info isKindOfClass:CountlyAIPromptInfo.class])
    {
        [self warn:method reason:@"the prompt info is missing, the call is ignored" code:@"w700"];
        return;
    }

    CountlyAIFeedback* feedback = [CountlyAIFeedback.alloc initWithPromptID:info.runID rating:rating];
    feedback.threadID = info.threadID;
    if (![info.model isEqualToString:kCountlyAIUnknown])
        feedback.model = info.model;
    if (![info.provider isEqualToString:kCountlyAIUnknown])
        feedback.provider = info.provider;
    [self recordFeedback:feedback method:method];
}

+ (void)warnTimerEndedTwice:(NSString *)method
{
    CLY_LOG_W(@"%s %@, the timer has already ended, the call is ignored", __FUNCTION__, method);
    [CountlyHealthTracker.sharedInstance recordLogCode:@"w700" forUsageArea:@"events"];
}

+ (void)warnNotStarted:(NSString *)method
{
    CLY_LOG_W(@"%s %@, the SDK has not been started, the call is ignored", __FUNCTION__, method);
    [CountlyHealthTracker.sharedInstance recordLogCode:@"w101"];
}

- (NSString *)runIDForNewCall:(NSString *)method
{
    NSString* provided = self.runIDProvider ? [self rawText:self.runIDProvider() name:@"the answer of the run ID provider" method:method] : nil;
    return provided ?: [CountlyAIInternal newID];
}

- (void)timerStarted:(CountlyAIInteractionTimer *)timer
{
    @synchronized (_openTimers)
    {
        [_openTimers addObject:timer];
    }
}

- (void)timerEnded:(CountlyAIInteractionTimer *)timer
{
    @synchronized (_openTimers)
    {
        [_openTimers removeObject:timer];
    }
}

- (NSArray<CountlyAIInteractionTimer *> *)openTimers
{
    @synchronized (_openTimers)
    {
        return _openTimers.allObjects;
    }
}

- (void)recordOpenTimers
{
    NSArray<CountlyAIInteractionTimer *>* timers = self.openTimers;
    CLY_LOG_D(@"%s open timers: [%lu]", __FUNCTION__, (unsigned long)timers.count);
    for (CountlyAIInteractionTimer* timer in timers)
    {
        [self timerEnded:timer];
        [timer recordAsIncomplete];
    }
}

+ (NSUInteger)userMark
{
    CountlyConsentManager* consentManager = CountlyConsentManager.sharedInstance;
    return consentManager.refusalCount + consentManager.eventsConsentChangeCount + CountlyCommon.sharedInstance.deviceIDChangeWithoutMergeCount;
}

/// Whether this module belongs to the running SDK, the consent for events is given and the server allows tracking.
- (BOOL)mayRecord:(NSString *)method
{
    if (CountlyAIInternal.sharedInstance != self)
    {
        [CountlyAIInternal warnNotStarted:method];
        return NO;
    }

    if (!CountlyConsentManager.sharedInstance.consentForEvents)
    {
        CLY_LOG_V(@"%s %@, the consent for events is not given, nothing is recorded", __FUNCTION__, method);
        return NO;
    }

    if (!CountlyServerConfig.sharedInstance.trackingEnabled)
    {
        [self warn:method reason:@"tracking is turned off by the server, nothing is recorded" code:@"w505"];
        return NO;
    }

    return YES;
}

#pragma mark - Events

/// The fields of the interaction event of a call.
- (NSMutableDictionary<NSString *, id> *)interactionFields:(CountlyAIInteraction *)it call:(CountlyAICall *)call tools:(NSArray<CountlyAIToolCall *> *)tools timer:(CountlyAITimerValues *)timer
{
    NSString* method = call.method;
    NSMutableDictionary<NSString *, id>* fields = [self envelope:call];
    fields[@"prompt_id"] = fields[@"event_id"];
    fields[@"parent_event_key"] = kCountlyAIEventInteraction;
    fields[@"generation_index"] = @([self index:it.generationIndex method:method]);
    fields[@"parent_prompt_id"] = [self rawText:it.parentRunID name:@"parentRunID" method:method];

    NSString* model = [self rawText:it.model name:@"model" method:method] ?: [self rawText:timer.model name:@"model" method:method];
    NSString* givenProvider = [self rawText:it.provider name:@"provider" method:method] ?: [self rawText:timer.provider name:@"provider" method:method];
    NSString* provider = [CountlyAIUtils normalizedProvider:givenProvider] ?: [CountlyAIUtils providerFromModel:model] ?: kCountlyAIUnknown;
    fields[@"model"] = model ? [self cut:model method:method] : kCountlyAIUnknown;
    fields[@"provider"] = [self cut:provider method:method];

    NSString* host = nil;
    NSString* hostType = [CountlyAIUtils apiHostTypeOfBaseURL:it.apiBaseURL host:&host];
    if (it.apiHostType)
    {
        if ([@[@"vendor_direct", @"azure_openai", @"gateway", @"local_infra", kCountlyAIUnknown] containsObject:it.apiHostType])
            hostType = it.apiHostType;
        else
            [self warn:method reason:@"apiHostType is not a known kind of endpoint, it is ignored" code:@"w700"];
    }
    fields[@"api_host_type"] = hostType;

    NSString* status = [CountlyAIInternal statusValue:it.status];
    if (!status && it.status != CLYAIStatusUnknown)
        [self warn:method reason:@"the status is not a known value, unknown is used" code:@"w700"];
    fields[@"status"] = status ?: kCountlyAIUnknown;

    NSString* rawReason = nil;
    fields[@"finish_reason"] = [CountlyAIUtils normalizedFinishReason:it.finishReason rawReason:&rawReason];

    CountlyAIUsageSplit* usage = [CountlyAIUtils splitUsage:[self validUsage:it.usage method:method]];
    if (usage.clamped)
        [self warn:method reason:@"the token parts add up to more than their total and were cut" code:@"w700"];
    fields[@"usage_state"] = usage.reported ? @"reported" : kCountlyAINotReported;
    CountlyAICostResult* cost = [CountlyAICost costOfModel:model usage:usage overrides:self.prices];
    fields[@"cost_priced"] = cost.priced;

    NSMutableDictionary<NSString *, id>* metadata = [self metadata:it.providerMetadata method:method];
    if (givenProvider && ![givenProvider isEqualToString:provider])
        metadata[@"provider_id"] = [self cut:givenProvider method:method];
    if (metadata.count)
        fields[@"provider_metadata"] = metadata;

    fields[@"api_host"] = host ? [self cut:host method:method] : nil;
    NSNumber* latency = [self number:it.latencyMs name:@"latencyMs" method:method] ?: timer.latencyMs;
    NSNumber* runLatency = [self number:it.runLatencyMs name:@"runLatencyMs" method:method];
    fields[@"latency_total"] = latency;
    fields[@"run_latency_total"] = runLatency ?: latency;
    [fields addEntriesFromDictionary:usage.fields];
    [fields addEntriesFromDictionary:cost.fields];
    [fields addEntriesFromDictionary:[self contextWithAgent:it.agentName workflow:it.workflowName trace:it.traceID method:method]];
    NSNumber* stepCount = [self number:it.stepCount name:@"stepCount" method:method];
    if (stepCount.doubleValue > 0)
        fields[@"step_count"] = stepCount;
    fields[@"span_id"] = [self text:it.spanID method:method];
    fields[@"parent_span_id"] = [self text:it.parentSpanID method:method];
    fields[@"response_id"] = [self text:it.responseID method:method];
    fields[@"response_model"] = [self text:it.responseModel method:method];
    NSString* requested = [self rawText:it.modelRequested name:@"modelRequested" method:method];
    if (requested && (!model || ![requested isEqualToString:model]))
        fields[@"model_requested"] = [self cut:requested method:method];
    if (rawReason)
        fields[@"finish_reason_raw"] = [self cut:rawReason method:method];
    fields[@"latency_ttft"] = [self number:it.timeToFirstTokenMs name:@"timeToFirstTokenMs" method:method] ?: timer.timeToFirstTokenMs;
    [fields addEntriesFromDictionary:[self requestFields:it.requestConfig method:method]];
    fields[@"error"] = [self text:it.error method:method];

    if (tools.count)
    {
        NSMutableOrderedSet<NSString *>* names = NSMutableOrderedSet.new;
        for (CountlyAIToolCall* tool in tools)
            [names addObject:[self cut:tool.name method:method]];
        fields[@"tools_requested"] = [CountlyAIUtils joinNames:names.array];
        fields[@"tool_request_count"] = @(tools.count);
    }

    if (self.level >= 2)
    {
        [self preview:it.textInput name:@"text_input_preview" into:fields];
        [self preview:it.textOutput name:@"text_output_preview" into:fields];
        [self preview:it.textReasoning name:@"text_reasoning_preview" into:fields];
    }

    return fields;
}

/// Records one tool event for each tool call from observability level 1, and one event for each argument at level 2, at most
/// as many for each tool call as a segmentation may have values.
- (void)toolEvents:(NSArray<CountlyAIToolCall *> *)tools call:(CountlyAICall *)call parentID:(NSString *)parentID parentKey:(NSString *)parentKey context:(NSDictionary *)context
{
    if (self.level < 1 || tools.count == 0)
        return;

    NSString* method = call.method;
    for (CountlyAIToolCall* tool in tools)
    {
        NSMutableDictionary<NSString *, id>* fields = [self child:call parentID:parentID parentKey:parentKey tool:tool context:context];
        NSString* type = [CountlyAIInternal toolTypeValue:tool.type];
        if (!type)
            [self warn:method reason:@"the tool type is not known, function_call is used" code:@"w700"];
        fields[@"type"] = type ?: @"function_call";

        NSString* status = nil;
        if (tool.status == CLYAIStatusSuccess || tool.status == CLYAIStatusError)
            status = [CountlyAIInternal statusValue:tool.status];
        else if (tool.status != CLYAIStatusUnknown)
            [self warn:method reason:@"the tool status must be success or error, unknown is used" code:@"w700"];
        fields[@"status"] = status ?: kCountlyAIUnknown;
        fields[@"latency"] = [self number:tool.latencyMs name:@"latencyMs" method:method];
        // the text can quote the arguments, which are sent at level 2 only
        if (self.level >= 2)
            fields[@"error"] = [self text:tool.error method:method];
        [self emit:kCountlyAIEventToolUsed fields:fields call:call];
    }

    if (self.level < 2)
        return;

    for (CountlyAIToolCall* tool in tools)
    {
        id arguments = tool.arguments;
        if (!arguments || arguments == NSNull.null || [arguments isEqual:@""])
            continue;

        NSDictionary* named = [arguments isKindOfClass:NSDictionary.class] ? arguments : @{@"input": arguments};
        // Foundation keeps no order of a dictionary, so the argument events follow the order of the names
        NSArray* names = [named.allKeys sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
            return [[a description] compare:[b description]];
        }];
        // the model picks the arguments, so without a limit it picks how many events the app sends
        NSUInteger most = CountlyCommon.sharedInstance.maxSegmentationValues;
        if (names.count > most)
        {
            [self warn:method reason:@"a tool call has more arguments than the limit, the rest is left out" code:@"w203"];
            names = [names subarrayWithRange:NSMakeRange(0, most)];
        }
        for (id name in names)
        {
            NSString* text = [CountlyAIUtils paramTextOf:named[name]];
            if (!text)
            {
                CLY_LOG_D(@"%s %@, an argument value can not be written as JSON and is left out", __FUNCTION__, method);
                continue;
            }

            CountlyAICutText* value = [CountlyAIUtils cutText:text cap:self.paramLength];
            NSMutableDictionary<NSString *, id>* fields = [self child:call parentID:parentID parentKey:parentKey tool:tool context:context];
            fields[@"param_name"] = [self cut:[name description] method:method];
            fields[@"param_value"] = value.text;
            fields[@"param_value_state"] = value.truncated ? @"truncated" : @"complete";
            if (value.truncated)
                fields[@"param_value_length"] = @([CountlyAIUtils lengthOfText:text]);
            [self emit:kCountlyAIEventToolParameter fields:fields call:call];
        }
    }
}

/// The fields every tool and argument event of a tool call shares.
- (NSMutableDictionary<NSString *, id> *)child:(CountlyAICall *)call parentID:(NSString *)parentID parentKey:(NSString *)parentKey tool:(CountlyAIToolCall *)tool context:(NSDictionary *)context
{
    NSMutableDictionary<NSString *, id>* fields = [self envelope:call];
    fields[@"prompt_id"] = parentID;
    fields[@"parent_event_key"] = parentKey;
    fields[@"tool_name"] = [self cut:tool.name method:call.method];
    fields[@"call_id"] = [self text:tool.callID method:call.method];
    [fields addEntriesFromDictionary:context];
    return fields;
}

/// The fields every AI event carries, with a new event ID.
- (NSMutableDictionary<NSString *, id> *)envelope:(CountlyAICall *)call
{
    NSMutableDictionary<NSString *, id>* fields = NSMutableDictionary.new;
    fields[@"event_id"] = [CountlyAIInternal newID];
    fields[@"run_id"] = call.runID;
    fields[@"schema_version"] = @(kCountlyAISchemaVersion);
    fields[@"sdk_version"] = CountlyCommon.sharedInstance.SDKVersion;
    fields[@"sdk_core_version"] = kCountlySDKVersion;
    fields[@"sdk_adapter"] = kCountlyAIAdapterManual;
    fields[@"environment"] = [self cut:self.environment method:call.method];
    fields[@"source"] = [self cut:self.source method:call.method];
    fields[@"thread_id"] = call.threadID;
    if (self.tags.count)
    {
        NSMutableArray<NSString *>* tags = NSMutableArray.new;
        for (NSString* tag in self.tags)
            [tags addObject:[self cut:tag method:call.method]];
        fields[@"tags"] = [CountlyAIUtils joinNames:tags];
    }

    return fields;
}

/// Records one AI event through the event queue.
- (void)emit:(NSString *)key fields:(NSDictionary<NSString *, id> *)fields call:(CountlyAICall *)call
{
    [Countly.sharedInstance recordAIEvent:key segmentation:fields timestampMs:call.timestampMs];
}

#pragma mark - Values

/// What every event of one call shares.
- (CountlyAICall *)callOf:(NSString *)method endedAt:(NSDate *)endedAt runID:(NSString *)runID threadID:(NSString *)threadID
{
    CountlyAICall* call = CountlyAICall.new;
    call.method = method;
    call.timestampMs = [self timestampMsOf:endedAt method:method];
    call.runID = runID;
    call.threadID = [self text:threadID method:method];
    return call;
}

/// The time of the events of a call in milliseconds: its end time when that is a date from 1970 to the year 9999, else now.
- (long long)timestampMsOf:(NSDate *)endedAt method:(NSString *)method
{
    if (endedAt)
    {
        NSTimeInterval seconds = [endedAt isKindOfClass:NSDate.class] ? endedAt.timeIntervalSince1970 : 0;
        if (seconds > 0 && seconds < kCountlyAIFirstTimeOutOfRange)
            return (long long)floor(seconds * 1000);

        [self warn:method reason:@"endedAt is not a valid time, the current time is used" code:@"w750"];
    }

    return llround(CountlyCommon.sharedInstance.uniqueTimestamp * 1000);
}

/// The agent, workflow and trace fields that were given.
- (NSDictionary<NSString *, NSString *> *)contextWithAgent:(NSString *)agent workflow:(NSString *)workflow trace:(NSString *)trace method:(NSString *)method
{
    NSMutableDictionary<NSString *, NSString *>* context = NSMutableDictionary.new;
    context[@"agent_name"] = [self text:agent method:method];
    context[@"workflow_name"] = [self text:workflow method:method];
    context[@"trace_id"] = [self text:trace method:method];
    return context;
}

/// The tool calls that have a name, in their order.
- (NSArray<CountlyAIToolCall *> *)validTools:(NSArray<CountlyAIToolCall *> *)tools method:(NSString *)method
{
    NSArray* given = [self value:tools ofType:NSArray.class name:@"tools" method:method];
    NSMutableArray<CountlyAIToolCall *>* valid = NSMutableArray.new;
    for (id tool in given)
    {
        if ([tool isKindOfClass:CountlyAIToolCall.class] && [CountlyAIInternal isNonEmptyString:[tool name]])
            [valid addObject:tool];
    }

    if (valid.count < given.count)
        [self warn:method reason:@"a tool that is missing or has no name is left out" code:@"w700"];

    return valid;
}

/// A copy of the token counts without the counts that are not numbers of at least 0, or nil for none.
- (CountlyAIUsage *)validUsage:(CountlyAIUsage *)usage method:(NSString *)method
{
    if (![self value:usage ofType:CountlyAIUsage.class name:@"usage" method:method])
        return nil;

    CountlyAIUsage* valid = CountlyAIUsage.new;
    for (NSString* name in @[@"input", @"output", @"cacheRead", @"cacheWrite", @"reasoning", @"inputAudio", @"inputImage", @"outputAudio", @"outputImage"])
        [valid setValue:[self number:[usage valueForKey:name] name:@"a token count" method:method] forKey:name];

    return valid;
}

/// The fields of the settings a call was made with.
- (NSDictionary<NSString *, id> *)requestFields:(CountlyAIRequestConfig *)config method:(NSString *)method
{
    if (![self value:config ofType:CountlyAIRequestConfig.class name:@"requestConfig" method:method])
        return @{};

    NSMutableDictionary<NSString *, id>* fields = NSMutableDictionary.new;
    NSDictionary<NSString *, NSString *>* names = @{@"temperature": @"config_temperature", @"topP": @"config_top_p", @"maxTokens": @"config_max_tokens", @"frequencyPenalty": @"config_frequency_penalty", @"presencePenalty": @"config_presence_penalty"};
    for (NSString* property in names)
    {
        id value = [config valueForKey:property];
        if (!value)
            continue;

        if ([CountlyAIUtils isNumber:value])
            fields[names[property]] = value;
        else
            [self warn:method reason:@"a request setting must be a finite number, it is ignored" code:@"w750"];
    }

    if ([self value:config.stream ofType:NSNumber.class name:@"stream" method:method])
        fields[@"config_stream"] = @(config.stream.boolValue);

    return fields;
}

/// The provider metadata values that JSON can hold, as they are now, within the limits of a segmentation.
- (NSMutableDictionary<NSString *, id> *)metadata:(NSDictionary<NSString *, id> *)metadata method:(NSString *)method
{
    NSMutableDictionary<NSString *, id>* kept = NSMutableDictionary.new;
    for (id key in [self value:metadata ofType:NSDictionary.class name:@"providerMetadata" method:method])
    {
        id value = [key isKindOfClass:NSString.class] ? [CountlyAIUtils frozenJSONValueOf:metadata[key]] : nil;
        if (value)
            kept[key] = value;
        else
            [self warn:method reason:@"a providerMetadata value can not be written as JSON and is left out" code:@"w206"];
    }

    NSUInteger places = CountlyCommon.sharedInstance.maxSegmentationValues;
    // the count holds the dictionary itself
    if ([CountlyAIUtils countOfValuesIn:kept] - 1 > places)
        [self warn:method reason:@"providerMetadata has more values than the limit, the rest is left out" code:@"w203"];

    return [CountlyAIUtils entriesOf:kept places:&places];
}

/// Puts the preview of a text and whether it was cut.
- (void)preview:(NSString *)value name:(NSString *)name into:(NSMutableDictionary<NSString *, id> *)fields
{
    CountlyAICutText* cut = [CountlyAIUtils previewOf:value cap:self.previewLength];
    if (!cut)
        return;

    fields[name] = cut.text;
    fields[[name stringByAppendingString:@"_state"]] = cut.truncated ? @"truncated" : @"complete";
}

/// The position of a call in its run: 0 when it is missing or not a whole number of at least 0.
- (NSInteger)index:(NSNumber *)index method:(NSString *)method
{
    if (index == nil)
        return 0;

    double value = [CountlyAIUtils isNumber:index] ? index.doubleValue : -1;
    // every double below this one fits into an integer
    if (!(value >= 0 && value < (double)NSIntegerMax) || value != floor(value))
    {
        [self warn:method reason:@"generationIndex must be a whole number of at least 0, 0 is used" code:@"w750"];
        return 0;
    }

    return index.integerValue;
}

/// The value when it is a finite number of at least 0, else nil.
- (NSNumber *)number:(NSNumber *)value name:(NSString *)name method:(NSString *)method
{
    if (value == nil)
        return nil;

    if ([CountlyAIUtils isNumber:value] && value.doubleValue >= 0)
        return value;

    [self warn:method reason:[name stringByAppendingString:@" must be a number of at least 0, it is ignored"] code:@"w750"];
    return nil;
}

/// The value cut to the value size limit, or nil for a missing or blank value. Run and prompt IDs are read with rawText: and
/// never cut, because the server joins events by them.
- (NSString *)text:(NSString *)value method:(NSString *)method
{
    NSString* raw = [self rawText:value name:nil method:method];
    return raw ? [self cut:raw method:method] : nil;
}

/// The value as given, or nil for a missing or blank value; a value that is not a string is ignored with a warning.
- (NSString *)rawText:(NSString *)value name:(NSString *)name method:(NSString *)method
{
    NSString* text = [self value:value ofType:NSString.class name:name ?: @"a text value" method:method];
    return [CountlyAIInternal isNonEmptyString:text] ? text : nil;
}

/// The value as given, or nil for a missing one; a value of another type is ignored with a warning.
- (id)value:(id)value ofType:(Class)type name:(NSString *)name method:(NSString *)method
{
    if (!value || [value isKindOfClass:type])
        return value;

    [self warn:method reason:[NSString stringWithFormat:@"%@ must be of the type %@, it is ignored", name, type] code:@"w700"];
    return nil;
}

/// Whether the value is a string with a character that is not white space.
+ (BOOL)isNonEmptyString:(id)value
{
    return [value isKindOfClass:NSString.class] && [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
}

/// The value cut to the value size limit.
- (NSString *)cut:(NSString *)value method:(NSString *)method
{
    return [value cly_truncatedValue:[@"AI " stringByAppendingString:method]];
}

/// Logs a warning of a public method and records its log code under the events area.
- (void)warn:(NSString *)method reason:(NSString *)reason code:(NSString *)code
{
    CLY_LOG_W(@"%s %@, %@", __FUNCTION__, method, reason);
    [CountlyHealthTracker.sharedInstance recordLogCode:code forUsageArea:@"events"];
}

/// The value a status is sent as, or nil for a status that is not known.
+ (NSString *)statusValue:(CLYAIStatus)status
{
    switch (status)
    {
        case CLYAIStatusSuccess: return @"success";
        case CLYAIStatusError: return @"error";
        case CLYAIStatusIncomplete: return @"incomplete";
        default: return nil;
    }
}

/// The value a tool type is sent as, or nil for a type that is not known.
+ (NSString *)toolTypeValue:(CLYAIToolType)type
{
    switch (type)
    {
        case CLYAIToolTypeFunctionCall: return @"function_call";
        case CLYAIToolTypeMCPToolCall: return @"mcp_tool_call";
        case CLYAIToolTypeRetrieval: return @"retrieval";
        case CLYAIToolTypeCodeInterpreter: return @"code_interpreter";
        default: return nil;
    }
}

/// A new random ID, in the lower case form the other SDKs send.
+ (NSString *)newID
{
    return NSUUID.UUID.UUIDString.lowercaseString;
}

@end
