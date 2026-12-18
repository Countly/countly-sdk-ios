// CountlyOtelTransport.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

@class CountlyOtelConfig;
@class CountlyOtelHost;

NS_ASSUME_NONNULL_BEGIN

/// What an export request came to.
typedef NS_ENUM(NSUInteger, CLYOtelExportResult)
{
    /// The server took the records, or some of them.
    CLYOtelExportResultSent,
    /// The server refused the records for good.
    CLYOtelExportResultRefused,
    /// The records can be sent again later.
    CLYOtelExportResultRetry,
};

/// Whether a URL is on the server of another URL and its path starts with the path of that URL, compared by whole path segments.
BOOL CLYOtelURLStartsWith(NSURL* _Nullable URL, NSURL* _Nullable prefix, BOOL isSchemeCompared);

/**
 * Sends OTLP requests over HTTP and reads the answers the way OTLP asks for.
 */
@interface CountlyOtelTransport : NSObject

/// Creates a transport that sends to the endpoint of the configuration, or to the server of the SDK.
- (instancetype)initWithConfig:(CountlyOtelConfig *)config host:(CountlyOtelHost *)host;

/// Sends a JSON body to the path of a signal, such as "traces". The completion runs on any queue with the result and, for a retry, the seconds the server asked to wait, 0 when it asked for none.
- (nullable NSURLSessionTask *)sendBody:(NSData *)body toPath:(NSString *)path appKey:(NSString *)appKey completion:(void (^)(CLYOtelExportResult result, NSTimeInterval retryAfter))completion;

/// Whether a URL belongs to the requests of telemetry or of the SDK itself.
- (BOOL)isOwnURL:(NSURL *)URL;

/// Lets running requests finish and takes no more.
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END
