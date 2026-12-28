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
    NSUInteger _refusalCount;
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
        _refusalCount = CountlyConsentManager.sharedInstance.refusalCount;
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
        if (!_ended && _firstTokenAt == nil)
            _firstTokenAt = @(CountlyCommon.sharedInstance.monotonicTime);
    }
}

- (CountlyAIPromptInfo *)endWithUsage:(CountlyAIUsage *)usage status:(CLYAIStatus)status
{
    CountlyAIInteraction* interaction = CountlyAIInteraction.new;
    interaction.usage = usage;
    interaction.status = status;
    return [self finish:interaction method:@"end"];
}

- (CountlyAIPromptInfo *)endWithInteraction:(CountlyAIInteraction *)interaction
{
    return [self finish:interaction ?: CountlyAIInteraction.new method:@"end"];
}

- (CountlyAIPromptInfo *)failWithError:(NSString *)error
{
    CountlyAIInteraction* interaction = CountlyAIInteraction.new;
    interaction.status = CLYAIStatusError;
    interaction.error = error;
    return [self finish:interaction method:@"fail"];
}

/// Ends the timer and records the call; the timer's values fill what the app's values leave unset.
- (CountlyAIPromptInfo *)finish:(CountlyAIInteraction *)interaction method:(NSString *)method
{
    CLY_LOG_I(@"%s %@, model: [%@]", __FUNCTION__, method, _model);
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
        measured.refusalCount = _refusalCount;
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
    CLY_LOG_I(@"%s %@", __FUNCTION__, method);
    CountlyAIInternal* module = CountlyAIInternal.sharedInstance;
    if (!module)
        [CountlyAIInternal warnNotStarted:method];

    return module;
}

- (CountlyAIPromptInfo *)recordInteraction:(CountlyAIInteraction *)interaction
{
    return [[self moduleForCall:@"recordInteraction"] recordInteraction:interaction method:@"recordInteraction" timer:nil];
}

- (CountlyAIInteractionTimer *)startInteractionWithModel:(NSString *)model provider:(NSString *)provider
{
    CLY_LOG_I(@"%s model: [%@]", __FUNCTION__, model);
    return [CountlyAIInteractionTimer.alloc initWithModule:CountlyAIInternal.sharedInstance model:model provider:provider];
}

- (void)recordToolCalls:(CountlyAIToolRun *)run
{
    [[self moduleForCall:@"recordToolCalls"] recordToolCalls:run method:@"recordToolCalls"];
}

- (void)recordFeedback:(CountlyAIFeedback *)feedback
{
    [[self moduleForCall:@"recordFeedback"] recordFeedback:feedback method:@"recordFeedback"];
}

- (void)recordFeedbackForPromptInfo:(CountlyAIPromptInfo *)info rating:(CLYAIRating)rating
{
    [[self moduleForCall:@"recordFeedback"] recordFeedbackForPromptInfo:info rating:rating method:@"recordFeedback"];
}

- (void)recordFeedbackWithPromptID:(NSString *)promptID runID:(NSString *)runID rating:(CLYAIRating)rating
{
    CountlyAIFeedback* feedback = [CountlyAIFeedback.alloc initWithPromptID:promptID rating:rating];
    feedback.runID = runID;
    [[self moduleForCall:@"recordFeedback"] recordFeedback:feedback method:@"recordFeedback"];
}

@end
