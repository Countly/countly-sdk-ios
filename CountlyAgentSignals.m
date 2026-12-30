// CountlyAgentSignals.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyCommon.h"

NSString* const kCountlyMetricKeyAgent = @"_agent";
NSString* const kCountlyAgentEvidenceTestFramework = @"ag";
NSString* const kCountlyAgentEvidenceDeclared = @"th";
NSString* const kCountlyAgentLabelPrefix = @"d:";
NSString* const kCountlyAgentLaunchArgument = @"-CountlyAutomation";
NSString* const kCountlyAgentEnvironmentVariable = @"COUNTLY_AUTOMATION";

@interface CountlyAgentSignals ()
// atomic: written at start and by setAgent:, read while any thread queues a request, the crash path included
@property (atomic, copy, nullable) NSString *evidence;
@property (atomic, copy, nullable) NSString *label;
/// Whether the SDK started this run. Before that only a label can be given, which waits for the start.
@property (atomic) BOOL isRunStarted;
@end

@implementation CountlyAgentSignals

static CountlyAgentSignals *s_sharedInstance = nil;
static dispatch_once_t onceToken;

+ (instancetype)sharedInstance
{
    if (!CountlyCommon.sharedInstance.hasStarted)
        return nil;

    return self.currentInstance;
}

+ (instancetype)currentInstance
{
    dispatch_once(&onceToken, ^{
        s_sharedInstance = self.new;
    });
    return s_sharedInstance;
}

- (void)resetInstance
{
    CLY_LOG_D(@"%s forgetting the agent evidence and label of this run", __FUNCTION__);
    self.evidence = nil;
    self.label = nil;
    onceToken = 0;
    s_sharedInstance = nil;
}

- (void)startRun
{
    self.isRunStarted = YES;
    self.label = [self.label cly_truncatedValue:@"Agent label"];

    NSProcessInfo *process = NSProcessInfo.processInfo;
    NSArray<NSString *> *tokens = [CountlyAgentSignals evidenceForArguments:process.arguments environment:process.environment testFrameworkLoaded:NSClassFromString(@"XCTestCase") != nil];
    self.evidence = tokens.count ? [tokens componentsJoinedByString:@","] : nil;

    if (self.evidence)
    {
        CLY_LOG_D(@"%s the run shows automation evidence, tokens: [%@]", __FUNCTION__, self.evidence);
    }
    else
    {
        CLY_LOG_V(@"%s the run shows no automation evidence", __FUNCTION__);
    }

    if (self.isIgnored)
        CLY_LOG_I(@"%s runs with agent evidence are ignored, nothing will be queued in this run", __FUNCTION__);
}

+ (NSArray<NSString *> *)evidenceForArguments:(NSArray<NSString *> *)arguments environment:(NSDictionary<NSString *, NSString *> *)environment testFrameworkLoaded:(BOOL)testFrameworkLoaded
{
    NSMutableArray<NSString *> *tokens = NSMutableArray.new;
    if (testFrameworkLoaded)
        [tokens addObject:kCountlyAgentEvidenceTestFramework];

    if ([self isAutomationDeclaredInArguments:arguments environment:environment])
        [tokens addObject:kCountlyAgentEvidenceDeclared];

    return tokens;
}

/// Whether the operator declared an automated run: the launch argument, alone or followed by a value that is not off, or
/// the environment variable with a value that is not off.
+ (BOOL)isAutomationDeclaredInArguments:(NSArray<NSString *> *)arguments environment:(NSDictionary<NSString *, NSString *> *)environment
{
    // the first argument is the executable's path
    if (arguments.count > 1)
    {
        NSUInteger index = [arguments indexOfObject:kCountlyAgentLaunchArgument inRange:NSMakeRange(1, arguments.count - 1)];
        if (index != NSNotFound)
        {
            NSString *value = index + 1 < arguments.count ? arguments[index + 1] : nil;
            if (!value || ![self isOffValue:value])
                return YES;
        }
    }

    id variable = environment[kCountlyAgentEnvironmentVariable];
    return [variable isKindOfClass:NSString.class] && ![self isOffValue:variable];
}

/// Whether a declaration's value turns it off: empty, "0", "NO" or "false", in any case.
+ (BOOL)isOffValue:(NSString *)value
{
    NSString *normalized = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
    return !normalized.length || [@[@"0", @"no", @"false"] containsObject:normalized];
}

