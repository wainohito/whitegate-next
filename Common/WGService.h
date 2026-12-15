/* whitegated, as WhiteGate's programs ask it (WGMessage.h): one call at a
 * time, on the calling thread (it may wait up to 30 s). */
#import <Foundation/Foundation.h>

@interface WGService : NSObject

/* Whether whitegated is installed (where Build or the package puts it). */
+ (BOOL)installed;

/* The answer of method with args (nil for none): a property list, or
 * NSNull when there is none. nil when it did not work, with *problem:
 *   @"missing"  whitegated is not installed
 *   @"stopped"  it is installed but not running
 *   @"refused"  not allowed (only an administrator may change things)
 *   @"error"    anything else
 * and *detail saying more. */
+ (id)call:(NSString *)method args:(NSArray *)args problem:(NSString **)problem detail:(NSString **)detail;

@end
