/* The question WhiteGate asks when a program that nothing was chosen for
 * connects out (Protect mode), as on Linux: who, to where, for what;
 * Allow, Only this time or Refuse, and Ask an AI. Refused by itself after
 * 30 seconds (for as long as that program runs). */
#import <AppKit/AppKit.h>

@class WGDaemon;

@interface QuestionPanel : NSObject
/* q: one of whitegated's questions (AskOutbound). The answer goes to
 * whitegated with daemon; then done, on the main thread, with what went
 * wrong or nil. One question at a time. */
+ (void)ask:(NSDictionary *)q daemon:(WGDaemon *)daemon done:(void (^)(NSString *error))done;
@end
