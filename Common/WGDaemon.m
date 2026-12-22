#import "WGDaemon.h"
#import "WGService.h"

@implementation WGDaemon {
  __weak id<WGDaemonClient> client;
  BOOL busy;
}

- (instancetype)initWithClient:(id<WGDaemonClient>)c
{
  if ((self = [super init]))
    client = c;
  return self;
}

- (void)ask:(NSArray *)methods
{
  if (busy)
    return;
  busy = YES;
  [NSThread detachNewThreadSelector:@selector(run:) toTarget:self withObject:[methods copy]];
}

- (void)run:(NSArray *)methods
{
  @autoreleasepool {
    NSString *problem = nil, *detail = @"";
    NSMutableDictionary *answers = [NSMutableDictionary dictionary];
    for (NSString *m in methods) {
      id o = [WGService call:m args:nil problem:&problem detail:&detail];
      if (!o)
        break;
      answers[m] = o;
    }
    NSDictionary *all = @{ @"answers" : answers, @"problem" : problem ?: [NSNull null], @"detail" : detail ?: @"" };
    [self performSelectorOnMainThread:@selector(done:) withObject:all waitUntilDone:NO];
  }
}

/* A call that changes something, on a thread: done gets nil, or what went
 * wrong. */
- (void)change:(NSDictionary *)job
{
  @autoreleasepool {
    NSString *problem = nil, *detail = nil;
    id r = [WGService call:job[@"method"] args:job[@"args"] problem:&problem detail:&detail];
    [self performSelectorOnMainThread:@selector(changed:)
                           withObject:@{ @"done" : job[@"done"], @"problem" : r ? [NSNull null] : (detail ?: @"failed") }
                        waitUntilDone:NO];
  }
}

- (void)changed:(NSDictionary *)r
{
  void (^done)(NSString *) = r[@"done"];
  done(r[@"problem"] == [NSNull null] ? nil : r[@"problem"]);
}

- (void)call:(NSString *)method args:(NSArray *)args done:(void (^)(NSString *error))done
{
  [NSThread detachNewThreadSelector:@selector(change:) toTarget:self
                         withObject:@{ @"method" : method, @"args" : args, @"done" : [done copy] }];
}

- (void)setInbound:(BOOL)on done:(void (^)(NSString *error))done
{
  [self call:@"SetInbound" args:@[ @(on) ] done:done];
}

- (void)setInboundRule:(NSString *)app accept:(NSString *)accept minutes:(unsigned)minutes
                  done:(void (^)(NSString *error))done
{
  [self call:@"SetInboundRule" args:@[ app, accept, @(minutes) ] done:done];
}

- (void)setMode:(NSString *)mode fromRecord:(BOOL)fromRecord done:(void (^)(NSString *error))done
{
  [self call:@"SetMode" args:@[ mode, @(fromRecord) ] done:done];
}

- (void)setOutboundRule:(NSString *)app verdict:(NSString *)verdict done:(void (^)(NSString *error))done
{
  [self call:@"SetOutboundRule" args:@[ app, verdict ] done:done];
}

- (void)saveNote:(NSString *)app answer:(NSString *)answer source:(NSString *)source
            done:(void (^)(NSString *error))done
{
  [self call:@"SaveNote" args:@[ app, answer ?: @"", source ?: @"?" ] done:done];
}

- (void)done:(NSDictionary *)all
{
  busy = NO;
  id problem = all[@"problem"];
  [client daemonAnswered:all[@"answers"] problem:problem == [NSNull null] ? nil : problem detail:all[@"detail"]];
}

@end
