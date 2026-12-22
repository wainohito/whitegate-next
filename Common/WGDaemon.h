/* whitegated, WhiteGate's service (its socket, ../Common/WGService.h).
 * Asked on a thread of its own: the window never stops while it answers. */
#import <Foundation/Foundation.h>

@protocol WGDaemonClient
/* On the main thread. answers: method name -> its JSON, parsed. problem:
 * nil, @"missing" (not installed), @"stopped" or @"error"; detail says
 * more. */
- (void)daemonAnswered:(NSDictionary *)answers problem:(NSString *)problem detail:(NSString *)detail;
@end

@interface WGDaemon : NSObject
- (instancetype)initWithClient:(id<WGDaemonClient>)client;
/* Asks each of methods (that take nothing and answer a string), unless
 * the last asking has not finished. */
- (void)ask:(NSArray *)methods;
/* Changes who may connect from outside: SetInbound(on), or
 * SetInboundRule(app, accept, minutes). done, on the main thread, gets nil
 * or what went wrong. */
- (void)setInbound:(BOOL)on done:(void (^)(NSString *error))done;
- (void)setInboundRule:(NSString *)app accept:(NSString *)accept minutes:(unsigned)minutes
                  done:(void (^)(NSString *error))done;
/* WhiteGate's mode: SetMode(off|log|normal|hard, fromRecord). */
- (void)setMode:(NSString *)mode fromRecord:(BOOL)fromRecord done:(void (^)(NSString *error))done;
/* Which programs may connect out: SetOutboundRule(app, allow|lan|deny|ask,
 * or answering once|deny-once). */
- (void)setOutboundRule:(NSString *)app verdict:(NSString *)verdict done:(void (^)(NSString *error))done;
/* Keeps what an AI said about app (SaveNote); an empty answer forgets. */
- (void)saveNote:(NSString *)app answer:(NSString *)answer source:(NSString *)source
            done:(void (^)(NSString *error))done;
@end
