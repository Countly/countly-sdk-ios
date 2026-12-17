// CountlyOtelTransport.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelInternal.h"
#import "CountlyOtelHost.h"
#import "CountlyOtelTransport.h"

static NSString* const kCountlyOtelAppKeyHeader = @"X-Countly-App-Key";
/// Bodies below this size do not get smaller enough to be worth compressing.
static const NSUInteger kCountlyOtelCompressionMinBytes = 1024;
/// Longest time a server can keep telemetry waiting with Retry-After, in seconds.
static const NSTimeInterval kCountlyOtelMaxRetryAfter = 3600;

/// The port of a URL, with the default of its scheme filled in.
static NSInteger CLYOtelPort(NSURL* URL)
{
    if (URL.port)
        return URL.port.integerValue;

    return [URL.scheme.lowercaseString isEqualToString:@"http"] ? 80 : 443;
}

/// The path of a URL without a slash at its end.
static NSString* CLYOtelPath(NSURL* URL)
{
    NSString* path = [NSURLComponents componentsWithURL:URL resolvingAgainstBaseURL:YES].percentEncodedPath ?: @"";
    while ([path hasSuffix:@"/"])
        path = [path substringToIndex:path.length - 1];

    return path;
}

BOOL CLYOtelURLStartsWith(NSURL* URL, NSURL* prefix, BOOL isSchemeCompared)
{
    if (!URL.host.length || !prefix.host.length || [URL.host caseInsensitiveCompare:prefix.host] != NSOrderedSame)
        return NO;

    if (isSchemeCompared && [URL.scheme caseInsensitiveCompare:prefix.scheme] != NSOrderedSame)
        return NO;

    BOOL isSameScheme = [URL.scheme caseInsensitiveCompare:prefix.scheme] == NSOrderedSame;
    if (isSameScheme ? CLYOtelPort(URL) != CLYOtelPort(prefix) : (URL.port != nil && ![URL.port isEqual:prefix.port]))
        return NO;

    NSString* path = CLYOtelPath(URL);
    NSString* prefixPath = CLYOtelPath(prefix);
    return [path isEqualToString:prefixPath] || [path hasPrefix:[prefixPath stringByAppendingString:@"/"]];
}

@interface CountlyOtelTransport () <NSURLSessionTaskDelegate>
@end

@implementation CountlyOtelTransport
{
    CountlyOtelConfig* _config;
    CountlyOtelHost* _host;

    // the session and what it was built from
    NSURLSession* _session;
    NSURLSessionConfiguration* _sessionSource;
    NSDictionary* _sessionHeaders;
    BOOL _isInvalidated;
}

- (instancetype)initWithConfig:(CountlyOtelConfig *)config host:(CountlyOtelHost *)host
{
    if (self = [super init])
    {
        _config = config;
        _host = host;
    }

    return self;
}

- (void)invalidate
{
    @synchronized (self)
    {
        _isInvalidated = YES;
        // a session keeps its delegate until it is invalidated
        [_session finishTasksAndInvalidate];
        _session = nil;
    }
}

/// The URL the paths of the signals are added to, or nil before the SDK is started.
- (NSURL *)baseURL
{
    if (_config.endpoint)
        return [NSURL URLWithString:_config.endpoint];

    NSString* serverURL = _host.serverURL;
    return serverURL ? [NSURL URLWithString:[serverURL stringByAppendingString:@"/v2"]] : nil;
}

/// Whether telemetry goes to the server of the SDK, which may get the app key and has to pass the certificate pinning.
- (BOOL)isSentToCountlyServer
{
    NSString* serverURL = _host.serverURL;
    return serverURL && (!_config.endpoint || CLYOtelURLStartsWith(self.baseURL, [NSURL URLWithString:serverURL], YES));
}

- (BOOL)isOwnURL:(NSURL *)URL
{
    NSString* serverURL = _host.serverURL;
    BOOL isExport = [CountlyOtelTransport isURL:URL atPaths:@[@"/v1/traces", @"/v1/metrics", @"/v1/logs"] ofServer:self.baseURL];
    return isExport || (serverURL && [CountlyOtelTransport isURL:URL atPaths:@[kCountlyEndpointI, kCountlyEndpointO] ofServer:[NSURL URLWithString:serverURL]]);
}

/// Whether a URL is one of the given paths of a server, or below one. The app can have an API of its own next to them.
+ (BOOL)isURL:(NSURL *)URL atPaths:(NSArray<NSString *> *)paths ofServer:(NSURL *)server
{
    if (!CLYOtelURLStartsWith(URL, server, NO))
        return NO;

    NSString* path = [CLYOtelPath(URL) substringFromIndex:CLYOtelPath(server).length];
    for (NSString* own in paths)
    {
        if ([path isEqualToString:own] || [path hasPrefix:[own stringByAppendingString:@"/"]])
            return YES;
    }

    return NO;
}

