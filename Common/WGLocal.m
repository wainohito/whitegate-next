#import "WGLocal.h"

/* A class of each program's own: its bundle is the one with the words. */
@interface WGLocalAnchor : NSObject
@end
@implementation WGLocalAnchor
@end

static NSBundle *Bundle(void)
{
  static NSBundle *b;
  if (!b)
    b = [NSBundle bundleForClass:[WGLocalAnchor class]] ?: [NSBundle mainBundle];
  return b;
}

NSString *WGLocalized(NSString *english)
{
  return [Bundle() localizedStringForKey:english value:english table:nil];
}

BOOL Japanese(void)
{
  static int ja = -1;
  if (ja < 0) {
    NSArray *chosen = [Bundle() preferredLocalizations];
    ja = [chosen count] && [chosen[0] isEqual:@"Japanese"];
  }
  return ja == 1;
}
