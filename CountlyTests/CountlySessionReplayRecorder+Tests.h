#import "CountlySessionReplayRecorder.h"

#if (TARGET_OS_IOS)
@interface CountlySessionReplayRecorder (Tests)

// The windows a test hands to the recorder, since a hostless test run has no scene to read them from.
@property (nonatomic, copy) NSArray<UIWindow *> *windowsOverride;

// Whether one of the views, or a view inside them, waits for its layout.
+ (BOOL)isLayoutPendingInViews:(NSArray<UIView *> *)views NS_SWIFT_NAME(isLayoutPending(in:));

// The node ID of a view or a layer, the one it has in the scenes the recorder reads.
- (NSNumber *)nodeIDForObject:(id)object NS_SWIFT_NAME(nodeID(forObject:));

@end
#endif