/// Creates the task of an export request, or returns nil once the transport is invalidated. Creating a task on an invalidated session raises, so it happens under the lock that invalidates it.
- (NSURLSessionDataTask *)taskWithRequest:(NSURLRequest *)request completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))completionHandler
{
    @synchronized (self)
    {
        return _isInvalidated ? nil : [self.currentSession dataTaskWithRequest:request completionHandler:completionHandler];
    }
}

/// The session for export requests. For the server of the SDK it follows the URL session configuration of the SDK, custom headers included, and is built again when that changes. The caller holds the lock.
- (NSURLSession *)currentSession
{
    NSURLSessionConfiguration* source = self.isSentToCountlyServer ? CountlyConnectionManager.sharedInstance.URLSessionConfiguration : nil;
    // a background session takes no completion handler
    if (source.identifier)
        source = nil;

    NSDictionary* headers = source.HTTPAdditionalHeaders;
    if (_session && _sessionSource == source && (_sessionHeaders == headers || [_sessionHeaders isEqualToDictionary:headers]))
        return _session;

    [_session finishTasksAndInvalidate];
    NSURLSessionConfiguration* configuration = source ? source.copy : NSURLSessionConfiguration.ephemeralSessionConfiguration;
    configuration.URLCache = nil;
    configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    configuration.waitsForConnectivity = NO;
    configuration.timeoutIntervalForRequest = _config.requestTimeout;
    configuration.timeoutIntervalForResource = _config.requestTimeout;
    _sessionSource = source;
    _sessionHeaders = headers;
    _session = [NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:nil];
    return _session;
}

- (NSURLSessionTask *)sendBody:(NSData *)body toPath:(NSString *)path appKey:(NSString *)appKey completion:(void (^)(CLYOtelExportResult, NSTimeInterval))completion
{
    NSURL* baseURL = self.baseURL;
    if (!baseURL)
    {
        completion(CLYOtelExportResultRetry, 0);
        return nil;
    }

    NSURLComponents* components = [NSURLComponents componentsWithURL:baseURL resolvingAgainstBaseURL:YES];
    components.percentEncodedPath = [CLYOtelPath(baseURL) stringByAppendingFormat:@"/v1/%@", path];
    NSMutableURLRequest* request = [NSMutableURLRequest requestWithURL:components.URL];
    request.HTTPMethod = @"POST";
    [_config.headers enumerateKeysAndObjectsUsingBlock:^(NSString* name, NSString* value, BOOL* stop)
    {
        [request setValue:value forHTTPHeaderField:name];
    }];
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    if (self.isSentToCountlyServer)
        [request setValue:appKey forHTTPHeaderField:kCountlyOtelAppKeyHeader];

    NSData* compressed = body.length >= kCountlyOtelCompressionMinBytes ? body.cly_gzipCompressed : nil;
    if (compressed)
        [request setValue:@"gzip" forHTTPHeaderField:@"Content-Encoding"];
    request.HTTPBody = compressed ?: body;

    CLY_LOG_D(@"%s sending an export request, signal: [%@], body: [%lu] bytes, sent: [%lu] bytes", __FUNCTION__, path, (unsigned long)body.length, (unsigned long)request.HTTPBody.length);
    NSURLSessionDataTask* task = [self taskWithRequest:request completionHandler:^(NSData* data, NSURLResponse* response, NSError* error)
    {
        NSTimeInterval retryAfter = 0;
        CLYOtelExportResult result = [CountlyOtelTransport resultForResponse:response data:data error:error path:path retryAfter:&retryAfter];
        completion(result, retryAfter);
    }];
    if (!task)
        completion(CLYOtelExportResultRetry, 0);
    [task resume];
    return task;
}

/// Reads the answer to an export request.
+ (CLYOtelExportResult)resultForResponse:(NSURLResponse *)response data:(NSData *)data error:(NSError *)error path:(NSString *)path retryAfter:(NSTimeInterval *)retryAfter
{
    if (error || ![response isKindOfClass:NSHTTPURLResponse.class])
    {
        CLY_LOG_D(@"%s an export request did not get an answer, signal: [%@], error: [%@ %ld]", __FUNCTION__, path, error.domain, (long)error.code);
        return CLYOtelExportResultRetry;
    }

    NSHTTPURLResponse* HTTPResponse = (NSHTTPURLResponse *)response;
    NSInteger code = HTTPResponse.statusCode;
    if (code >= 200 && code < 300)
    {
        [self logPartialSuccess:data path:path];
        return CLYOtelExportResultSent;
    }

    if (code == 429 || code == 502 || code == 503 || code == 504)
    {
        *retryAfter = [self secondsFromRetryAfter:[HTTPResponse valueForHTTPHeaderField:@"Retry-After"]];
        CLY_LOG_D(@"%s the server cannot take telemetry now, it is sent again later, signal: [%@], status code: [%ld], retry after: [%.0f] s", __FUNCTION__, path, (long)code, *retryAfter);
        return CLYOtelExportResultRetry;
    }

    CLY_LOG_W(@"%s the server refused telemetry, the records of the request are dropped, signal: [%@], status code: [%ld]", __FUNCTION__, path, (long)code);
    return CLYOtelExportResultRefused;
}

