// CountlyOtelOptions.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelOptions.h"

CLYOtelSpanKind const CLYOtelSpanKindInternal = @"internal";
CLYOtelSpanKind const CLYOtelSpanKindServer = @"server";
CLYOtelSpanKind const CLYOtelSpanKindClient = @"client";
CLYOtelSpanKind const CLYOtelSpanKindProducer = @"producer";
CLYOtelSpanKind const CLYOtelSpanKindConsumer = @"consumer";

CLYOtelStatus const CLYOtelStatusUnset = @"unset";
CLYOtelStatus const CLYOtelStatusOk = @"ok";
CLYOtelStatus const CLYOtelStatusError = @"error";

CLYOtelSeverity const CLYOtelSeverityTrace = @"trace";
CLYOtelSeverity const CLYOtelSeverityDebug = @"debug";
CLYOtelSeverity const CLYOtelSeverityInfo = @"info";
CLYOtelSeverity const CLYOtelSeverityWarn = @"warn";
CLYOtelSeverity const CLYOtelSeverityError = @"error";
CLYOtelSeverity const CLYOtelSeverityFatal = @"fatal";

CLYOtelMetricType const CLYOtelMetricTypeGauge = @"gauge";
CLYOtelMetricType const CLYOtelMetricTypeCounter = @"counter";

@implementation CountlyOtelSpanOptions

/// Sets the default kind.
- (instancetype)init
{
    if (self = [super init])
    {
        _kind = CLYOtelSpanKindInternal;
    }

    return self;
}

@end

@implementation CountlyOtelMetricOptions

/// Sets the default type.
- (instancetype)init
{
    if (self = [super init])
    {
        _type = CLYOtelMetricTypeGauge;
    }

    return self;
}

@end

@implementation CountlyOtelLogOptions

/// Sets the default severity.
- (instancetype)init
{
    if (self = [super init])
    {
        _severity = CLYOtelSeverityInfo;
    }

    return self;
}

@end
