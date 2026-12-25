// CountlySessionReplaySensitiveTexts.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

#if (TARGET_OS_IOS)

NS_ASSUME_NONNULL_BEGIN

/// Finds what reads as an email, a card number, an IBAN or a phone number in the texts of a screen, for the projects that
/// hide it. Only which of them it was leaves the device. The web SDK finds the same: they share the examples in
/// sensitive-texts.json.
@interface CountlySessionReplaySensitiveTexts : NSObject

/// A text that is on its own, with the kind of what was found in it in its place, such as "[email]".
+ (NSString *)textHidingSensitiveIn:(NSString *)text;

/// A text that is on its own, of which only the start or the end shows, with what is sensitive in it as its kind.
+ (NSString *)partOfText:(NSString *)text fromEnd:(BOOL)fromEnd;

/// Forgets what the fields of the screen before held.
- (void)begin;

/// Notes what a field holds, but not a secret, when it is or can become something sensitive: an app often shows it a second
/// time, on a drawing of a card or in "We will write to ...", also while it is typed. It is compared here and never leaves.
/// The hint is the field's content type, or nil.
- (void)noteTyped:(NSString *)value hint:(nullable NSString *)hint;

/// Hides what is sensitive in the texts of a screen's nodes, also a number in several texts, as a card number in four
/// boxes. A text of the longest length a node keeps was cut there, and can end in the start of a number. Of a text of which
/// only a part may show, the rest is hidden too.
- (void)hideInScene:(NSMutableArray<NSArray *> *)scene longestText:(NSUInteger)longest showsEnd:(BOOL)showsEnd;

@end

NS_ASSUME_NONNULL_END
#endif
