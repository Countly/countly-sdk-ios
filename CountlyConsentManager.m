// CountlyPersistency.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyCommon.h"
#import <stdatomic.h>

CLYConsent const CLYConsentSessions             = @"sessions";
CLYConsent const CLYConsentEvents               = @"events";
CLYConsent const CLYConsentUserDetails          = @"users";
CLYConsent const CLYConsentCrashReporting       = @"crashes";
CLYConsent const CLYConsentPushNotifications    = @"push";
CLYConsent const CLYConsentLocation             = @"location";
CLYConsent const CLYConsentViewTracking         = @"views";
CLYConsent const CLYConsentAttribution          = @"attribution";
CLYConsent const CLYConsentPerformanceMonitoring = @"apm";
CLYConsent const CLYConsentFeedback             = @"feedback";
CLYConsent const CLYConsentRemoteConfig         = @"remote-config";
CLYConsent const CLYConsentContent              = @"content";
CLYConsent const CLYConsentMetrics              = @"metrics";
CLYConsent const CLYConsentClicks               = @"clicks";
CLYConsent const CLYConsentSessionReplay        = @"session-replay";


/// What the current user decided about the consent for all features, by the configuration or by a call.
typedef NS_ENUM(NSInteger, CLYConsentDecision)
{
    CLYConsentDecisionNone = 0,
    CLYConsentDecisionGiven,
    CLYConsentDecisionRefused
};

static atomic_bool s_isTempConsentModeEnabled = false;

/// The lock that a consent decision, a change of the user and every recording call share in temporary consent mode.
static NSRecursiveLock* CountlyConsentChangeLock(void)
{
    static NSRecursiveLock* lock = nil;
    static dispatch_once_t lockOnce;
    dispatch_once(&lockOnce, ^{lock = NSRecursiveLock.new;});
    return lock;
}

/// Takes the lock in temporary consent mode, and returns whether it did. The report of a crash that ends the app does not wait for it,
/// as the thread that has it may wait for a lock of the crashed one.
BOOL CountlyHoldConsentChanges(void)
{
    if (!atomic_load(&s_isTempConsentModeEnabled) || CountlyHealthTrackerIsRecordingStoppedForCrash())
        return NO;

    [CountlyConsentChangeLock() lock];
    return YES;
}

/// Gives the lock back when CountlyHoldConsentChanges took it.
void CountlyReleaseConsentChanges(BOOL *isHolding)
{
    if (*isHolding)
        [CountlyConsentChangeLock() unlock];
}

@interface CountlyConsentManager ()
@property (nonatomic) CLYConsentDecision decision;
@property (atomic) NSUInteger refusalCount;
@property (atomic) NSUInteger eventsConsentChangeCount;
@end

@implementation CountlyConsentManager

@synthesize consentForSessions = _consentForSessions;
@synthesize consentForEvents = _consentForEvents;
@synthesize consentForUserDetails = _consentForUserDetails;
@synthesize consentForCrashReporting = _consentForCrashReporting;
@synthesize consentForPushNotifications = _consentForPushNotifications;
@synthesize consentForLocation = _consentForLocation;
@synthesize consentForViewTracking = _consentForViewTracking;
@synthesize consentForAttribution = _consentForAttribution;
@synthesize consentForPerformanceMonitoring = _consentForPerformanceMonitoring;
@synthesize consentForFeedback = _consentForFeedback;
@synthesize consentForRemoteConfig = _consentForRemoteConfig;
@synthesize consentForContent = _consentForContent;
@synthesize consentForMetrics = _consentForMetrics;
@synthesize consentForClicks = _consentForClicks;
@synthesize consentForSessionReplay = _consentForSessionReplay;

#pragma mark -

static CountlyConsentManager* s_sharedInstance = nil;
static dispatch_once_t onceToken;
+ (instancetype)sharedInstance
{
    if (!CountlyCommon.sharedInstance.hasStarted)
        return nil;

    dispatch_once(&onceToken, ^{s_sharedInstance = self.new;});
    return s_sharedInstance;
}


- (instancetype)init
{
    if (self = [super init])
    {

    }

    return self;
}

/// Sets whether consent is required, and decides the gathered lines against it again. What is recorded for a user who has not decided
/// stays in memory from the moment on that the features record without a consent.
- (void)setRequiresConsent:(BOOL)requiresConsent
{
    if (requiresConsent && atomic_load(&s_isTempConsentModeEnabled) && self.decision == CLYConsentDecisionNone)
        [CountlyPersistency.sharedInstance startHolding];

    _requiresConsent = requiresConsent;

    if (!requiresConsent)
        [CountlyPersistency.sharedInstance stopHolding:YES];

    [CountlyCommon.sharedInstance redecideSdkLogLinesConsent];
}

- (void)resetInstance {
    // the given consents are forgotten, not withdrawn: a withdrawal would tell the server the user withdrew every consent
    // and unregister the app from push notifications, while halt only resets the SDK
    CLY_LOG_I(@"%s resetting consent manager instance, the given consents are forgotten without a consent request", __FUNCTION__);
    atomic_store(&s_isTempConsentModeEnabled, false);
    onceToken = 0;
    s_sharedInstance = nil;
}

