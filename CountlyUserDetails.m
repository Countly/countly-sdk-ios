// CountlyUserDetails.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyCommon.h"

@interface CountlyUserDetails ()
@property (nonatomic) NSMutableDictionary* customMods;
@property (nonatomic) NSMutableDictionary* customProperties;

- (id)supportedValue:(id)value;
@end

NSString* const kCountlyLocalPicturePath = @"kCountlyLocalPicturePath";

NSString* const kCountlyUDKeyName          = @"name";
NSString* const kCountlyUDKeyUsername      = @"username";
NSString* const kCountlyUDKeyEmail         = @"email";
NSString* const kCountlyUDKeyOrganization  = @"organization";
NSString* const kCountlyUDKeyPhone         = @"phone";
NSString* const kCountlyUDKeyGender        = @"gender";
NSString* const kCountlyUDKeyPicture       = @"picture";
NSString* const kCountlyUDKeyBirthyear     = @"byear";
NSString* const kCountlyUDKeyCustom        = @"custom";
NSString* const kCountlyUDKeyPicturePath   = @"picturePath";

NSString* const kCountlyUDKeyModifierSetOnce    = @"$setOnce";
NSString* const kCountlyUDKeyModifierIncrement  = @"$inc";
NSString* const kCountlyUDKeyModifierMultiply   = @"$mul";
NSString* const kCountlyUDKeyModifierMax        = @"$max";
NSString* const kCountlyUDKeyModifierMin        = @"$min";
NSString* const kCountlyUDKeyModifierPush       = @"$push";
NSString* const kCountlyUDKeyModifierAddToSet   = @"$addToSet";
NSString* const kCountlyUDKeyModifierPull       = @"$pull";

static NSString* const kCountlyUDNamedFields[] = {
    kCountlyUDKeyName,
    kCountlyUDKeyUsername,
    kCountlyUDKeyEmail,
    kCountlyUDKeyOrganization,
    kCountlyUDKeyPhone,
    kCountlyUDKeyGender,
    kCountlyUDKeyPicture,
    kCountlyUDKeyPicturePath,
    kCountlyUDKeyBirthyear
};

static const NSUInteger kCountlyUDNamedFieldsCount = sizeof(kCountlyUDNamedFields) / sizeof(kCountlyUDNamedFields[0]);

// The server stores a number longer than 16 characters, the minus sign included, as text and then refuses the whole update
static const double kCountlyUDMaxCombinedNumber = 999999999999999;

@implementation CountlyUserDetails

+ (instancetype)sharedInstance
{
    static CountlyUserDetails *s_sharedInstance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{s_sharedInstance = self.new;});
    return s_sharedInstance;
}

- (instancetype)init
{
    if (self = [super init])
    {
        self.customMods = NSMutableDictionary.new;
        self.customProperties = NSMutableDictionary.new;
    }

    return self;
}

- (NSString *)serializedUserDetails
{
    NSMutableDictionary* userDictionary = NSMutableDictionary.new;
    [self serializeStringField:self.name key:kCountlyUDKeyName explanation:@"User details name" into:userDictionary picture:NO];
    [self serializeStringField:self.username key:kCountlyUDKeyUsername explanation:@"User details username" into:userDictionary picture:NO];
    [self serializeStringField:self.email key:kCountlyUDKeyEmail explanation:@"User details email" into:userDictionary picture:NO];
    [self serializeStringField:self.organization key:kCountlyUDKeyOrganization explanation:@"User details organization" into:userDictionary picture:NO];
    [self serializeStringField:self.phone key:kCountlyUDKeyPhone explanation:@"User details phone" into:userDictionary picture:NO];
    [self serializeStringField:self.gender key:kCountlyUDKeyGender explanation:@"User details gender" into:userDictionary picture:NO];
    [self serializeStringField:self.pictureURL key:kCountlyUDKeyPicture explanation:@"User details picture" into:userDictionary picture:YES];
    // a local picture path set to NSNull clears the picture, with the empty string the server clears a field on
    if (self.pictureLocalPath == NSNull.null && !self.pictureURL)
        userDictionary[kCountlyUDKeyPicture] = @"";

    if (self.birthYear) {
        if ([self.birthYear isKindOfClass:NSNumber.class] && ((NSNumber *)self.birthYear).integerValue < 0) {
            // Negative byear is sent as null on the wire (Android behavior).
            userDictionary[kCountlyUDKeyBirthyear] = NSNull.null;
        } else {
            userDictionary[kCountlyUDKeyBirthyear] = self.birthYear;
        }
    }

    NSMutableDictionary* customAll = NSMutableDictionary.new;
    
    if ([self.custom isKindOfClass:NSDictionary.class])
    {
        NSMutableDictionary *customMutable = [((NSDictionary *)self.custom) mutableCopy];
        [self filterAndLimitUserProperties:customMutable];
        NSDictionary* customTruncated = [customMutable cly_truncated:@"User details custom dictionary"];
        [customAll addEntriesFromDictionary:[customTruncated cly_limited:@"User details custom dictionary"]];
    }
    
    if(self.customProperties.count > 0){
        [customAll addEntriesFromDictionary:[self.customProperties cly_limited:@"User details custom dictionary"]];
    }
    
    if(self.customMods.count > 0){
        [customAll addEntriesFromDictionary:self.customMods];
    }

    if (customAll.count > 0)
        userDictionary[kCountlyUDKeyCustom] = customAll;

    CLY_LOG_D(@"%s user details serialized, fields: [%@], customPropertyCount: [%lu]", __FUNCTION__, userDictionary.allKeys, (unsigned long)customAll.count);
    CLY_LOG_D(@"%s serialized user details dictionary value detail, dictionary: [%@]", __FUNCTION__, userDictionary);

    if (userDictionary.count > 0)
        return [userDictionary cly_JSONify];

    return nil;
}

