// CountlyOtelNetworkInstrumentation.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelNetworkInstrumentation.h"
#import "CountlyOtelSpan+Internal.h"
#import "CountlyOtelTransport.h"
#import <os/lock.h>

static NSString* const kCountlyOtelTraceparentHeader = @"traceparent";
static void* s_stateContext = &s_stateContext;
static char s_recorderKey;

/// Ends the span of a task when the task completes. The task keeps it as an associated object.
@interface CountlyOtelTaskRecorder : NSObject
@end

@implementation CountlyOtelTaskRecorder
{
    CountlyOtelSpan* _span;
}

/// Observes a task for a span.
- (instancetype)initWithTask:(NSURLSessionTask *)task span:(CountlyOtelSpan *)span
{
    if (self = [super init])
    {
        _span = span;
        [task addObserver:self forKeyPath:NSStringFromSelector(@selector(state)) options:0 context:s_stateContext];
    }

    return self;
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary<NSKeyValueChangeKey, id> *)change context:(void *)context
{
    if (context != s_stateContext)
    {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }

    NSURLSessionTask* task = object;
    if (task.state != NSURLSessionTaskStateCompleted)
        return;

    CountlyOtelSpan* span = nil;
    @synchronized (self)
    {
        span = _span;
        _span = nil;
    }
    // the state can be set to completed more than once
    if (!span)
        return;

    [task removeObserver:self forKeyPath:keyPath context:context];
    [CountlyOtelTaskRecorder finishSpan:span withTask:task];
}

/// Adds the outcome of a task to its span and ends it.
+ (void)finishSpan:(CountlyOtelSpan *)span withTask:(NSURLSessionTask *)task
{
    NSError* error = task.error;
    NSHTTPURLResponse* response = [task.response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)task.response : nil;
    if (response)
        [span setAttribute:@"http.response.status_code" value:@(response.statusCode)];

    if (error && [error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled)
    {
        // the app gave the request up, which is not a failure of the server or the network
        [span setAttribute:@"error.type" value:@"cancelled"];
    }
    else if (error)
    {
        [span setAttribute:@"error.type" value:[NSString stringWithFormat:@"%@:%ld", error.domain, (long)error.code]];
        [span setStatus:CLYOtelStatusError message:error.localizedDescription];
    }
    else if (response.statusCode >= 400)
    {
        [span setAttribute:@"error.type" value:@(response.statusCode).stringValue];
        [span setStatus:CLYOtelStatusError];
    }

    [span end];
}

@end

@implementation CountlyOtelNetworkInstrumentation

+ (void)install
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // the classes behind NSURLSessionTask are private and differ between OS versions, so they are read from a task
        NSURLSession* session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
        NSURLSessionDataTask* task = [session dataTaskWithURL:[NSURL URLWithString:@"http://localhost"]];
        [self replaceResumeOfClassesFrom:object_getClass(task)];
        [task cancel];
        [session invalidateAndCancel];
        CLY_LOG_D(@"%s NSURLSession instrumentation is installed", __FUNCTION__);
    });
}

/// Makes the tasks start their span when they are resumed, on every class from the given one up that implements it itself.
+ (void)replaceResumeOfClassesFrom:(Class)first
{
    SEL selector = @selector(resume);
    for (Class class = first; class && class != NSObject.class; class = class_getSuperclass(class))
    {
        Method method = class_getInstanceMethod(class, selector);
        if (!method || method == class_getInstanceMethod(class_getSuperclass(class), selector))
            continue;

        IMP original = method_getImplementation(method);
        method_setImplementation(method, imp_implementationWithBlock(^(NSURLSessionTask* task)
        {
            [CountlyOtelNetworkInstrumentation taskWillResume:task];
            ((void (*)(id, SEL))original)(task, selector);
        }));
    }
}

/// Starts the span of a task that is resumed for the first time. Nothing that goes wrong here may keep the task from running.
+ (void)taskWillResume:(NSURLSessionTask *)task
{
    CountlyOtelEngine* engine = CLYOtelRunningEngine();
    if (!engine.config.autoInstrument || !engine.config.instrumentNetwork || !engine.currentOwner)
        return;

    @try
    {
        if (task.state != NSURLSessionTaskStateCompleted && [self markTask:task])
            [self recordTask:task engine:engine];
    }
    @catch (NSException* exception)
    {
        CLY_LOG_D(@"%s a task is not recorded, exception: [%@]", __FUNCTION__, exception.name);
    }
}

/// Marks a task as seen, so a task that is suspended and resumed, also by two threads at once, gets one span.
/// @return Whether the task had no mark
+ (BOOL)markTask:(NSURLSessionTask *)task
{
    static os_unfair_lock s_lock = OS_UNFAIR_LOCK_INIT;
    os_unfair_lock_lock(&s_lock);
    BOOL isNew = objc_getAssociatedObject(task, &s_recorderKey) == nil;
    if (isNew)
        objc_setAssociatedObject(task, &s_recorderKey, NSNull.null, OBJC_ASSOCIATION_RETAIN);
    os_unfair_lock_unlock(&s_lock);
    return isNew;
}

