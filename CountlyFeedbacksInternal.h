// CountlyFeedbacksInternal.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

@class CountlyFeedbackWidget;

extern NSString* const kCountlyFBKeyPlatform;
extern NSString* const kCountlyFBKeyAppVersion;
extern NSString* const kCountlyFBKeyWidgetID;
extern NSString* const kCountlyFBKeyID;
extern NSString* const kCountlyFBKeyClosed;
extern NSString* const kCountlyFBKeyShown;
extern NSString* const kCountlyFBKeyRating;
extern NSString* const kCountlyFBKeyEmail;
extern NSString* const kCountlyFBKeyComment;
extern NSString* const kCountlyFBKeyContactMe;

extern NSString* const kCountlyReservedEventStarRating;

@interface CountlyFeedbacksInternal : NSObject
#if (TARGET_OS_IOS || TARGET_OS_VISION)
+ (instancetype)sharedInstance;

- (void)showDialog:(void(^)(NSInteger rating))completion;
- (void)presentRatingWidgetWithID:(NSString *)widgetID closeButtonText:(NSString *)closeButtonText completionHandler:(void (^)(NSError * error))completionHandler;
- (void)recordRatingWidgetWithID:(NSString *)widgetID rating:(NSInteger)rating email:(NSString *)email comment:(NSString *)comment userCanBeContacted:(BOOL)userCanBeContacted;
- (void)checkForStarRatingAutoAsk;

- (void)getFeedbackWidgets:(void (^)(NSArray <CountlyFeedbackWidget *> *feedbackWidgets, NSError *error))completionHandler;

- (void) presentNPS:(NSString *)nameIDorTag widgetCallback:(WidgetCallback) wigetCallback;

- (void) presentSurvey:(NSString *)nameIDorTag widgetCallback:(WidgetCallback) wigetCallback;

- (void) presentRating:(NSString *)nameIDorTag widgetCallback:(WidgetCallback) wigetCallback;

/**
 * The widget that a name, ID or tag names among the given widgets: the one with that ID, else the one with that name,
 * else the first one with that tag. Without a name, ID or tag, the first widget. Nil when nothing matches: a given
 * value never falls back to another widget.
 */
+ (CountlyFeedbackWidget *)widgetIn:(NSArray<CountlyFeedbackWidget *> *)widgets matching:(NSString *)nameIDorTag NS_SWIFT_NAME(widget(in:matching:));

@property (nonatomic) NSString* message;
@property (nonatomic) NSString* dismissButtonTitle;
@property (nonatomic) NSUInteger sessionCount;
@property (nonatomic) BOOL disableAskingForEachAppVersion;
@property (nonatomic, copy) void (^ratingCompletionForAutoAsk)(NSInteger);
#endif
@end
