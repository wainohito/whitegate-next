/* menuextratest: WhiteGate.gsmenuextra outside Menu, on a spare X server:
 * its menu after whitegated answered, and the bar image (written to
 * /tmp/wg-menuextra-*.tiff). menuextratest BUNDLE [stopped] [-NSLanguages ...] */
#import <AppKit/AppKit.h>

@interface NSObject (TheExtra)
- (void)setContext:(id)c;
- (void)menuExtraDidLoad;
- (void)menuExtraWillUnload;
- (void)menuExtraWillOpenMenu;
- (NSMenu *)menu;
- (NSImage *)image;
@end

@interface FakeContext : NSObject
@property int count;
@end
@implementation FakeContext
- (void)invalidatePresentation { _count++; }
@end

int main(int argc, const char *argv[])
{
  @autoreleasepool {
    [NSApplication sharedApplication];
    if (argc < 2)
      return 2;
    NSBundle *b = [NSBundle bundleWithPath:[NSString stringWithUTF8String:argv[1]]];
    id extra = [[b principalClass] new];
    FakeContext *ctx = [FakeContext new];
    [extra setContext:ctx];
    [extra menuExtraDidLoad];
    [extra menuExtraWillOpenMenu];
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:3]];
    int failures = 0;
    NSMenu *m = [extra menu];
    /* Menu asks again and puts each answer in its bar: a menu given twice
     * can't be (an exception that stopped Menu's bar from sliding in). */
    if ([extra menu] == m) {
      printf("FAIL: the same menu was given twice\n");
      failures++;
    }
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@"Extras"];
    @try {
      [[bar addItemWithTitle:@"a" action:NULL keyEquivalent:@""] setSubmenu:[extra menu]];
      [[bar addItemWithTitle:@"b" action:NULL keyEquivalent:@""] setSubmenu:[extra menu]];
    } @catch (NSException *e) {
      printf("FAIL: %s\n", [[e reason] UTF8String]);
      failures++;
    }
    for (NSMenuItem *i in [m itemArray])
      printf("item: %s%s\n", [[i title] UTF8String], [i isEnabled] ? "" : " (dimmed)");
    BOOL stopped = NO;
    for (int i = 2; i < argc; i++)
      stopped = stopped || strcmp(argv[i], "stopped") == 0;
    NSString *first = [[m itemAtIndex:0] title];
    BOOL saysRunning = [first rangeOfString:@"記録中"].location != NSNotFound ||
                       [first rangeOfString:@"recording"].location != NSNotFound;
    if (saysRunning == stopped) {
      printf("FAIL: the first item says %s\n", [first UTF8String]);
      failures++;
    }
    NSData *tiff = [[extra image] TIFFRepresentation];
    NSString *out = stopped ? @"/tmp/wg-menuextra-stopped.tiff" : @"/tmp/wg-menuextra.tiff";
    [tiff writeToFile:out atomically:YES];
    printf("image: %s (%.0fx%.0f), presentation changed %d times\n", [out UTF8String], [[extra image] size].width,
           [[extra image] size].height, [ctx count]);
    [extra menuExtraWillUnload];
    printf(failures ? "FAILED\n" : "ok\n");
    return failures != 0;
  }
}
