// CountlyOtelNetworkInstrumentation.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * Records the HTTP requests the app makes with NSURLSession as client spans.
 * @discussion It replaces only the resume method of the tasks and observes their state. The delegate, the completion handler and the configuration of the app are never touched, so no callback can be lost or come twice.
 */
@interface CountlyOtelNetworkInstrumentation : NSObject

/// Installs the instrumentation once per process. It stays installed, and does nothing while no telemetry runs.
+ (void)install;

/// The path of a URL as it is for every record of a kind, to name a span with: numbers, UUIDs and long keys in it become "{id}".
+ (NSString *)pathTemplateOfURL:(NSURL *)URL;

/// Whether a configured target names the server of a URL.
+ (BOOL)isURL:(NSURL *)URL inTargets:(NSArray<NSString *> *)targets;

@end

NS_ASSUME_NONNULL_END