/// Logs how many records the server refused out of a request it took.
+ (void)logPartialSuccess:(NSData *)data path:(NSString *)path
{
    id answer = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    id partialSuccess = [answer isKindOfClass:NSDictionary.class] ? answer[@"partialSuccess"] : nil;
    if (![partialSuccess isKindOfClass:NSDictionary.class])
        return;

    for (NSString* key in @[@"rejectedSpans", @"rejectedDataPoints", @"rejectedLogRecords"])
    {
        id rejected = partialSuccess[key];
        BOOL isCount = [rejected isKindOfClass:NSString.class] || [rejected isKindOfClass:NSNumber.class];
        if (isCount && [rejected longLongValue] > 0)
            CLY_LOG_W(@"%s the server took only a part of the records, signal: [%@], rejected: [%lld], reason: [%@]", __FUNCTION__, path, [rejected longLongValue], partialSuccess[@"errorMessage"]);
    }
}

/// The seconds a Retry-After header asks to wait, given as seconds or as a date, and 0 when there is none.
+ (NSTimeInterval)secondsFromRetryAfter:(NSString *)value
{
    NSString* trimmed = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (!trimmed.length)
        return 0;

    NSTimeInterval seconds = 0;
    if ([trimmed rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound)
    {
        seconds = trimmed.doubleValue;
    }
    else
    {
        NSDateFormatter* formatter = NSDateFormatter.new;
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        formatter.dateFormat = @"EEE, dd MMM yyyy HH:mm:ss 'GMT'";
        seconds = [formatter dateFromString:trimmed].timeIntervalSinceNow;
    }

    return MIN(MAX(seconds, 0), kCountlyOtelMaxRetryAfter);
}

#pragma mark - NSURLSessionTaskDelegate

/// Follows a redirect only to the same server and with the body, since the request carries the app key and custom headers.
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler
{
    BOOL isSameHost = [request.URL.host caseInsensitiveCompare:response.URL.host] == NSOrderedSame;
    // another port can be another server, except for the step from http to https that a server makes itself
    BOOL isUpgraded = [response.URL.scheme.lowercaseString isEqualToString:@"http"] && [request.URL.scheme.lowercaseString isEqualToString:@"https"] && CLYOtelPort(response.URL) == 80 && CLYOtelPort(request.URL) == 443;
    isSameHost = isSameHost && (isUpgraded || CLYOtelPort(request.URL) == CLYOtelPort(response.URL));
    BOOL isDowngraded = [response.URL.scheme.lowercaseString isEqualToString:@"https"] && ![request.URL.scheme.lowercaseString isEqualToString:@"https"];
    if (isSameHost && !isDowngraded && [request.HTTPMethod isEqualToString:@"POST"])
    {
        completionHandler(request);
        return;
    }

    CLY_LOG_W(@"%s not following a redirect of an export request, set the final URL of the server instead", __FUNCTION__);
    completionHandler(nil);
}

/// Applies the certificate pinning of the SDK to its server.
- (void)URLSession:(NSURLSession *)session didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))completionHandler
{
    CountlyConnectionManager* connectionManager = CountlyConnectionManager.sharedInstance;
    BOOL isServerTrust = [challenge.protectionSpace.authenticationMethod isEqualToString:NSURLAuthenticationMethodServerTrust];
    if (!isServerTrust || !connectionManager.pinnedCertificates || !self.isSentToCountlyServer)
    {
        completionHandler(NSURLSessionAuthChallengePerformDefaultHandling, nil);
        return;
    }

    @try
    {
        [connectionManager URLSession:session didReceiveChallenge:challenge completionHandler:completionHandler];
    }
    @catch (NSException* exception)
    {
        CLY_LOG_E(@"%s the pinned certificates could not be checked, the export request is cancelled, exception: [%@]", __FUNCTION__, exception.name);
        completionHandler(NSURLSessionAuthChallengeCancelAuthenticationChallenge, nil);
    }
}

@end
