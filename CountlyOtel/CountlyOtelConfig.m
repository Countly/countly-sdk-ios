// CountlyOtelConfig.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelInternal.h"
#import "CountlyOtelConfig+Internal.h"

@implementation CountlyOtelConfig

/// Sets the default of every option.
- (instancetype)init
{
    if (self = [super init])
    {
        _enabled = YES;
        _sampleRate = 1;
        _keepSlowerThanMs = 3000;
        _resourceAttributes = @{};
        _headers = @{};

        _autoInstrument = NO;
        _instrumentNetwork = YES;
        _instrumentScreens = YES;
        _instrumentAppStart = YES;
        _deviceMetrics = YES;
        _captureErrors = YES;
        _propagateTargets = @[];

        _maxQueueSize = 2048;
        _maxBatchSize = 512;
        _scheduledDelayMillis = 5000;
        _metricExportIntervalMillis = 10000;
        _attributeCountLimit = 128;
        _attributeValueLengthLimit = 1024;

        _retryBaseDelay = 5;
        _retryMaxDelay = 60;
        _requestTimeout = 30;
        _maxQueueBytes = 4 * 1024 * 1024;
        _maxBatchBytes = 1024 * 1024;
    }

    return self;
}

/// Copies every option, so telemetry keeps the configuration it was started with.
- (id)copyWithZone:(NSZone *)zone
{
    CountlyOtelConfig* copy = [[self.class allocWithZone:zone] init];
    copy->_enabled = _enabled;
    copy->_endpoint = _endpoint;
    copy->_sampleRate = _sampleRate;
    copy->_keepSlowerThanMs = _keepSlowerThanMs;
    copy->_resourceAttributes = _resourceAttributes;
    copy->_headers = _headers;
    copy->_autoInstrument = _autoInstrument;
    copy->_instrumentNetwork = _instrumentNetwork;
    copy->_instrumentScreens = _instrumentScreens;
    copy->_instrumentAppStart = _instrumentAppStart;
    copy->_deviceMetrics = _deviceMetrics;
    copy->_captureErrors = _captureErrors;
    copy->_propagateTargets = _propagateTargets;
    copy->_maxQueueSize = _maxQueueSize;
    copy->_maxBatchSize = _maxBatchSize;
    copy->_scheduledDelayMillis = _scheduledDelayMillis;
    copy->_metricExportIntervalMillis = _metricExportIntervalMillis;
    copy->_attributeCountLimit = _attributeCountLimit;
    copy->_attributeValueLengthLimit = _attributeValueLengthLimit;
    copy->_retryBaseDelay = _retryBaseDelay;
    copy->_retryMaxDelay = _retryMaxDelay;
    copy->_requestTimeout = _requestTimeout;
    copy->_maxQueueBytes = _maxQueueBytes;
    copy->_maxBatchBytes = _maxBatchBytes;
    return copy;
}

/// Sets the endpoint when it is an HTTP URL, or nil for the server of the SDK.
- (void)setEndpoint:(NSString *)endpoint
{
    if (endpoint)
    {
        NSURL* URL = [NSURL URLWithString:endpoint];
        NSString* scheme = URL.scheme.lowercaseString;
        if (!URL.host.length || !([scheme isEqualToString:@"https"] || [scheme isEqualToString:@"http"]))
        {
            CLY_LOG_W(@"%s ignoring the endpoint, it is not an http or https URL", __FUNCTION__);
            return;
        }
    }

    _endpoint = endpoint.copy;
}

/// Sets the sample rate when it is between 0 and 1.
- (void)setSampleRate:(double)sampleRate
{
    if (!(sampleRate >= 0 && sampleRate <= 1))
    {
        CLY_LOG_W(@"%s ignoring the sample rate, it has to be between 0 and 1, sampleRate: [%f]", __FUNCTION__, sampleRate);
        return;
    }

    _sampleRate = sampleRate;
}

