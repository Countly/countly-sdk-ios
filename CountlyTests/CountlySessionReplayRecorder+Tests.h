#import "CountlySessionReplayRecorder.h"

#if (TARGET_OS_IOS)
@interface CountlySessionReplayRecorder (Tests)

// The windows a test hands to the recorder, since a hostless test run has no scene to read them from.
@property (nonatomic, copy) NSArray<UIWindow *> *windowsOverride;

@end
#endif
