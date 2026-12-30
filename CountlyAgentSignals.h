// CountlyAgentSignals.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString* const kCountlyMetricKeyAgent;
extern NSString* const kCountlyAgentEvidenceTestFramework;
extern NSString* const kCountlyAgentEvidenceDeclared;
extern NSString* const kCountlyAgentLabelPrefix;
extern NSString* const kCountlyAgentLaunchArgument;
extern NSString* const kCountlyAgentEnvironmentVariable;

/// What a run of the app shows about software or an AI agent driving it, sent to the server in the "_agent" metric so
/// that the server can label the traffic: "ag" when a test framework runs inside the app, "th" when the operator declared
/// an automated run at launch, and "d:" with the app's own label from setAgent:. Runs without any of them send nothing.
@interface CountlyAgentSignals : NSObject

/// The shared instance, nil until the SDK is started.
+ (nullable instancetype)sharedInstance;

/// The shared instance whether or not the SDK is started, for a label the app gives before the start.
+ (instancetype)currentInstance;

/// Forgets the evidence and the label, for halt.
- (void)resetInstance;

/// Reads the evidence of this run from the process and cuts a label given before the start to the size limit, once at
/// start, before anything is queued.
- (void)startRun;

/// The evidence tokens the given facts about the process show, in the order they are sent.
/// @param arguments The launch arguments, the executable path first, as @c NSProcessInfo gives them
/// @param environment The environment variables of the process
/// @param testFrameworkLoaded Whether a test framework's code is loaded in the process
+ (NSArray<NSString *> *)evidenceForArguments:(NSArray<NSString *> *)arguments environment:(NSDictionary<NSString *, NSString *> *)environment testFrameworkLoaded:(BOOL)testFrameworkLoaded;

/// The label with every comma and control character turned into a space, runs of spaces made one and the ends trimmed.
+ (NSString *)cleanedLabel:(NSString *)label;

/// Keeps the app's own verdict that an AI agent drives this run, or clears it when the label is nil.
- (void)setAgent:(nullable NSString *)label;

/// The value of the "_agent" metric at this moment, nil when there is nothing to send: no evidence and no label, the
/// "ags" behavior setting or the developer's config turned it off, the metrics consent is not given, or the run is ignored.
- (nullable NSString *)metricValue;

/// Whether this run's requests are refused, all but a device ID merge and the behavior settings fetch: agents are
/// ignored (the "iga" behavior setting or the developer's config) and the run shows evidence or carries a label.
- (BOOL)isIgnored;

/// What the app's completion handlers get for a fetch that is not sent because this run is ignored.
+ (NSError *)ignoredError;

/// The query string with a metrics parameter that holds only the "_agent" metric, for a request that has no metrics of
/// its own. A request that already carries metrics, or a run with nothing to send, gets the query string back unchanged.
- (NSString *)queryStringByAddingMetric:(NSString *)queryString;

@end

NS_ASSUME_NONNULL_END