#pragma mark -

- (void)giveAllConsents
{
    NSArray* allFeatures = [self allFeatures];
    [self giveConsentForFeatures:allFeatures];
}


/**
 * Sets the consent of each of the given features that has none, which starts or stops the feature. It looks at the stored
 * consents, as every feature counts as having its consent while none is required.
 * @param consent whether the features get their consent
 * @param features the features to look at, the ones that have consent are left alone
 */
- (void)setConsent:(BOOL)consent forFeaturesWithoutConsent:(NSArray *)features
{
    //NOTE: Due to some legacy Countly Server location info problems, giving consent for location should be the first.
    //NOTE: Otherwise, if location consent is given after sessions consent, begin_session request will be sent with an empty string as location.
    if ([features containsObject:CLYConsentLocation] && !_consentForLocation)
        self.consentForLocation = consent;

    if ([features containsObject:CLYConsentUserDetails] && !_consentForUserDetails)
        self.consentForUserDetails = consent;

    if ([features containsObject:CLYConsentSessions] && !_consentForSessions)
        self.consentForSessions = consent;

    if ([features containsObject:CLYConsentEvents] && !_consentForEvents)
        self.consentForEvents = consent;

    if ([features containsObject:CLYConsentCrashReporting] && !_consentForCrashReporting)
        self.consentForCrashReporting = consent;

    if ([features containsObject:CLYConsentPushNotifications] && !_consentForPushNotifications)
        self.consentForPushNotifications = consent;

    if ([features containsObject:CLYConsentViewTracking] && !_consentForViewTracking)
        self.consentForViewTracking = consent;

    if ([features containsObject:CLYConsentAttribution] && !_consentForAttribution)
        self.consentForAttribution = consent;

    if ([features containsObject:CLYConsentPerformanceMonitoring] && !_consentForPerformanceMonitoring)
        self.consentForPerformanceMonitoring = consent;

    if ([features containsObject:CLYConsentFeedback] && !_consentForFeedback)
        self.consentForFeedback = consent;

    if ([features containsObject:CLYConsentRemoteConfig] && !_consentForRemoteConfig)
        self.consentForRemoteConfig = consent;

    if ([features containsObject:CLYConsentContent] && !_consentForContent)
        self.consentForContent = consent;

    if ([features containsObject:CLYConsentMetrics] && !_consentForMetrics)
        self.consentForMetrics = consent;

    if ([features containsObject:CLYConsentClicks] && !_consentForClicks)
        self.consentForClicks = consent;

    if ([features containsObject:CLYConsentSessionReplay] && !_consentForSessionReplay)
        self.consentForSessionReplay = consent;
}


