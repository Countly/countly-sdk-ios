// Countly.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyCommon.h"
#import <dlfcn.h>
#import <objc/message.h>

@interface Countly ()
{
    NSTimer* timer;
    BOOL isSuspended;
    CountlyConfig* _startConfig;
    NSMutableArray<NSURL *>* _pendingDeepLinks;
    NSMutableArray<NSURL *>* _deepLinksAwaitingConsent;
    BOOL _isFetchingAppleAdsToken;
}
@end

// Reads the AdServices token; replaced by tests, as the simulator has no token.
static CLYAppleAdsTokenProvider s_appleAdsTokenProvider = nil;

NSString* const kCountlyReservedEventAdRevenue = @"[CLY]_ad_revenue";
/// The most deep links held in memory while the attribution consent is not given; the oldest is dropped beyond it
const NSUInteger kCountlyMaxDeepLinksAwaitingConsent = 10;
NSString* const kCountlyAdRevenueKeyNetwork   = @"network";
NSString* const kCountlyAdRevenueKeyPlacement = @"placement";
NSString* const kCountlyAdRevenueKeyFormat    = @"format";
NSString* const kCountlyAdRevenueKeyCurrency  = @"currency";
NSString* const kCountlyAdRevenueKeyPrecision = @"precision";

long long appLoadStartTime;
// It holds the event id of previous recorded custom event.
static NSString* previousEventID;
// It holds the event name of previous recorded custom event.
static NSString* previousEventName;
#if __has_include(<os/lock.h>)
#import <os/lock.h>
static os_unfair_lock previousEventLock = OS_UNFAIR_LOCK_INIT;
#endif
@implementation Countly

#pragma mark - Core

+ (void)load
{
    [super load];
    
    appLoadStartTime = floor(NSDate.date.timeIntervalSince1970 * 1000);
}

static Countly *s_sharedCountly = nil;
static dispatch_once_t onceToken;

+ (instancetype)sharedInstance
{
    dispatch_once(&onceToken, ^{s_sharedCountly = self.new;});
    return s_sharedCountly;
}

- (void)resetInstance {
    CLY_LOG_I(@"%s resetting the instance", __FUNCTION__);
    // Invalidate timer to avoid callbacks to a deallocated instance between tests.
    if (timer) {
        [timer invalidate];
        timer = nil;
    }
    // Remove all notification observers to avoid duplicate registrations after re-init in tests.
    [NSNotificationCenter.defaultCenter removeObserver:self];
    // Break the previous-event chain, otherwise the first event recorded after a restart
    // carries the `peid` / `pen` of an event from the previous SDK lifetime.
#if __has_include(<os/lock.h>)
    os_unfair_lock_lock(&previousEventLock);
#endif
    previousEventID = nil;
    previousEventName = nil;
#if __has_include(<os/lock.h>)
    os_unfair_lock_unlock(&previousEventLock);
#endif
    isSuspended = NO;
    onceToken = 0;
    s_sharedCountly = nil;
 }

- (instancetype)init
{
    if (self = [super init])
    {
#if (TARGET_OS_IOS || TARGET_OS_VISION  || TARGET_OS_TV )
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(applicationDidEnterBackground:)
                                                   name:UIApplicationDidEnterBackgroundNotification
                                                 object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(applicationWillEnterForeground:)
                                                   name:UIApplicationWillEnterForegroundNotification
                                                 object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(applicationWillTerminate:)
                                                   name:UIApplicationWillTerminateNotification
                                                 object:nil];
        
        [NSNotificationCenter.defaultCenter addObserver:self 
                                               selector:@selector(applicationDidBecomeActive:) name:UIApplicationDidBecomeActiveNotification
                                                 object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self 
                                               selector:@selector(applicationWillResignActive:) name:UIApplicationWillResignActiveNotification
                                                 object:nil];
#elif (TARGET_OS_OSX)
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(applicationWillTerminate:)
                                                   name:NSApplicationWillTerminateNotification
                                                 object:nil];

        //NOTE: macOS has no background state, so there is no `suspend` counterpart here.
        //      `applicationDidBecomeActive:` is observed so that a `begin_session` dropped by
        //      the "app is not active" guard in `beginSession` (app launched hidden, as a login
        //      item, or opened by another app) is recovered on the first activation.
        //NOTE: Resign-active is deliberately NOT observed. Its handler saves health tracker
        //      state, which forces an NSUserDefaults synchronize, and on macOS the user
        //      switches away from the app constantly. `applicationWillTerminate:` already
        //      saves that state.
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(applicationDidBecomeActive:)
                                                   name:NSApplicationDidBecomeActiveNotification
                                                 object:nil];
#endif
    }
    
    return self;
}

