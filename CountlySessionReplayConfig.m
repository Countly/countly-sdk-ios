// CountlySessionReplayConfig.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyCommon.h"

@interface CountlySessionReplayConfig ()
#if (TARGET_OS_IOS)
@property (nonatomic) BOOL sessionReplayEnabled;
@property (nonatomic) BOOL textMaskingEnabled;
#endif
@end

@implementation CountlySessionReplayConfig

#if (TARGET_OS_IOS)
- (void)enableSessionReplay
{
    _sessionReplayEnabled = YES;
}

- (BOOL)getEnableSessionReplay
{
    return _sessionReplayEnabled;
}

- (void)enableTextMasking
{
    _textMaskingEnabled = YES;
}

- (BOOL)getEnableTextMasking
{
    return _textMaskingEnabled;
}
#endif

@end