- (void)giveConsentForFeatures:(NSArray *)features
{
    CLY_HOLD_CONSENT_CHANGES();
    CLY_LOG_I(@"%s giving consent for features, feature count: [%lu], features: [%@]", __FUNCTION__, (unsigned long)features.count, features);

    if (!self.requiresConsent)
    {
        CLY_LOG_V(@"%s requiresConsent is not enabled, giving consent for features will be ignored", __FUNCTION__);
        return;
    }

    if (!features.count)
    {
        CLY_LOG_W(@"%s feature list is empty, there is no consent to give", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w402"];
        return;
    }

    if ([self isIgnoredInTempConsentMode:features])
        return;

    [self recordUnknownFeatures:features];

    if (self.isUndecided)
    {
        [self keepRecordingsAndRun:^{ [self setGivenForEveryRecordingFeature]; }];
    }
    else
    {
        [self forgetWhatFollowedARefusal];
        self.decision = CLYConsentDecisionGiven;
        [self setConsent:YES forFeaturesWithoutConsent:features];
    }

    [self sendConsents];
#if (TARGET_OS_IOS || TARGET_OS_VISION)
    [CountlyContentBuilderInternal.sharedInstance onContentTriggerWithKey:kCountlyContentTriggerKeyConsent viewName:nil viewEnd:NO properties:nil customEvent:NO];
#endif

    [CountlyCommon.sharedInstance redecideSdkLogLinesConsent];
}


- (void)cancelConsentForAllFeatures
{
    NSArray* allFeatures = [self allFeatures];
    [self cancelConsentForFeatures:allFeatures];
}


- (void)cancelConsentForAllFeaturesWithoutSendingConsentsRequest
{
    if (atomic_load(&s_isTempConsentModeEnabled) && self.requiresConsent)
    {
        [self startUndecidedUser];
        return;
    }

    self.decision = CLYConsentDecisionNone;
    if (!self.requiresConsent)
    {
        CLY_LOG_D(@"%s consent is not required, the given consents are forgotten while every feature keeps working", __FUNCTION__);
        _consentForSessions = _consentForEvents = _consentForUserDetails = _consentForCrashReporting = NO;
        _consentForPushNotifications = _consentForLocation = _consentForViewTracking = _consentForAttribution = NO;
        _consentForPerformanceMonitoring = _consentForFeedback = _consentForRemoteConfig = _consentForContent = _consentForMetrics = _consentForClicks = NO;
        _consentForSessionReplay = NO;
    }

    NSArray* allFeatures = [self allFeatures];
    [self cancelConsentForFeatures:allFeatures shouldSkipSendingConsentsRequest:YES];
}


- (void)cancelConsentForFeatures:(NSArray *)features
{
    [self cancelConsentForFeatures:features shouldSkipSendingConsentsRequest:NO];
}


- (void)cancelConsentForFeatures:(NSArray *)features shouldSkipSendingConsentsRequest:(BOOL)shouldSkipSendingConsentsRequest
{
    CLY_HOLD_CONSENT_CHANGES();
    CLY_LOG_I(@"%s cancelling consent for features, feature count: [%lu], features: [%@], skipSendingConsentsRequest: [%@]", __FUNCTION__, (unsigned long)features.count, features, shouldSkipSendingConsentsRequest ? @"YES" : @"NO");

    if (!self.requiresConsent)
    {
        CLY_LOG_V(@"%s requiresConsent is not enabled, cancelling consent for features will be ignored", __FUNCTION__);
        return;
    }

    if (!features.count)
    {
        CLY_LOG_W(@"%s feature list is empty, there is no consent to cancel", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w402"];
        return;
    }

    if ([self isIgnoredInTempConsentMode:features])
        return;

    [self recordUnknownFeatures:features];

    if (self.isUndecided)
    {
        [self deleteRecordingsAndRefuse];
        return;
    }

    // while every feature still has its consent, and user details first, as sending the events would send them too
    if ([features containsObject:CLYConsentUserDetails] && self.consentForUserDetails)
        [CountlyUserDetails.sharedInstance clearUserDetails];

    if ([features containsObject:CLYConsentViewTracking] && self.consentForViewTracking)
        [CountlyViewTrackingInternal.sharedInstance stopAllViewsInternal:nil];

    if ([features containsObject:CLYConsentSessions] && self.consentForSessions)
    {
        [CountlyConnectionManager.sharedInstance sendEventsWithSaveIfNeeded];
        [CountlyConnectionManager.sharedInstance endSession];
        self.consentForSessions = NO;
    }

    if ([features containsObject:CLYConsentEvents] && self.consentForEvents)
        self.consentForEvents = NO;

    if ([features containsObject:CLYConsentUserDetails] && self.consentForUserDetails)
        self.consentForUserDetails = NO;

    if ([features containsObject:CLYConsentCrashReporting] && self.consentForCrashReporting)
        self.consentForCrashReporting = NO;

    if ([features containsObject:CLYConsentPushNotifications] && self.consentForPushNotifications)
        self.consentForPushNotifications = NO;

    if ([features containsObject:CLYConsentLocation] && self.consentForLocation)
        self.consentForLocation = NO;

    if ([features containsObject:CLYConsentViewTracking] && self.consentForViewTracking)
        self.consentForViewTracking = NO;

    if ([features containsObject:CLYConsentAttribution] && self.consentForAttribution)
        self.consentForAttribution = NO;

    if ([features containsObject:CLYConsentPerformanceMonitoring] && self.consentForPerformanceMonitoring)
        self.consentForPerformanceMonitoring = NO;

    if ([features containsObject:CLYConsentFeedback] && self.consentForFeedback)
        self.consentForFeedback = NO;

    if ([features containsObject:CLYConsentRemoteConfig] && self.consentForRemoteConfig)
        self.consentForRemoteConfig = NO;
    
    if ([features containsObject:CLYConsentContent] && self.consentForContent)
        self.consentForContent = NO;

    if ([features containsObject:CLYConsentMetrics] && self.consentForMetrics)
        self.consentForMetrics = NO;

    if ([features containsObject:CLYConsentClicks] && self.consentForClicks)
        self.consentForClicks = NO;

    if ([features containsObject:CLYConsentSessionReplay] && self.consentForSessionReplay)
        self.consentForSessionReplay = NO;

    if (atomic_load(&s_isTempConsentModeEnabled))
    {
        [self forgetViewsAndTraces];
        [self noteRefusal];
    }

    if (!shouldSkipSendingConsentsRequest)
    {
        [self sendConsents];
#if (TARGET_OS_IOS || TARGET_OS_VISION)
        [CountlyContentBuilderInternal.sharedInstance onContentTriggerWithKey:kCountlyContentTriggerKeyConsent viewName:nil viewEnd:NO properties:nil customEvent:NO];
#endif
    }

    [CountlyCommon.sharedInstance redecideSdkLogLinesConsent];
}


- (void)applyConsentRequirement:(BOOL)requiresConsent
{
    CLY_HOLD_CONSENT_CHANGES();
    if (requiresConsent == self.requiresConsent)
        return;

    CLY_LOG_I(@"%s the consent requirement changes while the SDK runs, features without a given consent will be %@", __FUNCTION__, requiresConsent ? @"stopped" : @"started");

    if (atomic_load(&s_isTempConsentModeEnabled) && self.decision == CLYConsentDecisionNone)
    {
        [self applyConsentRequirementWithoutDecision:requiresConsent];
        return;
    }

    if (!requiresConsent)
        [self forgetWhatFollowedARefusal];

    if (requiresConsent)
    {
        // while every feature still has consent, and user details first, as sending the events would send them too
        if (!_consentForUserDetails)
            [CountlyUserDetails.sharedInstance clearUserDetails];

        if (!_consentForViewTracking)
            [CountlyViewTrackingInternal.sharedInstance stopAllViewsInternal:nil];

        if (!_consentForSessions)
        {
            [CountlyConnectionManager.sharedInstance sendEventsWithSaveIfNeeded];
            [CountlyConnectionManager.sharedInstance endSession];
        }
    }

    // before the features react, as each of them checks its consent
    self.requiresConsent = requiresConsent;

    [self setConsent:!requiresConsent forFeaturesWithoutConsent:[self allFeatures]];

    if (requiresConsent)
        [self sendConsents];
}


- (void)sendConsents
{
    if (self.isUndecided)
    {
        CLY_LOG_D(@"%s the user has not decided about the consent, there is no consents state to send", __FUNCTION__);
        return;
    }

    NSDictionary * consents =
    @{
        CLYConsentSessions: @(self.consentForSessions),
        CLYConsentEvents: @(self.consentForEvents),
        CLYConsentUserDetails: @(self.consentForUserDetails),
        CLYConsentCrashReporting: @(self.consentForCrashReporting),
        CLYConsentPushNotifications: @(self.consentForPushNotifications),
        CLYConsentLocation: @(self.consentForLocation),
        CLYConsentViewTracking: @(self.consentForViewTracking),
        CLYConsentAttribution: @(self.consentForAttribution),
        CLYConsentPerformanceMonitoring: @(self.consentForPerformanceMonitoring),
        CLYConsentFeedback: @(self.consentForFeedback),
        CLYConsentRemoteConfig: @(self.consentForRemoteConfig),
        CLYConsentContent: @(self.consentForContent),
        CLYConsentMetrics: @(self.consentForMetrics),
        CLYConsentClicks: @(self.consentForClicks),
        CLYConsentSessionReplay: @(self.consentForSessionReplay),
    };

    CLY_LOG_D(@"%s consents state will be sent to the server, feature count: [%lu]", __FUNCTION__, (unsigned long)consents.count);

    [CountlyConnectionManager.sharedInstance sendConsents:[consents cly_JSONify]];
}


/// Logs a warning and records log code w402 for every name in a consent call that is not a feature the SDK knows. Those names
/// are ignored, the known names in the same call still apply.
- (void)recordUnknownFeatures:(NSArray *)features
{
    NSArray* allFeatures = [self allFeatures];
    for (id feature in features)
    {
        if (![allFeatures containsObject:feature])
        {
            CLY_LOG_W(@"%s the consent feature is not known and will be ignored, feature: [%@]", __FUNCTION__, feature);
            [CountlyHealthTracker.sharedInstance recordLogCode:@"w402"];
        }
    }
}

- (NSArray *)allFeatures
{
    return
    @[
        CLYConsentSessions,
        CLYConsentEvents,
        CLYConsentUserDetails,
        CLYConsentCrashReporting,
        CLYConsentPushNotifications,
        CLYConsentLocation,
        CLYConsentViewTracking,
        CLYConsentAttribution,
        CLYConsentPerformanceMonitoring,
        CLYConsentFeedback,
        CLYConsentRemoteConfig,
        CLYConsentContent,
        CLYConsentMetrics,
        CLYConsentClicks,
        CLYConsentSessionReplay,
    ];
}


#pragma mark - Temporary consent mode

+ (BOOL)isTempConsentModeEnabled
{
    return atomic_load(&s_isTempConsentModeEnabled);
}


- (BOOL)isUndecided
{
    return atomic_load(&s_isTempConsentModeEnabled) && _requiresConsent && self.decision == CLYConsentDecisionNone;
}


- (void)readTempConsentMode:(CountlyConfig *)config
{
    BOOL givesAllConsents = config.enableAllConsents || [self isEveryFeatureIn:config.consents];
    self.decision = givesAllConsents ? CLYConsentDecisionGiven : CLYConsentDecisionNone;
    atomic_store(&s_isTempConsentModeEnabled, config.enableTempConsentMode);

    if (config.enableTempConsentMode && config.requiresConsent)
        self.requiresConsent = YES;
}


/// Whether the given features leave out none that the SDK knows.
- (BOOL)isEveryFeatureIn:(NSArray *)features
{
    return features.count && [[NSSet setWithArray:[self allFeatures]] isSubsetOfSet:[NSSet setWithArray:features]];
}


/// Whether a consent call is ignored, as in temporary consent mode consent is given and cancelled for all features at once only.
- (BOOL)isIgnoredInTempConsentMode:(NSArray *)features
{
    if (!atomic_load(&s_isTempConsentModeEnabled) || [self isEveryFeatureIn:features])
        return NO;

    CLY_LOG_W(@"%s consent can only be given or cancelled for all features at once in temporary consent mode, the call will be ignored, features: [%@]", __FUNCTION__, features);
    [CountlyHealthTracker.sharedInstance recordLogCode:@"w402"];
    return YES;
}


/// Gives the consent of the features that record, which work already, without starting them again.
- (void)setGivenForEveryRecordingFeature
{
    _consentForSessions = _consentForEvents = _consentForUserDetails = _consentForCrashReporting = YES;
    _consentForLocation = _consentForViewTracking = _consentForAttribution = YES;
    _consentForPerformanceMonitoring = _consentForMetrics = _consentForClicks = YES;
    self.decision = CLYConsentDecisionGiven;
}


/// Starts or stops the features that wait until the user decides: those that need answers of the server, and session replay.
- (void)setConsentForWaitingFeatures:(BOOL)consent
{
    self.consentForPushNotifications = consent;
    self.consentForFeedback = consent;
    self.consentForRemoteConfig = consent;
    self.consentForContent = consent;
    self.consentForSessionReplay = consent;
}


/**
 * Stores and sends what was recorded while the user was undecided, and starts what waited for the consent.
 * @param endUndecidedState gives the consent, or lifts the requirement
 */
- (void)keepRecordingsAndRun:(dispatch_block_t)endUndecidedState
{
    CLY_LOG_I(@"%s what was recorded while the user was undecided about the consent will be stored and sent", __FUNCTION__);

    // events and unsaved user details are kept in memory only, so they are stored as the requests they become
    [CountlyConnectionManager.sharedInstance sendEventsWithSaveIfNeeded];
    endUndecidedState();
    [CountlyPersistency.sharedInstance stopHolding:YES];

    [CountlyCrashReporter.sharedInstance startCrashReportingAfterDecision];
    [self setConsentForWaitingFeatures:YES];
#if (TARGET_OS_IOS || TARGET_OS_VISION)
    [CountlyContentBuilderInternal.sharedInstance enterContentZoneOfBehaviorSettings];
#endif
    [self sendWaitingRequests];
    [CountlyConnectionManager.sharedInstance proceedOnQueue];
}


/// Deletes what was recorded while the user was undecided, and sends what a start without consent sends.
- (void)deleteRecordingsAndRefuse
{
    CLY_LOG_I(@"%s what was recorded while the user was undecided about the consent will be deleted", __FUNCTION__);

    [self forgetRecordings];
    [self noteRefusal];
    [CountlyPersistency.sharedInstance stopHolding:NO];

    [self sendWaitingRequests];
    [self sendConsents];
    [CountlyConnectionManager.sharedInstance sendLocationInfo];
}


/// Sends the behavior settings request and the health check, when they waited until the user decided.
- (void)sendWaitingRequests
{
    [CountlyServerConfig.sharedInstance fetchServerConfigIfWaiting];
    [CountlyHealthTracker.sharedInstance sendHealthCheckIfWaiting];
}


/// Has every feature forget what it holds of the current user. Nothing is left to report it, neither later nor for another user.
- (void)forgetRecordings
{
#if (TARGET_OS_IOS || TARGET_OS_TV)
    [CountlyViewTrackingInternal.sharedInstance stopAutoViewTracking];
#endif
    [CountlyConnectionManager.sharedInstance forgetSession];
    [CountlyPersistency.sharedInstance clearAllTimedEvents];
    [CountlyUserDetails.sharedInstance clearUserDetails];
    [CountlyCrashReporter.sharedInstance clearCrashLogs];
    [CountlyPerformanceMonitoring.sharedInstance stopPerformanceMonitoring];
    [CountlyLocationManager.sharedInstance forgetLocation];
#if (TARGET_OS_IOS || TARGET_OS_VISION)
    [CountlyContentBuilderInternal.sharedInstance forgetEarlyTriggers];
#endif
    [self forgetViewsAndTraces];
    [CountlyCommon.sharedInstance dropSdkLogLinesAwaitingConsent];

    // last, as what the features queued above is not wanted either
    [CountlyPersistency.sharedInstance flushEvents];
    [CountlyPersistency.sharedInstance deleteHeldRequests];
}


/// Forgets the views and traces that run and the previous event, which a removed consent alone leaves behind.
- (void)forgetViewsAndTraces
{
    [CountlyViewTrackingInternal.sharedInstance forgetViews];
    [CountlyPerformanceMonitoring.sharedInstance clearAllCustomTraces];
    [Countly.sharedInstance forgetPreviousEvent];
}


/// Remembers that the user refused the consent, also for the calls that go on right now.
- (void)noteRefusal
{
    self.decision = CLYConsentDecisionRefused;
    self.refusalCount++;
}


/// Drops what the SDK kept after a refusal although it had no consent, so that a later consent does not send it.
- (void)forgetWhatFollowedARefusal
{
    if (!atomic_load(&s_isTempConsentModeEnabled) || self.decision != CLYConsentDecisionRefused)
        return;

    [CountlyUserDetails.sharedInstance clearUserDetails];
    [CountlyCommon.sharedInstance dropSdkLogLinesAwaitingConsent];
}


- (void)forgetUserBeforeDeviceIDChange
{
    if (!atomic_load(&s_isTempConsentModeEnabled) || !self.requiresConsent)
        return;

    if (self.decision == CLYConsentDecisionGiven)
    {
        [CountlyViewTrackingInternal.sharedInstance stopAllViewsInternal:nil];
        [CountlyConnectionManager.sharedInstance sendEventsWithSaveIfNeeded];
        [CountlyConnectionManager.sharedInstance endSession];
        [self setConsentForWaitingFeatures:NO];
    }

    [self forgetRecordings];
}


/// Makes the user undecided who comes with a device ID change without merge, while consent is required.
- (void)startUndecidedUser
{
    CLY_LOG_I(@"%s the next user has not decided about the consent, what is recorded stays in memory", __FUNCTION__);

    [CountlyPersistency.sharedInstance startHolding];
    _consentForSessions = _consentForEvents = _consentForUserDetails = _consentForCrashReporting = NO;
    _consentForPushNotifications = _consentForLocation = _consentForViewTracking = _consentForAttribution = NO;
    _consentForPerformanceMonitoring = _consentForFeedback = _consentForRemoteConfig = _consentForContent = _consentForMetrics = _consentForClicks = NO;
    _consentForSessionReplay = NO;
    self.decision = CLYConsentDecisionNone;
    self.refusalCount++;
    [CountlyCrashReporter.sharedInstance removeCrashHandlers];
}


- (void)startAutomaticFeaturesWhileUndecided
{
    if (!self.isUndecided)
        return;

#if (TARGET_OS_IOS || TARGET_OS_TV)
    if (CountlyServerConfig.sharedInstance.viewTrackingEnabled)
        [CountlyViewTrackingInternal.sharedInstance startAutoViewTracking];
#endif
    [CountlyPerformanceMonitoring.sharedInstance startPerformanceMonitoring];
}


/// Applies a requirement that changes for a user without a decision. Turned on, the features that record go on in memory and the
/// others stop until the decision. Lifted, it acts like the consent, but there is no consents state to send.
- (void)applyConsentRequirementWithoutDecision:(BOOL)requiresConsent
{
    if (!requiresConsent)
    {
        [self keepRecordingsAndRun:^{ self.requiresConsent = NO; }];
        return;
    }

    // as long as it needs no consent
    [CountlyConnectionManager.sharedInstance sendEventsWithSaveIfNeeded];
    self.requiresConsent = YES;
    [CountlyCrashReporter.sharedInstance removeCrashHandlers];
    [self setConsentForWaitingFeatures:NO];
}


#pragma mark -

- (BOOL)hasAnyConsent
{
    return
    self.consentForSessions ||
    self.consentForEvents ||
    self.consentForUserDetails ||
    self.consentForCrashReporting ||
    self.consentForPushNotifications ||
    self.consentForLocation ||
    self.consentForViewTracking ||
    self.consentForAttribution ||
    self.consentForPerformanceMonitoring ||
    self.consentForFeedback ||
    self.consentForRemoteConfig ||
    self.consentForContent ||
    self.consentForMetrics ||
    self.consentForClicks ||
    self.consentForSessionReplay;
}


#pragma mark -

//NOTE: A consent is remembered only while consent is required. What a lifted requirement starts has no consent when the requirement returns.

- (void)setConsentForSessions:(BOOL)consentForSessions
{
    _consentForSessions = self.requiresConsent && consentForSessions;

    if (consentForSessions)
    {
        CLY_LOG_D(@"%s consent granted, feature: [%@], begin session will be requested unless manual session handling is enabled", __FUNCTION__, CLYConsentSessions);

        if (CountlyServerConfig.sharedInstance.automaticSessionTrackingEnabled)
            [CountlyConnectionManager.sharedInstance beginSession];
    }
    else
    {
        CLY_LOG_D(@"%s consent cancelled, feature: [%@], session tracking will no longer be performed", __FUNCTION__, CLYConsentSessions);
    }
}


- (void)setConsentForEvents:(BOOL)consentForEvents
{
    _consentForEvents = self.requiresConsent && consentForEvents;
    self.eventsConsentChangeCount++;

    if (consentForEvents)
    {
        CLY_LOG_D(@"%s consent granted, feature: [%@], custom events will be recorded", __FUNCTION__, CLYConsentEvents);
    }
    else
    {
        CLY_LOG_D(@"%s consent cancelled, feature: [%@], recorded events will be sent and timed events will be cleared", __FUNCTION__, CLYConsentEvents);

        [CountlyConnectionManager.sharedInstance sendEventsWithSaveIfNeeded];
        [CountlyPersistency.sharedInstance clearAllTimedEvents];
    }
}


- (void)setConsentForUserDetails:(BOOL)consentForUserDetails
{
    _consentForUserDetails = self.requiresConsent && consentForUserDetails;

    if (consentForUserDetails)
    {
        CLY_LOG_D(@"%s consent granted, feature: [%@], orientation will be recorded and user details will be saved", __FUNCTION__, CLYConsentUserDetails);

        // what waits was set without the consent, unless the start is still about to send the user properties of the configuration
        if (CountlyCommon.sharedInstance.hasFinishedInit)
            [CountlyUserDetails.sharedInstance clearUserDetails];

        [CountlyCommon.sharedInstance recordOrientation];
        [CountlyUserDetails.sharedInstance save];
    }
    else
    {
        CLY_LOG_D(@"%s consent cancelled, feature: [%@], stored user details will be cleared", __FUNCTION__, CLYConsentUserDetails);

        [CountlyUserDetails.sharedInstance clearUserDetails];
    }
}


- (void)setConsentForCrashReporting:(BOOL)consentForCrashReporting
{
    _consentForCrashReporting = self.requiresConsent && consentForCrashReporting;

    if (consentForCrashReporting)
    {
        CLY_LOG_D(@"%s consent granted, feature: [%@], crash reporting will be started", __FUNCTION__, CLYConsentCrashReporting);

        [CountlyCrashReporter.sharedInstance startCrashReporting];
    }
    else
    {
        CLY_LOG_D(@"%s consent cancelled, feature: [%@], crash reporting will be stopped", __FUNCTION__, CLYConsentCrashReporting);

        [CountlyCrashReporter.sharedInstance stopCrashReporting];
    }
}


- (void)setConsentForPushNotifications:(BOOL)consentForPushNotifications
{
    _consentForPushNotifications = self.requiresConsent && consentForPushNotifications;

#if (TARGET_OS_IOS || TARGET_OS_VISION || TARGET_OS_OSX)
    if (consentForPushNotifications)
    {
        CLY_LOG_D(@"%s consent granted, feature: [%@], push notifications will be started", __FUNCTION__, CLYConsentPushNotifications);

#ifndef COUNTLY_EXCLUDE_PUSHNOTIFICATIONS
        [CountlyPushNotifications.sharedInstance startPushNotifications];
#endif
    }
    else
    {
        CLY_LOG_D(@"%s consent cancelled, feature: [%@], push notifications will be stopped", __FUNCTION__, CLYConsentPushNotifications);
#ifndef COUNTLY_EXCLUDE_PUSHNOTIFICATIONS
        [CountlyPushNotifications.sharedInstance stopPushNotifications];
#endif
    }
#endif
}


- (void)setConsentForLocation:(BOOL)consentForLocation
{
    _consentForLocation = self.requiresConsent && consentForLocation;

    if (consentForLocation)
    {
        CLY_LOG_D(@"%s consent granted, feature: [%@], location info will be sent", __FUNCTION__, CLYConsentLocation);

        [CountlyLocationManager.sharedInstance sendLocationInfo];
    }
    else
    {
        CLY_LOG_D(@"%s consent cancelled, feature: [%@], location info will be cleared on the server", __FUNCTION__, CLYConsentLocation);
        
        [CountlyConnectionManager.sharedInstance sendLocationInfo];
    }
}


- (void)setConsentForViewTracking:(BOOL)consentForViewTracking
{
    _consentForViewTracking = self.requiresConsent && consentForViewTracking;

// Automatic view tracking is only implemented for iOS and tvOS, so the guard must not include
// visionOS: the methods below would be declared but have no definition there
#if (TARGET_OS_IOS || TARGET_OS_TV)
    if (consentForViewTracking)
    {
        CLY_LOG_D(@"%s consent granted, feature: [%@], automatic view tracking will be started", __FUNCTION__, CLYConsentViewTracking);

        [CountlyViewTrackingInternal.sharedInstance startAutoViewTracking];
    }
    else
    {
        CLY_LOG_D(@"%s consent cancelled, feature: [%@], automatic view tracking will be stopped", __FUNCTION__, CLYConsentViewTracking);

        [CountlyViewTrackingInternal.sharedInstance stopAutoViewTracking];
    }
#endif
}


- (void)setConsentForAttribution:(BOOL)consentForAttribution
{
    _consentForAttribution = self.requiresConsent && consentForAttribution;

    if (consentForAttribution)
    {
        CLY_LOG_D(@"%s consent granted, feature: [%@], attribution can be recorded", __FUNCTION__, CLYConsentAttribution);
    }
    else
    {
        CLY_LOG_D(@"%s consent cancelled, feature: [%@], attribution will no longer be sent", __FUNCTION__, CLYConsentAttribution);
    }
}


- (void)setConsentForPerformanceMonitoring:(BOOL)consentForPerformanceMonitoring
{
    _consentForPerformanceMonitoring = self.requiresConsent && consentForPerformanceMonitoring;

#if (TARGET_OS_IOS || TARGET_OS_VISION)
    if (consentForPerformanceMonitoring)
    {
        CLY_LOG_D(@"%s consent granted, feature: [%@], performance monitoring will be started", __FUNCTION__, CLYConsentPerformanceMonitoring);
        
        [CountlyPerformanceMonitoring.sharedInstance startPerformanceMonitoring];
    }
    else
    {
        CLY_LOG_D(@"%s consent cancelled, feature: [%@], performance monitoring will be stopped", __FUNCTION__, CLYConsentPerformanceMonitoring);

        [CountlyPerformanceMonitoring.sharedInstance stopPerformanceMonitoring];
    }
#endif
}

- (void)setConsentForFeedback:(BOOL)consentForFeedback
{
    _consentForFeedback = self.requiresConsent && consentForFeedback;

#if (TARGET_OS_IOS || TARGET_OS_VISION)
    if (consentForFeedback)
    {
        CLY_LOG_D(@"%s consent granted, feature: [%@], star rating auto ask will be checked", __FUNCTION__, CLYConsentFeedback);

        [CountlyFeedbacksInternal.sharedInstance checkForStarRatingAutoAsk];
    }
    else
    {
        CLY_LOG_D(@"%s consent cancelled, feature: [%@], feedback widgets will no longer be shown", __FUNCTION__, CLYConsentFeedback);
    }
#endif
}

- (void)setConsentForRemoteConfig:(BOOL)consentForRemoteConfig
{
    _consentForRemoteConfig = self.requiresConsent && consentForRemoteConfig;

    if (consentForRemoteConfig)
    {
        CLY_LOG_D(@"%s consent granted, feature: [%@], automatic remote config download will be triggered", __FUNCTION__, CLYConsentRemoteConfig);

        [CountlyRemoteConfigInternal.sharedInstance downloadRemoteConfigAutomatically];
    }
    else
    {
        CLY_LOG_D(@"%s consent cancelled, feature: [%@], remote config values will no longer be downloaded", __FUNCTION__, CLYConsentRemoteConfig);
    }
}

- (void)setConsentForMetrics:(BOOL)consentForMetrics
{
    _consentForMetrics = self.requiresConsent && consentForMetrics;

    if (consentForMetrics)
    {
        CLY_LOG_D(@"%s consent granted, feature: [%@], metrics will be included in requests", __FUNCTION__, CLYConsentMetrics);
    }
    else
    {
        CLY_LOG_D(@"%s consent cancelled, feature: [%@], metrics will be omitted from requests", __FUNCTION__, CLYConsentMetrics);
    }
}

- (void)setConsentForClicks:(BOOL)consentForClicks
{
    _consentForClicks = self.requiresConsent && consentForClicks;

    if (consentForClicks)
    {
        CLY_LOG_D(@"%s consent granted, feature: [%@], rage clicks will be recorded if they are enabled", __FUNCTION__, CLYConsentClicks);
    }
    else
    {
        CLY_LOG_D(@"%s consent cancelled, feature: [%@], rage clicks will no longer be recorded", __FUNCTION__, CLYConsentClicks);
    }
}

- (void)setConsentForSessionReplay:(BOOL)consentForSessionReplay
{
    _consentForSessionReplay = self.requiresConsent && consentForSessionReplay;

    if (consentForSessionReplay)
    {
        CLY_LOG_D(@"%s consent granted, feature: [%@], session replay can record", __FUNCTION__, CLYConsentSessionReplay);
    }
    else
    {
        CLY_LOG_D(@"%s consent cancelled, feature: [%@], session replay will stop recording", __FUNCTION__, CLYConsentSessionReplay);
    }

    [CountlySessionReplayHooksCurrent() consentChanged:consentForSessionReplay];
}

- (void)setConsentForContent:(BOOL)consentForContent
{
    _consentForContent = self.requiresConsent && consentForContent;
    
    if (consentForContent)
    {
        CLY_LOG_D(@"%s consent granted, feature: [%@], content zone can be entered", __FUNCTION__, CLYConsentContent);
    }
    else
    {
        CLY_LOG_D(@"%s consent cancelled, feature: [%@], content zone will be exited", __FUNCTION__, CLYConsentContent);
#if (TARGET_OS_IOS || TARGET_OS_VISION)
        [CountlyContentBuilderInternal.sharedInstance exitContentZone];
#endif
    }
}

#pragma mark -

- (BOOL)consentForSessions
{
    if (!self.requiresConsent || self.isUndecided)
      return YES;

    return _consentForSessions;
}


- (BOOL)consentForEvents
{
    if (!self.requiresConsent || self.isUndecided)
      return YES;

    return _consentForEvents;
}


- (BOOL)consentForUserDetails
{
    if (!self.requiresConsent || self.isUndecided)
      return YES;

    return _consentForUserDetails;
}


- (BOOL)consentForCrashReporting
{
    if (!self.requiresConsent || self.isUndecided)
      return YES;

    return _consentForCrashReporting;
}


- (BOOL)consentForPushNotifications
{
    if (!self.requiresConsent)
      return YES;

    return _consentForPushNotifications;
}


- (BOOL)consentForLocation
{
    if (!self.requiresConsent || self.isUndecided)
        return YES;

    return _consentForLocation;
}


- (BOOL)consentForViewTracking
{
    if (!self.requiresConsent || self.isUndecided)
      return YES;

    return _consentForViewTracking;
}


- (BOOL)consentForAttribution
{
    if (!self.requiresConsent || self.isUndecided)
      return YES;

    return _consentForAttribution;
}


- (BOOL)consentForPerformanceMonitoring
{
    if (!self.requiresConsent || self.isUndecided)
        return YES;

    return _consentForPerformanceMonitoring;
}

- (BOOL)consentForFeedback
{
    if (!self.requiresConsent)
        return YES;

    return _consentForFeedback;
}

- (BOOL)consentForRemoteConfig
{
    if (!self.requiresConsent)
      return YES;

    return _consentForRemoteConfig;
}

- (BOOL)consentForContent
{
    if (!self.requiresConsent)
        return YES;
    
    return _consentForContent;
}

- (BOOL)consentForMetrics
{
    if (!self.requiresConsent || self.isUndecided)
        return YES;
    
    return _consentForMetrics;
}

- (BOOL)consentForClicks
{
    if (!self.requiresConsent || self.isUndecided)
        return YES;

    return _consentForClicks;
}

- (BOOL)consentForSessionReplay
{
    if (!self.requiresConsent)
        return YES;

    return _consentForSessionReplay;
}

@end
