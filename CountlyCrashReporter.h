// CountlyCrashReporter.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

@interface CountlyCrashReporter : NSObject
@property (nonatomic) NSDictionary<NSString *, NSString *>* crashSegmentation;
@property (nonatomic) NSUInteger crashLogLimit;
@property (nonatomic) NSUInteger maxStackTraceLinesPerThread;
@property (nonatomic) NSUInteger maxStackTraceLineLength;
@property (nonatomic) NSRegularExpression* crashFilter;
@property (nonatomic) BOOL shouldUsePLCrashReporter;
@property (nonatomic) BOOL shouldUseMachSignalHandler;
@property (nonatomic, copy) void (^crashOccuredOnPreviousSessionCallback)(NSDictionary * crashReport);
@property (nonatomic, copy) BOOL (^shouldSendCrashReportCallback)(NSDictionary * crashReport);
@property (nonatomic, copy)  BOOL (^crashFilterCallback)(CountlyCrashData *);


+ (instancetype)sharedInstance;
- (void)startCrashReporting;
- (void)stopCrashReporting;
/// Starts crash reporting once the user gave the consent, or none is required any more, with the breadcrumbs that waited in memory.
- (void)startCrashReportingAfterDecision;
/// Takes the crash handlers away as stopCrashReporting does, but keeps the breadcrumbs.
- (void)removeCrashHandlers;
- (void)recordException:(NSException *)exception isFatal:(BOOL)isFatal stackTrace:(NSArray *)stackTrace segmentation:(NSDictionary *)segmentation;
- (void)recordError:(NSString *)errorName isFatal:(BOOL)isFatal stackTrace:(NSArray *)stackTrace segmentation:(NSDictionary *)segmentation;
- (void)log:(NSString *)log;
- (void)clearCrashLogs;
/// Puts back the crash handlers Countly replaced, or with PLCrashReporter, which stays installed, discards what it captures until the next start.
- (void)resetInstance;
/// Marks what PLCrashReporter captures from now on as unwanted, so it is purged instead of sent. No-op for the built in handlers.
- (void)suppressAutomaticCrashCapture;
@end


#if (TARGET_OS_OSX)
#import <Cocoa/Cocoa.h>
//NOTE: Due to some macOS innerworkings limitations, NSPrincipalClass in the app's Info.plist file needs to be set as CLYExceptionHandlingApplication.
@interface CLYExceptionHandlingApplication : NSApplication
@end
#endif
