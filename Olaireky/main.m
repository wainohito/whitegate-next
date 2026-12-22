/* Olaireky for Gershwin: which app sent and
 * received how much, and with whom. It runs only while looked at;
 * whitegated (WhiteGate's service) keeps the record. */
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