+ (NSString *)cleanedLabel:(NSString *)label
{
    // the metric separates its tokens with commas, so a comma or a control character in the label can not go out
    NSMutableCharacterSet *separators = [NSMutableCharacterSet characterSetWithRange:NSMakeRange(0, 32)];
    [separators addCharactersInRange:NSMakeRange(127, 1)];
    [separators addCharactersInString:@", "];

    NSMutableArray<NSString *> *words = NSMutableArray.new;
    for (NSString *word in [label componentsSeparatedByCharactersInSet:separators])
    {
        if (word.length)
            [words addObject:word];
    }

    return [[words componentsJoinedByString:@" "] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

/**
 * Changes the label after queueing what was recorded so far, so it goes out or is dropped by the label it was recorded
 * under. The same label again changes nothing.
 *
 * @param label The cleaned label, or @c nil for none
 */
- (void)changeLabel:(NSString *)label
{
    if (label == self.label || [label isEqualToString:self.label])
        return;

    if (self.isRunStarted)
    {
        [CountlyUserDetails.sharedInstance save];
        // a save without the user details consent discards the changes and leaves the events
        [CountlyConnectionManager.sharedInstance sendEvents];
    }
    self.label = label;
}

- (void)setAgent:(NSString *)label
{
    if (!label)
    {
        [self changeLabel:nil];
        CLY_LOG_I(@"%s the app's agent label is cleared", __FUNCTION__);
        return;
    }

    if (![label isKindOfClass:NSString.class])
    {
        CLY_LOG_W(@"%s the label must be a string, the call is ignored, receivedType: [%@]", __FUNCTION__, [label class]);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w700"];
        return;
    }

    NSString *cleaned = [CountlyAgentSignals cleanedLabel:label];
    if (!cleaned.length)
    {
        CLY_LOG_W(@"%s the label is empty once commas and control characters are left out, the call is ignored, labelLength: [%lu]", __FUNCTION__, (unsigned long)label.length);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w700"];
        return;
    }

    // before the start the limit of the configuration is not known yet, so startRun cuts the label
    [self changeLabel:self.isRunStarted ? [cleaned cly_truncatedValue:@"Agent label"] : cleaned];
    CLY_LOG_I(@"%s the app labels this run as an AI agent's, labelLength: [%lu]", __FUNCTION__, (unsigned long)self.label.length);
    CLY_LOG_D(@"%s agent label detail, label: [%@]", __FUNCTION__, self.label);

    if (self.isRunStarted && self.isIgnored)
        CLY_LOG_I(@"%s runs with agent evidence are ignored, nothing more will be queued in this run", __FUNCTION__);
}

- (NSString *)metricValue
{
    NSString *evidence = self.evidence;
    NSString *label = self.label;
    if (!evidence && !label)
        return nil;

    if (!CountlyServerConfig.sharedInstance.agentSignalsEnabled || !CountlyConsentManager.sharedInstance.consentForMetrics)
        return nil;

    // the merge that still goes out would have the server label the user, who is a person in every other run
    if (self.isIgnored)
        return nil;

    if (!label)
        return evidence;

    NSString *labelToken = [kCountlyAgentLabelPrefix stringByAppendingString:label];
    // the server reads the label as the rest of the value, so it always comes last
    return evidence ? [NSString stringWithFormat:@"%@,%@", evidence, labelToken] : labelToken;
}

- (BOOL)isIgnored
{
    return (self.evidence || self.label) && CountlyServerConfig.sharedInstance.agentsIgnored;
}

+ (NSError *)ignoredError
{
    return [NSError errorWithDomain:kCountlyErrorDomain code:CLYErrorAgentsIgnored userInfo:@{NSLocalizedDescriptionKey: @"Requests are not sent while agents are ignored"}];
}

- (NSString *)queryStringByAddingMetric:(NSString *)queryString
{
    NSString *value = self.metricValue;
    if (!value)
        return queryString;

    NSString *metricsParameter = [NSString stringWithFormat:@"&%@=", kCountlyQSKeyMetrics];
    // a request with metrics of its own built them with CountlyDeviceInfo metricsDictionary, which holds the agent metric
    if ([queryString containsString:metricsParameter])
        return queryString;

    return [queryString stringByAppendingFormat:@"%@%@", metricsParameter, [@{kCountlyMetricKeyAgent: value} cly_JSONify]];
}

@end
