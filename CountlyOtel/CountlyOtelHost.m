// CountlyOtelHost.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelInternal.h"
#import "CountlyOtelHost.h"
#import <os/lock.h>

@interface CountlyOtelOwner ()
@property (nonatomic, copy) NSString* appKey;
@property (atomic, copy, nullable) NSString* deviceID;
@property (nonatomic, copy, nullable) NSString* appVersion;
@property (nonatomic) NSUInteger consentGeneration;
@end

@implementation CountlyOtelOwner

- (instancetype)ownerWithDeviceID:(NSString *)deviceID appVersion:(NSString *)appVersion
{
    CountlyOtelOwner* owner = CountlyOtelOwner.new;
    owner.appKey = self.appKey;
    owner.deviceID = deviceID;
    owner.appVersion = appVersion;
    owner.consentGeneration = self.consentGeneration;
    return owner;
}

@end

static void* s_observationContext = &s_observationContext;

@implementation CountlyOtelHost
{
    // held while the watched objects change, never together with a call into them that can notify
    NSLock* _attachLock;
    CountlyConsentManager* _consentManager;
    CountlyDeviceInfo* _deviceInfo;
    CountlyConnectionManager* _connectionManager;

    os_unfair_lock _stateLock;
    CountlyOtelOwner* _owner;
    BOOL _hasConsent;
    NSUInteger _consentGeneration;
    // the consents of earlier users, which a later withdrawal does not end
    NSMutableIndexSet* _earlierUserGenerations;
    NSUInteger _userChangeCount;
    NSMutableArray<CountlyOtelOwner *>* _ownersWithoutDeviceID;
}

/// Creates a host that watches the SDK from the first question on.
- (instancetype)init
{
    if (self = [super init])
    {
        _attachLock = NSLock.new;
        _stateLock = OS_UNFAIR_LOCK_INIT;
        _earlierUserGenerations = NSMutableIndexSet.new;
        _ownersWithoutDeviceID = NSMutableArray.new;
        _userChangeCount = CountlyCommon.sharedInstance.deviceIDChangeWithoutMergeCount;
    }

    return self;
}

- (void)dealloc
{
    [self detach];
}

- (void)invalidate
{
    self.consentWithdrawalHandler = nil;
    self.ownerAvailableHandler = nil;
    [_attachLock lock];
    [self detach];
    [_attachLock unlock];
}

- (CountlyOtelOwner *)currentOwner
{
    CountlyConsentManager* consentManager = [self attachedConsentManager];
    if (!consentManager || !CountlyServerConfig.sharedInstance.trackingEnabled)
        return nil;

    os_unfair_lock_lock(&_stateLock);
    BOOL isCurrent = _hasConsent == consentManager.consentForPerformanceMonitoring;
    CountlyOtelOwner* owner = _owner;
    os_unfair_lock_unlock(&_stateLock);
    if (isCurrent)
        return owner;

    [self refresh];
    os_unfair_lock_lock(&_stateLock);
    owner = _owner;
    os_unfair_lock_unlock(&_stateLock);
    return owner;
}

- (CountlyOtelOwner *)ownerWithoutWaiting
{
    if (!os_unfair_lock_trylock(&_stateLock))
        return nil;

    CountlyOtelOwner* owner = _owner;
    os_unfair_lock_unlock(&_stateLock);
    return owner;
}

- (BOOL)mayExportRecordOf:(CountlyOtelOwner *)owner
{
    BOOL hasConsent = [self attachedConsentManager].consentForPerformanceMonitoring;
    return (hasConsent || [self isRecordOfEarlierUser:owner]) && [self isConsentStandingForRecordOf:owner];
}

- (BOOL)isConsentStandingForRecordOf:(CountlyOtelOwner *)owner
{
    os_unfair_lock_lock(&_stateLock);
    BOOL isStanding = (_hasConsent && owner.consentGeneration == _consentGeneration) || [_earlierUserGenerations containsIndex:owner.consentGeneration];
    os_unfair_lock_unlock(&_stateLock);
    return isStanding;
}

/// Whether a record was made with the consent of a user before the last device ID change without merge. They never withdrew it, so it still counts after the change has asked the new user again.
- (BOOL)isRecordOfEarlierUser:(CountlyOtelOwner *)owner
{
    os_unfair_lock_lock(&_stateLock);
    BOOL isEarlier = [_earlierUserGenerations containsIndex:owner.consentGeneration];
    os_unfair_lock_unlock(&_stateLock);
    return isEarlier;
}

- (BOOL)isDeviceIDTemporary
{
    return [self attachedConsentManager] && CountlyDeviceInfo.sharedInstance.isDeviceIDTemporary;
}

- (BOOL)isNetworkingEnabled
{
    return CountlyServerConfig.sharedInstance.networkingEnabled;
}

- (NSString *)serverURL
{
    NSString* host = CountlyConnectionManager.sharedInstance.host;
    while ([host hasSuffix:@"/"])
        host = [host substringToIndex:host.length - 1];

    return host.length ? host : nil;
}

