#import "WGMenu.h"
#import "WGLocal.h"

static NSMenuItem *Add(NSMenu *m, NSString *title, SEL action, NSString *key)
{
  return (NSMenuItem *)[m addItemWithTitle:title action:action keyEquivalent:key];
}

static void Attach(NSMenu *bar, NSMenu *sub)
{
  [[bar addItemWithTitle:[sub title] action:NULL keyEquivalent:@""] setSubmenu:sub];
}

void WGSetMainMenu(NSArray *middle)
{
  NSString *app = [[NSProcessInfo processInfo] processName];
  NSMenu *bar = [[NSMenu alloc] initWithTitle:@""];

  NSMenu *appMenu = [[NSMenu alloc] initWithTitle:app];
  Add(appMenu, [NSString stringWithFormat:_(@"About %@"), app], @selector(orderFrontStandardAboutPanel:), @"");
  [appMenu addItem:[NSMenuItem separatorItem]];
  Add(appMenu, [NSString stringWithFormat:_(@"Hide %@"), app], @selector(hide:), @"h");
  Add(appMenu, _(@"Hide Others"), @selector(hideOtherApplications:), @"");
  Add(appMenu, _(@"Show All"), @selector(unhideAllApplications:), @"");
  [appMenu addItem:[NSMenuItem separatorItem]];
  Add(appMenu, [NSString stringWithFormat:_(@"Quit %@"), app], @selector(terminate:), @"q");
  Attach(bar, appMenu);

  NSMenu *edit = [[NSMenu alloc] initWithTitle:_(@"Edit")];
  Add(edit, _(@"Copy"), @selector(copy:), @"c");
  Add(edit, _(@"Select All"), @selector(selectAll:), @"a");
  Attach(bar, edit);

  for (NSMenu *m in middle)
    Attach(bar, m);

  NSMenu *win = [[NSMenu alloc] initWithTitle:_(@"Window")];
  Add(win, _(@"Minimize"), @selector(performMiniaturize:), @"m");
  Add(win, _(@"Zoom"), @selector(performZoom:), @"");
  [win addItem:[NSMenuItem separatorItem]];
  Add(win, _(@"Bring All to Front"), @selector(arrangeInFront:), @"");
  [win addItem:[NSMenuItem separatorItem]];
  Add(win, _(@"Close"), @selector(performClose:), @"w");
  Attach(bar, win);

  [NSApp setMainMenu:bar];
  [NSApp setWindowsMenu:win];
}
