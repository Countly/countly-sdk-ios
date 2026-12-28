// CountlyAIValues.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyAIValues.h"
#import "CountlyAIInternal.h"

/// The number of tool calls for a log line, 0 when the value is missing or no array.
static unsigned long CountlyAIToolCount(id tools)
{
    return [tools isKindOfClass:NSArray.class] ? (unsigned long)[tools count] : 0;
}

@implementation CountlyAIUsage

- (instancetype)initWithInput:(NSInteger)input output:(NSInteger)output
{
    if (self = [super init])
    {
        _input = @(input);
        _output = @(output);
    }

    return self;
}

@end

@implementation CountlyAIRequestConfig
@end

@implementation CountlyAIToolCall

- (instancetype)initWithName:(NSString *)name
{
    if (self = [super init])
    {
        _name = [name copy];
    }

    return self;
}

/// Keeps a copy of the arguments, or the object itself when it can not be copied.
- (void)setArguments:(id)arguments
{
    _arguments = [arguments respondsToSelector:@selector(copyWithZone:)] ? [arguments copy] : arguments;
}

@end

@implementation CountlyAIToolRun

- (instancetype)initWithRunID:(NSString *)runID tools:(NSArray<CountlyAIToolCall *> *)tools
{
    if (self = [super init])
    {
        _runID = [runID copy];
        _tools = [tools copy];
    }

    return self;
}

/// What the run is, for the log, without the arguments of its tools.
- (NSString *)description
{
    return [NSString stringWithFormat:@"<CountlyAIToolRun runID: %@, threadID: %@, toolCount: %lu>", _runID, _threadID, CountlyAIToolCount(_tools)];
}

@end

@implementation CountlyAIInteraction

/// What the call is, for the log, without its texts, which can quote a user, and without the arguments of its tools.
- (NSString *)description
{
    return [NSString stringWithFormat:@"<CountlyAIInteraction model: %@, provider: %@, status: %ld, runID: %@, threadID: %@, latencyMs: %@, usageProvided: %@, toolCount: %lu>", _model, _provider, (long)_status, _runID, _threadID, _latencyMs, _usage ? @"YES" : @"NO", CountlyAIToolCount(_tools)];
}

@end

@implementation CountlyAIPromptInfo

- (instancetype)initWithRunID:(NSString *)runID eventID:(NSString *)eventID generationIndex:(NSInteger)generationIndex provider:(NSString *)provider model:(NSString *)model status:(CLYAIStatus)status threadID:(NSString *)threadID
{
    if (self = [super init])
    {
        _runID = [runID copy];
        _eventID = [eventID copy];
        _generationIndex = generationIndex;
        _provider = [provider copy];
        _model = [model copy];
        _status = status;
        _threadID = [threadID copy];
    }

    return self;
}

/// Two prompt infos are equal when every ID and value is equal.
- (BOOL)isEqual:(id)object
{
    if (object == self)
        return YES;

    if (![object isKindOfClass:CountlyAIPromptInfo.class])
        return NO;

    CountlyAIPromptInfo* other = object;
    return [_runID isEqualToString:other.runID] && [_eventID isEqualToString:other.eventID] && _generationIndex == other.generationIndex && [_provider isEqualToString:other.provider]
        && [_model isEqualToString:other.model] && _status == other.status && (_threadID == other.threadID || [_threadID isEqualToString:other.threadID]);
}

/// The hash of the event ID, which is unique for each recorded call.
- (NSUInteger)hash
{
    return _eventID.hash;
}

/// The IDs and values, for the log and test failures.
- (NSString *)description
{
    return [NSString stringWithFormat:@"<CountlyAIPromptInfo runID: %@, eventID: %@, generationIndex: %ld, provider: %@, model: %@, status: %ld, threadID: %@>", _runID, _eventID, (long)_generationIndex, _provider, _model, (long)_status, _threadID];
}

@end

@implementation CountlyAIModelPrice
@end

@implementation CountlyAIFeedback

- (instancetype)initWithPromptID:(NSString *)promptID rating:(CLYAIRating)rating
{
    if (self = [super init])
    {
        _promptID = [promptID copy];
        if (rating == CLYAIRatingThumbsUp)
            _rating = @"thumbs_up";
        else if (rating == CLYAIRatingThumbsDown)
            _rating = @"thumbs_down";
    }

    return self;
}

- (instancetype)initWithPromptID:(NSString *)promptID ratingLabel:(NSString *)ratingLabel
{
    if (self = [super init])
    {
        _promptID = [promptID copy];
        _rating = [ratingLabel copy];
    }

    return self;
}

/// What the rating is, for the log, without the comment, which a user wrote.
- (NSString *)description
{
    return [NSString stringWithFormat:@"<CountlyAIFeedback promptID: %@, runID: %@, rating: %@, score: %@, category: %@, commentProvided: %@>", _promptID, _runID, _rating, _score, _category, _comment ? @"YES" : @"NO"];
}

@end