- (void)startWithConfig:(CountlyConfig *)config
{
    if (CountlyCommon.sharedInstance.hasStarted_)
    {
        CLY_LOG_W(@"%s omitting the call, the SDK has already been started", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w110"];
        return;
    }
    
    CountlyCommon.sharedInstance.hasStarted = YES;
    [CountlyCommon.sharedInstance resumeSdkLogCaptureForStart];
    CountlyCommon.sharedInstance.enableDebug = config.enableDebug;
    CountlyCommon.sharedInstance.shouldIgnoreTrustCheck = config.shouldIgnoreTrustCheck;
    CountlyCommon.sharedInstance.loggerDelegate = config.loggerDelegate;
    CountlyCommon.sharedInstance.internalLogLevel = config.internalLogLevel;

    if (config.disableHealthCheck)
        [CountlyHealthTracker.sharedInstance disableHealthCheck];

    config = [self checkAndFixInternalLimitsConfig:config];
    _startConfig = config;

    if (config.disableSDKBehaviorSettingsUpdates) {
        [CountlyServerConfig.sharedInstance disableSDKBehaviourSettings];
    }
    [CountlyServerConfig.sharedInstance retrieveServerConfigFromStorage:config];

    CountlyCommon.sharedInstance.maxKeyLength = config.sdkInternalLimits.getMaxKeyLength;
    CountlyCommon.sharedInstance.maxValueLength = config.sdkInternalLimits.getMaxValueSize;
    CountlyCommon.sharedInstance.maxValueLengthPicture = config.sdkInternalLimits.getMaxValueSizePicture;
    CountlyCommon.sharedInstance.maxSegmentationValues = config.sdkInternalLimits.getMaxSegmentationValues;

    CountlyConsentManager.sharedInstance.requiresConsent = config.requiresConsent;
    
    if (!config.appKey.length || [config.appKey isEqualToString:@"YOUR_APP_KEY"])
    {
        CLY_LOG_E(@"%s the appKey on the config object is missing or still holds the placeholder value, initialization will be aborted", __FUNCTION__);
        [NSException raise:@"CountlyAppKeyNotSetException" format:@"appKey property on CountlyConfig object is not set"];
    }
    
    if (!config.host.length || [config.host isEqualToString:@"https://YOUR_COUNTLY_SERVER"])
    {
        CLY_LOG_E(@"%s the host on the config object is missing or still holds the placeholder value, initialization will be aborted", __FUNCTION__);
        [NSException raise:@"CountlyHostNotSetException" format:@"host property on CountlyConfig object is not set"];
    }
    
    CLY_LOG_I(@"%s initializing, appKey: [%@], serverUrl: [%@], sdkName: [%@], sdkVersion: [%@], device: [%@], osName: [%@], osVersion: [%@], defaultSDKName: [%@], defaultSDKVersion: [%@]",
              __FUNCTION__, config.appKey, config.host, CountlyCommon.sharedInstance.SDKName, CountlyCommon.sharedInstance.SDKVersion, CountlyDeviceInfo.device,
              CountlyDeviceInfo.osName, CountlyDeviceInfo.osVersion,kCountlySDKName, kCountlySDKVersion);

    
    if (!CountlyDeviceInfo.sharedInstance.deviceID || config.resetStoredDeviceID)
    {
        [self storeCustomDeviceIDState:config.deviceID];
        
        [CountlyDeviceInfo.sharedInstance initializeDeviceID:config.deviceID];
    }
    
    CountlyConnectionManager.sharedInstance.appKey = config.appKey;
    CountlyConnectionManager.sharedInstance.host = config.host;
    CountlyConnectionManager.sharedInstance.alwaysUsePOST = config.alwaysUsePOST;
    CountlyConnectionManager.sharedInstance.requestCompressionEnabled = config.enableRequestCompression;
    CountlyConnectionManager.sharedInstance.pinnedCertificates = config.pinnedCertificates;
    CountlyConnectionManager.sharedInstance.secretSalt = config.secretSalt;
    CountlyConnectionManager.sharedInstance.URLSessionConfiguration = config.URLSessionConfiguration;
    
    CountlyPersistency.sharedInstance.eventSendThreshold = config.eventSendThreshold;
    CountlyPersistency.sharedInstance.requestDropAgeHours = config.requestDropAgeHours;
    CountlyPersistency.sharedInstance.storedRequestsLimit = MAX(1, config.storedRequestsLimit);
    
    CountlyCommon.sharedInstance.manualSessionHandling = config.manualSessionHandling;
    CountlyCommon.sharedInstance.enableManualSessionControlHybridMode = config.enableManualSessionControlHybridMode;

    NSDictionary* customMetricsTruncated = [config.customMetrics cly_truncated:@"Custom metric"];
    CountlyDeviceInfo.sharedInstance.customMetrics = [customMetricsTruncated cly_limited:@"Custom metric"];

    if (config.providedUserProperties.count > 0) {
        CLY_LOG_I(@"%s applying the user properties provided at init, count: [%lu]", __FUNCTION__, (unsigned long)config.providedUserProperties.count);
        CLY_LOG_D(@"%s provided user property detail at init, providedUserProperties: [%@]", __FUNCTION__, [self loggableUserProperties:config.providedUserProperties]);
        [Countly.sharedInstance.userProfile setProperties:config.providedUserProperties];
    }

    // a save without the consent discards the properties, and the consents of the configuration are given further below
    if (CountlyConsentManager.sharedInstance.consentForUserDetails)
        [Countly.sharedInstance.userProfile save];

    // If something added related to server config, make sure to check CountlyServerConfig.notifySdkConfigChange
    [CountlyServerConfig.sharedInstance fetchServerConfig:config];
    
#if (TARGET_OS_IOS)
    CountlyFeedbacksInternal.sharedInstance.message = config.starRatingMessage;
    CountlyFeedbacksInternal.sharedInstance.sessionCount = config.starRatingSessionCount;
    CountlyFeedbacksInternal.sharedInstance.disableAskingForEachAppVersion = config.starRatingDisableAskingForEachAppVersion;
    CountlyFeedbacksInternal.sharedInstance.ratingCompletionForAutoAsk = config.starRatingCompletion;
    [CountlyFeedbacksInternal.sharedInstance checkForStarRatingAutoAsk];
#endif
    
    if(config.disableLocation)
    {
        [CountlyLocationManager.sharedInstance disableLocation];
    }
    else
    {
        [CountlyLocationManager.sharedInstance updateLocation:config.location city:config.city ISOCountryCode:config.ISOCountryCode IP:config.IP];
    }
    
    // before the session begins, which records the current orientation
    CountlyCommon.sharedInstance.enableOrientationTracking = config.enableOrientationTracking;
    [CountlyCommon.sharedInstance observeDeviceOrientationChanges];

    // Automatic session tracking is resolved through the SBS precedence chain (server can override the developer's manual session control choice)
    if (CountlyServerConfig.sharedInstance.automaticSessionTrackingEnabled)
        [CountlyConnectionManager.sharedInstance beginSession];
    
    //NOTE: If there is no consent for sessions, location info should be sent separately, as it cannot be sent with begin_session request.

#if (TARGET_OS_IOS || TARGET_OS_VISION || TARGET_OS_OSX )
#ifndef COUNTLY_EXCLUDE_PUSHNOTIFICATIONS
    if ([config.features containsObject:CLYPushNotifications])
    {
        CountlyPushNotifications.sharedInstance.isEnabledOnInitialConfig = YES;
        CountlyPushNotifications.sharedInstance.pushTestMode = config.pushTestMode;
        CountlyPushNotifications.sharedInstance.sendPushTokenAlways = config.sendPushTokenAlways;
        CountlyPushNotifications.sharedInstance.doNotShowAlertForNotifications = config.doNotShowAlertForNotifications;
        CountlyPushNotifications.sharedInstance.launchNotification = config.launchNotification;
        [CountlyPushNotifications.sharedInstance startPushNotifications];
    }
#endif
#endif
    
    CountlyCrashReporter.sharedInstance.crashFilterCallback = config.crashes.crashFilterCallback;

    CountlyCrashReporter.sharedInstance.crashSegmentation = config.crashSegmentation;
    CountlyCrashReporter.sharedInstance.crashLogLimit = config.sdkInternalLimits.getMaxBreadcrumbCount;
    CountlyCrashReporter.sharedInstance.crashFilter = config.crashFilter;
    CountlyCrashReporter.sharedInstance.shouldUsePLCrashReporter = config.shouldUsePLCrashReporter;
    CountlyCrashReporter.sharedInstance.shouldUseMachSignalHandler = config.shouldUseMachSignalHandler;
    CountlyCrashReporter.sharedInstance.crashOccuredOnPreviousSessionCallback = config.crashOccuredOnPreviousSessionCallback;
    CountlyCrashReporter.sharedInstance.shouldSendCrashReportCallback = config.shouldSendCrashReportCallback;
    // Automatic crash reporting is resolved through the SBS precedence chain, so the server can enable it even when the developer did not
    if (CountlyServerConfig.sharedInstance.crashReportingEnabled && CountlyServerConfig.sharedInstance.automaticCrashReportingEnabled)
    {
        [CountlyCrashReporter.sharedInstance startCrashReporting];
    }

#if (TARGET_OS_IOS || TARGET_OS_TV )
    // before the start, which records the screen already on top unless it is excluded
    if (config.automaticViewTrackingExclusionList) {
        [CountlyViewTrackingInternal.sharedInstance addAutoViewTrackingExclutionList:config.automaticViewTrackingExclusionList];
    }
    // Automatic view tracking is resolved through the SBS precedence chain, so the server can enable it even when the developer did not
    if (CountlyServerConfig.sharedInstance.viewTrackingEnabled && CountlyServerConfig.sharedInstance.automaticViewTrackingEnabled)
    {
        [CountlyViewTrackingInternal.sharedInstance startAutoViewTracking];
    }
#endif
    
    if(config.disableViewRestartForManualRecording){
        CountlyViewTrackingInternal.sharedInstance.isManualViewRestartActive = NO;
    }
    
    if(config.experimental.enablePreviousNameRecording) {
        CountlyViewTrackingInternal.sharedInstance.enablePreviousNameRecording = YES;
    }
    if(config.experimental.enableVisibiltyTracking) {
        CountlyCommon.sharedInstance.enableVisibiltyTracking = YES;
    }
    if (config.globalViewSegmentation) {
        [CountlyViewTrackingInternal.sharedInstance setGlobalViewSegmentation:config.globalViewSegmentation];
    }
    timer = [NSTimer timerWithTimeInterval:config.updateSessionPeriod target:self selector:@selector(onTimer:) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    
    CountlyRemoteConfigInternal.sharedInstance.isRCAutomaticTriggersEnabled = config.enableRemoteConfigAutomaticTriggers;
    CountlyRemoteConfigInternal.sharedInstance.isRCValueCachingEnabled = config.enableRemoteConfigValueCaching;
    if (config.getRemoteConfigGlobalCallbacks) {
        CountlyRemoteConfigInternal.sharedInstance.remoteConfigGlobalCallbacks = config.getRemoteConfigGlobalCallbacks;
    }
    if (config.enrollABOnRCDownload) {
        CountlyRemoteConfigInternal.sharedInstance.enrollABOnRCDownload = config.enrollABOnRCDownload;
    }
    [CountlyRemoteConfigInternal.sharedInstance downloadRemoteConfigAutomatically];
    if (config.apm.getAppStartTimestampOverride) {
        appLoadStartTime = config.apm.getAppStartTimestampOverride;
    }
#if (TARGET_OS_IOS)
    if(config.content.getGlobalContentCallback) {
        CountlyContentBuilderInternal.sharedInstance.contentCallback = config.content.getGlobalContentCallback;
    }
    if(config.content.getZoneTimerInterval){
        CountlyContentBuilderInternal.sharedInstance.zoneTimerInterval = config.content.getZoneTimerInterval;
    }
    if(config.content.getWebViewDisplayOption){
        CountlyContentBuilderInternal.sharedInstance.webViewDisplayOption = config.content.getWebViewDisplayOption;
    }
    CountlyContentBuilderInternal.sharedInstance.enableContentReloadOnStall = config.content.getEnableContentReloadOnStall;
    CountlyContentBuilderInternal.sharedInstance.contentReloadOnStallTimeout = config.content.getContentReloadOnStallTimeout / 1000.0;
    CountlyContentBuilderInternal.sharedInstance.disableZoom = config.content.getDisableZoom;
    CountlyContentBuilderInternal.sharedInstance.disableRotation = config.content.getDisableRotation;
    CountlyContentBuilderInternal.sharedInstance.contentURLHandler = config.content.getContentURLHandler;
#endif
    
    [CountlyPerformanceMonitoring.sharedInstance startWithConfig:config.apm];
    
    [CountlyConnectionManager.sharedInstance proceedOnQueue];
    
    //TODO: Should move at the top after checking the the edge cases of current implementation
    if (config.enableAllConsents)
        [self giveAllConsents];
    else if (config.consents)
        [self giveConsentForFeatures:config.consents];
    else if (CountlyConsentManager.sharedInstance.requiresConsent)
        [CountlyConsentManager.sharedInstance sendConsents];
    
    if (!CountlyConsentManager.sharedInstance.consentForSessions)
    {
        //Send an empty location if location is disabled or location consent is not given, without checking for location consent.
        if (!CountlyConsentManager.sharedInstance.consentForLocation || CountlyLocationManager.sharedInstance.isLocationInfoDisabled)
        {
            [CountlyConnectionManager.sharedInstance sendLocationInfo];
        }
        else
        {
            [CountlyLocationManager.sharedInstance sendLocationInfo];
        }
    }
    
    
    if (config.campaignType && config.campaignData)
        [self recordDirectAttributionWithCampaignType:config.campaignType andCampaignData:config.campaignData];
    
    if (config.indirectAttribution)
        [self recordIndirectAttribution:config.indirectAttribution];

    [CountlyHealthTracker.sharedInstance sendHealthCheck];

    CountlyCommon.sharedInstance.hasFinishedInit = YES;

    // the request queue is usable from here on, so this is the first chance for the lines gathered during init to go out
    [CountlyCommon.sharedInstance scheduleSdkLogsFlush];

    // The behavior settings response for the fetch started above can arrive before init finishes, in
    // which case it deliberately did not touch automatic tracking or location. Apply the resolved values now that
    // the configuration is complete, so a server side 'cr', 'avt', 'acr' or 'lt' is never silently dropped.
    [CountlyServerConfig.sharedInstance applyConsentRequirement];
    [CountlyServerConfig.sharedInstance applyAutomaticTrackingState];
    [CountlyServerConfig.sharedInstance applyLocationTrackingState];

    // after init has finished and the consent requirement is settled, so an attribution consent given meanwhile,
    // also from the deep link callback of a link replayed here, sends the held links and the Apple Ads token itself
    [self sendAppleAdsAttributionIfNeeded];

    NSArray<NSURL *>* pendingDeepLinks = nil;
    @synchronized (self)
    {
        pendingDeepLinks = _pendingDeepLinks.copy;
        _pendingDeepLinks = nil;
    }
    for (NSURL* url in pendingDeepLinks)
        [self recordDeepLink:url];

#if (TARGET_OS_IOS || TARGET_OS_VISION)
    // "ecz" decides only the entry at start; a later behavior settings answer neither enters nor exits the content zone
    if (CountlyServerConfig.sharedInstance.enterContentZone)
        [CountlyContentBuilderInternal.sharedInstance enterContentZone:@[]];
#endif
}

- (CountlyConfig *) checkAndFixInternalLimitsConfig:(CountlyConfig *)config
{
    if (config.sdkInternalLimits.getMaxKeyLength == 0) {
        [config.sdkInternalLimits setMaxKeyLength:kCountlyMaxKeyLength];
        CLY_LOG_W(@"%s ignoring the provided 'maxKeyLength' because it is less than 1, falling back to: [%lu]", __FUNCTION__, (unsigned long)config.sdkInternalLimits.getMaxKeyLength);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w121"];
    }
    else if(config.sdkInternalLimits.getMaxKeyLength != kCountlyMaxKeyLength)
    {
        CLY_LOG_I(@"%s applying the 'maxKeyLength' override, maxKeyLength: [%lu]", __FUNCTION__, (unsigned long)config.sdkInternalLimits.getMaxKeyLength);
    }
    
    if (config.sdkInternalLimits.getMaxValueSize == 0) {
        [config.sdkInternalLimits setMaxValueSize:kCountlyMaxValueSize];
        CLY_LOG_W(@"%s ignoring the provided 'maxValueSize' because it is less than 1, falling back to: [%lu]", __FUNCTION__, (unsigned long)config.sdkInternalLimits.getMaxValueSize);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w121"];
    }
    else if(config.sdkInternalLimits.getMaxValueSize != kCountlyMaxValueSize)
    {
        CLY_LOG_I(@"%s applying the 'maxValueSize' override, maxValueSize: [%lu]", __FUNCTION__, (unsigned long)config.sdkInternalLimits.getMaxValueSize);
    }
    
    if (config.sdkInternalLimits.getMaxSegmentationValues == 0) {
        [config.sdkInternalLimits setMaxSegmentationValues:kCountlyMaxSegmentationValues];
        CLY_LOG_W(@"%s ignoring the provided 'maxSegmentationValues' because it is less than 1, falling back to: [%lu]", __FUNCTION__, (unsigned long)config.sdkInternalLimits.getMaxSegmentationValues);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w121"];
    }
    else if(config.sdkInternalLimits.getMaxSegmentationValues != kCountlyMaxSegmentationValues)
    {
        CLY_LOG_I(@"%s applying the 'maxSegmentationValues' override, maxSegmentationValues: [%lu]", __FUNCTION__, (unsigned long)config.sdkInternalLimits.getMaxSegmentationValues);
    }
    
    if (config.sdkInternalLimits.getMaxBreadcrumbCount == 0) {
        [config.sdkInternalLimits setMaxBreadcrumbCount:kCountlyMaxBreadcrumbCount];
        CLY_LOG_W(@"%s ignoring the provided 'maxBreadcrumbCount' because it is less than 1, falling back to: [%lu]", __FUNCTION__, (unsigned long)config.sdkInternalLimits.getMaxBreadcrumbCount);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w121"];
    }
    else if(config.sdkInternalLimits.getMaxBreadcrumbCount != kCountlyMaxBreadcrumbCount)
    {
        CLY_LOG_I(@"%s applying the 'maxBreadcrumbCount' override, maxBreadcrumbCount: [%lu]", __FUNCTION__, (unsigned long)config.sdkInternalLimits.getMaxBreadcrumbCount);
    }
    
    if(config.sdkInternalLimits.getMaxStackTraceLineLength != kCountlyMaxStackTraceLineLength)
    {
        CLY_LOG_D(@"%s 'maxStackTraceLineLength' is a placeholder and is not applied, provided: [%lu]", __FUNCTION__, (unsigned long)config.sdkInternalLimits.getMaxStackTraceLineLength);
    }
    
    if(config.sdkInternalLimits.getMaxStackTraceLinesPerThread != kCountlyMaxStackTraceLinesPerThread)
    {
        CLY_LOG_D(@"%s 'maxStackTraceLinesPerThread' is a placeholder and is not applied, provided: [%lu]", __FUNCTION__, (unsigned long)config.sdkInternalLimits.getMaxStackTraceLinesPerThread);
    }
    return config;
}

#pragma mark -

/// Runs every session update period while the app is active: sends the session update the SDK makes by itself, counted for the
/// health check only when a session is there to update, and moves the recorded events into a request. It does not store the
/// health counters: a save ends the run of backoffs in a row the health check reports, and a backoff pause lasts about as long
/// as this period, so saving here would cut every run.
- (void)onTimer:(NSTimer *)timer
{
    CLY_LOG_D(@"%s session timer fired, automaticSessions: [%@], hybridSessions: [%@], isSuspended: [%@]", __FUNCTION__, CountlyServerConfig.sharedInstance.automaticSessionTrackingEnabled ? @"YES" : @"NO", CountlyCommon.sharedInstance.enableManualSessionControlHybridMode ? @"YES" : @"NO", isSuspended ? @"YES" : @"NO");
    if (isSuspended)
        return;
    
    // Hybrid mode keeps the automatic session update going even when automatic session tracking is not active
    if (CountlyServerConfig.sharedInstance.automaticSessionTrackingEnabled || CountlyCommon.sharedInstance.enableManualSessionControlHybridMode)
    {
        if (CountlyConnectionManager.sharedInstance.isSessionStarted && CountlyServerConfig.sharedInstance.sessionTrackingEnabled)
            [CountlyHealthTracker.sharedInstance recordUsage:@"sessions" method:@"update:a"];
        [CountlyConnectionManager.sharedInstance updateSession];
    }
    
    [CountlyConnectionManager.sharedInstance sendEventsWithSaveIfNeeded];

    // a buffer that never reaches the batch size would otherwise sit in memory for the whole run
    [CountlyCommon.sharedInstance scheduleSdkLogsFlush];

    [CountlyHealthTracker.sharedInstance saveState];
}

- (void)suspend
{
    CLY_LOG_I(@"%s suspending the SDK, isSuspended: [%@]", __FUNCTION__, isSuspended ? @"YES" : @"NO");
    
    if (!CountlyCommon.sharedInstance.hasStarted)
    {
        CLY_LOG_D(@"%s omitting the suspend, the SDK has not been started yet", __FUNCTION__);
        return;
    }
    
    if (isSuspended)
    {
        CLY_LOG_D(@"%s the SDK is already suspended, nothing left to do", __FUNCTION__);
        return;
    }
    
    CLY_LOG_D(@"%s flushing events and saving the state before suspend, automaticSessions: [%@]", __FUNCTION__, CountlyServerConfig.sharedInstance.automaticSessionTrackingEnabled ? @"YES" : @"NO");

    isSuspended = YES;

    [CountlyViewTrackingInternal.sharedInstance applicationDidEnterBackground];
    
    [CountlyConnectionManager.sharedInstance sendEventsWithSaveIfNeeded];

    if (CountlyServerConfig.sharedInstance.automaticSessionTrackingEnabled)
        [CountlyConnectionManager.sharedInstance endSession];

    // after the session end, so the session summary is queued ahead of the log batches. Nothing about the gathered
    // lines is persisted, so the only way the tail survives the app going away is getting it out now
    [CountlyCommon.sharedInstance flushSdkLogs];

    [CountlyPersistency.sharedInstance saveToFile];
}

- (void)resume
{
    CLY_LOG_I(@"%s resuming the SDK, isSuspended: [%@]", __FUNCTION__, isSuspended ? @"YES" : @"NO");
    
    if (!CountlyCommon.sharedInstance.hasStarted)
    {
        CLY_LOG_D(@"%s omitting the resume, the SDK has not been started yet", __FUNCTION__);
        return;
    }
    
#if (TARGET_OS_WATCH)
    //NOTE: Skip first time to prevent double begin session because of applicationDidBecomeActive call on launch of watchOS apps
    static BOOL isFirstCall = YES;
    
    if (isFirstCall)
    {
        isFirstCall = NO;
        CLY_LOG_D(@"%s skipping the first resume on watchOS to avoid a duplicate begin session", __FUNCTION__);
        return;
    }
#endif
    
    CLY_LOG_D(@"%s restarting session handling after resume, automaticSessions: [%@]", __FUNCTION__, CountlyServerConfig.sharedInstance.automaticSessionTrackingEnabled ? @"YES" : @"NO");
    
    // activation also resumes without a suspend before it (every macOS activation, an iOS alert), so a session may still be running
    if (CountlyServerConfig.sharedInstance.automaticSessionTrackingEnabled && !CountlyConnectionManager.sharedInstance.isSessionStarted)
        [CountlyConnectionManager.sharedInstance beginSession];

    [CountlyViewTrackingInternal.sharedInstance applicationWillEnterForeground];
    
    isSuspended = NO;
}

- (void)applicationDidBecomeActive:(NSNotification *)notification
{
    CLY_LOG_V(@"%s the app became active, checking the server config and resuming", __FUNCTION__);
  [CountlyServerConfig.sharedInstance fetchServerConfigIfTimeIsUp];
    [self resume];
    [CountlyConnectionTest.sharedInstance noteAppResumed];
}

- (void)applicationWillResignActive:(NSNotification *)notification
{
    CLY_LOG_V(@"%s the app will resign active, saving the health tracker state", __FUNCTION__);
    [CountlyHealthTracker.sharedInstance saveState];
}

- (void)applicationDidEnterBackground:(NSNotification *)notification
{
    CLY_LOG_D(@"%s the app did enter background, saving the state and suspending", __FUNCTION__);
    [CountlyConnectionTest.sharedInstance noteAppSuspended];
    [self suspend];
    // after suspend, so the counts it makes are stored before the app may be killed in the background
    [CountlyHealthTracker.sharedInstance saveState];
}

- (void)applicationWillEnterForeground:(NSNotification *)notification
{
    CLY_LOG_V(@"%s the app will enter foreground", __FUNCTION__);
}

- (void)applicationWillTerminate:(NSNotification *)notification
{
    CLY_LOG_D(@"%s the app will terminate, flushing events and saving the state synchronously", __FUNCTION__);
    
    [CountlyHealthTracker.sharedInstance saveState];
    
    CountlyConnectionManager.sharedInstance.isTerminating = YES;
    
    [CountlyViewTrackingInternal.sharedInstance applicationWillTerminate];
    
    [CountlyConnectionManager.sharedInstance sendEventsWithSaveIfNeeded];

    // the queue is not drained while terminating, but a queued tail survives to the next launch through the sync save below
    [CountlyCommon.sharedInstance flushSdkLogs];
    
    [CountlyPerformanceMonitoring.sharedInstance endBackgroundTrace];
    
    [CountlyPersistency.sharedInstance saveToFileSync];
}


- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    
    if (timer)
    {
        [timer invalidate];
        timer = nil;
    }
}


#pragma mark - Override Configuration

- (void)setNewHost:(NSString *)newHost
{
    CLY_LOG_I(@"%s newHost: [%@]", __FUNCTION__, newHost);
    
    if (!newHost.length)
    {
        CLY_LOG_E(@"%s omitting the call, the provided host is nil or empty", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"e102"];
        return;
    }
    
    CountlyConnectionManager.sharedInstance.host = newHost;
}

- (void)setNewURLSessionConfiguration:(NSURLSessionConfiguration *)newURLSessionConfiguration
{
    CLY_LOG_I(@"%s URLSessionConfiguration is overridden, configurationProvided: [%@]", __FUNCTION__, (newURLSessionConfiguration != nil) ? @"YES" : @"NO");
    
    CountlyConnectionManager.sharedInstance.URLSessionConfiguration = newURLSessionConfiguration;
}

- (void)setNewAppKey:(NSString *)newAppKey
{
    CLY_LOG_I(@"%s newAppKey: [%@]", __FUNCTION__, newAppKey);
    
    if (!newAppKey.length)
    {
        CLY_LOG_E(@"%s omitting the call, the provided app key is nil or empty", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"e103"];
        return;
    }
    
    [self suspend];
    
    [CountlyPerformanceMonitoring.sharedInstance clearAllCustomTraces];
    
    CountlyConnectionManager.sharedInstance.appKey = newAppKey;
    
    [self resume];
}



#pragma mark - Queue Operations

- (void)recordMetrics:(NSDictionary<NSString *, NSString *> * _Nullable)metricsOverride
{
    CLY_LOG_I(@"%s overriding metrics, keys: [%@], count: [%lu]", __FUNCTION__, metricsOverride.allKeys, (unsigned long)metricsOverride.count);
    CLY_LOG_D(@"%s metrics override detail, metricsOverride: [%@]", __FUNCTION__, metricsOverride);
    [CountlyConnectionManager.sharedInstance recordMetrics:metricsOverride];
}

- (void)flushQueues
{
    CLY_LOG_I(@"%s flushing the event and the request queues", __FUNCTION__);
    
    [CountlyPersistency.sharedInstance flushEvents];
    [CountlyPersistency.sharedInstance flushQueue];
}

- (void)replaceAllAppKeysInQueueWithCurrentAppKey
{
    CLY_LOG_I(@"%s replacing all app keys in the request queue with the current app key", __FUNCTION__);
    
    [CountlyPersistency.sharedInstance replaceAllAppKeysInQueueWithCurrentAppKey];
}

- (void)removeDifferentAppKeysFromQueue
{
    CLY_LOG_I(@"%s removing the requests with a different app key from the queue", __FUNCTION__);
    
    [CountlyPersistency.sharedInstance removeDifferentAppKeysFromQueue];
}

- (void)addDirectRequest:(NSDictionary<NSString *, NSString *> * _Nullable)requestParameters
{
    CLY_LOG_I(@"%s adding a direct request, keys: [%@], count: [%lu]", __FUNCTION__, requestParameters.allKeys, (unsigned long)requestParameters.count);
    CLY_LOG_D(@"%s direct request parameter detail, requestParameters: [%@]", __FUNCTION__, requestParameters);
    
    [CountlyConnectionManager.sharedInstance addDirectRequest:requestParameters];
}

- (void)addCustomNetworkRequestHeaders:(NSDictionary<NSString *, NSString *> *_Nullable)customHeaderValues {
    // names only: a header value is often a credential, and log gathering can upload any line
    CLY_LOG_I(@"%s adding custom network request headers, keys: [%@], count: [%lu]", __FUNCTION__, customHeaderValues.allKeys, (unsigned long)customHeaderValues.count);

    // Ignore nil or empty dictionary
    if (customHeaderValues == nil || customHeaderValues.count == 0) {
        CLY_LOG_W(@"%s omitting the call, no custom network request header is provided", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w700"];
        return;
    }
    
    [CountlyConnectionManager.sharedInstance addCustomNetworkRequestHeaders:customHeaderValues];
}


#pragma mark - Sessions

- (void)beginSession
{
    CLY_LOG_I(@"%s a manual session begin is requested, automaticSessions: [%@]", __FUNCTION__, CountlyServerConfig.sharedInstance.automaticSessionTrackingEnabled ? @"YES" : @"NO");
    [CountlyHealthTracker.sharedInstance recordUsage:@"sessions" method:@"begin"];

    if (CountlyServerConfig.sharedInstance.automaticSessionTrackingEnabled)
    {
        CLY_LOG_W(@"%s omitting the session begin, automatic session tracking is active", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w740" forUsageArea:@"sessions"];
        return;
    }

    if ([self isSessionRunningForManualSessionBegin])
    {
        CLY_LOG_W(@"%s the session begin will be ignored, a session is already running", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w760" forUsageArea:@"sessions"];
        return;
    }

    [CountlyConnectionManager.sharedInstance beginSession];
}

- (void)updateSession
{
    CLY_LOG_I(@"%s a manual session update is requested, automaticSessions: [%@]", __FUNCTION__, CountlyServerConfig.sharedInstance.automaticSessionTrackingEnabled ? @"YES" : @"NO");
    [CountlyHealthTracker.sharedInstance recordUsage:@"sessions" method:@"update"];

    if (CountlyServerConfig.sharedInstance.automaticSessionTrackingEnabled)
    {
        CLY_LOG_W(@"%s omitting the session update, automatic session tracking is active", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w740" forUsageArea:@"sessions"];
        return;
    }

    if (CountlyServerConfig.sharedInstance.sessionTrackingEnabled && [self isSessionMissingForManualSessionCall])
    {
        CLY_LOG_W(@"%s the session update will be ignored, no session is running", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w760" forUsageArea:@"sessions"];
    }

    [CountlyConnectionManager.sharedInstance updateSession];
}

- (void)endSession
{
    CLY_LOG_I(@"%s a manual session end is requested, automaticSessions: [%@]", __FUNCTION__, CountlyServerConfig.sharedInstance.automaticSessionTrackingEnabled ? @"YES" : @"NO");
    [CountlyHealthTracker.sharedInstance recordUsage:@"sessions" method:@"end"];

    if (CountlyServerConfig.sharedInstance.automaticSessionTrackingEnabled)
    {
        CLY_LOG_W(@"%s omitting the session end, automatic session tracking is active", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w740" forUsageArea:@"sessions"];
        return;
    }

    if ([self isSessionMissingForManualSessionCall])
    {
        CLY_LOG_W(@"%s the session end will be ignored, no session is running", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w760" forUsageArea:@"sessions"];
    }

    [CountlyConnectionManager.sharedInstance sendEventsWithSaveIfNeeded];
    [CountlyConnectionManager.sharedInstance endSession];
    [CountlyHealthTracker.sharedInstance saveState];
}

/// Whether a manual session update or end finds no running session while the consent for sessions is given. The connection
/// manager ignores such a call at debug level, as the automatic session paths reach it as well, so the manual call logs the
/// warning that the health check counts. An update also needs session tracking allowed by the behavior settings, an end does
/// not, as a running session still ends without it. A stray end still moves the pending events and user details into requests.
- (BOOL)isSessionMissingForManualSessionCall
{
    return CountlyConsentManager.sharedInstance.consentForSessions &&
           !CountlyConnectionManager.sharedInstance.isSessionStarted;
}

/// Whether a manual session begin finds a session already running while sessions can otherwise be tracked, with consent given
/// and session tracking allowed by the behavior settings. Such a begin is out of order and ignored.
- (BOOL)isSessionRunningForManualSessionBegin
{
    return CountlyConsentManager.sharedInstance.consentForSessions &&
           CountlyServerConfig.sharedInstance.sessionTrackingEnabled &&
           CountlyConnectionManager.sharedInstance.isSessionStarted;
}

- (void)applyAutomaticSessionTracking
{
    if (!CountlyCommon.sharedInstance.hasStarted)
        return;

    CountlyConnectionManager* connectionManager = CountlyConnectionManager.sharedInstance;
    if (CountlyServerConfig.sharedInstance.automaticSessionTrackingEnabled)
    {
        if (isSuspended || connectionManager.isSessionStarted)
            return;

        CLY_LOG_D(@"%s automatic session tracking is on and no session is running, a session will be started", __FUNCTION__);
        [connectionManager beginSession];
    }
    else if (connectionManager.isSessionStarted && connectionManager.isSessionStartedAutomatically)
    {
        CLY_LOG_D(@"%s automatic session tracking is off, the session the SDK started automatically will be ended", __FUNCTION__);
        [connectionManager sendEventsWithSaveIfNeeded];
        [connectionManager endSession];
    }
}




#pragma mark - Device ID

- (NSString *)deviceID
{
    CLY_LOG_I(@"%s the device ID is requested", __FUNCTION__);
    
    return CountlyDeviceInfo.sharedInstance.deviceID.cly_URLEscaped;
}

- (CLYDeviceIDType)deviceIDType
{
    CLY_LOG_I(@"%s the device ID type is requested, isTemporary: [%@]", __FUNCTION__, CountlyDeviceInfo.sharedInstance.isDeviceIDTemporary ? @"YES" : @"NO");
    
    if (CountlyDeviceInfo.sharedInstance.isDeviceIDTemporary)
        return CLYDeviceIDTypeTemporary;
    
    if ([CountlyPersistency.sharedInstance retrieveIsCustomDeviceID])
        return CLYDeviceIDTypeCustom;

#if (TARGET_OS_IOS || TARGET_OS_VISION || TARGET_OS_TV )
    return CLYDeviceIDTypeIDFV;
#else
    return CLYDeviceIDTypeNSUUID;
#endif
}

- (void)setID:(NSString *)deviceID;
{
    CLY_LOG_I(@"%s changing the device ID, valueProvided: [%@]", __FUNCTION__, deviceID.length ? @"YES" : @"NO");

    if (deviceID == nil || !deviceID.length)
    {
        CLY_LOG_W(@"%s omitting the call, passing nil or an empty string as the device ID is not allowed", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w601"];
        return;
    }
    
    CLYDeviceIDType deviceIDType = [Countly.sharedInstance deviceIDType];
    if([deviceIDType isEqualToString:CLYDeviceIDTypeCustom])
    {
        [Countly.sharedInstance setIDInternal:deviceID onServer: NO];
    }
    else
    {
        [Countly.sharedInstance setIDInternal:deviceID onServer: YES];
    }
}

- (void)changeDeviceIDWithMerge:(NSString * _Nullable)deviceID {
    CLY_LOG_I(@"%s changing the device ID with a server side merge, valueProvided: [%@]", __FUNCTION__, deviceID.length ? @"YES" : @"NO");
    [self setIDInternal:deviceID onServer:YES];
}

- (void)changeDeviceIDWithoutMerge:(NSString * _Nullable)deviceID {
    CLY_LOG_I(@"%s changing the device ID without a server side merge, valueProvided: [%@]", __FUNCTION__, deviceID.length ? @"YES" : @"NO");
    [self setIDInternal:deviceID onServer:NO];
}

- (void)enableTemporaryDeviceIDMode
{
    CLY_LOG_I(@"%s switching to temporary device ID mode", __FUNCTION__);
    [Countly.sharedInstance setIDInternal:CLYTemporaryDeviceID onServer:NO];
}

- (void)setIDInternal:(NSString *)deviceID onServer:(BOOL)onServer
{
    // the value itself is logged only once a gather of the current user is closed, so it never reaches that user's logs
    CLY_LOG_D(@"%s applying the device ID change, valueProvided: [%@], onServer: [%@]", __FUNCTION__, deviceID.length ? @"YES" : @"NO", onServer ? @"YES" : @"NO");
    if (!CountlyCommon.sharedInstance.hasStarted)
    {
        CLY_LOG_W(@"%s omitting the device ID change, the SDK has not been started yet", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w101"];
        return;
    }

    if (!deviceID.length)
    {
        CLY_LOG_W(@"%s omitting the call, passing nil or an empty string as the device ID is not allowed", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w601"];
        return;
    }

    [self storeCustomDeviceIDState:deviceID];

    if ([deviceID isEqualToString:CountlyDeviceInfo.sharedInstance.deviceID])
    {
        CLY_LOG_D(@"%s omitting the call, the provided device ID is identical to the current one", __FUNCTION__);
        return;
    }

    if (CountlyDeviceInfo.sharedInstance.isDeviceIDTemporary)
    {
        CLY_LOG_I(@"%s leaving temporary device ID mode and switching back to normal mode", __FUNCTION__);
        CLY_LOG_D(@"%s device ID change detail, deviceID: [%@], onServer: [%@]", __FUNCTION__, deviceID, onServer ? @"YES" : @"NO");

        [CountlyDeviceInfo.sharedInstance initializeDeviceID:deviceID];
        
        [CountlyPersistency.sharedInstance replaceAllTemporaryDeviceIDsInQueueWithDeviceID:deviceID];

        [CountlyConnectionManager.sharedInstance proceedOnQueue];

        [CountlyServerConfig.sharedInstance fetchServerConfig:_startConfig];

#if (TARGET_OS_IOS || TARGET_OS_VISION)
        // a start that began in temporary device ID mode finishes only now, so "ecz" decides the content zone entry now
        if (CountlyServerConfig.sharedInstance.enterContentZone)
            [CountlyContentBuilderInternal.sharedInstance enterContentZone:@[]];
#endif

        [CountlyRemoteConfigInternal.sharedInstance downloadRemoteConfigAutomatically];

        [CountlyHealthTracker.sharedInstance sendHealthCheck];

        return;
    }

    if ([deviceID isEqualToString:CLYTemporaryDeviceID] && onServer)
    {
        CLY_LOG_W(@"%s 'CLYTemporaryDeviceID' cannot be set with the onServer option, onServer is overridden as NO", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w700"];
        onServer = NO;
    }

    if (onServer)
    {
        // a merge keeps the user, and the server moves a running gather to the new device ID with it
        CLY_LOG_D(@"%s device ID change detail, deviceID: [%@], onServer: [YES]", __FUNCTION__, deviceID);
        NSString* oldDeviceID = CountlyDeviceInfo.sharedInstance.deviceID;

        CountlyCommon.sharedInstance.deviceIDMergeCount++;
        [CountlyDeviceInfo.sharedInstance initializeDeviceID:deviceID];

        [CountlyConnectionManager.sharedInstance sendOldDeviceID:oldDeviceID];
    }
    else
    {
        [self suspend];

        // in the background the SDK is suspended already, so what was recorded since then is still waiting
        [CountlyConnectionManager.sharedInstance sendEventsWithSaveIfNeeded];

        [CountlyCommon.sharedInstance stopSdkLogGatheringForDeviceIDChange];
        CLY_LOG_D(@"%s device ID change detail, deviceID: [%@], onServer: [NO]", __FUNCTION__, deviceID);

        CountlyCommon.sharedInstance.deviceIDChangeWithoutMergeCount++;
        [CountlyDeviceInfo.sharedInstance initializeDeviceID:deviceID];

        [CountlyConsentManager.sharedInstance cancelConsentForAllFeaturesWithoutSendingConsentsRequest];

        [self resume];

        [CountlyPersistency.sharedInstance clearAllTimedEvents];
    }

    
    [CountlyRemoteConfigInternal.sharedInstance clearCachedRemoteConfig];
    
    if (![deviceID isEqualToString:CLYTemporaryDeviceID] )
    {
        [CountlyRemoteConfigInternal.sharedInstance downloadRemoteConfigAutomatically];
    }
}

- (void)storeCustomDeviceIDState:(NSString *)deviceID
{
    BOOL isCustomDeviceID = deviceID.length && ![deviceID isEqualToString:CLYTemporaryDeviceID];
    [CountlyPersistency.sharedInstance storeIsCustomDeviceID:isCustomDeviceID];
}

#pragma mark - Consents
- (void)giveConsentForFeature:(NSString *)featureName
{
    CLY_LOG_I(@"%s giving consent, featureName: [%@]", __FUNCTION__, featureName);

    if (!featureName.length)
    {
        CLY_LOG_W(@"%s omitting the call, the provided feature name is empty", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w402"];
        return;
    }

    [CountlyConsentManager.sharedInstance giveConsentForFeatures:@[featureName]];
}

- (void)giveConsentForFeatures:(NSArray *)features
{
    [CountlyConsentManager.sharedInstance giveConsentForFeatures:features];
}

- (void)giveAllConsents
{
    CLY_LOG_I(@"%s giving all consents", __FUNCTION__);
    [CountlyConsentManager.sharedInstance giveAllConsents];
}

- (void)cancelConsentForFeature:(NSString *)featureName
{
    CLY_LOG_I(@"%s cancelling consent, featureName: [%@]", __FUNCTION__, featureName);

    if (!featureName.length)
    {
        CLY_LOG_W(@"%s omitting the call, the feature name to cancel consent for is empty", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w402"];
        return;
    }

    [CountlyConsentManager.sharedInstance cancelConsentForFeatures:@[featureName]];
}

- (void)cancelConsentForFeatures:(NSArray *)features
{
    [CountlyConsentManager.sharedInstance cancelConsentForFeatures:features];
}

- (void)cancelConsentForAllFeatures
{
    CLY_LOG_I(@"%s cancelling consent for all features", __FUNCTION__);
    [CountlyConsentManager.sharedInstance cancelConsentForAllFeatures];
}



#pragma mark - Events
- (void)recordEvent:(NSString *)key
{
    [self recordEvent:key segmentation:nil count:1 sum:0 duration:0];
}

- (void)recordEvent:(NSString *)key count:(NSUInteger)count
{
    [self recordEvent:key segmentation:nil count:count sum:0 duration:0];
}

- (void)recordEvent:(NSString *)key sum:(double)sum
{
    [self recordEvent:key segmentation:nil count:1 sum:sum duration:0];
}

- (void)recordEvent:(NSString *)key duration:(NSTimeInterval)duration
{
    [self recordEvent:key segmentation:nil count:1 sum:0 duration:duration];
}

- (void)recordEvent:(NSString *)key count:(NSUInteger)count sum:(double)sum
{
    [self recordEvent:key segmentation:nil count:count sum:sum duration:0];
}

- (void)recordEvent:(NSString *)key segmentation:(NSDictionary *)segmentation
{
    [self recordEvent:key segmentation:segmentation count:1 sum:0 duration:0];
}

- (void)recordEvent:(NSString *)key segmentation:(NSDictionary *)segmentation count:(NSUInteger)count
{
    [self recordEvent:key segmentation:segmentation count:count sum:0 duration:0];
}

- (void)recordEvent:(NSString *)key segmentation:(NSDictionary *)segmentation count:(NSUInteger)count sum:(double)sum
{
    [self recordEvent:key segmentation:segmentation count:count sum:sum duration:0];
}

- (void)recordEvent:(NSString *)key segmentation:(NSDictionary *)segmentation count:(NSUInteger)count sum:(double)sum duration:(NSTimeInterval)duration
{
    [CountlyHealthTracker.sharedInstance recordUsage:@"events" method:@"record"];
    [self recordEventInternal:key segmentation:segmentation count:count sum:sum duration:duration];
}

/// Records an event the app asked for through recordEvent or endEvent. Kept apart from the public recordEvent, so the health check
/// counts an ended timed event as an endEvent call only.
- (void)recordEventInternal:(NSString *)key segmentation:(NSDictionary *)segmentation count:(NSUInteger)count sum:(double)sum duration:(NSTimeInterval)duration
{
    CLY_LOG_I(@"%s recording an event, key: [%@], segmentation keys: [%@], segmentation key count: [%lu], count: [%lu], sum: [%f], duration: [%f]", __FUNCTION__, key, segmentation.allKeys, (unsigned long)segmentation.count, (unsigned long)count, sum, duration);
    CLY_LOG_D(@"%s event segmentation detail, key: [%@], segmentation: [%@]", __FUNCTION__, key, [self loggableSegmentation:segmentation eventKey:key]);

    NSNumber* isReservedEvent = [self isReservedEvent:key];

    if (isReservedEvent)
    {
        if (!isReservedEvent.boolValue)
        {
            CLY_LOG_V(@"%s no consent given for the reserved event, it will not be recorded, key: [%@]", __FUNCTION__, key);
            return;
        }
        CLY_LOG_V(@"%s specific consent is given for the reserved event, it will be recorded, key: [%@]", __FUNCTION__, key);
    } else if (!CountlyConsentManager.sharedInstance.consentForEvents) {
        CLY_LOG_V(@"%s no consent given for events, the event will not be recorded, key: [%@]", __FUNCTION__, key);
        return;
    }
    
    if (!CountlyServerConfig.sharedInstance.customEventTrackingEnabled)
    {
        CLY_LOG_D(@"%s dropping the event, custom event tracking is disabled by the server config, key: [%@]", __FUNCTION__, key);
        return;
    }

    if (![CountlyServerConfig.sharedInstance shouldRecordEvent:key])
    {
        CLY_LOG_D(@"%s dropping the event, it is filtered out by the server config event filter, key: [%@]", __FUNCTION__, key);
        return;
    }
    
    // Apply global segmentation filter (sb/sw) and event-specific segmentation filter (esb/esw)
    NSDictionary* filtered = [CountlyServerConfig.sharedInstance filterSegmentation:segmentation eventKey:key];
    filtered = [filtered cly_truncated:@"Event segmentation"];
    segmentation = [filtered cly_limited:@"Event segmentation"];

    [self recordEvent:key segmentation:segmentation count:count sum:sum duration:duration ID:nil timestamp:CountlyCommon.sharedInstance.uniqueTimestamp];
}

/// The segmentation the behavior settings let through, empty for an event they drop, for log lines that log gathering may upload.
- (NSDictionary *)loggableSegmentation:(NSDictionary *)segmentation eventKey:(NSString *)key
{
    // the behavior settings filter custom events only, a reserved event is recorded with its segmentation as it is
    if ([self isReservedEvent:key])
        return segmentation;

    if (!CountlyServerConfig.sharedInstance.customEventTrackingEnabled || ![CountlyServerConfig.sharedInstance shouldRecordEvent:key])
        return @{};

    return [CountlyServerConfig.sharedInstance filterSegmentation:segmentation eventKey:key];
}

/// The user properties the behavior settings let through, for log lines that log gathering may upload.
- (NSDictionary *)loggableUserProperties:(NSDictionary *)properties
{
    NSMutableDictionary* loggable = NSMutableDictionary.new;
    [properties enumerateKeysAndObjectsUsingBlock:^(id key, id value, BOOL* stop) {
        if (![key isKindOfClass:NSString.class] || [CountlyServerConfig.sharedInstance shouldRecordUserProperty:key])
            loggable[key] = value;
    }];

    return loggable;
}

#pragma mark -

- (void)recordReservedEvent:(NSString *)key segmentation:(NSDictionary *)segmentation
{
    [self recordEvent:key segmentation:segmentation count:1 sum:0 duration:0 ID:nil timestamp:CountlyCommon.sharedInstance.uniqueTimestamp];
}

- (void)recordReservedEvent:(NSString *)key segmentation:(NSDictionary *)segmentation ID:(NSString *)ID
{
    [self recordEvent:key segmentation:segmentation count:1 sum:0 duration:0 ID:ID timestamp:CountlyCommon.sharedInstance.uniqueTimestamp];
}

- (void)recordReservedEvent:(NSString *)key segmentation:(NSDictionary *)segmentation count:(NSUInteger)count sum:(double)sum duration:(NSTimeInterval)duration ID:(NSString *)ID timestamp:(NSTimeInterval)timestamp
{
    [self recordEvent:key segmentation:segmentation count:count sum:sum duration:duration ID:ID timestamp:timestamp];
}

#pragma mark -

- (void)recordEvent:(NSString *)key segmentation:(NSDictionary *)segmentation count:(NSUInteger)count sum:(double)sum duration:(NSTimeInterval)duration ID:(NSString *)ID timestamp:(NSTimeInterval)timestamp
{
    [self recordEvent:key segmentation:segmentation count:count sum:sum duration:duration ID:ID timestamp:timestamp reserved:[self isReservedEvent:key] != nil];
}

/// @c reserved is passed by internal events that are not in @c isReservedEvent:, so an app recording the same key through
/// @c recordEvent is treated as it always was.
- (void)recordEvent:(NSString *)key segmentation:(NSDictionary *)segmentation count:(NSUInteger)count sum:(double)sum duration:(NSTimeInterval)duration ID:(NSString *)ID timestamp:(NSTimeInterval)timestamp reserved:(BOOL)reserved
{
    if (key.length == 0) {
        CLY_LOG_W(@"%s omitting the call, the event key is nil or empty", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w701" forUsageArea:@"events"];
        return;
    }

    NSString* keyAsGiven = key;

    if (count < 1)
    {
        CLY_LOG_W(@"%s the event count is below 1, the default count 1 is used, key: [%@]", __FUNCTION__, key);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w750" forUsageArea:@"events"];
    }

    if (duration < 0)
    {
        CLY_LOG_W(@"%s the event duration is negative, it is ignored, key: [%@], duration: [%f]", __FUNCTION__, key, duration);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w750" forUsageArea:@"events"];
        duration = 0;
    }

    CountlyEvent *event = CountlyEvent.new;
    event.ID = ID;
    if (!event.ID.length)
    {
        event.ID = CountlyCommon.sharedInstance.randomEventID;
    }

    if ([key isEqualToString:kCountlyReservedEventView])
    {
        event.PVID = CountlyViewTrackingInternal.sharedInstance.previousViewID ?: @"";
    }
    else
    {
        event.CVID = CountlyViewTrackingInternal.sharedInstance.currentViewID ?: @"";
    }

    BOOL isReservedEvent = reserved;

    NSMutableDictionary *filteredSegmentations = segmentation.cly_filterSupportedDataTypes;
    if(filteredSegmentations == nil)
        filteredSegmentations = NSMutableDictionary.new;

    event.count = MAX(count, 1);
    event.sum = sum;
    event.timestamp = timestamp;
    event.hourOfDay = CountlyCommon.sharedInstance.hourOfDay;
    event.dayOfWeek = CountlyCommon.sharedInstance.dayOfWeek;
    event.duration = duration;
    
    if (!isReservedEvent)
    {
        CLY_LOG_V(@"%s adding the event id and name properties, it is not a reserved event, key: [%@]", __FUNCTION__, key);
        key = [key cly_truncatedKey:@"Event key"];
        NSString* capturedPreviousID = nil;
        NSString* capturedPreviousName = nil;
#if __has_include(<os/lock.h>)
        os_unfair_lock_lock(&previousEventLock);
#endif
        capturedPreviousID = previousEventID;
        previousEventID = event.ID; // update chain
        if(CountlyViewTrackingInternal.sharedInstance.enablePreviousNameRecording) {
            capturedPreviousName = previousEventName;
            previousEventName = key;
        }
        event.PEID = capturedPreviousID ?: @"";
        if(CountlyViewTrackingInternal.sharedInstance.enablePreviousNameRecording) {
            filteredSegmentations[kCountlyPreviousEventName] = capturedPreviousName ?: @"";
            filteredSegmentations[kCountlyCurrentView] = CountlyViewTrackingInternal.sharedInstance.currentViewName ?: @"";
        }
        event.key = key;
        event.segmentation = [self processSegmentation:filteredSegmentations eventKey:key];
        [CountlyPersistency.sharedInstance recordEvent:event];
#if (TARGET_OS_IOS || TARGET_OS_VISION)
        [CountlyContentBuilderInternal.sharedInstance onContentTriggerWithKey:keyAsGiven viewName:nil viewEnd:NO properties:nil customEvent:YES];
#endif
#if __has_include(<os/lock.h>)
        os_unfair_lock_unlock(&previousEventLock);
#endif
    }
    else
    {
        event.key = key;
        event.segmentation = [self processSegmentation:filteredSegmentations eventKey:key];
        [CountlyPersistency.sharedInstance recordEvent:event];
#if (TARGET_OS_IOS || TARGET_OS_VISION)
        if ([key isEqualToString:kCountlyReservedEventView])
        {
            // the view name is matched as the app passed it, before the internal limits cut it
            NSString* viewName = [CountlyViewTrackingInternal.sharedInstance viewNameAsGivenForViewID:event.ID] ?: event.segmentation[kCountlyVTKeyName];
            if ([viewName isKindOfClass:NSString.class])
                [CountlyContentBuilderInternal.sharedInstance onContentTriggerWithKey:key viewName:viewName viewEnd:event.segmentation[kCountlyVTKeyVisit] == nil properties:nil customEvent:NO];
        }
        else
        {
            [CountlyContentBuilderInternal.sharedInstance onContentTriggerWithKey:key viewName:nil viewEnd:NO properties:nil customEvent:NO];
        }
#endif
    }
}

- (NSDictionary *)processSegmentation:(NSMutableDictionary *)segmentation eventKey:(NSString *)eventKey {
    BOOL isViewEvent = [eventKey isEqualToString:kCountlyReservedEventView];
    
    // Add previous view name if enabled and the event is a view event
    if (isViewEvent && CountlyViewTrackingInternal.sharedInstance.enablePreviousNameRecording) {
        segmentation[kCountlyPreviousView] = CountlyViewTrackingInternal.sharedInstance.previousViewName ?: @"";
    }
    
    // Add visibility tracking information if enabled
    if (CountlyCommon.sharedInstance.enableVisibiltyTracking) {
        BOOL isViewStart = [segmentation[kCountlyVTKeyVisit] isEqual:@1];
        
        // Add visibility if it's not a view event or it's a view start event
        if (!isViewEvent || isViewStart) {
            segmentation[kCountlyVisibility] = @([self isAppInForeground] ? 1 : 0);
        }
    }
    
    // Return segmentation dictionary if not empty, otherwise return nil
    return segmentation.count > 0 ? segmentation : nil;
}

- (BOOL)isAppInForeground {
    // anything but the background counts as visible, as on Android: an inactive app, under a system alert or in the app
    // switcher, is still on screen. macOS has no background state, and the SDK treats a resigned app as one there
#if TARGET_OS_IOS || TARGET_OS_TV || TARGET_OS_VISION
    UIApplicationState state = [UIApplication sharedApplication].applicationState;
    return state != UIApplicationStateBackground;
#elif TARGET_OS_OSX
    NSApplication *app = [NSApplication sharedApplication];
    return app.isActive;
#elif TARGET_OS_WATCH
    WKExtension *extension = [WKExtension sharedExtension];
    return extension.applicationState != WKApplicationStateBackground;
#else
    return NO;
#endif
}

/// This checks that given key requires any extra consent
- (NSNumber *)isReservedEvent:(NSString *)key
{
    NSDictionary <NSString *, NSNumber *>* reservedEvents =
    @{
        kCountlyReservedEventOrientation: @(CountlyConsentManager.sharedInstance.consentForUserDetails),
        kCountlyReservedEventStarRating: @(CountlyConsentManager.sharedInstance.consentForFeedback),
        kCountlyReservedEventSurvey: @(CountlyConsentManager.sharedInstance.consentForFeedback),
        kCountlyReservedEventNPS: @(CountlyConsentManager.sharedInstance.consentForFeedback),
        kCountlyReservedEventPushAction: @(CountlyConsentManager.sharedInstance.consentForPushNotifications),
        kCountlyReservedEventView: @(CountlyConsentManager.sharedInstance.consentForViewTracking),
    };

    NSNumber* aReservedEvent = reservedEvents[key];
    return aReservedEvent;
}

#pragma mark -

- (void)startEvent:(NSString *)key
{
    CLY_LOG_I(@"%s starting a timed event, key: [%@]", __FUNCTION__, key);
    [CountlyHealthTracker.sharedInstance recordUsage:@"events" method:@"start"];

    if (!CountlyConsentManager.sharedInstance.consentForEvents)
    {
        CLY_LOG_V(@"%s no consent given for events, the timed event will not be started, key: [%@]", __FUNCTION__, key);
        return;
    }

    CountlyEvent *event = CountlyEvent.new;
    event.key = key;
    event.timestamp = CountlyCommon.sharedInstance.uniqueTimestamp;
    event.monotonicStartTime = CountlyCommon.sharedInstance.monotonicTime;

    [CountlyPersistency.sharedInstance recordTimedEvent:event];
}

- (void)endEvent:(NSString *)key
{
    [self endEvent:key segmentation:nil count:1 sum:0];
}

- (void)endEvent:(NSString *)key segmentation:(NSDictionary *)segmentation count:(NSUInteger)count sum:(double)sum
{
    CLY_LOG_I(@"%s ending a timed event, key: [%@], segmentation keys: [%@], segmentation key count: [%lu], count: [%lu], sum: [%f]", __FUNCTION__, key, segmentation.allKeys, (unsigned long)segmentation.count, (unsigned long)count, sum);
    CLY_LOG_D(@"%s timed event end segmentation detail, key: [%@], segmentation: [%@]", __FUNCTION__, key, [self loggableSegmentation:segmentation eventKey:key]);
    [CountlyHealthTracker.sharedInstance recordUsage:@"events" method:@"end"];

    if (!CountlyConsentManager.sharedInstance.consentForEvents)
    {
        CLY_LOG_V(@"%s no consent given for events, the timed event will not be ended, key: [%@]", __FUNCTION__, key);
        return;
    }

    CountlyEvent *event = [CountlyPersistency.sharedInstance timedEventForKey:key];

    if (!event)
    {
        CLY_LOG_W(@"%s omitting the call, the timed event was not started or was already ended, key: [%@]", __FUNCTION__, key);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w720"];
        return;
    }

    NSTimeInterval duration = CountlyCommon.sharedInstance.monotonicTime - event.monotonicStartTime;
    [self recordEventInternal:key segmentation:segmentation count:count sum:sum duration:duration];
}

- (void)cancelEvent:(NSString *)key
{
    CLY_LOG_I(@"%s cancelling a timed event, key: [%@]", __FUNCTION__, key);
    [CountlyHealthTracker.sharedInstance recordUsage:@"events" method:@"cancel"];

    if (!CountlyConsentManager.sharedInstance.consentForEvents)
    {
        CLY_LOG_V(@"%s no consent given for events, the timed event will not be cancelled, key: [%@]", __FUNCTION__, key);
        return;
    }

    CountlyEvent *event = [CountlyPersistency.sharedInstance timedEventForKey:key];

    if (!event)
    {
        CLY_LOG_W(@"%s nothing to cancel, no timed event is running for the key, key: [%@]", __FUNCTION__, key);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w721"];
        return;
    }

    CLY_LOG_D(@"%s the timed event is cancelled, key: [%@]", __FUNCTION__, key);
}


#pragma mark - Push Notifications
#if (TARGET_OS_IOS || TARGET_OS_VISION || TARGET_OS_OSX )
#ifndef COUNTLY_EXCLUDE_PUSHNOTIFICATIONS

- (void)askForNotificationPermission
{
    [CountlyPushNotifications.sharedInstance askForNotificationPermissionWithOptions:0 completionHandler:nil];
}

- (void)askForNotificationPermissionWithOptions:(UNAuthorizationOptions)options completionHandler:(void (^)(BOOL granted, NSError * error))completionHandler;
{
    [CountlyPushNotifications.sharedInstance askForNotificationPermissionWithOptions:options completionHandler:completionHandler];
}

- (void)recordActionForNotification:(NSDictionary *)userInfo clickedButtonIndex:(NSInteger)buttonIndex;
{
    CLY_LOG_I(@"%s recording a notification action, buttonIndex: [%ld], payloadProvided: [%@], payloadKeyCount: [%lu]", __FUNCTION__, (long)buttonIndex, userInfo ? @"YES" : @"NO", (unsigned long)userInfo.count);
    CLY_LOG_D(@"%s notification action payload detail, buttonIndex: [%ld], userInfo: [%@]", __FUNCTION__, (long)buttonIndex, userInfo);
    [CountlyPushNotifications.sharedInstance recordActionForNotification:userInfo clickedButtonIndex:buttonIndex];
}

- (void)recordPushNotificationToken
{
    CLY_LOG_I(@"%s sending the push notification token", __FUNCTION__);
    [CountlyPushNotifications.sharedInstance sendToken];
}

- (void)clearPushNotificationToken
{
    CLY_LOG_I(@"%s clearing the push notification token", __FUNCTION__);
    [CountlyPushNotifications.sharedInstance clearToken];
}
#endif
#endif



#pragma mark - Location

- (void)recordLocation:(CLLocationCoordinate2D)location city:(NSString * _Nullable)city ISOCountryCode:(NSString * _Nullable)ISOCountryCode IP:(NSString * _Nullable)IP
{
    // log gathering can upload any line, so the values are not quoted once the server turned location tracking off
    if (CountlyServerConfig.sharedInstance.locationTrackingEnabled)
        CLY_LOG_D(@"%s location detail, latitude: [%f], longitude: [%f], city: [%@], ISOCountryCode: [%@], IP: [%@]", __FUNCTION__, location.latitude, location.longitude, city, ISOCountryCode, IP);
    [CountlyLocationManager.sharedInstance recordLocation:location city:city ISOCountryCode:ISOCountryCode IP:IP];
}

- (void)disableLocationInfo
{
    [CountlyLocationManager.sharedInstance disableLocationInfo];
}



#pragma mark - Crash Reporting

- (void)recordException:(NSException *)exception
{
    CLY_LOG_D(@"%s exception detail, exception: [%@]", __FUNCTION__, exception);
    [CountlyHealthTracker.sharedInstance recordUsage:@"crashes" method:@"record"];
    [CountlyCrashReporter.sharedInstance recordException:exception isFatal:NO stackTrace:nil segmentation:nil];
}

- (void)recordException:(NSException *)exception isFatal:(BOOL)isFatal
{
    CLY_LOG_D(@"%s exception detail with fatality, exception: [%@], isFatal: [%@]", __FUNCTION__, exception, isFatal ? @"YES" : @"NO");
    [CountlyHealthTracker.sharedInstance recordUsage:@"crashes" method:@"record"];
    [CountlyCrashReporter.sharedInstance recordException:exception isFatal:isFatal stackTrace:nil segmentation:nil];
}

- (void)recordException:(NSException *)exception isFatal:(BOOL)isFatal stackTrace:(NSArray *)stackTrace segmentation:(NSDictionary *)segmentation
{
    CLY_LOG_D(@"%s exception detail with stack trace and segmentation, exception: [%@], isFatal: [%@], stackTrace: [%@], segmentation: [%@]", __FUNCTION__, exception, isFatal ? @"YES" : @"NO", stackTrace, segmentation);
    [CountlyHealthTracker.sharedInstance recordUsage:@"crashes" method:@"record"];
    [CountlyCrashReporter.sharedInstance recordException:exception isFatal:isFatal stackTrace:stackTrace segmentation:segmentation];
}

- (void)recordError:(NSString *)errorName stackTrace:(NSArray * _Nullable)stackTrace
{
    CLY_LOG_D(@"%s error detail with stack trace, errorName: [%@], stackTrace: [%@]", __FUNCTION__, errorName, stackTrace);
    [CountlyHealthTracker.sharedInstance recordUsage:@"crashes" method:@"record"];
    [CountlyCrashReporter.sharedInstance recordError:errorName isFatal:NO stackTrace:stackTrace segmentation:nil];
}

- (void)recordError:(NSString *)errorName isFatal:(BOOL)isFatal stackTrace:(NSArray * _Nullable)stackTrace segmentation:(NSDictionary *)segmentation
{
    CLY_LOG_D(@"%s error detail with stack trace and segmentation, errorName: [%@], isFatal: [%@], stackTrace: [%@], segmentation: [%@]", __FUNCTION__, errorName, isFatal ? @"YES" : @"NO", stackTrace, segmentation);
    [CountlyHealthTracker.sharedInstance recordUsage:@"crashes" method:@"record"];
    [CountlyCrashReporter.sharedInstance recordError:errorName isFatal:isFatal stackTrace:stackTrace segmentation:segmentation];
}

- (void)recordCrashLog:(NSString *)log
{
    CLY_LOG_I(@"%s recording a crash breadcrumb, length: [%lu]", __FUNCTION__, (unsigned long)log.length);
    CLY_LOG_D(@"%s crash breadcrumb detail, log: [%@]", __FUNCTION__, log);
    [CountlyHealthTracker.sharedInstance recordUsage:@"crashes" method:@"log"];
    [CountlyCrashReporter.sharedInstance log:log];
}

- (void)clearCrashLogs
{
    CLY_LOG_I(@"%s clearing the recorded crash breadcrumbs", __FUNCTION__);
    [CountlyHealthTracker.sharedInstance recordUsage:@"crashes" method:@"clear"];
    [CountlyCrashReporter.sharedInstance clearCrashLogs];
}

- (void)crashLog:(NSString *)format, ...
{
    CLY_LOG_W(@"%s this method does nothing, use 'recordCrashLog:' to record a crash breadcrumb", __FUNCTION__);
}
#pragma mark - Star Rating
#if (TARGET_OS_IOS || TARGET_OS_VISION)

- (void)askForStarRating:(void(^)(NSInteger rating))completion
{
    [CountlyFeedbacksInternal.sharedInstance showDialog:completion];
}

- (void)presentRatingWidgetWithID:(NSString *)widgetID completionHandler:(void (^)(NSError * error))completionHandler
{
    [self presentRatingWidgetWithID:widgetID closeButtonText:nil completionHandler:completionHandler];
}

- (void)presentRatingWidgetWithID:(NSString *)widgetID closeButtonText:(NSString * _Nullable)closeButtonText  completionHandler:(void (^)(NSError * __nullable error))completionHandler
{
    [CountlyFeedbacksInternal.sharedInstance presentRatingWidgetWithID:widgetID closeButtonText:closeButtonText completionHandler:completionHandler];
}

- (void)recordRatingWidgetWithID:(NSString *)widgetID rating:(NSInteger)rating email:(NSString * _Nullable)email comment:(NSString * _Nullable)comment userCanBeContacted:(BOOL)userCanBeContacted
{
    CLY_LOG_D(@"%s rating widget answer detail, widgetID: [%@], rating: [%ld], email: [%@], comment: [%@], userCanBeContacted: [%@]", __FUNCTION__, widgetID, (long)rating, email, comment, userCanBeContacted ? @"YES" : @"NO");
    [CountlyFeedbacksInternal.sharedInstance recordRatingWidgetWithID:widgetID rating:rating email:email comment:comment userCanBeContacted:userCanBeContacted];
}
#endif
#pragma mark - Attribution

- (void)recordDirectAttributionWithCampaignType:(NSString *)campaignType andCampaignData:(NSString *)campaignData
{
    CLY_LOG_I(@"%s recording direct attribution, campaignType: [%@], campaignDataLength: [%lu]", __FUNCTION__, campaignType, (unsigned long)campaignData.length);
    CLY_LOG_D(@"%s direct attribution campaign data detail, campaignType: [%@], campaignData: [%@]", __FUNCTION__, campaignType, campaignData);

    if (!CountlyConsentManager.sharedInstance.consentForAttribution)
    {
        CLY_LOG_V(@"%s no consent given for attribution, the direct attribution will not be recorded", __FUNCTION__);
        return;
    }

    if (!campaignType.length)
    {
        CLY_LOG_W(@"%s omitting the call, campaignType must be a non zero length string, campaignType: [%@]", __FUNCTION__, campaignType);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w700"];
        return;
    }

    if (!campaignData.length)
    {
        CLY_LOG_W(@"%s omitting the call, campaignData must be a non zero length string, campaignType: [%@]", __FUNCTION__, campaignType);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w700"];
        return;
    }

    if ([campaignType isEqualToString:@"_special_test"])
    {
        [CountlyConnectionManager.sharedInstance sendAttributionData:campaignData];
        return;
    }

    if (![campaignType isEqualToString:@"countly"])
    {
        CLY_LOG_W(@"%s omitting the call, direct attribution is only supported for the 'countly' campaign type, campaignType: [%@]", __FUNCTION__, campaignType);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w700"];
        return;
    }

    NSError* error = nil;
    NSDictionary* campaignDataDictionary = [NSJSONSerialization JSONObjectWithData:[campaignData cly_dataUTF8] options:0 error:&error];
    if (error)
    {
        CLY_LOG_W(@"%s omitting the call, the campaign data is not valid JSON, error: [%@]", __FUNCTION__, error.localizedDescription);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w700"];
        return;
    }

    NSString* campaignID = campaignDataDictionary[@"cid"];
    if (!campaignID.length)
    {
        CLY_LOG_W(@"%s omitting the call, the campaign ID in the campaign data is missing or empty", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w700"];
        return;
    }

    NSString* campaignUserID = campaignDataDictionary[@"cuid"];
    if (!campaignUserID.length)
    {
        CLY_LOG_D(@"%s the campaign user ID in the campaign data is missing or empty, it will be ignored", __FUNCTION__);
    }

    [CountlyConnectionManager.sharedInstance sendDirectAttributionWithCampaignID:campaignID andCampaignUserID:campaignUserID];
}

- (void)recordAdRevenue:(double)amount
{
    [self recordAdRevenue:amount network:nil placement:nil format:nil currency:nil precision:nil];
}

- (void)recordAdRevenue:(double)amount network:(NSString *)network placement:(NSString *)placement format:(NSString *)format currency:(NSString *)currency precision:(NSString *)precision
{
    CLY_LOG_I(@"%s recording ad revenue, amount: [%f], network: [%@], placement: [%@], format: [%@], currency: [%@], precision: [%@]", __FUNCTION__, amount, network, placement, format, currency, precision);

    if (!CountlyConsentManager.sharedInstance.consentForEvents)
    {
        CLY_LOG_V(@"%s no consent given for events, the ad revenue will not be recorded", __FUNCTION__);
        return;
    }

    if (isnan(amount) || isinf(amount) || amount < 0)
    {
        CLY_LOG_W(@"%s the ad revenue amount is negative, not a number or infinite, it will not be recorded, amount: [%f]", __FUNCTION__, amount);
        return;
    }

    NSMutableDictionary* segmentation = NSMutableDictionary.new;
    void (^add)(NSString*, NSString*) = ^(NSString* key, NSString* value)
    {
        if ([value isKindOfClass:NSString.class] && value.length)
            segmentation[key] = value;
    };
    add(kCountlyAdRevenueKeyNetwork, network);
    add(kCountlyAdRevenueKeyPlacement, placement);
    add(kCountlyAdRevenueKeyFormat, format);
    add(kCountlyAdRevenueKeyCurrency, currency);
    add(kCountlyAdRevenueKeyPrecision, precision);

    // an internal event: the behavior settings filter only the app's own events, and it does not join the previous event chain
    [self recordEvent:kCountlyReservedEventAdRevenue segmentation:segmentation count:1 sum:amount duration:0 ID:nil timestamp:CountlyCommon.sharedInstance.uniqueTimestamp reserved:YES];
}

- (void)recordDeepLink:(NSURL *)url
{
    CLY_LOG_I(@"%s recording deep link, url: [%@]", __FUNCTION__, url);

    if (![url isKindOfClass:NSURL.class] || !url.absoluteString.length)
    {
        CLY_LOG_E(@"%s omitting the call, url must be a non empty NSURL, url: [%@]", __FUNCTION__, url);
        return;
    }

    if (!CountlyCommon.sharedInstance.hasStarted)
    {
        CLY_LOG_W(@"%s the SDK is not started yet, the deep link will be recorded when it starts", __FUNCTION__);
        @synchronized (self)
        {
            if (!_pendingDeepLinks)
                _pendingDeepLinks = NSMutableArray.new;
            [_pendingDeepLinks addObject:url];
        }
        return;
    }

    if (CountlyConsentManager.sharedInstance.consentForAttribution)
    {
        [CountlyConnectionManager.sharedInstance sendAttributionSignalWithType:@"deeplink" value:url.absoluteString];
    }
    else
    {
        // held in memory only, and sent if the consent is given before the SDK is halted or the app ends,
        // as the server stores nothing that reaches it before the consent
        CLY_LOG_V(@"%s no consent given for attribution, the deep link is held until the consent is given", __FUNCTION__);
        @synchronized (self)
        {
            if (!_deepLinksAwaitingConsent)
                _deepLinksAwaitingConsent = NSMutableArray.new;
            [_deepLinksAwaitingConsent addObject:url];
            if (_deepLinksAwaitingConsent.count > kCountlyMaxDeepLinksAwaitingConsent)
                [_deepLinksAwaitingConsent removeObjectAtIndex:0];
        }
    }

    CLYDeepLinkCallback callback = _startConfig.deepLinkCallback;
    if (!callback)
        return;

    NSString* deepLinkPath = [Countly deepLinkPathForURL:url];
    CLY_LOG_D(@"%s calling the deep link callback, deepLinkPath: [%@]", __FUNCTION__, deepLinkPath);
    if (NSThread.isMainThread)
    {
        callback(deepLinkPath, url);
    }
    else
    {
        dispatch_async(dispatch_get_main_queue(), ^{ callback(deepLinkPath, url); });
    }
}

- (void)sendDeepLinksAwaitingConsent
{
    if (!CountlyConsentManager.sharedInstance.consentForAttribution)
        return;

    NSArray<NSURL *>* links = nil;
    @synchronized (self)
    {
        links = _deepLinksAwaitingConsent.copy;
        _deepLinksAwaitingConsent = nil;
    }

    for (NSURL* url in links)
    {
        CLY_LOG_D(@"%s sending a deep link recorded before the attribution consent, url: [%@]", __FUNCTION__, url);
        [CountlyConnectionManager.sharedInstance sendAttributionSignalWithType:@"deeplink" value:url.absoluteString];
    }
}

+ (NSString *)deepLinkPathForURL:(NSURL *)url
{
    NSURLComponents* components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    if (!components)
        return nil;

    NSString* dl = nil;
    for (NSURLQueryItem* item in components.queryItems)
    {
        if ([item.name isEqualToString:@"dl"] && item.value.length)
        {
            dl = item.value;
            break;
        }
    }

    // A Countly smart link, as the server reads it: /at/<code>[/<path>] or /at/<app id>/<code>[/<path>].
    // The path stays percent encoded, as the server's redirect passes it on as 'dl', so an encoded "/" inside a
    // segment is not split into two; empty segments are dropped, as the server drops them
    NSMutableArray<NSString *>* segments = NSMutableArray.new;
    for (NSString* segment in [components.percentEncodedPath componentsSeparatedByString:@"/"])
    {
        if (segment.length)
            [segments addObject:segment];
    }

    NSUInteger atIndex = [segments indexOfObject:@"at"];
    if (atIndex == NSNotFound || atIndex + 1 >= segments.count)
        return dl;

    NSUInteger codeIndex = atIndex + 1;
    NSRegularExpression* appIDRegex = [NSRegularExpression regularExpressionWithPattern:@"^[a-f0-9]{24}$" options:0 error:nil];
    NSString* first = segments[codeIndex];
    if (codeIndex + 1 < segments.count && [appIDRegex numberOfMatchesInString:first options:0 range:NSMakeRange(0, first.length)])
        codeIndex++;

    NSString* code = segments[codeIndex];
    NSRegularExpression* codeRegex = [NSRegularExpression regularExpressionWithPattern:@"^[A-Za-z0-9_-]{1,128}$" options:0 error:nil];
    if (![codeRegex numberOfMatchesInString:code options:0 range:NSMakeRange(0, code.length)])
        return dl;

    NSArray<NSString *>* pathSegments = [segments subarrayWithRange:NSMakeRange(codeIndex + 1, segments.count - codeIndex - 1)];
    if (!pathSegments.count)
        return dl;

    return [@"/" stringByAppendingString:[pathSegments componentsJoinedByString:@"/"]];
}

+ (void)setAppleAdsTokenProvider:(CLYAppleAdsTokenProvider)provider
{
    s_appleAdsTokenProvider = [provider copy];
}

+ (NSString *)appleAdsAttributionToken:(NSError **)error
{
#if TARGET_OS_IOS
    // Looked up at runtime so apps do not have to link AdServices (iOS 14.3+)
    if (@available(iOS 14.3, *))
    {
        Class attributionClass = NSClassFromString(@"AAAttribution");
        if (!attributionClass)
        {
            dlopen("/System/Library/Frameworks/AdServices.framework/AdServices", RTLD_LAZY);
            attributionClass = NSClassFromString(@"AAAttribution");
        }

        SEL selector = NSSelectorFromString(@"attributionTokenWithError:");
        if (attributionClass && [attributionClass respondsToSelector:selector])
        {
            NSString* (*attributionToken)(id, SEL, NSError**) = (NSString* (*)(id, SEL, NSError**))objc_msgSend;
            return attributionToken(attributionClass, selector, error);
        }
    }
#endif
    return nil;
}

- (void)sendAppleAdsAttributionIfNeeded
{
#if TARGET_OS_IOS
    if (!CountlyCommon.sharedInstance.hasStarted || !_startConfig || _startConfig.disableAppleAdsAttribution)
        return;

    if (!CountlyConsentManager.sharedInstance.consentForAttribution)
    {
        CLY_LOG_V(@"%s no consent given for attribution, the Apple Ads attribution token will not be sent", __FUNCTION__);
        return;
    }

    if (CountlyPersistency.sharedInstance.retrieveAppleAdsAttributionSent)
    {
        CLY_LOG_V(@"%s the Apple Ads attribution token was sent before", __FUNCTION__);
        return;
    }

    @synchronized (self)
    {
        if (_isFetchingAppleAdsToken)
            return;
        _isFetchingAppleAdsToken = YES;
    }

    // taken now, so a lookup still running after a restart reads the provider of the start that began it
    CLYAppleAdsTokenProvider provider = s_appleAdsTokenProvider;

    // Apple advises against reading the token on the main thread
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError* error = nil;
        NSString* token = provider ? provider(&error) : [Countly appleAdsAttributionToken:&error];

        // queued on the main thread, where start and halt run, so a halt cannot reset the queue under it
        dispatch_async(dispatch_get_main_queue(), ^{
            @synchronized (self)
            {
                self->_isFetchingAppleAdsToken = NO;
            }

            if (!token.length)
            {
                CLY_LOG_D(@"%s the Apple Ads attribution token is not available, it will be read again on the next start, error: [%@]", __FUNCTION__, error);
                return;
            }

            // the SDK may have been halted or the consent cancelled while the token was read
            if (self != s_sharedCountly || !CountlyCommon.sharedInstance.hasStarted || !CountlyCommon.sharedInstance.hasFinishedInit || !CountlyConsentManager.sharedInstance.consentForAttribution || CountlyPersistency.sharedInstance.retrieveAppleAdsAttributionSent)
            {
                CLY_LOG_D(@"%s the Apple Ads attribution token is dropped, reason: the SDK was halted, the consent was cancelled or the token was sent already", __FUNCTION__);
                return;
            }

            // marked as sent only once it is queued, so a refused request is read and sent again on the next start
            if (![CountlyConnectionManager.sharedInstance sendAttributionSignalWithType:@"apple_ads" value:token])
            {
                CLY_LOG_D(@"%s the Apple Ads attribution token was not queued, it will be read again on the next start", __FUNCTION__);
                return;
            }

            // the queue lives in memory until it is saved, so it is saved before the flag: if the app is killed
            // before the request goes out, the request is still there on the next launch instead of being lost
            [CountlyPersistency.sharedInstance saveToFileSync];
            [CountlyPersistency.sharedInstance storeAppleAdsAttributionSent:YES];
        });
    });
#endif
}

- (void)recordIndirectAttribution:(NSDictionary<NSString *, NSString *> *)attribution
{
    CLY_LOG_I(@"%s recording indirect attribution, keys: [%@], count: [%lu]", __FUNCTION__, attribution.allKeys, (unsigned long)attribution.count);
    CLY_LOG_D(@"%s indirect attribution parameter detail, attribution: [%@]", __FUNCTION__, attribution);

    if (!CountlyConsentManager.sharedInstance.consentForAttribution)
    {
        CLY_LOG_V(@"%s no consent given for attribution, the indirect attribution will not be recorded", __FUNCTION__);
        return;
    }

    NSMutableDictionary* filtered = attribution.mutableCopy;
    [attribution enumerateKeysAndObjectsUsingBlock:^(NSString * key, NSString * value, BOOL * stop)
    {
        if (!value.length)
            [filtered removeObjectForKey:key];
    }];

    NSDictionary* truncated = [filtered cly_truncated:@"Indirect attribution"];
    NSDictionary* limited = [truncated cly_limited:@"Indirect attribution"];

    [CountlyConnectionManager.sharedInstance sendIndirectAttribution:limited];
}

#pragma mark - Performance Monitoring

- (void)recordNetworkTrace:(NSString *)traceName requestPayloadSize:(NSInteger)requestPayloadSize responsePayloadSize:(NSInteger)responsePayloadSize responseStatusCode:(NSInteger)responseStatusCode startTime:(long long)startTime endTime:(long long)endTime
{
    [CountlyPerformanceMonitoring.sharedInstance recordNetworkTrace:traceName requestPayloadSize:requestPayloadSize responsePayloadSize:responsePayloadSize responseStatusCode:responseStatusCode startTime:startTime endTime:endTime];
}

- (void)startCustomTrace:(NSString *)traceName
{
    [CountlyPerformanceMonitoring.sharedInstance startCustomTrace:traceName];
}

- (void)endCustomTrace:(NSString *)traceName metrics:(NSDictionary * _Nullable)metrics
{
    [CountlyPerformanceMonitoring.sharedInstance endCustomTrace:traceName metrics:metrics];
}

- (void)cancelCustomTrace:(NSString *)traceName
{
    [CountlyPerformanceMonitoring.sharedInstance cancelCustomTrace:traceName];
}

- (void)clearAllCustomTraces
{
    CLY_LOG_I(@"%s clearing all custom traces", __FUNCTION__);
    [CountlyPerformanceMonitoring.sharedInstance clearAllCustomTraces];
}

- (void)appLoadingFinished
{
    CLY_LOG_I(@"%s app loading finished, recording the app start duration trace", __FUNCTION__);

    long long appLoadEndTime = floor(NSDate.date.timeIntervalSince1970 * 1000);

    [CountlyPerformanceMonitoring.sharedInstance recordAppStartDurationTraceWithStartTime:appLoadStartTime endTime:appLoadEndTime];
}

- (void)halt
{
    [self halt:true];
}

- (void)halt:(BOOL) clearStorage
{
    CLY_LOG_I(@"%s halting the SDK, clearStorage: [%@]", __FUNCTION__, clearStorage ? @"YES" : @"NO");

    // before any singleton goes: a log batch delivery or a connection test report landing in the middle of the
    // resets below would queue a request through a recreated connection manager that has no app key yet
    CountlyCommon.sharedInstance.hasFinishedInit = NO;
    [CountlyConnectionTest.sharedInstance resetInstance];

    // Reset view tracking BEFORE halt: sharedInstance returns nil once hasStarted is false.
    // Dropping its singleton clears the recorded views and the one-way configuration flags,
    // which stopAllViews cannot do because it is gated on view tracking consent.
    [CountlyViewTrackingInternal.sharedInstance resetInstance];

    // Reset health tracker state
    [CountlyHealthTracker.sharedInstance resetInstance];

    // Clear crash logs (safe, it only clears the array or deletes the file) and put back the crash handlers Countly replaced
    if (CountlyCrashReporter.sharedInstance)
    {
        [CountlyCrashReporter.sharedInstance clearCrashLogs];
        [CountlyCrashReporter.sharedInstance resetInstance];
    }

    // Clear custom performance monitoring traces (safe operation - just clears dictionary)
    if (CountlyPerformanceMonitoring.sharedInstance)
    {
        [CountlyPerformanceMonitoring.sharedInstance clearAllCustomTraces];
    }

    [CountlyConsentManager.sharedInstance resetInstance];
    [CountlyLocationManager.sharedInstance resetInstance];
    [CountlyPersistency.sharedInstance resetInstance:clearStorage];
    [CountlyDeviceInfo.sharedInstance resetInstance];
    [CountlyConnectionManager.sharedInstance resetInstance];
    [CountlyServerConfig.sharedInstance resetInstance];
#if (TARGET_OS_IOS || TARGET_OS_VISION)
    [CountlyContentBuilderInternal.sharedInstance resetInstance];
#endif
    [CountlyUserDetails.sharedInstance clearUserDetails];
    [self resetInstance];
    // last before CountlyCommon, so nothing recreates it from the storage that is about to be cleared
    [CountlyRemoteConfigInternal.sharedInstance resetInstance];
    [CountlyCommon.sharedInstance resetInstance];

    if(clearStorage)
    {
        [CountlyPersistency removeStoredUserDefaults];
    }
}

- (void)attemptToSendStoredRequests
{
    CLY_LOG_I(@"%s attempting to send the stored requests", __FUNCTION__);
    [CountlyConnectionManager.sharedInstance attemptToSendStoredRequests];
}

#pragma mark - Interfaces
#if (TARGET_OS_IOS || TARGET_OS_VISION)
- (CountlyContentBuilder *) content
{
    return CountlyContentBuilder.sharedInstance;
}

- (CountlyFeedbacks *) feedback
{
    return CountlyFeedbacks.sharedInstance;
}

#endif
- (CountlyViewTracking *) views
{
    return CountlyViewTracking.sharedInstance;
}

+ (CountlyUserDetails *)user
{
    return CountlyUserDetails.sharedInstance;
}

- (CountlyRemoteConfig *) remoteConfig {
    return CountlyRemoteConfig.sharedInstance;
}

- (CountlyUserDetails *) userProfile
{
    return CountlyUserDetails.sharedInstance;
}

@end