/// The consent manager of the running SDK, watched from the first call after each start, or nil until the start is done. Before that the consent reads as given although it is still to be required, and the objects of the SDK that are created now would log, which can lead back here.
- (CountlyConsentManager *)attachedConsentManager
{
    CountlyConsentManager* consentManager = CountlyCommon.sharedInstance.hasFinishedInit ? CountlyConsentManager.sharedInstance : nil;

    [_attachLock lock];
    BOOL isAttached = consentManager == _consentManager;
    BOOL wasHalted = !isAttached && _consentManager;
    if (!isAttached)
    {
        [self detach];
        if (consentManager)
            [self attachTo:consentManager];
    }
    [_attachLock unlock];

    // what was recorded before a halt does not belong to the start that follows it, which can have another server
    if (wasHalted)
        [self withdrawConsent];
    if (!isAttached)
        [self refresh];

    return consentManager;
}

/// Ends the consent everything was recorded with until now.
- (void)withdrawConsent
{
    os_unfair_lock_lock(&_stateLock);
    BOOL hadConsent = _hasConsent;
    _hasConsent = NO;
    _owner = nil;
    BOOL hadRecords = hadConsent || _earlierUserGenerations.count;
    if (hadConsent)
        _consentGeneration++;
    [_earlierUserGenerations removeAllIndexes];
    [_ownersWithoutDeviceID removeAllObjects];
    os_unfair_lock_unlock(&_stateLock);

    void (^handler)(void) = hadRecords ? self.consentWithdrawalHandler : nil;
    if (handler)
        handler();
}

/// Watches the objects of the running SDK. The caller holds the attach lock.
- (void)attachTo:(CountlyConsentManager *)consentManager
{
    _consentManager = consentManager;
    _deviceInfo = CountlyDeviceInfo.sharedInstance;
    _connectionManager = CountlyConnectionManager.sharedInstance;

    [_consentManager addObserver:self forKeyPath:NSStringFromSelector(@selector(consentForPerformanceMonitoring)) options:0 context:s_observationContext];
    [_consentManager addObserver:self forKeyPath:NSStringFromSelector(@selector(requiresConsent)) options:0 context:s_observationContext];
    [_deviceInfo addObserver:self forKeyPath:NSStringFromSelector(@selector(deviceID)) options:0 context:s_observationContext];
    [_connectionManager addObserver:self forKeyPath:NSStringFromSelector(@selector(appKey)) options:0 context:s_observationContext];
}

/// Stops watching the objects of the SDK. The caller holds the attach lock, except in dealloc.
- (void)detach
{
    [_consentManager removeObserver:self forKeyPath:NSStringFromSelector(@selector(consentForPerformanceMonitoring)) context:s_observationContext];
    [_consentManager removeObserver:self forKeyPath:NSStringFromSelector(@selector(requiresConsent)) context:s_observationContext];
    [_deviceInfo removeObserver:self forKeyPath:NSStringFromSelector(@selector(deviceID)) context:s_observationContext];
    [_connectionManager removeObserver:self forKeyPath:NSStringFromSelector(@selector(appKey)) context:s_observationContext];
    _consentManager = nil;
    _deviceInfo = nil;
    _connectionManager = nil;
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary<NSKeyValueChangeKey, id> *)change context:(void *)context
{
    if (context != s_observationContext)
    {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }

    [self refresh];
}

/// Reads the state of the SDK again. The state is read under the lock that guards the result, so two changes at once cannot leave the older one in place.
- (void)refresh
{
    [_attachLock lock];
    CountlyConsentManager* consentManager = _consentManager;
    CountlyDeviceInfo* deviceInfo = _deviceInfo;
    CountlyConnectionManager* connectionManager = _connectionManager;
    [_attachLock unlock];

    os_unfair_lock_lock(&_stateLock);
    NSUInteger userChangeCount = CountlyCommon.sharedInstance.deviceIDChangeWithoutMergeCount;
    if (userChangeCount != _userChangeCount && _hasConsent)
    {
        [_earlierUserGenerations addIndex:_consentGeneration];
        _consentGeneration++;
    }
    _userChangeCount = userChangeCount;

    BOOL hadConsent = _hasConsent;
    _hasConsent = consentManager.consentForPerformanceMonitoring;
    BOOL isWithdrawn = hadConsent && !_hasConsent;
    if (isWithdrawn)
        _consentGeneration++;

    NSString* appKey = connectionManager.appKey;
    NSString* deviceID = [deviceInfo.deviceID isEqualToString:CLYTemporaryDeviceID] ? nil : deviceInfo.deviceID;
    if (deviceID.length)
    {
        for (CountlyOtelOwner* owner in _ownersWithoutDeviceID)
            owner.deviceID = deviceID;
        [_ownersWithoutDeviceID removeAllObjects];
    }

    BOOL hadOwner = _owner.deviceID != nil;
    _owner = nil;
    if (_hasConsent && appKey.length)
    {
        _owner = CountlyOtelOwner.new;
        _owner.appKey = appKey;
        _owner.deviceID = deviceID;
        _owner.appVersion = CountlyDeviceInfo.appVersion;
        _owner.consentGeneration = _consentGeneration;
        if (!deviceID.length)
            [_ownersWithoutDeviceID addObject:_owner];
    }
    BOOL isOwnerNew = !hadOwner && _owner.deviceID;
    os_unfair_lock_unlock(&_stateLock);

    void (^withdrawalHandler)(void) = isWithdrawn ? self.consentWithdrawalHandler : nil;
    if (withdrawalHandler)
        withdrawalHandler();

    void (^availableHandler)(void) = isOwnerNew ? self.ownerAvailableHandler : nil;
    if (availableHandler)
        availableHandler();
}

@end
