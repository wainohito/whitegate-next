/* WhiteGate for GNUstep desktops (Gershwin on NextBSD): which programs
 * used the network and with whom, what is connected now, and what waits
 * for connections from outside. whitegated keeps the record. */
#import <AppKit/AppKit.h>
#import "Controller.h"
#import "WGTimeZone.h"

int main(int argc, const char *argv[])
{
  WGTimeZoneFromSystem();
  @autoreleasepool {
    NSApplication *app = [NSApplication sharedApplication];
    Controller *c = [Controller new];
    [app setDelegate:c];
    [app run];
  }
  return 0;
}
