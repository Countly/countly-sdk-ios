// CountlyOtelSpan+Internal.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelEngine.h"

NS_ASSUME_NONNULL_BEGIN

@interface CountlyOtelSpan ()

/// The IDs of the span, nil when it records nothing.
@property (nonatomic, readonly, nullable) CountlyOtelSpanContext* context;

/// Creates a running span. Without an engine, context and owner it records nothing.
- (instancetype)initWithName:(NSString *)name options:(CountlyOtelSpanOptions * _Nullable)options context:(CountlyOtelSpanContext * _Nullable)context owner:(CountlyOtelOwner * _Nullable)owner engine:(CountlyOtelEngine * _Nullable)engine NS_DESIGNATED_INITIALIZER;

@end

NS_ASSUME_NONNULL_END