/// Starts the span of a task and observes the task until it completes.
+ (void)recordTask:(NSURLSessionTask *)task engine:(CountlyOtelEngine *)engine
{
    // a stream, a web socket and a media download are not one request, and a media download raises when it is asked for its request
    if ([task isKindOfClass:NSURLSessionStreamTask.class] || [task isKindOfClass:NSURLSessionWebSocketTask.class] || [task isKindOfClass:NSClassFromString(@"AVAssetDownloadTask")] || [task isKindOfClass:NSClassFromString(@"AVAggregateAssetDownloadTask")])
        return;

    NSURLRequest* request = task.originalRequest ?: task.currentRequest;
    NSURL* URL = request.URL;
    NSString* scheme = URL.scheme.lowercaseString;
    if (!([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) || [engine.transport isOwnURL:URL])
        return;

    NSMutableDictionary* attributes = NSMutableDictionary.new;
    NSString* method = request.HTTPMethod.uppercaseString ?: @"GET";
    BOOL isKnownMethod = [@[@"GET", @"HEAD", @"POST", @"PUT", @"DELETE", @"CONNECT", @"OPTIONS", @"TRACE", @"PATCH", @"QUERY"] containsObject:method];
    attributes[@"http.request.method"] = isKnownMethod ? method : @"_OTHER";
    attributes[@"url.full"] = URL.absoluteString;
    attributes[@"server.address"] = URL.host;
    attributes[@"server.port"] = URL.port ?: ([scheme isEqualToString:@"http"] ? @80 : @443);

    CountlyOtelSpanOptions* options = CountlyOtelSpanOptions.new;
    options.kind = CLYOtelSpanKindClient;
    options.attributes = attributes;
    // a request that already names a trace is a part of it
    NSString* traceparent = [request valueForHTTPHeaderField:kCountlyOtelTraceparentHeader];
    CountlyOtelSpanContext* context = [engine contextWithParent:[CountlyOtelSpanContext contextFromTraceparent:traceparent]];
    if (!traceparent && [self isURL:URL inTargets:engine.config.propagateTargets])
        [self addTraceHeader:context.traceparent toTask:task];

    NSString* name = [NSString stringWithFormat:@"%@ %@", isKnownMethod ? method : @"HTTP", [self pathTemplateOfURL:URL]];
    CountlyOtelSpan* span = [engine startSpan:name options:options context:context];
    if (!(span.context.isSampled || span.context.isHeld))
        return;

    CountlyOtelTaskRecorder* recorder = [CountlyOtelTaskRecorder.alloc initWithTask:task span:span];
    objc_setAssociatedObject(task, &s_recorderKey, recorder, OBJC_ASSOCIATION_RETAIN);
}

#pragma mark - Name

+ (NSString *)pathTemplateOfURL:(NSURL *)URL
{
    static NSRegularExpression* idExpression;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // a number, a UUID, a long key that has a digit and is no file name, and a hexadecimal key that has a digit
        NSString* pattern = @"^(?:[0-9]+|[0-9a-fA-F]{8}-[0-9a-fA-F-]{27}|(?=.*[0-9])(?!.*\\.[A-Za-z]{1,5}$)[A-Za-z0-9_~%.-]{16,}|(?=.*[0-9])[0-9a-fA-F]{8,})$";
        idExpression = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    });

    NSString* path = [NSURLComponents componentsWithURL:URL resolvingAgainstBaseURL:YES].percentEncodedPath;
    if (!path.length)
        return @"/";

    NSMutableArray<NSString *>* parts = [path componentsSeparatedByString:@"/"].mutableCopy;
    [parts enumerateObjectsUsingBlock:^(NSString* part, NSUInteger index, BOOL* stop)
    {
        if ([idExpression firstMatchInString:part options:0 range:NSMakeRange(0, part.length)])
            parts[index] = @"{id}";
    }];
    return [parts componentsJoinedByString:@"/"];
}

#pragma mark - Trace header

/// Adds the header to the request a task is about to send. No public method does that, but the property takes a new value, also for the tasks of the async methods.
+ (void)addTraceHeader:(NSString *)traceparent toTask:(NSURLSessionTask *)task
{
    NSMutableURLRequest* request = task.currentRequest.mutableCopy;
    [request setValue:traceparent forHTTPHeaderField:kCountlyOtelTraceparentHeader];
    @try
    {
        [task setValue:request.copy forKey:NSStringFromSelector(@selector(currentRequest))];
    }
    @catch (NSException* exception)
    {
        CLY_LOG_D(@"%s the trace header cannot be added on this OS version, exception: [%@]", __FUNCTION__, exception.name);
    }
}

+ (BOOL)isURL:(NSURL *)URL inTargets:(NSArray<NSString *> *)targets
{
    NSString* host = URL.host.lowercaseString;
    if (!host.length)
        return NO;

    for (NSString* target in targets)
    {
        if ([target containsString:@"://"])
        {
            if (CLYOtelURLStartsWith(URL, [NSURL URLWithString:target], YES))
                return YES;
        }
        else if ([target hasPrefix:@"*."])
        {
            NSString* domain = [target substringFromIndex:2].lowercaseString;
            if (domain.length && ([host isEqualToString:domain] || [host hasSuffix:[@"." stringByAppendingString:domain]]))
                return YES;
        }
        else if ([host isEqualToString:target.lowercaseString])
        {
            return YES;
        }
    }

    return NO;
}

@end
