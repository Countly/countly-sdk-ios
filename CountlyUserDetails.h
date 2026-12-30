// CountlyUserDetails.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * A placeholder type specifier which accepts only @c NSString or @c NSNull for @c CountlyUserDetails default properties.
 */
@protocol CountlyUserDetailsNullableString <NSObject>
@end
@interface NSString (NSStringWithCountlyUserDetailsNullableString) <CountlyUserDetailsNullableString>
@end
@interface NSNull (NSNullWithCountlyUserDetailsNullableString) <CountlyUserDetailsNullableString>
@end


/**
 * A placeholder type specifier which accepts only @c NSDictionary or @c NSNull for @c CountlyUserDetails default properties.
 */
@protocol CountlyUserDetailsNullableDictionary <NSObject>
@end
@interface NSDictionary (NSDictionaryWithCountlyUserDetailsNullableDictionary) <CountlyUserDetailsNullableDictionary>
@end
@interface NSNull (NSNullWithCountlyUserDetailsNullableDictionary) <CountlyUserDetailsNullableDictionary>
@end


/**
 * A placeholder type specifier which accepts only @c NSNumber or @c NSNull for @c CountlyUserDetails default properties.
 */
@protocol CountlyUserDetailsNullableNumber <NSObject>
@end
@interface NSNumber (NSNumberWithCountlyUserDetailsNullableNumber) <CountlyUserDetailsNullableNumber>
@end
@interface NSNull (NSNullWithCountlyUserDetailsNullableNumber) <CountlyUserDetailsNullableNumber>
@end

extern NSString* const kCountlyLocalPicturePath;

@interface CountlyUserDetails : NSObject

/**
 * Default @c name property for user's name in User Profiles.
 * @discussion It can be set to an @c NSString, or @c NSNull for clearing it on server.
 * It will be sent to server when @c recordUserDetails method is called.
 */
@property (nonatomic, copy) id<CountlyUserDetailsNullableString> _Nullable name DEPRECATED_MSG_ATTRIBUTE("Use -setProperty:value: with key 'name' instead. Pass @\"\" to clear the field on server.");

/**
 * Default @c username property for user's username in User Profiles.
 * @discussion It can be set to an @c NSString, or @c NSNull for clearing it on server.
 * It will be sent to server when @c recordUserDetails method is called.
 */
@property (nonatomic, copy) id<CountlyUserDetailsNullableString> _Nullable username DEPRECATED_MSG_ATTRIBUTE("Use -setProperty:value: with key 'username' instead.");

/**
 * Default @c email property for user's e-mail in User Profiles.
 * @discussion It can be set to an @c NSString, or @c NSNull for clearing it on server.
 * It will be sent to server when @c recordUserDetails method is called.
 */
@property (nonatomic, copy) id<CountlyUserDetailsNullableString> _Nullable email DEPRECATED_MSG_ATTRIBUTE("Use -setProperty:value: with key 'email' instead.");

/**
 * Default @c organization property for user's organization/company in User Profiles.
 * @discussion It can be set to an @c NSString, or @c NSNull for clearing it on server.
 * It will be sent to server when @c recordUserDetails method is called.
 */
@property (nonatomic, copy) id<CountlyUserDetailsNullableString> _Nullable organization DEPRECATED_MSG_ATTRIBUTE("Use -setProperty:value: with key 'organization' instead.");

/**
 * Default @c phone property for user's phone number in User Profiles.
 * @discussion It can be set to an @c NSString, or @c NSNull for clearing it on server.
 * It will be sent to server when @c recordUserDetails method is called.
 */
@property (nonatomic, copy) id<CountlyUserDetailsNullableString> _Nullable phone DEPRECATED_MSG_ATTRIBUTE("Use -setProperty:value: with key 'phone' instead.");

/**
 * Default @c gender property for user's gender in User Profiles.
 * @discussion It can be set to an @c NSString, or @c NSNull for clearing it on server.
 * It will be sent to server when @c recordUserDetails method is called.
 * @discussion If it is set to case-insensitive @c m or @c f, it is displayed as @c Male or @c Female. Otherwise it will displayed as @c Unknown.
 */
@property (nonatomic, copy) id<CountlyUserDetailsNullableString> _Nullable gender DEPRECATED_MSG_ATTRIBUTE("Use -setProperty:value: with key 'gender' instead.");

/**
 * Default @c pictureURL property for user's profile photo in User Profiles.
 * @discussion It can be set to an @c NSString, or @c NSNull for clearing it on server.
 * It will be sent to server when @c recordUserDetails method is called.
 * @discussion It should be a publicly accessible URL string to user's profile photo, so server can download it.
 */
@property (nonatomic, copy) id<CountlyUserDetailsNullableString> _Nullable pictureURL DEPRECATED_MSG_ATTRIBUTE("Use -setProperty:value: with key 'picture' instead.");

