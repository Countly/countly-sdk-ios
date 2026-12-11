// CountlySessionReplayMarkerView+Recorder.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlySessionReplayMarkerView.h"

#if (TARGET_OS_IOS)

NS_ASSUME_NONNULL_BEGIN

@interface CountlySessionReplayMarkerView (Recorder)

/// The markers that are in a window now, whether in effect or not. Main thread only.
+ (NSArray<CountlySessionReplayMarkerView *> *)markersInWindows;

@end

NS_ASSUME_NONNULL_END

#endif
