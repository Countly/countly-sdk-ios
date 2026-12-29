// CountlySessionReplayConfig.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// What is hidden of the texts on the screens. What a user types is hidden at every level.
typedef NS_ENUM(NSInteger, CountlySessionReplayMaskingLevel)
{
    /// Only what a user types.
    CountlySessionReplayMaskingLevelInputs = 0,
    /// Emails, card numbers, IBANs and phone numbers, which are recorded only as what they are, such as "[email]".
    CountlySessionReplayMaskingLevelSensitive = 1,
    /// Every text but its start or its end, see @c setShownPart:.
    CountlySessionReplayMaskingLevelPartial = 2,
    /// Every text.
    CountlySessionReplayMaskingLevelStrict = 3,
};

/// The part of a text that shows at the level @c CountlySessionReplayMaskingLevelPartial.
typedef NS_ENUM(NSInteger, CountlySessionReplayShownPart)
{
    /// The start of the text.
    CountlySessionReplayShownPartStart = 0,
    /// The end of the text.
    CountlySessionReplayShownPartEnd = 1,
};

/// The recording options of Session Replay, given to @c enableWithConfig: of @c CountlySessionReplay, which reads them
/// once. The SDK behavior settings on the server have the same settings. What is set there is used in place of the option
/// here. A value that is not valid is ignored and the one before stays; the SDK logs a warning for it when it starts.
@interface CountlySessionReplayConfig : NSObject

#if (TARGET_OS_IOS)
/**
 * Records the screens for the triggers, unless the server turns recording off. Without this call the server has to turn
 * it on. A Behaviour study records by itself.
 */
- (void)enableRecording;

/**
 * Sets what is hidden of the texts on every screen.
 * @param level The level, @c CountlySessionReplayMaskingLevelSensitive by default. One that does not exist hides every
 * text.
 */
- (void)setMaskingLevel:(CountlySessionReplayMaskingLevel)level;

/**
 * Sets the part of a text that shows where the level is @c CountlySessionReplayMaskingLevelPartial.
 * @param part The part, the start of the text by default
 */
- (void)setShownPart:(CountlySessionReplayShownPart)part;

/**
 * Hides more of the texts on a screen than on the others. A screen goes by the name of its view, or of its view
 * controller's class. When it is named more than once, the call that hides the most counts. At most 50 screens can be
 * named, those of @c blockScreen: included.
 * @param screen The name of the screen, in which "*" stands for any text
 * @param level What is hidden on it. @c CountlySessionReplayMaskingLevelInputs hides nothing more and is not valid. A
 * level that does not exist blocks the screen.
 */
- (void)maskScreen:(NSString *)screen level:(CountlySessionReplayMaskingLevel)level;

/**
 * Records nothing of a screen but an empty box in its place, without the touches.
 * @param screen The name of the screen, as for @c maskScreen:level:
 */
- (void)blockScreen:(NSString *)screen;

/**
 * Sets the share of the devices whose screens are recorded for the triggers.
 * @param share From 0 for none to 1 for all, 1 by default
 */
- (void)setSampleRate:(double)share;

/**
 * Sets how far before its trigger a recording starts.
 * @param seconds 5 to 600, 40 by default
 */
- (void)setSecondsBeforeTrigger:(NSInteger)seconds;

/**
 * Sets how long a recording goes on after its trigger.
 * @param seconds 0 to 600, 10 by default
 */
- (void)setSecondsAfterTrigger:(NSInteger)seconds;

/**
 * Sets how long a recording can go on after its trigger at most.
 * @param seconds 10 to 3600, 300 by default
 */
- (void)setMaxDuration:(NSInteger)seconds;

/**
 * Sets how large a recording can be before it is compressed. The oldest part of a larger one is left out.
 * @param bytes 100000 to 50000000, 2000000 by default
 */
- (void)setMaxBytes:(NSInteger)bytes;

/**
 * Sets how many recordings the triggers can make on a device in a day.
 * @param recordings 1 to 1000, 10 by default
 */
- (void)setMaxPerDay:(NSInteger)recordings;

/**
 * Sets which of the errors the app records trigger a recording. By default all of them do. A crash that ends the app gives
 * no recording.
 * @param fatal Whether the errors recorded as fatal do
 * @param nonfatal Whether the other ones do
 */
- (void)setTriggerCrashesFatal:(BOOL)fatal nonfatal:(BOOL)nonfatal NS_SWIFT_NAME(setTriggerCrashes(fatal:nonfatal:));

/**
 * Sets the events that trigger a recording, in place of the ones before. By default none does.
 * @param keys The keys of the events. An empty one is left out.
 */
- (void)setTriggerEvents:(NSArray<NSString *> *)keys;

/**
 * Sets the views that trigger a recording when they are started, in place of the ones before. By default none does.
 * @param names The names of the views. An empty one is left out.
 */
- (void)setTriggerViews:(NSArray<NSString *> *)names;
#endif

@end

NS_ASSUME_NONNULL_END
