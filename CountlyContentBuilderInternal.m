// CountlyContent.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.
#import "CountlyContentBuilderInternal.h"
#import "CountlyWebViewManager.h"

//TODO: improve logging, check edge cases
NSString* const kCountlyEndpointContent = @"/o/sdk/content";
NSString* const kCountlyCBFetchContent  = @"queue";
NSString* const kCountlyCBKeyCampaignID = @"campaign_id";
NSString* const kCountlyCBSurveyAnswerKeyPrefix = @"answ-";
NSString* const kCountlyContentTriggerKeySession = @"[CLY]_session";
NSString* const kCountlyContentTriggerKeyUserProperties = @"[CLY]_property_update";
NSString* const kCountlyContentTriggerKeyCrash = @"[CLY]_crash";
NSString* const kCountlyContentTriggerKeyConsent = @"[CLY]_consent";
#if (TARGET_OS_IOS || TARGET_OS_VISION)
static const NSTimeInterval kCountlyCTQueueCheckInterval = 0.5;
static const NSUInteger kCountlyCTQueueChecks = 5;
static const NSTimeInterval kCountlyCTContentRetryInterval = 1.0;
static const NSUInteger kCountlyCTContentRequests = 3;
static const NSUInteger kCountlyCTEarlyTriggerLimit = 50;
static const long long kCountlyCTGapSpecificMs = 10000;
static const long long kCountlyCTGapNonSpecificMs = 60000;

/// Whether a stored content trigger time, in milliseconds, is inside the given gap. A time in the future is not.
static BOOL CountlyContentTriggerInGap(id time, long long now, long long gap)
{
    if (![time isKindOfClass:NSNumber.class])
        return NO;

    long long timeMs = [time longLongValue];
    return now >= timeMs && now - timeMs < gap;
}
#endif
#if (TARGET_OS_IOS || TARGET_OS_VISION)
static const NSTimeInterval kCountlyCBDefaultZoneTimerInterval = 30.0;
#endif

@interface CountlyContentBuilderInternal ()
// 'atomic' rather than the 'nonatomic' used elsewhere here: an event can be recorded on one thread
// while the setter runs on another, and the dictionary is always replaced whole rather than
// mutated, so a reader either sees the old segmentation or the complete new one.
@property (atomic, copy) NSDictionary<NSString *, id> *contentSegmentation;
@end

@implementation CountlyContentBuilderInternal {
    BOOL _isRequestQueueLocked;
    BOOL _isCurrentlyContentShown;
    BOOL _refreshRunnablePending;
    BOOL _contentZoneWanted;
    BOOL _contentZoneExited;
    BOOL _behaviorSettingsSettled;
    BOOL _behaviorSettingsEntryDone;
    // content trigger rounds, main queue only
    BOOL _triggerRoundRunning;
    BOOL _triggerRoundPending;
    NSUInteger _contentTriggerChain;
    NSUInteger _triggerGeneration;
    NSMutableArray<NSDictionary *> *_earlyTriggers;
    // Bumped per presentation claim, so a deferred teardown can tell if a newer one took the slot.
    NSUInteger _presentationSequence;
    NSTimer *_requestTimer;
    NSTimer *_minuteTimer;
    dispatch_queue_t _contentQueue;
#if (TARGET_OS_IOS || TARGET_OS_VISION)
    // The presented content's manager, retained so the zone can close it. Main thread only.
    // Guarded: CountlyWebViewManager only exists on iOS/visionOS, and this file builds everywhere.
    CountlyWebViewManager *_webViewManager;
#endif
}

