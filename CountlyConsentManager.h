// CountlyPersistency.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>
#import "Resettable.h"

@class CountlyConfig;

BOOL CountlyHoldConsentChanges(void);
void CountlyReleaseConsentChanges(BOOL *isHolding);

/// Lets a consent decision or a change of the user on another thread come before or after the rest of the enclosing scope, never in
/// between, so that a call which found its consent given has stored what it records before the answer changes. Without the temporary
/// consent mode it does nothing.
#define CLY_HOLD_CONSENT_CHANGES() __attribute__((cleanup(CountlyReleaseConsentChanges), unused)) BOOL isHoldingConsentChanges = CountlyHoldConsentChanges()

@interface CountlyConsentManager : NSObject <Resettable>

@property (nonatomic) BOOL requiresConsent;

@property (nonatomic, readonly) BOOL consentForSessions;
@property (nonatomic, readonly) BOOL consentForEvents;
@property (nonatomic, readonly) BOOL consentForUserDetails;
@property (nonatomic, readonly) BOOL consentForCrashReporting;
@property (nonatomic, readonly) BOOL consentForPushNotifications;
@property (nonatomic, readonly) BOOL consentForLocation;
@property (nonatomic, readonly) BOOL consentForViewTracking;
@property (nonatomic, readonly) BOOL consentForAttribution;
@property (nonatomic, readonly) BOOL consentForPerformanceMonitoring;
@property (nonatomic, readonly) BOOL consentForFeedback;
@property (nonatomic, readonly) BOOL consentForRemoteConfig;
@property (nonatomic, readonly) BOOL consentForContent;
@property (nonatomic, readonly) BOOL consentForMetrics;
@property (nonatomic, readonly) BOOL consentForClicks;
@property (nonatomic, readonly) BOOL consentForSessionReplay;

/// Whether the configuration turned the temporary consent mode on.
@property (class, nonatomic, readonly) BOOL isTempConsentModeEnabled;
/// Whether the temporary consent mode records for a user who has not decided about the required consent. Until the decision the features
/// that record have consent, the ones that need answers of the server do not, and what is recorded stays in memory.
@property (nonatomic, readonly) BOOL isUndecided;
/// Changes when the user refuses the consent or another user comes, so that a call can tell whether what it prepared is still wanted.
@property (atomic, readonly) NSUInteger refusalCount;
/// Changes when the consent for events is given or removed, so that a model call can tell whether it ends with the consent it began with.
@property (atomic, readonly) NSUInteger eventsConsentChangeCount;

+ (instancetype)sharedInstance;
- (void)giveConsentForFeatures:(NSArray *)features;
- (void)giveAllConsents;
- (void)cancelConsentForFeatures:(NSArray *)features;
- (void)cancelConsentForAllFeatures;
/// Forgets every given consent at a device ID change without merge, and sends no consent request. While consent is required it also
/// stops the features, otherwise they keep working for the next user. In temporary consent mode the next user has not decided yet.
- (void)cancelConsentForAllFeaturesWithoutSendingConsentsRequest;
/// Changes on the main thread whether consent is required while the SDK runs, as SDK behavior settings can. Turning the requirement on
/// acts like cancelling the consent of every feature that has none, and sends the consent state. Lifting it acts like giving these
/// features their consent, but nothing is sent and none of it is remembered for the next requirement.
- (void)applyConsentRequirement:(BOOL)requiresConsent;
/// Reads the temporary consent mode and a consent for every feature from the configuration. Called before anything is recorded.
- (void)readTempConsentMode:(CountlyConfig *)config;
/// Called before the device ID changes without merge. In temporary consent mode the features say their last word for a user who gave the
/// consent, and forget the user.
- (void)forgetUserBeforeDeviceIDChange;
/// Called after a device ID change without merge, once the SDK resumed. Starts the automatic features for a user who has not decided.
- (void)startAutomaticFeaturesWhileUndecided;
- (BOOL)hasAnyConsent;
- (void)sendConsents;

@end
