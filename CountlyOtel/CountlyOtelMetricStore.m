// CountlyOtelMetricStore.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelMetricStore.h"
#import "CountlyOtelEncoding.h"
#import "CountlyOtelHost.h"
#import <os/lock.h>

/// Most sets of attributes, over all metrics, in one interval.
static const NSUInteger kCountlyOtelMaxSeries = 1000;
/// Most data points of a metric in one record, so a record stays small.
static const NSUInteger kCountlyOtelMaxPointsPerRecord = 100;
/// AGGREGATION_TEMPORALITY_DELTA of OTLP.
static const NSInteger kCountlyOtelDelta = 1;

/// One metric with one set of attributes.
@interface CountlyOtelSeries : NSObject
@property (nonatomic) NSArray* attributes;
@property (nonatomic) double value;
@property (nonatomic) uint64_t time;
@end

@implementation CountlyOtelSeries
@end

/// The series of one metric of one owner.
@interface CountlyOtelMetric : NSObject
@property (nonatomic, copy) NSString* name;
@property (nonatomic, copy) NSString* unit;
@property (nonatomic, copy) NSString* metricDescription;
@property (nonatomic) BOOL isCounter;
@property (nonatomic) CountlyOtelOwner* owner;
@property (nonatomic) NSMutableDictionary<NSString *, CountlyOtelSeries *>* series;
@end

@implementation CountlyOtelMetric
@end

@implementation CountlyOtelMetricStore
{
    CountlyOtelConfig* _config;
    os_unfair_lock _lock;
    NSMutableDictionary<NSString *, CountlyOtelMetric *>* _metrics;
    NSUInteger _seriesCount;
    NSUInteger _totalDropped;
    BOOL _hasDropped;
    uint64_t _intervalStart;
}

- (instancetype)initWithConfig:(CountlyOtelConfig *)config
{
    if (self = [super init])
    {
        _config = config;
        _lock = OS_UNFAIR_LOCK_INIT;
        _metrics = NSMutableDictionary.new;
        _intervalStart = CLYOtelNow();
    }

    return self;
}

- (NSUInteger)droppedCount
{
    os_unfair_lock_lock(&_lock);
    NSUInteger count = _totalDropped;
    os_unfair_lock_unlock(&_lock);
    return count;
}

- (BOOL)recordMetric:(NSString *)name value:(double)value options:(CountlyOtelMetricOptions *)options owner:(CountlyOtelOwner *)owner
{
    BOOL isCounter = [options.type isEqualToString:CLYOtelMetricTypeCounter];
    if (options && !isCounter && ![options.type isEqualToString:CLYOtelMetricTypeGauge])
        CLY_LOG_W(@"%s the metric type is not known, the value is recorded as a gauge, type: [%@]", __FUNCTION__, options.type);

    if (isCounter && value < 0)
    {
        CLY_LOG_W(@"%s ignoring a negative value, a counter can only go up", __FUNCTION__);
        return NO;
    }

    CountlyOtelAttributes* attributes = [CountlyOtelAttributes.alloc initWithCountLimit:_config.attributeCountLimit valueLengthLimit:_config.attributeValueLengthLimit];
    [attributes setAttributes:options.attributes];
    NSArray* encoded = attributes.encoded;
    NSData* seriesData = encoded.count ? [NSJSONSerialization dataWithJSONObject:encoded options:NSJSONWritingSortedKeys error:nil] : nil;
    NSString* seriesKey = seriesData ? [NSString.alloc initWithData:seriesData encoding:NSUTF8StringEncoding] : @"";
    NSString* cleanName = CLYOtelCleanString(name, kCountlyOtelNameLimit);
    NSString* unit = CLYOtelCleanString(options.unit ?: @"", kCountlyOtelNameLimit);
    // the owner is a part of the key, so a change of the device ID splits the interval instead of moving values to another user
    NSString* metricKey = [@[cleanName, unit, isCounter ? @"counter" : @"gauge", owner.appKey, owner.deviceID ?: @"", @(owner.consentGeneration)] componentsJoinedByString:@"\x1f"];

    os_unfair_lock_lock(&_lock);
    BOOL isFirst = _metrics.count == 0;
    CountlyOtelMetric* metric = _metrics[metricKey];
    CountlyOtelSeries* series = metric.series[seriesKey];
    if (!series && _seriesCount >= kCountlyOtelMaxSeries)
    {
        _totalDropped++;
        BOOL isFirstDropped = !_hasDropped;
        _hasDropped = YES;
        os_unfair_lock_unlock(&_lock);
        if (isFirstDropped)
            CLY_LOG_W(@"%s there are too many different sets of attributes until the next export, ignoring the value and others like it, limit: [%lu], metric: [%@]", __FUNCTION__, (unsigned long)kCountlyOtelMaxSeries, cleanName);
        return NO;
    }

    if (!metric)
    {
        metric = CountlyOtelMetric.new;
        metric.name = cleanName;
        metric.unit = unit;
        metric.isCounter = isCounter;
        metric.owner = owner;
        metric.series = NSMutableDictionary.new;
        _metrics[metricKey] = metric;
    }
    if (options.metricDescription)
        metric.metricDescription = CLYOtelCleanString(options.metricDescription, kCountlyOtelNameLimit);

    if (!series)
    {
        series = CountlyOtelSeries.new;
        series.attributes = encoded;
        metric.series[seriesKey] = series;
        _seriesCount++;
    }

    double sum = isCounter ? series.value + value : value;
    // a sum beyond the range of a double would turn infinite, which JSON cannot carry
    if (isfinite(sum))
        series.value = sum;
    series.time = CLYOtelNow();
    os_unfair_lock_unlock(&_lock);
    return isFirst;
}