#if (TARGET_OS_IOS || TARGET_OS_VISION)
+ (instancetype)sharedInstance {
    static CountlyContentBuilderInternal *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init
{
    if (self = [super init])
    {
        self.zoneTimerInterval = kCountlyCBDefaultZoneTimerInterval;
        _requestTimer = nil;
        _isCurrentlyContentShown = NO;
        _contentQueue = dispatch_queue_create("ly.countly.content.queue", DISPATCH_QUEUE_SERIAL);
        _contentInitialDelay = 4;
        _earlyTriggers = NSMutableArray.new;
    }
    
    return self;
}

#pragma mark - Thread-safe flag helpers

// Every BOOL flag below (_isRequestQueueLocked, _isCurrentlyContentShown,
// _refreshRunnablePending) is accessed only through these helpers so all reads/writes are
// serialized on the single serial _contentQueue. The blocks capture the raw ivar pointer,
// which is safe because this class is a never-released singleton (its ivars outlive any
// queued block).
- (BOOL)readFlag:(BOOL *)flag {
    if (!_contentQueue) {
        return *flag;
    }
    __block BOOL value = NO;
    dispatch_sync(_contentQueue, ^{
        value = *flag;
    });
    return value;
}

- (void)writeFlag:(BOOL *)flag value:(BOOL)value {
    if (!_contentQueue) {
        *flag = value;
        return;
    }
    dispatch_async(_contentQueue, ^{
        *flag = value;
    });
}

// Atomically set *flag to YES if it was NO. Returns YES only for the caller that made the
// NO->YES transition, so exactly one caller "wins" a contended flag.
- (BOOL)testAndSetFlag:(BOOL *)flag {
    __block BOOL acquired = NO;
    if (!_contentQueue) {
        if (!*flag) { *flag = YES; acquired = YES; }
        return acquired;
    }
    dispatch_sync(_contentQueue, ^{
        if (!*flag) { *flag = YES; acquired = YES; }
    });
    return acquired;
}

- (BOOL)isRequestQueueLockedThreadSafe {
    return [self readFlag:&_isRequestQueueLocked];
}

- (void)setRequestQueueLockedThreadSafe:(BOOL)locked {
    [self writeFlag:&_isRequestQueueLocked value:locked];
}

// Atomically claim the single "content is shown" slot. Returns YES if the caller acquired it,
// NO if content is already shown or a racing fetch already claimed it, in which case the caller
// MUST NOT present another web view. Previously the flag was set only when the web view was
// presented (after a network round trip), so two near-simultaneous fetches could both pass the
// guard and present two overlapping web views; this test-and-set closes that window.
- (BOOL)tryBeginContentPresentation {
    __block BOOL acquired = NO;

    if (!_contentQueue) {
        if (!_isCurrentlyContentShown) { _isCurrentlyContentShown = YES; _presentationSequence++; acquired = YES; }
        return acquired;
    }

    dispatch_sync(_contentQueue, ^{
        if (!self->_isCurrentlyContentShown) {
            self->_isCurrentlyContentShown = YES;
            self->_presentationSequence++;
            acquired = YES;
        }
    });

    return acquired;
}

- (NSUInteger)currentPresentationSequence {
    if (!_contentQueue) {
        return _presentationSequence;
    }
    __block NSUInteger value = 0;
    dispatch_sync(_contentQueue, ^{
        value = self->_presentationSequence;
    });
    return value;
}

// Release the content slot (called when the shown web view is dismissed, or on reset) so the
// next zone cycle can present again.
- (void)endContentPresentation {
    [self writeFlag:&_isCurrentlyContentShown value:NO];
}

- (BOOL)isContentShownThreadSafe {
    return [self readFlag:&_isCurrentlyContentShown];
}

// Whether a zone re-entry is scheduled. Read by tests.
- (BOOL)isZoneReentryTimerArmed {
    return _minuteTimer != nil;
}

- (void)enterContentZone {

    if([self isContentShownThreadSafe]){
        CLY_LOG_D(@"%s a content is already shown, skipping this untagged enter", __FUNCTION__);
        return;
    }

    [self enterContentZone:@[]];
}

- (void)enterContentZone:(NSArray<NSString *> *)tags {
    if([self isContentShownThreadSafe]){
        CLY_LOG_D(@"%s a content is already shown, skipping this tagged enter, tagCount: [%lu]", __FUNCTION__, (unsigned long)tags.count);
        return;
    }

    [_minuteTimer invalidate];
    _minuteTimer = nil;
    
    if (!CountlyConsentManager.sharedInstance.consentForContent)
    {
        CLY_LOG_V(@"%s no consent given for content, skipping the content zone enter", __FUNCTION__);
        return;
    }

    [self writeFlag:&_contentZoneWanted value:YES];
    [self writeFlag:&_contentZoneExited value:NO];
    
    if(_requestTimer != nil) {
        CLY_LOG_W(@"%s already entered the content zone, please exit from the content zone first to start again", __FUNCTION__);
        return;
    }
    
    self.currentTags = tags;
    int contentDelay = 0;
    
    if (CountlyCommon.sharedInstance.timeSinceLaunch < _contentInitialDelay) {
        contentDelay = _contentInitialDelay;
    }
    
    CLY_LOG_D(@"%s content zone entered, tagCount: [%lu], initialDelay: [%d] seconds, zoneTimerInterval: [%.1f] seconds", __FUNCTION__, (unsigned long)tags.count, contentDelay, self.zoneTimerInterval);
    
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(contentDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^
    {
        [self fetchContents];;
        self->_requestTimer = [NSTimer scheduledTimerWithTimeInterval:self->_zoneTimerInterval
                                                         target:self
                                                       selector:@selector(fetchContents)
                                                       userInfo:nil
                                                        repeats:YES];
    });
}

- (void)enterContentZoneOfBehaviorSettings {
    if ([self readFlag:&_behaviorSettingsEntryDone])
        return;

    [self writeFlag:&_behaviorSettingsEntryDone value:!CountlyConsentManager.sharedInstance.isUndecided];
    if (CountlyServerConfig.sharedInstance.enterContentZone)
        [self enterContentZone:@[]];
}

- (void)forgetEarlyTriggers {
    // behind the triggers that are on their way to the main queue
    dispatch_async(dispatch_get_main_queue(), ^{
        [self->_earlyTriggers removeAllObjects];
    });
}

- (void)exitContentZone {
    CLY_LOG_I(@"%s exiting the content zone and taking the content off screen", __FUNCTION__);
    [self writeFlag:&_contentZoneWanted value:NO];
    [self writeFlag:&_contentZoneExited value:YES];
    [self clearContentState];
    // Also takes the content off screen. Internal cycles use clearContentState instead.
    [self closeShownContent];
}

// Dismisses the content on screen and frees the presentation slot, in one main-queue turn.
// The slot is deliberately not released earlier: that would let a fetch present a second web view
// mid-teardown.
- (void)closeShownContent {
    // Synchronous when already on the main thread, which is where exitContentZone is called from in
    // practice. Deferring the slot release would leave it claimed for the rest of the turn, so an
    // exitContentZone immediately followed by enterContentZone would silently no-op and dead-end
    // the zone.
    if ([NSThread isMainThread]) {
        [self tearDownShownContent];
        return;
    }

    NSUInteger requestedForSequence = [self currentPresentationSequence];

    dispatch_async(dispatch_get_main_queue(), ^{
        if ([self currentPresentationSequence] != requestedForSequence) {
            // A newer presentation owns the slot now; it is not ours to tear down.
            CLY_LOG_D(@"%s a newer presentation superseded this close request, skipping", __FUNCTION__);
            return;
        }

        [self tearDownShownContent];
    });
}

// Main thread only.
- (void)tearDownShownContent {
    CountlyWebViewManager *manager = self->_webViewManager;
    if (manager) {
        CLY_LOG_I(@"%s closing the currently shown content", __FUNCTION__);
        // Cleared first so the dismiss block skips re-arming the zone for an SDK-initiated close.
        self->_webViewManager = nil;
        [manager closeWebView];
    }

    // Released even with nothing retained, so a stranded claim cannot dead-end later enters.
    [self endContentPresentation];
}

- (void)changeContent:(NSArray<NSString *> *)tags {
    if (![tags isEqualToArray:self.currentTags]) {
        CLY_LOG_D(@"%s the tags changed, restarting the content zone, newTagCount: [%lu], oldTagCount: [%lu]", __FUNCTION__, (unsigned long)tags.count, (unsigned long)self.currentTags.count);
        [self exitContentZone];
        [self enterContentZone:tags];
    }
}

- (void)previewContent:(NSString *)contentId {
    CLY_LOG_D(@"%s fetching a content for preview, contentId: [%@]", __FUNCTION__, contentId);
    [self fetchContents:nil contentId:contentId];
}

- (void)refreshContentZone {
    if (![CountlyServerConfig.sharedInstance refreshContentZoneEnabled])
    {
        CLY_LOG_D(@"%s the content zone refresh is disabled by the server config, skipping", __FUNCTION__);
        return;
    }
    if([self isContentShownThreadSafe]){
        CLY_LOG_D(@"%s a content is already shown, skipping this content zone refresh", __FUNCTION__);
        return;
    }

    // Coalesce refreshes: only one refresh runnable may be pending at a time. Without this,
    // multiple refreshContentZone calls before the request queue flushes each append a runnable
    // (addQueueFlushRunnable does not dedup); they then all fire together and trigger N
    // concurrent content fetches (a burst against the edge) whose extra results are discarded.
    if (![self testAndSetFlag:&_refreshRunnablePending]) {
        CLY_LOG_D(@"%s a content refresh is already pending, skipping this duplicate refresh", __FUNCTION__);
        return;
    }

    __weak typeof(self) weakSelf = self;
    [CountlyConnectionManager.sharedInstance addQueueFlushRunnable:^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        // Clear the pending flag first so a refresh requested during/after this flush can
        // schedule the next one.
        [strongSelf writeFlag:&strongSelf->_refreshRunnablePending value:NO];
        CLY_LOG_D(@"%s the request queue flushed, will re-fetch contents", __FUNCTION__);
        // State only: a refresh must never pull content off screen
        [strongSelf clearContentState];
        [strongSelf enterContentZone];
    }];
    [CountlyConnectionManager.sharedInstance attemptToSendStoredRequests];
}

