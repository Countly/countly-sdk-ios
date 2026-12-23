// CountlyPersistency.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>
#import "Resettable.h"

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
/// Has to be given also when consents are not required, unlike every other consent.
@property (nonatomic, readonly) BOOL consentForSessionReplay;
/// The taps a Behaviour study records, on top of the session replay consent.
@property (nonatomic, readonly) BOOL consentForClicks;


+ (instancetype)sharedInstance;
- (void)giveConsentForFeatures:(NSArray *)features;
- (void)giveAllConsents;
- (void)cancelConsentForFeatures:(NSArray *)features;
- (void)cancelConsentForAllFeatures;
/// Forgets every given consent at a device ID change without merge, and sends no consent request. While consent is required it also
/// stops the features, otherwise they keep working for the next user.
- (void)cancelConsentForAllFeaturesWithoutSendingConsentsRequest;
/// Changes on the main thread whether consent is required while the SDK runs, as SDK behavior settings can. Turning the requirement on
/// acts like cancelling the consent of every feature that has none, and sends the consent state. Lifting it acts like giving these
/// features their consent, but nothing is sent and none of it is remembered for the next requirement.
- (void)applyConsentRequirement:(BOOL)requiresConsent;
- (BOOL)hasAnyConsent;
- (void)sendConsents;

@end
