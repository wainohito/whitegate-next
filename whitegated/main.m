/* whitegated: started by launchd as root
 * (/Local/Library/LaunchDaemons/org.whitegate.daemon.plist). */
#import "WG.h"
#import "WGTimeZone.h"

#include <signal.h>
#include <stdlib.h>
#include <unistd.h>

#define STATE_DIR @"/Local/Library/WhiteGate/State"

static volatile sig_atomic_t quitting;

static void OnSignal(int sig)
{
  quitting = 1;
}

@interface WGMain : NSObject
@end
@implementation WGMain
+ (void)tick:(NSTimer *)t
{
  /* Also wakes the run loop, so a signal is seen within a second. */
  static int ticks;
  if (++ticks % 30 == 0)
    WGStoreSave();
}
@end

int main(int argc, char **argv)
{
  WGTimeZoneFromSystem();
  @autoreleasepool {
    if (geteuid() != 0) {
      fprintf(stderr, "whitegated: runs as root (launchd starts it)\n");
      return 1;
    }
    signal(SIGPIPE, SIG_IGN);
    signal(SIGTERM, OnSignal);
    signal(SIGINT, OnSignal);
    signal(SIGHUP, SIG_IGN);
    const char *env = getenv("WHITEGATE_STATE");
    WGStateInit(env ? [NSString stringWithUTF8String:env] : STATE_DIR);
    WGAppInfoInit();
    WGSockInit();
    WGStoreInit();
    WGNotesInit();
    if (!WGTrafficInit([WGStateDir() stringByAppendingPathComponent:@"traffic.sqlite"]))
      NSLog(@"the traffic is not kept");
    if (!WGServerStart())
      return 1;
    WGTraceStart();
    if (!WGFlowsStart())
      NSLog(@"no connections are seen: no interface could be watched");
    WGPFInit();
    WGDivertInit();
    WGPFApply();
    /* The mode as WhiteGate's window names it. */
    NSString *m = [WGMode() isEqual:@"off"] ? @"off" : WGDivertMode();
    NSLog(@"WhiteGate %s: %@ mode", WG_VERSION,
          @{ @"off" : @"off", @"log" : @"log only", @"normal" : @"protect", @"hard" : @"strict" }[m] ?: m);
    NSTimer *tick = [NSTimer scheduledTimerWithTimeInterval:1 target:[WGMain class] selector:@selector(tick:)
                                                   userInfo:nil repeats:YES];
    NSRunLoop *rl = [NSRunLoop currentRunLoop];
    while (!quitting) {
      @autoreleasepool {
        [rl runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:1]];
      }
    }
    [tick invalidate];
    NSLog(@"quitting");
    WGServerStop();
    WGFlowsStop();
    WGTraceStop();
    WGPFRemove();
    WGDivertStop();
    WGStoreSave();
  }
  return 0;
}