- (void)clearUserDetails
{
    CLY_LOG_D(@"%s user details will be cleared, customPropertyCount: [%lu], modificationCount: [%lu]", __FUNCTION__, (unsigned long)self.customProperties.count, (unsigned long)self.customMods.count);

    self.name = nil;
    self.username = nil;
    self.email = nil;
    self.organization = nil;
    self.phone = nil;
    self.gender = nil;
    self.pictureURL = nil;
    self.pictureLocalPath = nil;
    self.birthYear = nil;
    self.custom = nil;

    [self.customMods removeAllObjects];
    [self.customProperties removeAllObjects];
}

- (BOOL)hasUnsyncedChanges
{
    NSArray<NSNumber *> *userDetailsFlags = @[
        @(self.name != nil),
        @(self.username != nil),
        @(self.email != nil),
        @(self.organization != nil),
        @(self.phone != nil),
        @(self.gender != nil),
        @(self.pictureURL != nil),
        @(self.pictureLocalPath != nil),
        @(self.birthYear != nil),
        @(self.custom != nil)
    ];
    
    __block BOOL userDetailsChanged = NO;
    [userDetailsFlags enumerateObjectsUsingBlock:^(NSNumber * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        if (obj.boolValue) {
            userDetailsChanged = YES;
            *stop = YES;
        }
    }];
    
    return userDetailsChanged || self.customProperties.count > 0 || self.customMods.count > 0;
}



#pragma mark -

// Legacy custom-only setter. Treats every key as a custom user property — never
// routes to predefined fields like `name`/`email`/etc. This preserves the
// pre-`setProperty:` wire format. Use `-setProperty:value:` for the named-aware path.
- (void)set:(NSString *)key value:(NSString *)value
{
    CLY_LOG_I(@"%s custom user property will be set with a string value, key: [%@], valueLength: [%lu]", __FUNCTION__, key, (unsigned long)value.length);
    [self setCustomProperty:key value:value];
}

- (void)set:(NSString *)key numberValue:(NSNumber *)value
{
    CLY_LOG_I(@"%s custom user property will be set with a number value, key: [%@]", __FUNCTION__, key);
    [self setCustomProperty:key value:value];
}

- (void)set:(NSString *)key boolValue:(BOOL)value
{
    CLY_LOG_I(@"%s custom user property will be set with a bool value, key: [%@]", __FUNCTION__, key);
    [self setCustomProperty:key value:@(value)];
}

- (void)setCustomProperty:(NSString *)key value:(id)value
{
    if (key == nil || value == nil)
    {
        CLY_LOG_W(@"%s call will be ignored as key or value is nil, keyProvided: [%@]", __FUNCTION__, (key != nil) ? @"YES" : @"NO");
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w700"];
        return;
    }
    if (![CountlyServerConfig.sharedInstance shouldRecordUserProperty:key]) {
        CLY_LOG_D(@"%s custom property key is filtered out by server config user property filter, key: [%@], omitting call", __FUNCTION__, key);
        return;
    }
    id supportedValue = [self supportedValue:value];
    if (!supportedValue) {
        CLY_LOG_W(@"%s custom property value type is not supported, key: [%@], type: [%@], omitting call",
                  __FUNCTION__, key, NSStringFromClass([value class]));
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w700"];
        CLY_LOG_D(@"%s rejected custom property value detail, key: [%@], value: [%@]", __FUNCTION__, key, value);
        return;
    }
    value = supportedValue;
    NSString* truncatedLog = [NSString stringWithFormat:@"%s",__FUNCTION__];
    if ([value isKindOfClass:[NSString class]]) {
        BOOL isPicture = [key isEqualToString:kCountlyUDKeyPicture] || [key isEqualToString:kCountlyUDKeyPicturePath];
        value = isPicture ? [(NSString *)value cly_truncatedPictureValue:truncatedLog]
                          : [(NSString *)value cly_truncatedValue:truncatedLog];
    }
    NSString *truncatedKey = [key cly_truncatedKey:truncatedLog];
    [self saveIfModifierPendingForAnyOf:@[truncatedKey]];
    self.customProperties[truncatedKey] = value;
    CLY_LOG_D(@"%s custom user property stored, key: [%@], totalCustomProperties: [%lu]", __FUNCTION__, truncatedKey, (unsigned long)self.customProperties.count);
    CLY_LOG_D(@"%s stored custom user property value detail, key: [%@], value: [%@]", __FUNCTION__, truncatedKey, value);
    // Legacy `set:` does not flush events on its own, only a save made above for a pending modifier sends them.
}

