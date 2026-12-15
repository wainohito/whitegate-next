/* The menu bar of WhiteGate's applications, laid out as Gershwin's own
 * applications have it: the application's menu (About, Hide, Hide Others,
 * Show All, Quit), Edit, the application's own menus, and Window. */
#import <AppKit/AppKit.h>

/* Sets it; middle: the menus to put between Edit and Window. */
void WGSetMainMenu(NSArray *middle);
