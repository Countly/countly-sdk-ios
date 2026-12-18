// CountlyOtelScreenInstrumentation.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelEngine.h"

NS_ASSUME_NONNULL_BEGIN

/**
 * Records the appearance of the app's UIKit screens as spans.
 */
@interface CountlyOtelScreenInstrumentation : NSObject

/// Installs the instrumentation once per process, on the platforms with UIKit. It stays installed, and does nothing while no telemetry runs.
+ (void)install;

/// Records a screen that began to appear at the given time in nanoseconds since 1970, 0 for now, and is shown now.
+ (void)recordScreen:(NSString *)name startTime:(uint64_t)startTime engine:(CountlyOtelEngine * _Nullable)engine;

/// The name a view controller class is recorded with, or nil for a class that is not a screen of the app: one of the system, such as a navigation or hosting controller, or a generic class, whose name nobody can read.
+ (nullable NSString *)screenNameOfClass:(Class)viewControllerClass;

@end

NS_ASSUME_NONNULL_END