/**
 * Default @c pictureLocalPath property for user's profile photo in User Profiles.
 * @discussion It can be set to an @c NSString, or @c NSNull for clearing it on server.
 * It will be sent to server when @c recordUserDetails method is called.
 * @discussion It should be a valid local path string to user's profile photo on the device, so it can be uploaded to server.
 * If @c pictureURL is also set at the same time, @c pictureLocalPath will be ignored and @c pictureURL will be used.
 */
@property (nonatomic, copy) id<CountlyUserDetailsNullableString> _Nullable pictureLocalPath DEPRECATED_MSG_ATTRIBUTE("Use -setProperty:value: with key 'picturePath' instead.");

/**
 * Default @c birthYear property for user's birth year in User Profiles.
 * @discussion It can be set to an @c NSNumber, or @c NSNull for clearing it on server.
 * It will be sent to server when @c recordUserDetails method is called.
 */
@property (nonatomic, copy) id<CountlyUserDetailsNullableNumber> _Nullable birthYear DEPRECATED_MSG_ATTRIBUTE("Use -setProperty:value: with key 'byear' instead.");

/**
 * @c custom property for user's custom information as key-value pairs in User Profiles.
 * @discussion It can be set to an @c NSDictionary, or @c NSNull for clearing it on server.
 * It will be sent to server when @c recordUserDetails method is called.
 * @discussion Key-value pairs in @c custom property can also be modified using custom property modifier methods.
 */
@property (nonatomic, copy) id<CountlyUserDetailsNullableDictionary> _Nullable custom DEPRECATED_MSG_ATTRIBUTE("Use -setProperties: instead to set multiple custom properties at once.");

/**
 * Returns @c CountlyUserDetails singleton to be used throughout the app.
 * @return The shared @c CountlyUserDetails object
 * @discussion @c Countly.sharedInstance.userProfile convenience accessor can also be used and is the recommended way.
 */
+ (instancetype)sharedInstance;

#pragma mark -

/**
 * Custom user details property modifier for setting a key-value pair where the value is a string.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property key-value pair
 * @param value String value for custom property key-value pair
 */
- (void)set:(NSString *)key value:(NSString *)value DEPRECATED_MSG_ATTRIBUTE("Use -setProperty:value: instead. This method always treats the key as a custom property; -setProperty: routes predefined keys (name, email, etc.) to top-level fields.");

/**
 * Custom user details property modifier for setting a key-value pair where the value is a number.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property key-value pair
 * @param value Number value for custom property key-value pair
 */
- (void)set:(NSString *)key numberValue:(NSNumber *)value DEPRECATED_MSG_ATTRIBUTE("Use -setProperty:value: instead.");

/**
 * Custom user details property modifier for setting a key-value pair where the value is a boolean.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property key-value pair
 * @param value Boolean value for custom property key-value pair
 */
- (void)set:(NSString *)key boolValue:(BOOL)value DEPRECATED_MSG_ATTRIBUTE("Use -setProperty:value: with @(boolValue) instead.");

/**
 * Custom user details property modifier for setting a key-value pair if not set before.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property key-value pair
 * @param value String value for custom property key-value pair
 */
- (void)setOnce:(NSString *)key value:(NSString *)value;

/**
 * Custom user details property modifier for setting a key-value pair if not set before.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property key-value pair
 * @param value Number value for custom property key-value pair
 */
- (void)setOnce:(NSString *)key numberValue:(NSNumber *)value;

/**
 * Custom user details property modifier for setting a key-value pair if not set before.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property key-value pair
 * @param value Boolean value for custom property key-value pair
 */
- (void)setOnce:(NSString *)key boolValue:(BOOL)value;

/**
 * Custom user details property modifier for unsetting a key-value pair.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property key-value pair
 */
- (void)unSet:(NSString *)key DEPRECATED_MSG_ATTRIBUTE("Use -setProperty:value: with an empty string @\"\" to clear a property on the server.");

/**
 * Custom user details property modifier for incrementing a key-value pair's value by 1.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property key-value pair
 */
- (void)increment:(NSString *)key;

/**
 * Custom user details property modifier for incrementing a key-value pair's value by specified amount.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property key-value pair
 * @param value Amount of increment
 */
- (void)incrementBy:(NSString *)key value:(NSNumber *)value;

/**
 * Custom user details property modifier for multiplying a key-value pair's value by specified multiplier.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property key-value pair
 * @param value Multiplier
 */
- (void)multiply:(NSString *)key value:(NSNumber *)value;

/**
 * Custom user details property modifier for setting a key-value pair's value if it is less than specified value.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property key-value pair
 * @param value Value to be compared against current value
 */
- (void)max:(NSString *)key value:(NSNumber *)value;

/**
 * Custom user details property modifier for setting a key-value pair's value if it is more than specified value.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property key-value pair
 * @param value Value to be compared against current value
 */
- (void)min:(NSString *)key value:(NSNumber *)value;

/**
 * Custom user details property modifier for adding specified string value to the array for specified key.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property of array type
 * @param value String value to be added to the array
 */
- (void)push:(NSString *)key value:(NSString *)value;

