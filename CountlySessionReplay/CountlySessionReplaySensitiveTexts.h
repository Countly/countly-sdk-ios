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

/// Hides what is sensitive in the texts of a screen's nodes, also a number in several texts, as a card number in four
/// boxes. A text of the longest length a node keeps was cut there, and can end in the start of a number.
- (void)hideInScene:(NSMutableArray<NSArray *> *)scene longestText:(NSUInteger)longest;

@end

NS_ASSUME_NONNULL_END
#endif
