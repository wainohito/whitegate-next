/* How WhiteGate and Olaireky put things: names, places, ports, amounts,
 * times and icons. */
#import <AppKit/AppKit.h>
#import "WGLocal.h"

@interface Words : NSObject
+ (NSString *)name:(NSDictionary *)o;
+ (NSString *)place:(NSString *)where;
+ (NSString *)peer:(NSDictionary *)o;
+ (NSString *)portUse:(long long)port proto:(NSString *)proto;
+ (NSString *)bytes:(long long)n;
+ (NSString *)percent:(long long)part of:(long long)whole;
+ (NSArray *)merged:(NSArray *)parts byApp:(BOOL)byApp;
+ (long long)total:(NSDictionary *)o;
+ (long long)num:(id)v;
+ (NSImage *)placeIcon:(NSString *)where;
+ (NSImage *)programIcon:(NSDictionary *)o;
+ (NSImage *)programIcon:(NSDictionary *)o size:(CGFloat)size;
/* Where an address is: "local", "lan" or "internet". */
+ (NSString *)placeOf:(NSDictionary *)o;
/* The other end: its host name, else its address. */
+ (NSString *)other:(NSDictionary *)o;
/* "443/tcp Web (encrypted)". */
+ (NSString *)port:(long long)port proto:(NSString *)proto;
/* "Today 14:03", "Yesterday 09:12", "11/27 08:00". */
+ (NSString *)when:(long long)secs;
/* Who runs it: the system or a person. */
+ (NSString *)runsAs:(id)uid;
/* Who ran a program (p's uids, else its uid): for two or more users their
 * names (root, admin), else as runsAs:. */
+ (NSString *)runsAsOf:(NSDictionary *)p;
/* Users' names, as "root, admin". */
+ (NSString *)users:(NSArray *)uids;
/* Who can reach a socket waiting on that address. */
+ (NSString *)reach:(NSString *)local;
@end

/* The bars' colours: those of the icon (received blue, sent orange). */
NSColor *RxColor(void);
NSColor *TxColor(void);