/**
 * Custom user details property modifier for adding specified number value to the array for specified key.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property of array type
 * @param value Number value to be added to the array
 */
- (void)push:(NSString *)key numberValue:(NSNumber *)value;

/**
 * Custom user details property modifier for adding specified boolean value to the array for specified key.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property of array type
 * @param value Boolean value to be added to the array
 */
- (void)push:(NSString *)key boolValue:(BOOL)value;

/**
 * Custom user details property modifier for adding specified values to the array for specified key.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property of array type
 * @param value An array of values to be added to the array
 */
- (void)push:(NSString *)key values:(NSArray *)value;

/**
 * Custom user details property modifier for adding specified string value to the array for specified key, if it does not exist.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property of array type
 * @param value String value to be added to the array
 */
- (void)pushUnique:(NSString *)key value:(NSString *)value;

/**
 * Custom user details property modifier for adding specified number value to the array for specified key, if it does not exist.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property of array type
 * @param value Number value to be added to the array
 */
- (void)pushUnique:(NSString *)key numberValue:(NSNumber *)value;

/**
 * Custom user details property modifier for adding specified boolean value to the array for specified key, if it does not exist.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property of array type
 * @param value Boolean value to be added to the array
 */
- (void)pushUnique:(NSString *)key boolValue:(BOOL)value;

/**
 * Custom user details property modifier for adding specified values to the array for specified key, if they do not exist.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property of array type
 * @param value An array of values to be added to the array
 */
- (void)pushUnique:(NSString *)key values:(NSArray *)value;

/**
 * Custom user details property modifier for removing specified string value from the array for specified key.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property of array type
 * @param value String value to be removed from the array
 */
- (void)pull:(NSString *)key value:(NSString *)value;

/**
 * Custom user details property modifier for removing specified number value from the array for specified key.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property of array type
 * @param value Number value to be removed from the array
 */
- (void)pull:(NSString *)key numberValue:(NSNumber *)value;

/**
 * Custom user details property modifier for removing specified boolean value from the array for specified key.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property of array type
 * @param value Boolean value to be removed from the array
 */
- (void)pull:(NSString *)key boolValue:(BOOL)value;

/**
 * Custom user details property modifier for removing specified values from the array for specified key.
 * @discussion When called, this modifier is added to a non-persistent queue and sent to server with the next save: a @c save call, or one the SDK makes itself, such as before a different change of the same key.
 * @param key Key for custom property of array type
 * @param value An array of values to be removed from the array
 */
- (void)pull:(NSString *)key values:(NSArray *)value;

/**
 * Records user details and sends them to server.
 * @discussion Once called, default user details properties and custom user details property modifiers are reset. If sending them to server fails, they are stored peristently in request queue, to be tried again later.
 * @discussion If consent is required and not given for user details, the unsaved changes are discarded.
 */
- (void)save;

#pragma mark - User Properties

/**
 * Sets a single user property by key.
 * @discussion The key may be either a predefined property (@c name, @c username, @c email, @c organization, @c phone, @c gender, @c picture, @c picturePath, @c byear) or a custom property. Predefined keys are routed to the matching top-level user-detail field; all other keys are stored as custom user properties.
 * @discussion The change is queued and sent to server when @c save is called. Pending events in the event queue are flushed first so they reach the server in the right order.
 * @discussion Pass an empty string @c @"" to clear a predefined string field on the server. Pass a negative @c NSNumber for @c byear to clear it.
 * @param key The user property key. Must not be @c nil.
 * @param value The user property value. Supported types are @c NSString, @c NSNumber, and @c NSArray (of supported scalar types). Must not be @c nil or @c NSNull.
 */
- (void)setProperty:(NSString *)key value:(id)value;

/**
 * Sets multiple user properties in one call.
 * @discussion Equivalent to calling @c setProperty:value: for each key-value pair, but bundled into a single batch. Each entry is routed individually — predefined keys go to top-level fields, custom keys are stored under the @c custom dictionary.
 * @discussion The change is queued and sent to server when @c save is called. Pending events in the event queue are flushed first so they reach the server in the right order.
 * @discussion Pass an empty string @c @"" as a value to clear the corresponding predefined string field on the server. Entries with @c nil or @c NSNull values are skipped with a warning.
 * @param data Dictionary of user properties. Must not be @c nil. Empty dictionaries are ignored.
 */
- (void)setProperties:(NSDictionary<NSString *, id> *)data;

/**
 * Clears all queued user property changes without sending them to the server.
 * @discussion Drops all named-field updates and pending custom property modifications accumulated since the last save. That is a @c save call, or a save the SDK made itself, such as before a different change of a key with a pending one. No request is made.
 * @discussion Use this to discard a batch of pending changes before they are sent — for example, if user input is cancelled before submission.
 */
- (void)clear;

/**
 * Indicates whether there are queued user property changes that have not been sent to the server yet.
 * @return @c YES if a subsequent @c save call would produce a user-details request; @c NO otherwise.
 */
- (BOOL)hasUnsyncedChanges;

NS_ASSUME_NONNULL_END

@end
