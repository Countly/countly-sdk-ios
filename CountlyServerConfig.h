//  CountlyServerConfig.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

extern NSString* const kCountlySCKeySC;

@interface CountlyServerConfig : NSObject

+ (instancetype)sharedInstance;
- (void)resetInstance;

- (void)fetchServerConfig:(CountlyConfig *)config;
- (void)retrieveServerConfigFromStorage:(CountlyConfig *)config;
- (void)fetchServerConfigIfTimeIsUp;
/// Sends the behavior settings request when one waited for the decision about the consent, which the user has made now.
- (void)fetchServerConfigIfWaiting;
- (void)disableSDKBehaviourSettings;

- (BOOL)trackingEnabled;
- (BOOL)networkingEnabled;
- (NSInteger)sessionInterval;
- (NSInteger)eventQueueSize;
- (BOOL)crashReportingEnabled;
- (BOOL)automaticSessionTrackingEnabled;
- (BOOL)automaticViewTrackingEnabled;
- (BOOL)automaticCrashReportingEnabled;
- (BOOL)loggingEnabled;
- (NSInteger)limitKeyLength;
- (NSInteger)limitValueSize;
- (NSInteger)limitSegValues;
- (NSInteger)limitBreadcrumb;
- (NSInteger)limitTraceLine;
- (NSInteger)limitTraceLength;
- (BOOL)customEventTrackingEnabled;
- (BOOL)enterContentZone;
- (NSInteger)contentZoneInterval;
- (BOOL)consentRequired;
- (NSInteger)dropOldRequestTime;
- (BOOL)viewTrackingEnabled;
- (NSInteger)requestQueueSize;
- (BOOL)sessionTrackingEnabled;
- (BOOL)locationTrackingEnabled;
- (BOOL)refreshContentZoneEnabled;
- (BOOL)backoffMechanism;
- (NSInteger)bomAcceptedTimeoutSeconds;
- (double)bomRQPercentage;
- (NSInteger)bomRequestAge;
- (NSInteger)bomDuration;
- (NSInteger)requestTimeoutDuration;
/// The session replay settings the behavior settings carry, by their keys ("rec", "rec_w", "rec_st" and so on). Empty or nil when they carry none.
- (NSDictionary *)sessionReplaySettings;
/// When the server gave the behavior settings in use, the "t" of its answer. 0 when there are none.
- (long long)timestamp;
/// The study a user records for is one the server chose for them: the next user of the device asks for their own, in an app
/// that turned Session Replay on.
- (void)fetchSessionReplayStudyOfNextUser;

#pragma mark - Listing Filters

- (BOOL)shouldRecordEvent:(NSString *)eventKey;
- (BOOL)shouldRecordUserProperty:(NSString *)propertyKey;
- (NSDictionary *)filterSegmentation:(NSDictionary *)segmentation eventKey:(NSString *)eventKey;
- (BOOL)isJourneyTriggerEvent:(NSString *)eventKey;
- (BOOL)isJourneyTriggerView:(NSString *)viewName;
/// Whether the behavior settings in use carry content triggers ("jt"), even empty ones
- (BOOL)hasContentTriggers;
/// The event keys of the content triggers, and the keys of what the SDK records besides events
- (NSSet<NSString *> *)contentTriggerKeys;
/// The view names of the content triggers
- (NSSet<NSString *> *)contentTriggerViews;
/// The user properties of the content triggers: a user detail ("email"), or "custom." and a custom property key
- (NSSet<NSString *> *)contentTriggerProperties;
- (NSInteger)userPropertyCacheLimit;
- (void)applyAutomaticTrackingState;
/// Applies the consent requirement the behavior settings resolve to on the main thread, see CountlyConsentManager. Does nothing before init has finished, so startWithConfig calls this once init is complete.
- (void)applyConsentRequirement;
/// Clears the stored location info and sends the empty location when behavior settings turn location tracking off. Before init has finished a request would go without the app key, so startWithConfig calls this once init is complete.
- (void)applyLocationTrackingState;

@end