- (void)setOnce:(NSString *)key value:(NSString *)value
{
    CLY_LOG_I(@"%s setOnce will be applied with a string value, key: [%@], valueLength: [%lu]", __FUNCTION__, key, (unsigned long)value.length);
    [self doModification:kCountlyUDKeyModifierSetOnce key:key value:value];
}

- (void)setOnce:(NSString *)key numberValue:(NSNumber *)value
{
    CLY_LOG_I(@"%s setOnce will be applied with a number value, key: [%@]", __FUNCTION__, key);
    [self doModification:kCountlyUDKeyModifierSetOnce key:key value:value];
}

- (void)setOnce:(NSString *)key boolValue:(BOOL)value;
{
    CLY_LOG_I(@"%s setOnce will be applied with a bool value, key: [%@]", __FUNCTION__, key);
    [self doModification:kCountlyUDKeyModifierSetOnce key:key value:@(value)];
}

// Legacy custom-only unsetter. Always treats key as a custom user property; does
// not clear predefined fields like `name`/`email`. Preserves pre-`setProperty:`
// wire format. Clear named fields via direct property assignment to NSNull.null.
- (void)unSet:(NSString *)key
{
    CLY_LOG_I(@"%s custom user property will be unset, key: [%@]", __FUNCTION__, key);

    if (key == nil)
    {
        CLY_LOG_W(@"%s unset call will be ignored as key is nil", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w700"];
        return;
    }

    NSString *truncatedKey = [key cly_truncatedKey:@"unSet"];
    [self saveIfModifierPendingForAnyOf:@[truncatedKey]];
    self.customProperties[truncatedKey] = NSNull.null;
    // Legacy `unSet:` does not flush events on its own, only a save made above for a pending modifier sends them.
}

- (void)increment:(NSString *)key
{
    CLY_LOG_I(@"%s user property will be incremented by [1], key: [%@]", __FUNCTION__, key);

    [self incrementBy:key value:@1];
}

- (void)incrementBy:(NSString *)key value:(NSNumber *)value
{
    CLY_LOG_I(@"%s user property will be incremented, key: [%@]", __FUNCTION__, key);
    [self doModification:kCountlyUDKeyModifierIncrement key:key value:value];
}

- (void)multiply:(NSString *)key value:(NSNumber *)value
{
    CLY_LOG_I(@"%s user property will be multiplied, key: [%@]", __FUNCTION__, key);
    [self doModification:kCountlyUDKeyModifierMultiply key:key value:value];
}

- (void)max:(NSString *)key value:(NSNumber *)value
{
    CLY_LOG_I(@"%s max modifier will be applied to user property, key: [%@]", __FUNCTION__, key);
    [self doModification:kCountlyUDKeyModifierMax key:key value:value];
}

- (void)min:(NSString *)key value:(NSNumber *)value
{
    CLY_LOG_I(@"%s min modifier will be applied to user property, key: [%@]", __FUNCTION__, key);
    [self doModification:kCountlyUDKeyModifierMin key:key value:value];}

- (void)push:(NSString *)key value:(NSString *)value
{
    CLY_LOG_I(@"%s push will be applied with a string value, key: [%@], valueLength: [%lu]", __FUNCTION__, key, (unsigned long)value.length);
    [self doModification:kCountlyUDKeyModifierPush key:key value:value];
}

- (void)push:(NSString *)key numberValue:(NSNumber *)value;
{
    CLY_LOG_I(@"%s push will be applied with a number value, key: [%@]", __FUNCTION__, key);
    [self doModification:kCountlyUDKeyModifierPush key:key value:value];
}

- (void)push:(NSString *)key boolValue:(BOOL)value
{
    CLY_LOG_I(@"%s push will be applied with a bool value, key: [%@]", __FUNCTION__, key);
    [self doModification:kCountlyUDKeyModifierPush key:key value:@(value)];
}

- (void)push:(NSString *)key values:(NSArray *)value
{
    CLY_LOG_I(@"%s push will be applied with multiple values, key: [%@], elementCount: [%lu]", __FUNCTION__, key, (unsigned long)value.count);
    [self doModification:kCountlyUDKeyModifierPush key:key value:value];
}

- (void)pushUnique:(NSString *)key value:(NSString *)value
{
    CLY_LOG_I(@"%s pushUnique will be applied with a string value, key: [%@], valueLength: [%lu]", __FUNCTION__, key, (unsigned long)value.length);
    [self doModification:kCountlyUDKeyModifierAddToSet key:key value:value];
}

- (void)pushUnique:(NSString *)key numberValue:(NSNumber *)value
{
    CLY_LOG_I(@"%s pushUnique will be applied with a number value, key: [%@]", __FUNCTION__, key);
    [self doModification:kCountlyUDKeyModifierAddToSet key:key value:value];
}

- (void)pushUnique:(NSString *)key boolValue:(BOOL)value
{
    CLY_LOG_I(@"%s pushUnique will be applied with a bool value, key: [%@]", __FUNCTION__, key);
    [self doModification:kCountlyUDKeyModifierAddToSet key:key value:@(value)];
}

- (void)pushUnique:(NSString *)key values:(NSArray *)value
{
    CLY_LOG_I(@"%s pushUnique will be applied with multiple values, key: [%@], elementCount: [%lu]", __FUNCTION__, key, (unsigned long)value.count);
    [self doModification:kCountlyUDKeyModifierAddToSet key:key value:value];
}

- (void)pull:(NSString *)key value:(NSString *)value
{
    CLY_LOG_I(@"%s pull will be applied with a string value, key: [%@], valueLength: [%lu]", __FUNCTION__, key, (unsigned long)value.length);
    [self doModification:kCountlyUDKeyModifierPull key:key value:value];
}

- (void)pull:(NSString *)key numberValue:(NSNumber *)value
{
    CLY_LOG_I(@"%s pull will be applied with a number value, key: [%@]", __FUNCTION__, key);
    [self doModification:kCountlyUDKeyModifierPull key:key value:value];
}

- (void)pull:(NSString *)key boolValue:(BOOL)value
{
    CLY_LOG_I(@"%s pull will be applied with a bool value, key: [%@]", __FUNCTION__, key);
    [self doModification:kCountlyUDKeyModifierPull key:key value:@(value)];
}

- (void)pull:(NSString *)key values:(NSArray *)value
{
    CLY_LOG_I(@"%s pull will be applied with multiple values, key: [%@], elementCount: [%lu]", __FUNCTION__, key, (unsigned long)value.count);
    [self doModification:kCountlyUDKeyModifierPull key:key value:value];
}

- (void)save
{
    CLY_HOLD_CONSENT_CHANGES();
    CLY_LOG_I(@"%s user details will be saved", __FUNCTION__);

    if (!CountlyCommon.sharedInstance.hasStarted)
    {
        CLY_LOG_W(@"%s user details save will be ignored as SDK is not initialized yet", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w101"];
        return;
    }

    if (!CountlyConsentManager.sharedInstance.consentForUserDetails)
    {
        CLY_LOG_D(@"%s no consent for user details, any unsaved change will be discarded", __FUNCTION__);
        [self clearUserDetails];
        return;
    }

    // Returns early if user properties values are not changed
    if (![self hasUnsyncedChanges])
    {
        CLY_LOG_D(@"%s no unsynced user details changes, save will be skipped", __FUNCTION__);
        return;
    }
    
    [CountlyConnectionManager.sharedInstance sendEvents];

    NSString* userDetails = [self serializedUserDetails];
    if (userDetails)
    {
        CLY_LOG_D(@"%s serialized user details request will be sent, payloadLength: [%lu]", __FUNCTION__, (unsigned long)userDetails.length);
        CLY_LOG_D(@"%s serialized user details payload detail, payload: [%@]", __FUNCTION__, userDetails);
        [CountlyConnectionManager.sharedInstance sendUserDetails:userDetails];
    }

    // NSNull clears the picture, which the serialized details above already carry, so only a path goes out on its own
    if ([self.pictureLocalPath isKindOfClass:NSString.class] && !self.pictureURL)
    {
#if (TARGET_OS_IOS || TARGET_OS_VISION)
        CLY_LOG_D(@"%s local picture path will be sent in a separate request, valueType: [%@]", __FUNCTION__, NSStringFromClass([self.pictureLocalPath class]));
        CLY_LOG_D(@"%s local picture path value detail, value: [%@]", __FUNCTION__, self.pictureLocalPath);
        [CountlyConnectionManager.sharedInstance sendUserDetails:[@{kCountlyLocalPicturePath: self.pictureLocalPath} cly_JSONify]];
#else
        // the picture upload is built on UIImage, so on these platforms only the path itself would reach the server
        CLY_LOG_W(@"%s a local picture can be uploaded on iOS and visionOS only, the local picture path will not be sent", __FUNCTION__);
#endif
    }

    [self clearUserDetails];
}

- (void)doModification:(NSString *)mod key:(NSString *)key  value:(id)value {
    if (value == nil)
    {
        CLY_LOG_W(@"%s modification will be ignored as value is nil, modifier: [%@], key: [%@]", __FUNCTION__, mod, key);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w700"];
        return;
    }
    if (![CountlyServerConfig.sharedInstance shouldRecordUserProperty:key]) {
        CLY_LOG_D(@"%s modifier key is filtered out by server config user property filter, key: [%@], omitting call", __FUNCTION__, key);
        return;
    }
    id supportedValue = [self supportedValue:value];
    if (!supportedValue) {
        CLY_LOG_W(@"%s modifier value type is not supported, modifier: [%@], key: [%@], type: [%@], omitting call",
                  __FUNCTION__, mod, key, NSStringFromClass([value class]));
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w700"];
        CLY_LOG_D(@"%s rejected modifier value detail, modifier: [%@], key: [%@], value: [%@]", __FUNCTION__, mod, key, value);
        return;
    }
    value = supportedValue;
    NSString* truncatedLog = [NSString stringWithFormat:@"%s",__FUNCTION__];

    // If the value is NSString, apply truncation rules
    if ([value isKindOfClass:[NSString class]]) {
        value = [[value description] cly_truncatedValue:truncatedLog];
    }

    NSString* truncatedKey = [[key description] cly_truncatedKey:truncatedLog];
    id pending = self.customMods[truncatedKey][mod];
    id combined = pending ? [self combinedModifier:mod pending:pending value:value] : nil;
    if (combined) {
        value = combined;
    } else if (self.customMods[truncatedKey] || [self hasPendingCustomValue:truncatedKey]) {
        [self saveBeforeChangingKey:truncatedKey];
    }
    self.customMods[truncatedKey] = @{mod: value};
    CLY_LOG_D(@"%s modification stored, modifier: [%@], key: [%@], totalModifications: [%lu]", __FUNCTION__, mod, truncatedKey, (unsigned long)self.customMods.count);
    CLY_LOG_D(@"%s stored modification value detail, modifier: [%@], key: [%@], value: [%@]", __FUNCTION__, mod, truncatedKey, value);
    // Legacy modifier methods (setOnce, push, pull and so on) deliberately do not flush events on their own, which keeps
    // the request timing of apps on the legacy API. Only a save made above for a different change sends them.
}

/**
 * Combines a modifier with the pending change of the same modifier for a key: increments add up, multiplications
 * multiply, $max keeps the highest value and $min the lowest, $setOnce keeps the first value, and $push, $addToSet
 * and $pull collect the values in call order.
 *
 * @param mod The modifier, such as $inc
 * @param pending The pending value of the modifier
 * @param value The new value
 * @return The combined value, or nil when the values can not be combined, so the pending change is saved first
 */
- (id)combinedModifier:(NSString *)mod pending:(id)pending value:(id)value
{
    if ([mod isEqualToString:kCountlyUDKeyModifierPush] ||
        [mod isEqualToString:kCountlyUDKeyModifierAddToSet] ||
        [mod isEqualToString:kCountlyUDKeyModifierPull])
    {
        NSMutableArray *values = [pending isKindOfClass:NSArray.class] ? [pending mutableCopy] : [NSMutableArray arrayWithObject:pending];
        if ([value isKindOfClass:NSArray.class])
            [values addObjectsFromArray:value];
        else
            [values addObject:value];
        return values;
    }

    if ([mod isEqualToString:kCountlyUDKeyModifierSetOnce])
        return pending;

    if (![pending isKindOfClass:NSNumber.class] || ![value isKindOfClass:NSNumber.class])
        return nil;

    NSNumber *current = pending;
    NSNumber *number = value;

    if ([mod isEqualToString:kCountlyUDKeyModifierMax])
        return [current compare:number] == NSOrderedAscending ? number : current;

    if ([mod isEqualToString:kCountlyUDKeyModifierMin])
        return [current compare:number] == NSOrderedDescending ? number : current;

    BOOL isIncrement = [mod isEqualToString:kCountlyUDKeyModifierIncrement];
    double result = isIncrement ? current.doubleValue + number.doubleValue : current.doubleValue * number.doubleValue;
    if (!(fabs(result) <= kCountlyUDMaxCombinedNumber))
        return nil;

    if ([self isFractionalNumber:current] || [self isFractionalNumber:number])
        return @(result);

    // Whole numbers are combined as whole numbers, so the request carries 3 and not 3.0
    if (isIncrement)
        return @(current.longLongValue + number.longLongValue);
    return @(current.longLongValue * number.longLongValue);
}

/**
 * Whether a number holds a floating point value, also for a decimal number.
 *
 * @param number The number
 * @return YES for a float or a double
 */
- (BOOL)isFractionalNumber:(NSNumber *)number
{
    const char *type = number.objCType;
    return strcmp(type, @encode(double)) == 0 || strcmp(type, @encode(float)) == 0;
}

/**
 * Whether a plain value waits to be saved for a custom property.
 *
 * @param key The custom property
 * @return YES when a value set for the key has not been saved yet
 */
- (BOOL)hasPendingCustomValue:(NSString *)key
{
    if (self.customProperties[key])
        return YES;

    return [[self storedKeysOfCustom:self.custom] containsObject:key];
}

/**
 * The keys of a value given for the custom property, in the length in which they are sent.
 *
 * @param custom The value, which is not a dictionary when the custom property is cleared
 * @return The keys, empty when there are none
 */
- (NSArray<NSString *> *)storedKeysOfCustom:(id)custom
{
    if (![custom isKindOfClass:NSDictionary.class])
        return @[];

    NSUInteger limit = CountlyCommon.sharedInstance.maxKeyLength;
    NSMutableArray<NSString *> *keys = NSMutableArray.new;
    for (id key in (NSDictionary *)custom)
        [keys addObject:[[key description] cly_cutToLength:limit]];
    return keys;
}

/**
 * Makes room for plain values when a modifier waits for one of their keys: the pending changes are saved first, as the
 * server takes one change per property in a request.
 *
 * @param keys The custom properties that get a plain value
 */
- (void)saveIfModifierPendingForAnyOf:(NSArray<NSString *> *)keys
{
    for (NSString *key in keys)
    {
        if (self.customMods[key])
        {
            [self saveBeforeChangingKey:key];
            break;
        }
    }
    [self.customMods removeObjectsForKeys:keys];
}

/**
 * Saves the pending changes before a change that can not be combined with them. Before the start of the SDK nothing can
 * be saved, and without the consent a save discards every pending change, so then the new change only replaces the
 * pending one of its own key.
 *
 * @param key The custom property that is about to change
 */
- (void)saveBeforeChangingKey:(NSString *)key
{
    if (!CountlyCommon.sharedInstance.hasStarted || !CountlyConsentManager.sharedInstance.consentForUserDetails)
        return;

    CLY_LOG_D(@"%s the pending change of the key can not be combined with the new one, the pending changes will be saved first, key: [%@]", __FUNCTION__, key);
    [self save];
}

/**
 * Sets the custom dictionary. A pending change of one of its keys would win over the value given here, so a pending
 * modifier is saved first and a pending value is replaced.
 *
 * @param custom The custom properties, or @c NSNull to clear them
 */
- (void)setCustom:(id<CountlyUserDetailsNullableDictionary>)custom
{
    NSArray<NSString *> *keys = [self storedKeysOfCustom:custom];
    [self saveIfModifierPendingForAnyOf:keys];
    [self.customProperties removeObjectsForKeys:keys];
    _custom = [(id)custom copy];
}

/**
 * This mainly performs the filtering of provided values.
 * This single call is used for both predefined properties and custom user properties.
 *
 * @param data Dictionary of user properties
 */
- (void)setPropertiesInternal:(NSDictionary<NSString *, id> *)data {
    if (data.count == 0) {
        CLY_LOG_W(@"%s call will be ignored as no data was provided", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w700"];
        return;
    }

    CLY_LOG_I(@"%s user properties will be applied, keys: [%@], count: [%lu]", __FUNCTION__, data.allKeys, (unsigned long)data.count);

    NSString* truncatedLog = [NSString stringWithFormat:@"%s",__FUNCTION__];
    NSMutableDictionary *namedValues = NSMutableDictionary.new;
    NSMutableDictionary *customValues = NSMutableDictionary.new;

    for (id givenKey in data) {
        // Objective-C lets an app use any object as a key, such as a number
        NSString *key = [givenKey description];
        id value = data[givenKey];

        if (value == nil || value == [NSNull null]) {
            CLY_LOG_D(@"%s provided value is null, key: [%@], skipping this entry", __FUNCTION__, key);
            continue;
        }

        if ([value isKindOfClass:[NSString class]]) {
            BOOL isPicture = [key isEqualToString:kCountlyUDKeyPicture] || [key isEqualToString:kCountlyUDKeyPicturePath];
            value = isPicture ? [[value description] cly_truncatedPictureValue:truncatedLog]
                              : [[value description] cly_truncatedValue:truncatedLog];
        }

        BOOL isNamed = NO;
        for (NSUInteger i = 0; i < kCountlyUDNamedFieldsCount; i++) {
            if ([kCountlyUDNamedFields[i] isEqualToString:key]) {
                isNamed = YES;
                namedValues[key] = value;
                break;
            }
        }

        if (!isNamed) {
            if (![CountlyServerConfig.sharedInstance shouldRecordUserProperty:key]) {
                CLY_LOG_D(@"%s key is filtered out by server config user property filter while setting properties, key: [%@], omitting entry", __FUNCTION__, key);
                continue;
            }
            NSString* truncatedKey = [key cly_truncatedKey:truncatedLog];
            id supportedValue = [self supportedValue:value];
            if (supportedValue) {
                customValues[truncatedKey] = supportedValue;
                CLY_LOG_D(@"%s stored user property value detail, key: [%@], value: [%@]", __FUNCTION__, truncatedKey, supportedValue);
            } else {
                CLY_LOG_D(@"%s provided value type is not supported, key: [%@], type: [%@], omitting entry", __FUNCTION__,
                      key, NSStringFromClass([value class]));
                CLY_LOG_D(@"%s rejected user property entry value detail, key: [%@], value: [%@]", __FUNCTION__, key, value);
            }
        }
    }

    // nothing of this call is stored yet, so it goes out in one request
    [self saveIfModifierPendingForAnyOf:customValues.allKeys];

    BOOL anyChange = customValues.count > 0;
    [self.customProperties addEntriesFromDictionary:customValues];
    for (NSString *key in namedValues) {
        if ([self assignNamedField:key value:namedValues[key]])
            anyChange = YES;
    }

    CLY_LOG_D(@"%s user properties processing finished, anyChange: [%@]", __FUNCTION__, anyChange ? @"YES" : @"NO");
    if (anyChange) [self userPropertiesChanged];
}

- (void)serializeStringField:(id)field
                         key:(NSString *)key
                 explanation:(NSString *)explanation
                        into:(NSMutableDictionary *)userDictionary
                     picture:(BOOL)isPicture
{
    if (!field) return;

    CLY_LOG_D(@"%s user details string field value detail, explanation: [%@], key: [%@], value: [%@]", __FUNCTION__, explanation, key, field);

    if (![field isKindOfClass:NSString.class]) {
        // NSNull — explicit clear.
        userDictionary[key] = field;
        return;
    }

    NSString *str = (NSString *)field;
    // Empty strings are sent to the server as-is: the server clears a field
    // on "" but ignores null, so converting "" to null (Android behavior)
    // would defeat the clear.
    userDictionary[key] = isPicture ? [str cly_truncatedPictureValue:explanation]
                                    : [str cly_truncatedValue:explanation];
}

// Returns YES when the field was actually assigned, NO when the value was
// rejected — so the caller only marks a change (and flushes events) for
// values that will end up in the next user-details request.
- (BOOL)assignNamedField:(NSString *)key value:(id)value {
    BOOL isNull = (value == [NSNull null]);
    id stringOrNull = isNull ? NSNull.null : [value description];

    CLY_LOG_D(@"%s predefined user property will be assigned, key: [%@], isNull: [%@]", __FUNCTION__, key, isNull ? @"YES" : @"NO");
    CLY_LOG_D(@"%s predefined user property value detail, key: [%@], value: [%@]", __FUNCTION__, key, value);

    if ([key isEqualToString:kCountlyUDKeyName]) {
        self.name = stringOrNull;
    } else if ([key isEqualToString:kCountlyUDKeyUsername]) {
        self.username = stringOrNull;
    } else if ([key isEqualToString:kCountlyUDKeyEmail]) {
        self.email = stringOrNull;
    } else if ([key isEqualToString:kCountlyUDKeyOrganization]) {
        self.organization = stringOrNull;
    } else if ([key isEqualToString:kCountlyUDKeyPhone]) {
        self.phone = stringOrNull;
    } else if ([key isEqualToString:kCountlyUDKeyGender]) {
        self.gender = stringOrNull;
    } else if ([key isEqualToString:kCountlyUDKeyPicture]) {
        self.pictureURL = stringOrNull;
    } else if ([key isEqualToString:kCountlyUDKeyPicturePath]) {
        if (isNull) {
            self.pictureLocalPath = nil;
        } else {
            NSString *path = [value description];
            // drop the path with a warning if the file isn't readable.
            NSURL *fileURL = path.cly_localFileURL;
            if (path.length > 0 && !(fileURL.isFileURL && [[NSFileManager defaultManager] isReadableFileAtPath:fileURL.path])) {
                CLY_LOG_W(@"%s provided picture path file can not be opened, pathLength: [%lu], value will be dropped", __FUNCTION__, (unsigned long)path.length);
                [CountlyHealthTracker.sharedInstance recordLogCode:@"w700"];
                CLY_LOG_D(@"%s unreadable picture path value detail, path: [%@]", __FUNCTION__, path);
                self.pictureLocalPath = nil;
            } else {
                self.pictureLocalPath = path;
            }
        }
    } else if ([key isEqualToString:kCountlyUDKeyBirthyear]) {
        if (isNull) {
            self.birthYear = NSNull.null;
        } else {
            NSNumber *parsed = nil;
            if ([value isKindOfClass:[NSNumber class]]) {
                parsed = (NSNumber *)value;
            } else if ([value isKindOfClass:[NSString class]]) {
                NSNumberFormatter *formatter = [NSNumberFormatter new];
                parsed = [formatter numberFromString:(NSString *)value];
                if (!parsed) {
                    CLY_LOG_W(@"%s provided byear value can not be parsed as a number, valueLength: [%lu]", __FUNCTION__, (unsigned long)((NSString *)value).length);
                    [CountlyHealthTracker.sharedInstance recordLogCode:@"w700"];
                    CLY_LOG_D(@"%s unparsable byear value detail, value: [%@]", __FUNCTION__, value);
                    return NO;
                }
            } else {
                return NO;
            }

            self.birthYear = parsed;
        }
    } else {
        return NO;
    }

    return YES;
}

- (void)filterAndLimitUserProperties:(NSMutableDictionary *)properties
{
    NSInteger limit = CountlyServerConfig.sharedInstance.userPropertyCacheLimit;
    BOOL shouldApplyLimit = limit > 0;
    NSInteger kept = 0;

    for (NSString *key in properties.allKeys) {
        if (![CountlyServerConfig.sharedInstance shouldRecordUserProperty:key]) {
            CLY_LOG_D(@"%s user property is filtered out by server config user property filter, key: [%@], removing", __FUNCTION__, key);
            [properties removeObjectForKey:key];
        }
        else if (shouldApplyLimit && ++kept > limit) {
            CLY_LOG_D(@"%s user property will be removed due to cache limit [%ld], key: [%@]", __FUNCTION__, (long)limit, key);
            [properties removeObjectForKey:key];
        }
    }
}

// when user properties change, flush any
// pending events first so they reach the server before the next user-details request.
- (void)userPropertiesChanged
{
    if (!CountlyCommon.sharedInstance.hasStarted)
    {
        CLY_LOG_D(@"%s SDK is not started yet, pending events will not be flushed", __FUNCTION__);
        return;
    }
    [CountlyConnectionManager.sharedInstance sendEvents];
}

/**
 * A user property value as it can be sent. One value that has no JSON form would make the whole request impossible.
 *
 * @param value The value given by the app
 * @return The value, a list without its unsupported elements, or nil when the value is not supported
 */
- (id)supportedValue:(id)value
{
    if ([value isKindOfClass:NSArray.class])
    {
        NSArray *supportedElements = [(NSArray *)value cly_filterSupportedDataTypes];
        // an empty list would clear the list of the user, so it is sent only when the app gave an empty one
        return supportedElements.count > 0 || [(NSArray *)value count] == 0 ? supportedElements : nil;
    }
    return CountlyIsSupportedNumber(value) || [value isKindOfClass:NSString.class] ? value : nil;
}

// Set a single user property. It can be either a custom one or one of the predefined ones.
- (void)setProperty:(NSString *)key value:(id)value {
    CLY_LOG_I(@"%s user property will be set, key: [%@], valueType: [%@]", __FUNCTION__, key, (value != nil) ? NSStringFromClass([value class]) : @"nil");

    NSMutableDictionary *data = [NSMutableDictionary dictionary];
    if (key != nil && value != nil) {
        data[key] = value;
    }

    [self setPropertiesInternal:data];
}

// Provide a map of user properties to set.
// Those can be either custom user properties or predefined user properties
- (void)setProperties:(NSDictionary<NSString *,  NSObject *> *)data {
    if (data == nil) {
        CLY_LOG_W(@"%s call will be ignored as provided data is nil", __FUNCTION__);
        [CountlyHealthTracker.sharedInstance recordLogCode:@"w700"];
        return;
    }

    [self setPropertiesInternal:data];
}

- (void)clear {
    CLY_LOG_I(@"%s all user details and modifications will be cleared", __FUNCTION__);
    [self clearUserDetails];
}
@end
