// CountlyOtelDeviceMetrics.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelDeviceMetrics.h"
#import <mach/mach.h>
#import <os/proc.h>
#import <sys/resource.h>

@implementation CountlyOtelDeviceMetrics
{
    __weak CountlyOtelEngine* _engine;
    dispatch_queue_t _queue;

    // belong to the queue
    BOOL _isInvalidated;
    double _lastCPUTime;
    uint64_t _lastSampleTime;
}

- (instancetype)initWithEngine:(CountlyOtelEngine *)engine
{
    if (self = [super init])
    {
        _engine = engine;
        _queue = dispatch_queue_create("ly.count.otel.device", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
        dispatch_async(_queue, ^{ [self sampleAndRepeat]; });
    }

    return self;
}

- (void)invalidate
{
    dispatch_async(_queue, ^{ self->_isInvalidated = YES; });
}

/// Samples now and again after every export interval, for as long as the engine runs.
- (void)sampleAndRepeat
{
    CountlyOtelEngine* engine = _engine;
    if (_isInvalidated || !engine)
        return;

    [self recordSample];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(engine.metricInterval * NSEC_PER_SEC)), _queue, ^{
        [weakSelf sampleAndRepeat];
    });
}

- (void)sample
{
    dispatch_sync(_queue, ^{ [self recordSample]; });
}

/// Reads and records every value.
- (void)recordSample
{
    if (!_engine.currentOwner)
        return;

    uint64_t footprint = [self memoryFootprint];
    if (footprint)
        [self recordGauge:@"device.memory.heap.used" value:footprint unit:@"By" description:@"Memory the app uses"];
#if (!TARGET_OS_OSX)
    uint64_t available = os_proc_available_memory();
    if (footprint && available)
        [self recordGauge:@"device.memory.heap.limit" value:footprint + available unit:@"By" description:@"Memory the app may use before the system ends it"];
#endif
    [self recordGauge:@"device.memory.total" value:NSProcessInfo.processInfo.physicalMemory unit:@"By" description:@"Memory of the device"];
    uint64_t free = [self freeMemory];
    if (free)
        [self recordGauge:@"device.memory.available" value:free unit:@"By" description:@"Memory of the device that is not in use"];

    NSUInteger coreCount = MAX(NSProcessInfo.processInfo.processorCount, 1);
    [self recordGauge:@"device.cpu.logical_count" value:coreCount unit:@"{cpu}" description:@"Logical CPU cores"];

    double CPUTime = [self CPUTime];
    uint64_t now = CLYOtelMonotonicNow();
    [self recordGauge:@"device.cpu.process_time" value:CPUTime * 1000 unit:@"ms" description:@"CPU time the app used since its start"];
    if (_lastSampleTime && now > _lastSampleTime)
    {
        double elapsed = (now - _lastSampleTime) / (double)NSEC_PER_SEC;
        double usage = 100 * (CPUTime - _lastCPUTime) / (elapsed * coreCount);
        [self recordGauge:@"device.cpu.usage" value:MIN(MAX(usage, 0), 100) unit:@"%" description:@"Share of all CPU cores the app used since the last export"];
    }
    _lastCPUTime = CPUTime;
    _lastSampleTime = now;
}

/// Records one gauge.
- (void)recordGauge:(NSString *)name value:(double)value unit:(NSString *)unit description:(NSString *)description
{
    CountlyOtelMetricOptions* options = CountlyOtelMetricOptions.new;
    options.unit = unit;
    options.metricDescription = description;
    [_engine recordMetric:name value:value options:options];
}

/// Memory in bytes the system counts against the app, or 0 when it does not tell.
- (uint64_t)memoryFootprint
{
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    return task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) == KERN_SUCCESS ? info.phys_footprint : 0;
}

/// Memory of the device in bytes that is free or can be freed at once, or 0 when the system does not tell.
- (uint64_t)freeMemory
{
    static mach_port_t s_host;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s_host = mach_host_self(); });

    vm_statistics64_data_t statistics;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    if (host_statistics64(s_host, HOST_VM_INFO64, (host_info64_t)&statistics, &count) != KERN_SUCCESS)
        return 0;

    return ((uint64_t)statistics.free_count + statistics.inactive_count) * vm_kernel_page_size;
}

/// Seconds of CPU time the process used since its start, over all threads.
- (double)CPUTime
{
    struct rusage usage;
    if (getrusage(RUSAGE_SELF, &usage) != 0)
        return 0;

    return usage.ru_utime.tv_sec + usage.ru_stime.tv_sec + (usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6;
}

@end