/// Sets how long a span may take before its trace is sent outside the sampled share, when it is above 0.
- (void)setKeepSlowerThanMs:(NSUInteger)keepSlowerThanMs
{
    if (keepSlowerThanMs == 0)
    {
        CLY_LOG_W(@"%s ignoring the limit, it has to be above 0", __FUNCTION__);
        return;
    }

    _keepSlowerThanMs = keepSlowerThanMs;
}

/// Sets the resource attributes, and none for nil.
- (void)setResourceAttributes:(NSDictionary<NSString *, id> *)resourceAttributes
{
    _resourceAttributes = [NSDictionary dictionaryWithDictionary:resourceAttributes ?: @{}];
}

/// Sets the headers, leaving out those that are not strings.
- (void)setHeaders:(NSDictionary<NSString *, NSString *> *)headers
{
    NSMutableDictionary* valid = NSMutableDictionary.new;
    [headers enumerateKeysAndObjectsUsingBlock:^(NSString* name, NSString* value, BOOL* stop)
    {
        if ([name isKindOfClass:NSString.class] && name.length && [value isKindOfClass:NSString.class])
            valid[name] = value;
        else
            CLY_LOG_W(@"%s leaving out a header whose name or value is not a string", __FUNCTION__);
    }];
    _headers = valid.copy;
}

/// Sets the targets, leaving out those that are not strings.
- (void)setPropagateTargets:(NSArray<NSString *> *)propagateTargets
{
    NSMutableArray* valid = NSMutableArray.new;
    for (NSString* target in propagateTargets)
    {
        if ([target isKindOfClass:NSString.class] && target.length)
            [valid addObject:target];
        else
            CLY_LOG_W(@"%s leaving out a target that is not a string or is empty", __FUNCTION__);
    }
    _propagateTargets = valid.copy;
}

/// Sets the queue size when it is at least 1.
- (void)setMaxQueueSize:(NSUInteger)maxQueueSize
{
    if ([self isValidLimit:maxQueueSize name:@"maxQueueSize"])
        _maxQueueSize = maxQueueSize;
}

/// Sets the batch size when it is at least 1.
- (void)setMaxBatchSize:(NSUInteger)maxBatchSize
{
    if ([self isValidLimit:maxBatchSize name:@"maxBatchSize"])
        _maxBatchSize = maxBatchSize;
}

/// Sets the delay when it is at least 1.
- (void)setScheduledDelayMillis:(NSUInteger)scheduledDelayMillis
{
    if ([self isValidLimit:scheduledDelayMillis name:@"scheduledDelayMillis"])
        _scheduledDelayMillis = scheduledDelayMillis;
}

/// Sets the interval when it is at least 1.
- (void)setMetricExportIntervalMillis:(NSUInteger)metricExportIntervalMillis
{
    if ([self isValidLimit:metricExportIntervalMillis name:@"metricExportIntervalMillis"])
        _metricExportIntervalMillis = metricExportIntervalMillis;
}

/// Sets the attribute count limit when it is at least 1.
- (void)setAttributeCountLimit:(NSUInteger)attributeCountLimit
{
    if ([self isValidLimit:attributeCountLimit name:@"attributeCountLimit"])
        _attributeCountLimit = attributeCountLimit;
}

/// Sets the attribute value length limit when it is at least 1.
- (void)setAttributeValueLengthLimit:(NSUInteger)attributeValueLengthLimit
{
    if ([self isValidLimit:attributeValueLengthLimit name:@"attributeValueLengthLimit"])
        _attributeValueLengthLimit = attributeValueLengthLimit;
}

/// Whether a limit is at least 1 and not a negative number turned unsigned. Warns when it is not.
- (BOOL)isValidLimit:(NSUInteger)limit name:(NSString *)name
{
    if (limit >= 1 && limit <= INT32_MAX)
        return YES;

    CLY_LOG_W(@"%s ignoring an option that has to be at least 1, option: [%@]", __FUNCTION__, name);
    return NO;
}

/// A batch that could never fill up would make the size trigger useless, so it is at most the queue size.
- (NSUInteger)effectiveBatchSize
{
    return MIN(self.maxBatchSize, self.maxQueueSize);
}

@end