#pragma mark - Content triggers

- (void)onContentTriggerWithKey:(NSString *)key viewName:(NSString *)viewName viewEnd:(BOOL)viewEnd properties:(NSArray<NSString *> *)properties customEvent:(BOOL)customEvent
{
    if (!key.length)
        return;

    NSMutableDictionary *trigger = NSMutableDictionary.new;
    trigger[@"k"] = key;
    trigger[@"n"] = viewName;
    trigger[@"end"] = @(viewEnd);
    trigger[@"p"] = properties;
    trigger[@"c"] = @(customEvent);
    NSDictionary *recorded = trigger.copy;

    // once the settings of this run are in, what matches nothing is dropped here, so the main queue only gets triggers
    if ([self readFlag:&_behaviorSettingsSettled] && ![self contentTriggerMatch:recorded])
        return;

    dispatch_async(dispatch_get_main_queue(), ^{
        [self handleContentTrigger:recorded];
    });
}

- (void)behaviorSettingsSettled:(BOOL)answered enterContentZone:(BOOL)enterContentZone
{
    dispatch_async(dispatch_get_main_queue(), ^{
        NSArray<NSDictionary *> *early = self->_earlyTriggers.copy;
        [self->_earlyTriggers removeAllObjects];
        if ([self readFlag:&self->_behaviorSettingsSettled])
            return;

        [self writeFlag:&self->_behaviorSettingsSettled value:YES];
        if (!answered)
            return;

        if (enterContentZone && ![self readFlag:&self->_contentZoneWanted] && ![self readFlag:&self->_contentZoneExited])
        {
            CLY_LOG_D(@"%s no behavior settings were stored at start, and the first answer has 'ecz' on, entering the content zone", __FUNCTION__);
            [self enterContentZone:@[]];
        }

        for (NSDictionary *trigger in early)
        {
            if ([self contentTriggerMatch:trigger])
            {
                CLY_LOG_D(@"%s [%@] was recorded before the behavior settings arrived", __FUNCTION__, trigger[@"k"]);
                [self handleContentTrigger:trigger];
                return;
            }
        }
    });
}

- (void)updateZoneTimerInterval:(NSTimeInterval)zoneTimerInterval
{
    self.zoneTimerInterval = zoneTimerInterval;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->_requestTimer || self->_requestTimer.timeInterval == zoneTimerInterval)
            return;

        CLY_LOG_D(@"%s the zone timer interval changed, restarting the zone timer, interval: [%.1f] seconds", __FUNCTION__, zoneTimerInterval);
        [self->_requestTimer invalidate];
        self->_requestTimer = [NSTimer scheduledTimerWithTimeInterval:zoneTimerInterval target:self selector:@selector(fetchContents) userInfo:nil repeats:YES];
    });
}