- (void)collectWithHandler:(void (^)(NSDictionary *, CountlyOtelOwner *))handler
{
    os_unfair_lock_lock(&_lock);
    NSArray<CountlyOtelMetric *>* metrics = _metrics.allValues;
    uint64_t start = _intervalStart;
    [self startInterval];
    os_unfair_lock_unlock(&_lock);

    for (CountlyOtelMetric* metric in metrics)
    {
        NSMutableArray* points = NSMutableArray.new;
        for (NSString* key in [metric.series.allKeys sortedArrayUsingSelector:@selector(compare:)])
        {
            CountlyOtelSeries* series = metric.series[key];
            NSMutableDictionary* point = NSMutableDictionary.new;
            point[@"attributes"] = series.attributes;
            point[@"timeUnixNano"] = CLYOtelNanoString(series.time);
            point[@"asDouble"] = @(series.value);
            if (metric.isCounter)
                point[@"startTimeUnixNano"] = CLYOtelNanoString(MIN(start, series.time));
            [points addObject:point.copy];
        }

        for (NSUInteger index = 0; index < points.count; index += kCountlyOtelMaxPointsPerRecord)
        {
            NSArray* part = [points subarrayWithRange:NSMakeRange(index, MIN(kCountlyOtelMaxPointsPerRecord, points.count - index))];
            NSMutableDictionary* JSON = NSMutableDictionary.new;
            JSON[@"name"] = metric.name;
            JSON[@"unit"] = metric.unit;
            JSON[@"description"] = metric.metricDescription ?: @"";
            if (metric.isCounter)
                JSON[@"sum"] = @{@"aggregationTemporality": @(kCountlyOtelDelta), @"isMonotonic": @YES, @"dataPoints": part};
            else
                JSON[@"gauge"] = @{@"dataPoints": part};
            handler(JSON.copy, metric.owner);
        }
    }
}

- (void)keepMetricsPassingTest:(BOOL (^)(CountlyOtelOwner *))test
{
    os_unfair_lock_lock(&_lock);
    for (NSString* key in _metrics.allKeys)
    {
        if (test(_metrics[key].owner))
            continue;

        _seriesCount -= _metrics[key].series.count;
        [_metrics removeObjectForKey:key];
    }
    os_unfair_lock_unlock(&_lock);
}

/// Starts an empty interval. The caller holds the lock.
- (void)startInterval
{
    _metrics = NSMutableDictionary.new;
    _seriesCount = 0;
    _hasDropped = NO;
    _intervalStart = CLYOtelNow();
}

@end
