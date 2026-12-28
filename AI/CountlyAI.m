// CountlyAI.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyCommon.h"
#import "CountlyAIInternal.h"

@interface CountlyAIInteractionTimer ()
{
    __weak CountlyAIInternal* _module;
    NSString* _model;
    NSString* _provider;
    NSString* _runID;
    NSTimeInterval _startedAt;
    NSNumber* _firstTokenAt;
    NSUInteger _userMark;
    BOOL _ended;
}
@end

@implementation CountlyAIInteractionTimer

/// Starts timing a model call for the AI module that runs now, or for none before the SDK starts. The run of the call and the
/// user it belongs to are settled here, because the next run or another user can have come when the call ends.
- (instancetype)initWithModule:(CountlyAIInternal *)module model:(NSString *)model provider:(NSString *)provider
{
    if (self = [super init])
    {
        _module = module;
        _model = [model copy];
        _provider = [provider copy];
        _userMark = CountlyAIInternal.userMark;
        _runID = [[module runIDForNewCall:@"startInteraction"] copy];
        _startedAt = CountlyCommon.sharedInstance.monotonicTime;
        [module timerStarted:self];
    }

    return self;
}

- (void)firstToken
{
    @synchronized (self)
    {
        if (_ended || _firstTokenAt != nil)
            return;

        _firstTokenAt = @(CountlyCommon.sharedInstance.monotonicTime);
    }

    // only the call that counts, as an app can report every token of an answer
    CLY_LOG_I(@"%s first token of a model call marked, model: [%@]", __FUNCTION__, _model);
}

- (CountlyAIPromptInfo *)endWithUsage:(CountlyAIUsage *)usage status:(CLYAIStatus)status
{
    CLY_LOG_I(@"%s end of a model call requested, model: [%@], status: [%ld], usageProvided: [%@]", __FUNCTION__, _model, (long)status, usage ? @"YES" : @"NO");
    CountlyAIInteraction* interaction = CountlyAIInteraction.new;
    interaction.usage = usage;
    interaction.status = status;
    return [self finish:interaction method:@"end"];
}

- (CountlyAIPromptInfo *)endWithInteraction:(CountlyAIInteraction *)interaction
{
    CLY_LOG_I(@"%s end of a model call with its values requested, model: [%@], interaction: [%@]", __FUNCTION__, _model, interaction);
    return [self finish:interaction ?: CountlyAIInteraction.new method:@"end"];
}

- (CountlyAIPromptInfo *)failWithError:(NSString *)error
{
    CLY_LOG_I(@"%s failure of a model call requested, model: [%@], errorProvided: [%@]", __FUNCTION__, _model, error ? @"YES" : @"NO");
    CountlyAIInteraction* interaction = CountlyAIInteraction.new;
    interaction.status = CLYAIStatusError;
    interaction.error = error;
    return [self finish:interaction method:@"fail"];
}

/// Ends the timer and records the call; the timer's values fill what the app's values leave unset.
- (CountlyAIPromptInfo *)finish:(CountlyAIInteraction *)interaction method:(NSString *)method
{
    CountlyAIInternal* module = _module;
    if (!module || module != CountlyAIInternal.sharedInstance)
    {
        [CountlyAIInternal warnNotStarted:method];
        return nil;
    }

    CountlyAITimerValues* measured = [self endAndMeasure];
    if (!measured)
    {
        [CountlyAIInternal warnTimerEndedTwice:method];
        return nil;
    }

    [module timerEnded:self];
    return [module recordInteraction:interaction method:method timer:measured];
}

- (void)recordAsIncomplete
{
    CountlyAITimerValues* measured = [self endAndMeasure];
    if (!measured)
        return;

    CountlyAIInteraction* interaction = CountlyAIInteraction.new;
    interaction.status = CLYAIStatusIncomplete;
    [_module recordInteraction:interaction method:@"startInteraction" timer:measured];
}

/// Ends the timer and returns what it measured and was started with, or nil when it has ended before.
- (CountlyAITimerValues *)endAndMeasure
{
    @synchronized (self)
    {
        if (_ended)
            return nil;

        _ended = YES;
        NSTimeInterval now = CountlyCommon.sharedInstance.monotonicTime;
        CountlyAITimerValues* measured = CountlyAITimerValues.new;
        measured.model = _model;
        measured.provider = _provider;
        measured.runID = _runID;
        measured.latencyMs = @((long long)((now - _startedAt) * 1000));
        measured.timeToFirstTokenMs = _firstTokenAt != nil ? @((long long)((_firstTokenAt.doubleValue - _startedAt) * 1000)) : nil;
        measured.userMark = _userMark;
        return measured;
    }
}

@end

@implementation CountlyAI

+ (instancetype)sharedInstance
{
    static CountlyAI* s_sharedInstance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{s_sharedInstance = self.new;});
    return s_sharedInstance;
}

/// The AI module of the running SDK for a public call, or nil with a warning when the SDK has not started.
- (CountlyAIInternal *)moduleForCall:(NSString *)method
{
    CountlyAIInternal* module = CountlyAIInternal.sharedInstance;
    if (!module)
        [CountlyAIInternal warnNotStarted:method];

    return module;
}

- (CountlyAIPromptInfo *)recordInteraction:(CountlyAIInteraction *)interaction
{
    CLY_LOG_I(@"%s model call recording requested, interaction: [%@]", __FUNCTION__, interaction);
    return [[self moduleForCall:@"recordInteraction"] recordInteraction:interaction method:@"recordInteraction" timer:nil];
}

- (CountlyAIInteractionTimer *)startInteractionWithModel:(NSString *)model provider:(NSString *)provider
{
    CLY_LOG_I(@"%s timing of a model call requested, model: [%@], provider: [%@]", __FUNCTION__, model, provider);
    return [CountlyAIInteractionTimer.alloc initWithModule:CountlyAIInternal.sharedInstance model:model provider:provider];
}

- (void)recordToolCalls:(CountlyAIToolRun *)run
{
    CLY_LOG_I(@"%s tool call recording requested, run: [%@]", __FUNCTION__, run);
    [[self moduleForCall:@"recordToolCalls"] recordToolCalls:run method:@"recordToolCalls"];
}

- (void)recordFeedback:(CountlyAIFeedback *)feedback
{
    CLY_LOG_I(@"%s rating recording requested, feedback: [%@]", __FUNCTION__, feedback);
    [[self moduleForCall:@"recordFeedback"] recordFeedback:feedback method:@"recordFeedback"];
}

- (void)recordFeedbackForPromptInfo:(CountlyAIPromptInfo *)info rating:(CLYAIRating)rating
{
    CLY_LOG_I(@"%s rating recording for a recorded call requested, promptInfo: [%@], rating: [%ld]", __FUNCTION__, info, (long)rating);
    [[self moduleForCall:@"recordFeedback"] recordFeedbackForPromptInfo:info rating:rating method:@"recordFeedback"];
}

- (void)recordFeedbackWithPromptID:(NSString *)promptID runID:(NSString *)runID rating:(CLYAIRating)rating
{
    CLY_LOG_I(@"%s rating recording by IDs requested, promptID: [%@], runID: [%@], rating: [%ld]", __FUNCTION__, promptID, runID, (long)rating);
    CountlyAIFeedback* feedback = [CountlyAIFeedback.alloc initWithPromptID:promptID rating:rating];
    feedback.runID = runID;
    [[self moduleForCall:@"recordFeedback"] recordFeedback:feedback method:@"recordFeedback"];
}

@end