/// Whether what was recorded is a content trigger: the gap keys it keeps its gap for, under "keys", and the gap in
/// milliseconds, under "gap", or nil when it is not one. When the behavior settings carry content triggers, only they
/// decide, and only while the content zone is wanted. Otherwise a custom event key in the journey trigger events and a
/// view name in the journey trigger views decide, also while the content zone is not wanted.
- (NSDictionary *)contentTriggerMatch:(NSDictionary *)trigger
{
    CountlyServerConfig *settings = CountlyServerConfig.sharedInstance;
    NSString *key = trigger[@"k"];
    NSString *viewName = trigger[@"n"];
    BOOL isView = [key isEqualToString:kCountlyReservedEventView];
    NSString *viewSuffix = isView && [trigger[@"end"] boolValue] ? @":end" : @"";

    if (settings.hasContentTriggers)
    {
        if (![self readFlag:&_contentZoneWanted])
            return nil;

        if (isView && viewName && [settings.contentTriggerViews containsObject:viewName])
            return @{@"keys": @[[NSString stringWithFormat:@"v:%@%@", viewName, viewSuffix]], @"gap": @(kCountlyCTGapSpecificMs)};

        if ([key isEqualToString:kCountlyContentTriggerKeyUserProperties])
        {
            NSMutableArray<NSString *> *gapKeys = NSMutableArray.new;
            for (NSString *property in (NSArray *)trigger[@"p"])
            {
                if ([settings.contentTriggerProperties containsObject:property])
                    [gapKeys addObject:[@"p:" stringByAppendingString:property]];
            }
            if (gapKeys.count)
                return @{@"keys": gapKeys, @"gap": @(kCountlyCTGapSpecificMs)};
        }

        if (![settings.contentTriggerKeys containsObject:key])
            return nil;

        BOOL nonSpecific = isView || [key isEqualToString:kCountlyContentTriggerKeyUserProperties] || [key isEqualToString:kCountlyContentTriggerKeyCrash];
        return @{@"keys": @[[key stringByAppendingString:viewSuffix]], @"gap": @(nonSpecific ? kCountlyCTGapNonSpecificMs : kCountlyCTGapSpecificMs)};
    }

    if (isView)
    {
        if (viewName && [settings isJourneyTriggerView:viewName])
            return @{@"keys": @[[NSString stringWithFormat:@"v:%@%@", viewName, viewSuffix]], @"gap": @(kCountlyCTGapSpecificMs)};
        return nil;
    }

    if ([trigger[@"c"] boolValue] && [settings isJourneyTriggerEvent:key])
        return @{@"keys": @[key], @"gap": @(kCountlyCTGapSpecificMs)};

    return nil;
}

/// Main queue only. Starts a content trigger round for what was recorded when it is a content trigger, content can be
/// shown, and the same trigger is outside its gap. A trigger during a running round only makes one more round follow it.
- (void)handleContentTrigger:(NSDictionary *)trigger
{
    NSDictionary *match = [self contentTriggerMatch:trigger];
    if (!match)
    {
        [self rememberEarlyTrigger:trigger];
        return;
    }

    if ([self readFlag:&_contentZoneExited] || !CountlyConsentManager.sharedInstance.consentForContent || CountlyDeviceInfo.sharedInstance.isDeviceIDTemporary)
    {
        CLY_LOG_D(@"%s [%@] is a content trigger, but content can not be shown now, so it is not asked for", __FUNCTION__, trigger[@"k"]);
        return;
    }

    if (![self claimContentTriggerGap:match])
    {
        CLY_LOG_D(@"%s [%@] started a round less than [%lld] seconds ago", __FUNCTION__, trigger[@"k"], [match[@"gap"] longLongValue] / 1000);
        return;
    }

    if (_triggerRoundRunning)
    {
        CLY_LOG_D(@"%s [%@] matched while a round is running, one more round follows it", __FUNCTION__, trigger[@"k"]);
        _triggerRoundPending = YES;
        return;
    }

    CLY_LOG_D(@"%s [%@] matched, sending the queued requests and asking for content", __FUNCTION__, trigger[@"k"]);
    [self startContentTriggerRound];
}

/// Main queue only. Keeps what was recorded before the behavior settings answer of this run arrived.
- (void)rememberEarlyTrigger:(NSDictionary *)trigger
{
    if ([self readFlag:&_behaviorSettingsSettled] || _earlyTriggers.count >= kCountlyCTEarlyTriggerLimit || [_earlyTriggers containsObject:trigger])
        return;

    [_earlyTriggers addObject:trigger];
}

/// Whether a matched trigger may start a round now. When it may, the time of the round is stored, so the gap holds
/// after a restart. Times older than the longest gap are dropped.
- (BOOL)claimContentTriggerGap:(NSDictionary *)match
{
    long long now = (long long)(NSDate.date.timeIntervalSince1970 * 1000);
    long long gap = [match[@"gap"] longLongValue];
    NSDictionary *stored = [CountlyPersistency.sharedInstance retrieveContentTriggerGaps];

    BOOL allInGap = YES;
    for (NSString *gapKey in (NSArray *)match[@"keys"])
    {
        if (!CountlyContentTriggerInGap(stored[gapKey], now, gap))
        {
            allInGap = NO;
            break;
        }
    }
    if (allInGap)
        return NO;

    NSMutableDictionary *kept = NSMutableDictionary.new;
    [stored enumerateKeysAndObjectsUsingBlock:^(id gapKey, id time, BOOL *stop) {
        if (CountlyContentTriggerInGap(time, now, kCountlyCTGapNonSpecificMs))
            kept[gapKey] = time;
    }];
    for (NSString *gapKey in (NSArray *)match[@"keys"])
        kept[gapKey] = @(now);

    [CountlyPersistency.sharedInstance storeContentTriggerGaps:kept];
    return YES;
}

