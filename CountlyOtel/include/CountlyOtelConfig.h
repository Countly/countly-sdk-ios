// CountlyOtelConfig.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * Configuration of @c CountlyOtel. A value outside of an option's valid range is ignored with a warning, and the option keeps the value it had.
 */
@interface CountlyOtelConfig : NSObject <NSCopying>

/**
 * Turns telemetry on or off as a whole. Default is @c YES.
 */
@property (nonatomic) BOOL enabled;

/**
 * Base URL of the OTLP/HTTP endpoint, to which "/v1/traces", "/v1/metrics" and "/v1/logs" are added. Default is the server @c Countly is started with, followed by "/v2".
 * @discussion The app key is sent only to the server @c Countly is started with. For a collector of your own, set the headers it needs with @c headers.
 */
@property (nonatomic, copy, nullable) NSString* endpoint;

/**
 * Share of the traces that are sent, from 0 (none) to 1 (all). Default is 1.
 * @discussion The decision is made once per trace, so a trace is either complete or not sent at all. Below 1, a trace outside the share is still sent when one of its spans failed, recorded an exception or took longer than @c keepSlowerThanMs. Metrics and logs are not sampled.
 */
@property (nonatomic) double sampleRate;

/**
 * With a @c sampleRate below 1, a trace with a span that took longer than this many milliseconds is always sent. Default is 3000.
 */
@property (nonatomic) NSUInteger keepSlowerThanMs;

/**
 * Attributes that describe the app, sent with everything. They can replace "service.name" (the bundle ID by default) and "service.version" (the app version), and add others such as "deployment.environment.name".
 * @discussion "device.id" and the attributes starting with "telemetry.sdk." are set by the SDK and cannot be replaced.
 */
@property (nonatomic, copy) NSDictionary<NSString *, id>* resourceAttributes;

/**
 * Additional HTTP headers sent with every export request.
 */
@property (nonatomic, copy) NSDictionary<NSString *, NSString *>* headers;

#pragma mark - Automatic instrumentation

/**
 * Turns the automatic instrumentations below on. Default is @c NO, in which case no system class is touched.
 */
@property (nonatomic) BOOL autoInstrument;

/**
 * Records the HTTP requests the app makes with @c NSURLSession as spans. Requests of the Countly SDK are left out. Default is @c YES, and it needs @c autoInstrument.
 */
@property (nonatomic) BOOL instrumentNetwork;

/**
 * Records the appearance of UIKit screens as spans with the name of their view controller class, on iOS, tvOS and visionOS. Default is @c YES, and it needs @c autoInstrument.
 * @discussion SwiftUI screens have no class of their own. Record them with @c recordScreen: on @c CountlyOtel.
 */
@property (nonatomic) BOOL instrumentScreens;

/**
 * Records the time from the start of the process until the app becomes active as a span, on iOS, tvOS and visionOS. Default is @c YES, and it needs @c autoInstrument and a call to @c startWithConfig: while the app launches.
 */
@property (nonatomic) BOOL instrumentAppStart;

/**
 * Records the memory and CPU use of the app as metrics. Default is @c YES, and it needs @c autoInstrument.
 */
@property (nonatomic) BOOL deviceMetrics;

/**
 * Records an uncaught @c NSException with its stack trace as a fatal log, which is sent at the next launch because the exception ends the app. Default is @c YES, and it needs @c autoInstrument.
 * @discussion The exception is passed on to the handler that was there before, so crash reporting still gets it. Swift runtime failures, bad memory access and an app the system ends raise no @c NSException: use crash reporting for them.
 */
@property (nonatomic) BOOL captureErrors;

/**
 * Servers that get the W3C "traceparent" header with the requests of the app, so their spans join the trace of the request. Empty by default, which sends the header to no one. It needs @c autoInstrument and @c instrumentNetwork.
 * @discussion An entry is a host ("api.example.com"), a host with its subdomains ("*.example.com"), or a URL ("https://api.example.com/v1") that the request URL has to start with. A request that already has the header keeps it. A redirect takes the header along, as it does every header of the app.
 */
@property (nonatomic, copy) NSArray<NSString *>* propagateTargets;

#pragma mark - Limits

/**
 * Most records of one signal that wait to be sent. When it is full, the oldest one is dropped. Default is 2048.
 */
@property (nonatomic) NSUInteger maxQueueSize;

/**
 * Most records sent with one request. As soon as this many wait, they are sent. Default is 512.
 */
@property (nonatomic) NSUInteger maxBatchSize;

/**
 * Longest time in milliseconds a span or log waits before it is sent. Default is 5000. In Low Power Mode it is four times as long.
 */
@property (nonatomic) NSUInteger scheduledDelayMillis;

/**
 * Time in milliseconds between two exports of the metrics. Default is 10000. In Low Power Mode it is four times as long.
 */
@property (nonatomic) NSUInteger metricExportIntervalMillis;

/**
 * Most attributes of a span, event, log or metric. Further ones are dropped. Default is 128.
 */
@property (nonatomic) NSUInteger attributeCountLimit;

/**
 * Most characters of an attribute value. Longer ones are cut. Default is 1024.
 */
@property (nonatomic) NSUInteger attributeValueLengthLimit;

@end

NS_ASSUME_NONNULL_END
