#import "Service.h"
#import "WGService.h"

@implementation Service {
  __weak id<ServiceClient> client;
  BOOL busy;
}

- (instancetype)initWithClient:(id<ServiceClient>)c
{
  if ((self = [super init]))
    client = c;
  return self;
}

- (BOOL)busy
{
  return busy;
}

/* One call: its answer as a dictionary, or nil with *problem set. */
static NSDictionary *Call(NSString *method, NSDictionary *arg, NSString **problem, NSString **detail)
{
  id o = [WGService call:method args:arg ? @[ arg ] : nil problem:problem detail:detail];
  if (!o) {
    /* Only an administrator changes things; reading is for anyone. */
    if ([*problem isEqual:@"refused"])
      *problem = @"error";
    return nil;
  }
  return [o isKindOfClass:[NSDictionary class]] ? o : @{};
}

- (void)fetch:(NSDictionary *)query series:(NSDictionary *)series
{
  if (busy)
    return;
  busy = YES;
  [NSThread detachNewThreadSelector:@selector(run:) toTarget:self withObject:@[ query, series ]];
}

- (void)run:(NSArray *)args
{
  @autoreleasepool {
    NSString *problem = nil, *detail = @"";
    NSMutableDictionary *answer = [NSMutableDictionary dictionary];
    NSDictionary *status = Call(@"GetStatus", nil, &problem, &detail);
    if (status && ![status[@"features"] containsObject:@"traffic"]) {
      problem = @"old";
      detail = [status[@"version"] description] ?: @"";
      status = nil;
    }
    NSDictionary *totals = status ? Call(@"GetTraffic", args[0], &problem, &detail) : nil;
    if (totals) {
      NSString *ignored = nil, *ignoredDetail = nil;
      /* Without it, the rows still show, without their sparklines. */
      NSDictionary *lines = Call(@"GetTrafficSeries", args[1], &ignored, &ignoredDetail);
      answer[@"status"] = status;
      answer[@"totals"] = totals;
      answer[@"series"] = lines ?: @{};
    }
    if (problem) {
      answer[@"problem"] = problem;
      answer[@"detail"] = detail ?: @"";
    }
    [self performSelectorOnMainThread:@selector(done:) withObject:answer waitUntilDone:NO];
  }
}

- (void)done:(NSDictionary *)answer
{
  busy = NO;
  [client fetched:answer];
}

@end