/// Main queue only. Moves the recorded events into the request queue, sends the queue, and asks for content once the
/// requests queued until now are sent.
- (void)startContentTriggerRound
{
    _triggerRoundRunning = YES;
    _triggerRoundPending = NO;

    [CountlyConnectionManager.sharedInstance sendEvents];

    NSString *lastQueued = [CountlyPersistency.sharedInstance lastItemInQueue];
    if (!lastQueued)
    {
        [self requestTriggeredContent:++_contentTriggerChain attempt:1];
        [self endContentTriggerRound];
        return;
    }

    NSUInteger remaining = [CountlyPersistency.sharedInstance queuedRequestCountUpToItem:lastQueued];
    NSUInteger generation = _triggerGeneration;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kCountlyCTQueueCheckInterval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self waitForTriggerQueue:lastQueued previousRemaining:remaining checksWithoutProgress:0 generation:generation];
    });
}

/// Main queue only. Checks every kCountlyCTQueueCheckInterval whether the requests queued when the round started are
/// sent, and asks for content once they are. When none of them is sent for kCountlyCTQueueChecks checks in a row (a
/// request on its way, the backoff mechanism or a failed request holds them back), or temporary device ID mode starts,
/// the round ends without asking for content, and the content zone timer picks the content up.
- (void)waitForTriggerQueue:(NSString *)lastQueued previousRemaining:(NSUInteger)previousRemaining checksWithoutProgress:(NSUInteger)checksWithoutProgress generation:(NSUInteger)generation
{
    if (generation != _triggerGeneration)
        return;

    if (CountlyDeviceInfo.sharedInstance.isDeviceIDTemporary)
    {
        CLY_LOG_D(@"%s temporary device ID mode started, the round ends without a content request", __FUNCTION__);
        [self endContentTriggerRound];
        return;
    }

    NSUInteger remaining = [CountlyPersistency.sharedInstance queuedRequestCountUpToItem:lastQueued];
    if (remaining == 0)
    {
        [self requestTriggeredContent:++_contentTriggerChain attempt:1];
        [self endContentTriggerRound];
        return;
    }

    NSUInteger withoutProgress = remaining < previousRemaining ? 0 : checksWithoutProgress + 1;
    if (withoutProgress >= kCountlyCTQueueChecks)
    {
        CLY_LOG_D(@"%s the queued requests could not be sent in time, the round ends without a content request", __FUNCTION__);
        [self endContentTriggerRound];
        return;
    }

    [CountlyConnectionManager.sharedInstance proceedOnQueue];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kCountlyCTQueueCheckInterval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self waitForTriggerQueue:lastQueued previousRemaining:remaining checksWithoutProgress:withoutProgress generation:generation];
    });
}

/// Main queue only. Sends the content request of a round. When it brings no content, it is sent again
/// kCountlyCTContentRetryInterval later, up to kCountlyCTContentRequests requests, because the server may still be
/// processing what triggered it. A newer round's content request stops the remaining ones of an older round.
- (void)requestTriggeredContent:(NSUInteger)chain attempt:(NSUInteger)attempt
{
    if (chain != _contentTriggerChain)
        return;

    if ([self isContentShownThreadSafe])
    {
        CLY_LOG_D(@"%s content is already shown, no content request is sent", __FUNCTION__);
        return;
    }

    BOOL zoneNeeded = CountlyServerConfig.sharedInstance.hasContentTriggers;
    if ([self readFlag:&_contentZoneExited] || (zoneNeeded && ![self readFlag:&_contentZoneWanted]))
    {
        CLY_LOG_D(@"%s the content zone is not wanted now, no content request is sent", __FUNCTION__);
        return;
    }

    CLY_LOG_D(@"%s sending content request [%lu] of [%lu]", __FUNCTION__, (unsigned long)attempt, (unsigned long)kCountlyCTContentRequests);
    [self fetchContents:^{
        if (attempt >= kCountlyCTContentRequests)
            return;

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kCountlyCTContentRetryInterval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self requestTriggeredContent:chain attempt:attempt + 1];
        });
    } contentId:nil];
}

/// Main queue only. Ends the queue part of a round, and starts the round a trigger during it asked for.
- (void)endContentTriggerRound
{
    _triggerRoundRunning = NO;
    if (!_triggerRoundPending)
        return;

    _triggerRoundPending = NO;
    NSUInteger generation = _triggerGeneration;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (generation == self->_triggerGeneration)
            [self startContentTriggerRound];
    });
}

#pragma mark - Private Methods

- (void)clearContentState {
    [_requestTimer invalidate];
    _requestTimer = nil;

    [_minuteTimer invalidate];
    _minuteTimer = nil;
    self.currentTags = nil;
    [self setRequestQueueLockedThreadSafe:NO];
}

