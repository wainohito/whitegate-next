/* whitegated, WhiteGate's service, which keeps the record (its socket,
 * ../Common/WGService.h). Asked on a thread of its own: the window never
 * stops while it answers. */
#import <Foundation/Foundation.h>

@protocol ServiceClient
/* status, totals, series; or problem: "missing" (whitegate isn't
 * installed), "stopped", "old" (it keeps no traffic), "error". */
- (void)fetched:(NSDictionary *)answer;
@end

@interface Service : NSObject
- (instancetype)initWithClient:(id<ServiceClient>)client;
- (BOOL)busy;
- (void)fetch:(NSDictionary *)query series:(NSDictionary *)series;
@end
