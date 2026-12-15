/* menutest: the menu bar WGSetMainMenu makes, item by item (on a spare X
 * server). It checks that each item has an action, and that Window is the
 * windows menu. */
#import <AppKit/AppKit.h>
#import "WGMenu.h"

static int failures;

static void Dump(NSMenu *m, int depth)
{
  for (NSMenuItem *i in [m itemArray]) {
    if ([i isSeparatorItem]) {
      printf("%*s----\n", depth * 2, "");
      continue;
    }
    printf("%*s%s%s%s\n", depth * 2, "", [[i title] UTF8String], [[i keyEquivalent] length] ? "  ^" : "",
           [[i keyEquivalent] UTF8String]);
    if ([i submenu])
      Dump([i submenu], depth + 1);
    else if (![i action]) {
      printf("FAIL: %s has no action\n", [[i title] UTF8String]);
      failures++;
    }
  }
}

int main(int argc, const char *argv[])
{
  @autoreleasepool {
    [NSApplication sharedApplication];
    NSMenu *view = [[NSMenu alloc] initWithTitle:@"View"];
    [view addItemWithTitle:@"Refresh" action:@selector(refresh:) keyEquivalent:@"r"];
    WGSetMainMenu(@[ view ]);
    NSMenu *bar = [NSApp mainMenu];
    Dump(bar, 0);
    if ([NSApp windowsMenu] != [[bar itemWithTitle:@"Window"] submenu]) {
      printf("FAIL: Window is not the windows menu\n");
      failures++;
    }
    printf(failures ? "FAILED\n" : "ok\n");
    return failures != 0;
  }
}