- (void)resetInstance {
    CLY_LOG_I(@"%s resetting the content builder state", __FUNCTION__);
    [self clearContentState];
    // Also releases the shown slot. A second release here used to race its own deferred teardown:
    // freeing the slot early let a fetch claim it, which made the queued close skip and strand the
    // overlay with nothing left holding a reference to it.
    [self closeShownContent];
    [self writeFlag:&_refreshRunnablePending value:NO];
    [self writeFlag:&_contentZoneWanted value:NO];
    [self writeFlag:&_contentZoneExited value:NO];
    [self writeFlag:&_behaviorSettingsSettled value:NO];
    [self writeFlag:&_behaviorSettingsEntryDone value:NO];
    // a round of the halted run must not go on, nor start one for the next run
    _triggerGeneration++;
    _contentTriggerChain++;
    _triggerRoundRunning = NO;
    _triggerRoundPending = NO;
    [_earlyTriggers removeAllObjects];
    self.contentSegmentation = nil;
    // the singleton outlives halt, and a next start that applies no behavior settings never sets the interval
    self.zoneTimerInterval = kCountlyCBDefaultZoneTimerInterval;
}

#pragma mark - Global content segmentation

- (void)setGlobalContentSegmentation:(NSDictionary<NSString *, id> *)segmentation
{
    CLY_LOG_I(@"%s global content segmentation will be set, key count: [%lu], keys: [%@]", __FUNCTION__, (unsigned long)segmentation.count, segmentation.allKeys);
    CLY_LOG_D(@"%s global content segmentation value detail, segmentation: [%@]", __FUNCTION__, segmentation);

    if (!segmentation.count)
    {
        self.contentSegmentation = nil;
        return;
    }

    NSDictionary* filteredSegmentation = segmentation.cly_filterSupportedDataTypes;
    NSDictionary* truncatedSegmentation = [filteredSegmentation cly_truncated:@"Global content segmentation"];
    self.contentSegmentation = [truncatedSegmentation cly_limited:@"Global content segmentation"];
}

- (NSDictionary *)mergeGlobalContentSegmentationInto:(NSDictionary *)eventSegmentation
{
    NSDictionary* globalSegmentation = self.contentSegmentation;
    if (!globalSegmentation.count)
    {
        return eventSegmentation;
    }

    NSMutableDictionary* merged = globalSegmentation.mutableCopy;
    [merged addEntriesFromDictionary:eventSegmentation];

    NSUInteger maxSegmentationValues = CountlyCommon.sharedInstance.maxSegmentationValues;
    if (merged.count > maxSegmentationValues)
    {
        NSMutableArray* globalOnlyKeys = globalSegmentation.allKeys.mutableCopy;
        [globalOnlyKeys removeObjectsInArray:eventSegmentation.allKeys];
        NSUInteger droppedKeyCount = MIN(merged.count - maxSegmentationValues, globalOnlyKeys.count);
        NSArray* droppedKeys = [globalOnlyKeys subarrayWithRange:(NSRange){0, droppedKeyCount}];
        [merged removeObjectsForKeys:droppedKeys];

        CLY_LOG_D(@"%s global content segmentation exceeds the room the event leaves under the SDK segmentation value limit and will be trimmed, eventKeyCount: [%lu], limit: [%lu], droppedKeyCount: [%lu], droppedKeys: [%@]", __FUNCTION__, (unsigned long)eventSegmentation.count, (unsigned long)maxSegmentationValues, (unsigned long)droppedKeyCount, droppedKeys);
    }

    return merged;
}

- (NSDictionary *)globalContentSegmentationForFeedbackWidget
{
    NSDictionary* globalSegmentation = self.contentSegmentation;
    if (!globalSegmentation.count)
    {
        return @{};
    }

    NSSet<NSString *>* reservedKeys = [NSSet setWithArray:@[kCountlyFBKeyPlatform, kCountlyFBKeyAppVersion, kCountlyFBKeyWidgetID, kCountlyFBKeyClosed,
                                                            kCountlyFBKeyShown, kCountlyFBKeyRating, kCountlyFBKeyComment, kCountlyFBKeyEmail,
                                                            kCountlyFBKeyContactMe, kCountlyCBKeyCampaignID]];

    NSMutableDictionary* widgetSegmentation = globalSegmentation.mutableCopy;
    for (NSString* key in globalSegmentation)
    {
        if ([reservedKeys containsObject:key] || [key hasPrefix:kCountlyCBSurveyAnswerKeyPrefix])
            [widgetSegmentation removeObjectForKey:key];
    }

    if (widgetSegmentation.count != globalSegmentation.count)
    {
        CLY_LOG_D(@"%s keys the server reads as a widget answer or uses to route a widget event are left out of feedback widget events, droppedKeyCount: [%lu]", __FUNCTION__, (unsigned long)(globalSegmentation.count - widgetSegmentation.count));
    }

    return widgetSegmentation;
}

- (NSDictionary *)mergeGlobalContentSegmentationIntoFeedbackWidgetEvent:(NSDictionary *)eventSegmentation
{
    NSDictionary* widgetSegmentation = [self globalContentSegmentationForFeedbackWidget];
    if (!widgetSegmentation.count)
    {
        return eventSegmentation;
    }

    NSMutableDictionary* merged = widgetSegmentation.mutableCopy;
    [merged addEntriesFromDictionary:eventSegmentation];

    return merged;
}

- (void)fetchContents {
    [self fetchContents:nil contentId:nil];
}

- (void)fetchContents:(void (^)(void))failureCallback contentId:(NSString *)contentId {
    if (!CountlyConsentManager.sharedInstance.consentForContent)
    {
        CLY_LOG_V(@"%s no consent given for content, skipping the content fetch", __FUNCTION__);
        return;
    }

    if (!CountlyServerConfig.sharedInstance.networkingEnabled)
    {
        CLY_LOG_D(@"%s networking is disabled by the server config, skipping the content fetch", __FUNCTION__);
        return;
    }

    if (CountlyDeviceInfo.sharedInstance.isDeviceIDTemporary)
    {
        CLY_LOG_D(@"%s content can not be fetched while in temporary device ID mode", __FUNCTION__);
        return;
    }

    if([self isContentShownThreadSafe]){
        CLY_LOG_D(@"%s a content is already shown, skipping the content fetch", __FUNCTION__);
        return;
    }

    if ([self isRequestQueueLockedThreadSafe]) {
        CLY_LOG_D(@"%s a content fetch is already in flight, skipping this one", __FUNCTION__);
        return;
    }
    
    CLY_LOG_D(@"%s fetching the content details, isPreview: [%@]", __FUNCTION__, contentId ? @"YES" : @"NO");
    [self setRequestQueueLockedThreadSafe:YES];
    
    NSURLSessionTask *dataTask = [CountlyCommon.sharedInstance immediateDataTaskWithRequest:[self fetchContentsRequest:contentId] completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        // IMMEDIATE REQUEST to find them better in search
        if (error) {
            CLY_LOG_D(@"%s fetching the content details failed, it will be retried on the next content zone tick, error: [%@], domain: [%@], code: [%ld]", __FUNCTION__, error.localizedDescription, error.domain, (long)error.code);
            [self setRequestQueueLockedThreadSafe:NO];
            if (failureCallback) {
                failureCallback();
            }
            return;
        }
        
        NSError *jsonError;
        NSDictionary *jsonResponse = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];

        if (jsonError || ![jsonResponse isKindOfClass:NSDictionary.class]) {
            CLY_LOG_D(@"%s failed to parse the content details JSON or the response was empty, it will be retried on the next content zone tick, error: [%@], responseLength: [%lu]", __FUNCTION__, jsonError.localizedDescription, (unsigned long)data.length);
            [self setRequestQueueLockedThreadSafe:NO];
            if (failureCallback) {
                failureCallback();
            }
            return;
        }
        
        CLY_LOG_D(@"%s the content details response parsed, url: [%@], jsonResponse: [%@]", __FUNCTION__, response.URL.absoluteString, jsonResponse);

        NSString *pathToHtml = jsonResponse[@"html"];
        NSDictionary *placementCoordinates = jsonResponse[@"geo"];
        if(pathToHtml) {
            CLY_LOG_D(@"%s the content details response carries a content, will present it", __FUNCTION__);
            [self showContentWithHtmlPath:pathToHtml placementCoordinates:placementCoordinates];
        } else if (failureCallback) {
            CLY_LOG_D(@"%s the content details response carries no content, invoking the failure callback", __FUNCTION__);
            failureCallback();
        }
        [self setRequestQueueLockedThreadSafe:NO];
    }];
    
    [dataTask resume];
}

- (NSURLRequest *)fetchContentsRequest:(NSString *)contentId
{
    NSString *queryString = [CountlyConnectionManager.sharedInstance queryEssentials];
    NSString *resolutionJson = [self resolutionJson];
    queryString = [queryString stringByAppendingFormat:@"&%@=%@", @"method", kCountlyCBFetchContent];
    queryString = [queryString stringByAppendingFormat:@"&%@=%@", @"resolution", resolutionJson.cly_URLEscaped];

    NSArray *components = [CountlyDeviceInfo.locale componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"_-"]];
    queryString = [queryString stringByAppendingFormat:@"&%@=%@", @"la", components.firstObject];

    NSString *deviceType = CountlyDeviceInfo.deviceType;
    if (deviceType)
    {
        queryString = [queryString stringByAppendingFormat:@"&%@=%@", @"dt", deviceType];
    }

    if (contentId) {
        queryString = [queryString stringByAppendingFormat:@"&%@=%@", @"content_id", contentId.cly_URLEscaped];
        queryString = [queryString stringByAppendingFormat:@"&%@=%@", @"preview", @"true"];
    }
    
    queryString = [CountlyConnectionManager.sharedInstance appendChecksum:queryString];

    NSString *contentEndpoint = [NSString stringWithFormat:@"%@%@", CountlyConnectionManager.sharedInstance.host, kCountlyEndpointContent];

    if (queryString.length > kCountlyGETRequestMaxLength || CountlyConnectionManager.sharedInstance.alwaysUsePOST)
    {
        NSMutableURLRequest* request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:contentEndpoint]];
        request.HTTPMethod = @"POST";
        request.HTTPBody = [queryString cly_dataUTF8];
        CLY_LOG_D(@"%s the content fetch request built as POST, url: [%@], body: [%@]", __FUNCTION__, contentEndpoint, queryString);
        return request.copy;
    }
    else
    {
        NSString* withQueryString = [contentEndpoint stringByAppendingFormat:@"?%@", queryString];
        NSURLRequest* request = [NSURLRequest requestWithURL:[NSURL URLWithString:withQueryString]];
        CLY_LOG_D(@"%s the content fetch request built as GET, url: [%@]", __FUNCTION__, withQueryString);
        return request;
    }
}

- (NSString *)resolutionJson {
    //TODO: check why area is not clickable and safearea things
    CGSize size = [CountlyCommon.sharedInstance getWindowSize];
    
    UIInterfaceOrientation orientation = [CountlyCommon.sharedInstance interfaceOrientation];
    BOOL isLandscape = UIInterfaceOrientationIsLandscape(orientation);

    UIEdgeInsets safeArea = CountlyCommon.keyWindow ? CountlyCommon.keyWindow.safeAreaInsets : UIEdgeInsetsZero;
    CGSize other = [CountlyCommon.sharedInstance otherOrientationContentSize:size safeAreaInsets:safeArea isLandscape:isLandscape];
    CGSize portrait = isLandscape ? other : size;
    CGSize landscape = isLandscape ? size : other;
    
    NSDictionary *resolutionDict = @{
        @"portrait": @{@"height": @(portrait.height), @"width": @(portrait.width)},
        @"landscape": @{@"height": @(landscape.height), @"width": @(landscape.width)}
    };
    
    CLY_LOG_D(@"%s resolution reported to the server, portraitWidth: [%.0f], portraitHeight: [%.0f], landscapeWidth: [%.0f], landscapeHeight: [%.0f], isLandscape: [%@]", __FUNCTION__, portrait.width, portrait.height, landscape.width, landscape.height, isLandscape ? @"YES" : @"NO");

    CLY_LOG_D(@"%s the resolution payload detail, resolutionDict: [%@]", __FUNCTION__, resolutionDict);
    
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:resolutionDict options:0 error:nil];
    return [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding];
}

- (void)showContentWithHtmlPath:(NSString *)urlString placementCoordinates:(NSDictionary *)placementCoordinates {
    // Convert pathToHtml to NSURL
    NSURL *url = [NSURL URLWithString:urlString];
    
    if (!url || !url.scheme || !url.host) {
        CLY_LOG_E(@"%s the content URL is not valid, urlLength: [%lu]", __FUNCTION__, (unsigned long)urlString.length);
        CLY_LOG_D(@"%s the invalid content URL detail, url: [%@]", __FUNCTION__, urlString);
        return;
    }

    // Claim the single content slot before dispatching to main. If content is already shown,
    // or a racing content fetch already claimed it, skip: never present a second overlapping
    // web view for the same zone.
    if (![self tryBeginContentPresentation]) {
        CLY_LOG_D(@"%s a content is already shown, skipping this duplicate presentation", __FUNCTION__);
        return;
    }

    NSUInteger claimedSequence = [self currentPresentationSequence];

    dispatch_async(dispatch_get_main_queue(), ^ {
        // The zone can be exited while this is in flight, which releases our claim. Do not present
        // content the app has already exited, and do not ride a claim a newer fetch has taken.
        if (![self isContentShownThreadSafe] || [self currentPresentationSequence] != claimedSequence) {
            CLY_LOG_D(@"%s the presentation claim was released or superseded before presenting, skipping", __FUNCTION__);
            return;
        }

        // Detect screen orientation
        UIInterfaceOrientation orientation = [CountlyCommon.sharedInstance interfaceOrientation];
        // disableRotation pins content to the portrait layout, whatever the device is doing.
        BOOL isLandscape = self.disableRotation ? NO : UIInterfaceOrientationIsLandscape(orientation);

        // Initial placement only; from here on the page's resize_me reply drives the size.
        NSDictionary *coordinates = isLandscape ? placementCoordinates[@"l"] : placementCoordinates[@"p"];

        CGFloat x = [coordinates[@"x"] floatValue];
        CGFloat y = [coordinates[@"y"] floatValue];
        CGFloat width = [coordinates[@"w"] floatValue];
        CGFloat height = [coordinates[@"h"] floatValue];

        CGRect frame = CGRectMake(x, y, width, height);

        // Append the current theme so the content renders matching the app (resolved on the main
        // thread here, where the trait collection is safe to read).
        NSURL *themedURL = [NSURL URLWithString:[CountlyDeviceInfo URLStringByAppendingThemeMode:urlString]] ?: url;

        // Host and path only: the content URL query carries the app key and the device ID.
        CLY_LOG_I(@"%s showing a content, host: [%@], path: [%@], frame: [%@], isLandscape: [%@], rotationDisabled: [%@]", __FUNCTION__, themedURL.host, themedURL.path, NSStringFromCGRect(frame), isLandscape ? @"YES" : @"NO", self.disableRotation ? @"YES" : @"NO");
        CLY_LOG_D(@"%s the content being shown URL detail, url: [%@], placementCoordinates: [%@]", __FUNCTION__, themedURL.absoluteString, placementCoordinates);
        CountlyWebViewManager* webViewManager =  CountlyWebViewManager.new;
        // Retained so exitContentZone / resetInstance can dismiss what we present
        self->_webViewManager = webViewManager;
        // Weak: the manager owns this block, so a strong capture would be a retain cycle.
        __weak CountlyWebViewManager *weakManager = webViewManager;
            [webViewManager createWebViewWithURL:themedURL frame:frame appearBlock:^
             {
                CLY_LOG_I(@"%s the content web view appeared on screen", __FUNCTION__);
            } dismissBlock:^
             {
                CLY_LOG_I(@"%s the content web view was dismissed, isCurrentContent: [%@]", __FUNCTION__, (self->_webViewManager == weakManager) ? @"YES" : @"NO");

                // Only the current content's dismissal may touch shared zone state; this block can
                // belong to a superseded web view.
                if (self->_webViewManager == weakManager) {
                    self->_webViewManager = nil;
                    [self endContentPresentation];
                    self->_minuteTimer = [NSTimer scheduledTimerWithTimeInterval:self->_zoneTimerInterval
                                                                     target:self
                                                                   selector:@selector(enterContentZone)
                                                                   userInfo:nil
                                                                    repeats:NO];
                }

                // Reported regardless: this web view really did close.
                if(self.contentCallback) {
                    self.contentCallback(CLOSED, NSDictionary.new);
                }
            }];
            // The shown slot was already claimed synchronously by tryBeginContentPresentation
            // above, before this async block was dispatched.
            [self clearContentState];
    });
}
#endif
@end
