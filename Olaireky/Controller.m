/* Olaireky.app: which app sent and received how much, and with whom, over
 * the last hour to month in Gershwin's look. The
 * same window as the macOS and Qt ones: the span, by app or by other end,
 * the totals; a row a program (or other end) with its bar, amounts and
 * sparkline, opened to show where (or who) and by which port. */
#import "Controller.h"
#import "Cells.h"
#import "Service.h"
#import "Words.h"

/* How many rows; the rest go into "Other" (two or more: one is shown as itself). */
static const NSUInteger TOP = 20;

static NSTextField *Label(NSRect r, NSString *text)
{
  NSTextField *t = [[NSTextField alloc] initWithFrame:r];
  [t setStringValue:text];
  [t setEditable:NO];
  [t setSelectable:NO];
  [t setBezeled:NO];
  [t setDrawsBackground:NO];
  return t;
}

static NSAttributedString *Arrows(long long rx, long long tx, NSFont *font)
{
  NSMutableAttributedString *s = [NSMutableAttributedString new];
  NSDictionary *plain = @{ NSFontAttributeName : font };
  [s appendAttributedString:[[NSAttributedString alloc] initWithString:@"↓"
                                                             attributes:@{ NSFontAttributeName : font, NSForegroundColorAttributeName : RxColor() }]];
  [s appendAttributedString:[[NSAttributedString alloc] initWithString:[[Words bytes:rx] stringByAppendingString:@"   "] attributes:plain]];
  [s appendAttributedString:[[NSAttributedString alloc] initWithString:@"↑"
                                                             attributes:@{ NSFontAttributeName : font, NSForegroundColorAttributeName : TxColor() }]];
  [s appendAttributedString:[[NSAttributedString alloc] initWithString:[Words bytes:tx] attributes:plain]];
  return s;
}

@interface Controller () <ServiceClient>
@end

@implementation Controller {
  NSWindow *window;
  NSPopUpButton *span, *by;
  NSButton *inside;
  NSTextField *legend, *total;
  NSScrollView *scroll;
  NSOutlineView *list;
  NSTextField *message, *note, *serviceLabel;
  NSTimer *timer;
  Service *service;
  NSTimeInterval last;
  BOOL reloading;

  NSArray *nodes;        /* the rows, each @{kind, o, key, children…} */
  NSMutableSet *open;    /* the keys of the rows opened, kept across updates */
  NSDictionary *status;
  NSDictionary *lines;   /* key -> points */
  long long since, until, step, scale;
}

- (void)applicationDidFinishLaunching:(NSNotification *)n
{
  service = [[Service alloc] initWithClient:self];
  open = [NSMutableSet set];
  [self buildMenu];
  [self buildWindow];
  [window makeKeyAndOrderFront:nil];
  [self refresh:YES];
  timer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app
{
  return YES;
}

/* ------------------------------------------------------------------ menu */
- (void)buildMenu
{
  NSMenu *m = [[NSMenu alloc] initWithTitle:@"Olaireky"];
  NSMenu *info = [[NSMenu alloc] initWithTitle:_(@"Info")];
  [info addItemWithTitle:_(@"Info Panel...") action:@selector(orderFrontStandardInfoPanel:) keyEquivalent:@""];
  [[m addItemWithTitle:_(@"Info") action:NULL keyEquivalent:@""] setSubmenu:info];
  /* Not "表示": GNUstep renames the item called "Show" (表示) to "Hide". */
  NSMenu *view = [[NSMenu alloc] initWithTitle:_(@"View")];
  NSArray *spans = [self spanTitles];
  for (NSUInteger i = 0; i < [spans count]; i++) {
    NSMenuItem *it = (NSMenuItem *)[view addItemWithTitle:spans[i] action:@selector(chooseSpan:)
                              keyEquivalent:[NSString stringWithFormat:@"%lu", (unsigned long)i + 1]];
    [it setTag:i];
    [it setTarget:self];
  }
  [[view addItemWithTitle:_(@"By App") action:@selector(chooseBy:) keyEquivalent:@""] setTag:0];
  [[view addItemWithTitle:_(@"By Other End") action:@selector(chooseBy:) keyEquivalent:@""] setTag:1];
  [[m addItemWithTitle:_(@"View") action:NULL keyEquivalent:@""] setSubmenu:view];
  [[m addItemWithTitle:_(@"Refresh") action:@selector(refreshNow:) keyEquivalent:@"r"] setTarget:self];
  NSMenu *edit = [[NSMenu alloc] initWithTitle:_(@"Edit")];
  [edit addItemWithTitle:_(@"Copy") action:@selector(copy:) keyEquivalent:@"c"];
  [[m addItemWithTitle:_(@"Edit") action:NULL keyEquivalent:@""] setSubmenu:edit];
  NSMenu *win = [[NSMenu alloc] initWithTitle:_(@"Windows")];
  [win addItemWithTitle:_(@"Miniaturize Window") action:@selector(performMiniaturize:) keyEquivalent:@"m"];
  [win addItemWithTitle:_(@"Close Window") action:@selector(performClose:) keyEquivalent:@"w"];
  [[m addItemWithTitle:_(@"Windows") action:NULL keyEquivalent:@""] setSubmenu:win];
  [NSApp setWindowsMenu:win];
  [m addItemWithTitle:_(@"Hide") action:@selector(hide:) keyEquivalent:@"h"];
  [m addItemWithTitle:_(@"Quit") action:@selector(terminate:) keyEquivalent:@"q"];
  [NSApp setMainMenu:m];
}

- (NSArray *)spanTitles
{
  return @[ _(@"Last Hour"), _(@"Last 24 Hours"), _(@"Last 7 Days"),
            _(@"Last 30 Days") ];
}

/* ------------------------------------------------------------------ window */
- (void)buildWindow
{
  const CGFloat W = 980, H = 580;
  window = [[NSWindow alloc] initWithContentRect:NSMakeRect(140, 160, W, H)
                                       styleMask:NSTitledWindowMask | NSClosableWindowMask |
                                                 NSMiniaturizableWindowMask | NSResizableWindowMask
                                         backing:NSBackingStoreBuffered
                                           defer:NO];
  [window setTitle:@"Olaireky"];
  [window setMinSize:NSMakeSize(760, 360)];
  [window setFrameAutosaveName:@"Olaireky"];
  NSView *cv = [window contentView];
  NSUserDefaults *d = [NSUserDefaults standardUserDefaults];

  /* The span, by app or by other end, and the totals. */
  CGFloat x = 10, y = H - 36;
  NSTextField *l = Label(NSMakeRect(x, y + 3, 50, 20), _(@"Period:"));
  [l setAutoresizingMask:NSViewMinYMargin];
  [cv addSubview:l];
  span = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(x + 50, y, 140, 24) pullsDown:NO];
  [span addItemsWithTitles:[self spanTitles]];
  [span selectItemAtIndex:[d objectForKey:@"span"] ? [d integerForKey:@"span"] : 1];
  [span setTarget:self];
  [span setAction:@selector(changed:)];
  [span setAutoresizingMask:NSViewMinYMargin];
  [cv addSubview:span];
  l = Label(NSMakeRect(x + 205, y + 3, 50, 20), _(@"Show:"));
  [l setAutoresizingMask:NSViewMinYMargin];
  [cv addSubview:l];
  by = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(x + 255, y, 120, 24) pullsDown:NO];
  [by addItemsWithTitles:@[ _(@"By app"), _(@"By other end") ]];
  [by selectItemAtIndex:[d integerForKey:@"by"]];
  [by setTarget:self];
  [by setAction:@selector(changed:)];
  [by setAutoresizingMask:NSViewMinYMargin];
  [cv addSubview:by];
  inside = [[NSButton alloc] initWithFrame:NSMakeRect(x + 395, y + 2, 230, 20)];
  [inside setButtonType:NSSwitchButton];
  [inside setTitle:_(@"Inside this computer too")];
  [inside setState:[d boolForKey:@"inside"] ? NSOnState : NSOffState];
  [inside setTarget:self];
  [inside setAction:@selector(changed:)];
  [inside setToolTip:_(@"Connections between programs on this computer, counted for the one that connected.")];
  [inside setAutoresizingMask:NSViewMinYMargin];
  [cv addSubview:inside];

  NSFont *font = [NSFont systemFontOfSize:0];
  legend = Label(NSMakeRect(W - 370, y + 3, 120, 20), @"");
  NSMutableAttributedString *lg = [NSMutableAttributedString new];
  [lg appendAttributedString:[[NSAttributedString alloc] initWithString:@"■ " attributes:@{ NSFontAttributeName : font, NSForegroundColorAttributeName : RxColor() }]];
  [lg appendAttributedString:[[NSAttributedString alloc] initWithString:[_(@"received") stringByAppendingString:@"  "] attributes:@{ NSFontAttributeName : font }]];
  [lg appendAttributedString:[[NSAttributedString alloc] initWithString:@"■ " attributes:@{ NSFontAttributeName : font, NSForegroundColorAttributeName : TxColor() }]];
  [lg appendAttributedString:[[NSAttributedString alloc] initWithString:_(@"sent") attributes:@{ NSFontAttributeName : font }]];
  [legend setAttributedStringValue:lg];
  [legend setAutoresizingMask:NSViewMinXMargin | NSViewMinYMargin];
  [cv addSubview:legend];
  total = Label(NSMakeRect(W - 245, y + 3, 235, 20), @"");
  [total setAlignment:NSRightTextAlignment];
  [total setAutoresizingMask:NSViewMinXMargin | NSViewMinYMargin];
  [cv addSubview:total];

  /* The list. */
  scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(10, 30, W - 20, H - 76)];
  [scroll setHasVerticalScroller:YES];
  [scroll setHasHorizontalScroller:NO];
  [scroll setBorderType:NSBezelBorder];
  [scroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  list = [[NSOutlineView alloc] initWithFrame:[[scroll contentView] bounds]];
  NSArray *cols = @[ @[ @"name", _(@"App"), @250 ], @[ @"bar", _(@"Amount"), @170 ],
                     @[ @"rx", _(@"Received"), @84 ], @[ @"tx", _(@"Sent"), @84 ],
                     @[ @"spark", _(@"Over time"), @96 ], @[ @"parts", _(@"Mostly with"), @250 ] ];
  for (NSArray *c in cols) {
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:c[0]];
    [[col headerCell] setStringValue:c[1]];
    [col setWidth:[c[2] floatValue]];
    [col setMinWidth:40];
    [col setEditable:NO];
    if ([c[0] isEqual:@"name"] || [c[0] isEqual:@"parts"])
      [col setDataCell:[IconTextCell new]];
    else if ([c[0] isEqual:@"bar"])
      [col setDataCell:[BarCell new]];
    else if ([c[0] isEqual:@"spark"])
      [col setDataCell:[SparkCell new]];
    else
      [[col dataCell] setAlignment:NSRightTextAlignment];
    if ([c[0] isEqual:@"rx"] || [c[0] isEqual:@"tx"])
      [[col headerCell] setAlignment:NSRightTextAlignment];
    [list addTableColumn:col];
    if ([c[0] isEqual:@"name"])
      [list setOutlineTableColumn:col];
  }
  [list setRowHeight:20];
  [list setAutoresizesOutlineColumn:NO];
  [list setColumnAutoresizingStyle:NSTableViewLastColumnOnlyAutoresizingStyle];
  [list setAllowsMultipleSelection:NO];
  [list setDataSource:self];
  [list setDelegate:self];
  [list setTarget:self];
  [list setAction:@selector(clicked:)];
  [list setAutosaveName:@"OlairekyColumns"];
  [list setAutosaveTableColumns:YES];
  [scroll setDocumentView:list];
  [cv addSubview:scroll];

  /* Why there is nothing to show, or that nothing was sent. */
  message = Label(NSMakeRect(40, H / 2 - 60, W - 80, 120), @"");
  [message setAlignment:NSCenterTextAlignment];
  [message setSelectable:YES];
  [message setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin | NSViewMaxYMargin];
  [message setHidden:YES];
  [cv addSubview:message];

  /* The service, and its own load (../olaireky.md §2.5). */
  note = Label(NSMakeRect(10, 6, W / 2 - 10, 18), @"");
  [note setAutoresizingMask:NSViewWidthSizable | NSViewMaxYMargin];
  [cv addSubview:note];
  serviceLabel = Label(NSMakeRect(W / 2, 6, W / 2 - 10, 18), _(@"Reading the record..."));
  [serviceLabel setAlignment:NSRightTextAlignment];
  [serviceLabel setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
  [serviceLabel setToolTip:_(@"whitegated's own use of this computer, over the last minute")];
  [cv addSubview:serviceLabel];
  for (NSTextField *t in @[ note, serviceLabel ])
    [t setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
  [self updateHeadings];
}

- (void)updateHeadings
{
  BOOL remote = [self byRemote];
  [[[list tableColumnWithIdentifier:@"name"] headerCell] setStringValue:remote ? _(@"Other end") : _(@"App")];
  [[[list tableColumnWithIdentifier:@"parts"] headerCell] setStringValue:remote ? _(@"Mostly by") : _(@"Mostly with")];
  [[list headerView] setNeedsDisplay:YES];
}

/* ------------------------------------------------------------------ fetching */
- (BOOL)byRemote
{
  return [by indexOfSelectedItem] == 1;
}

- (long long)spanSeconds
{
  static const long long s[] = { 3600, 86400, 7 * 86400, 30 * 86400 };
  return s[MAX(0, MIN(3, [span indexOfSelectedItem]))];
}

/* The sparklines' slot: about 30 of them. */
- (long long)spanStep
{
  static const long long s[] = { 120, 3600, 6 * 3600, 86400 };
  return s[MAX(0, MIN(3, [span indexOfSelectedItem]))];
}

/* How often to fetch again: the short spans change by the second. */
- (int)every
{
  return [span indexOfSelectedItem] == 0 ? 5 : 30;
}

- (void)tick:(NSTimer *)t
{
  [self refresh:NO];
}

- (void)refreshNow:(id)sender
{
  [self refresh:YES];
}

- (void)refresh:(BOOL)now
{
  NSTimeInterval t = [NSDate timeIntervalSinceReferenceDate];
  if ([service busy] || (!now && t - last < [self every])) {
    if (now)
      last = 0; /* once the answer on its way is in */
    return;
  }
  last = t;
  NSMutableDictionary *q = [@{ @"since" : @(-[self spanSeconds]), @"by" : [self byRemote] ? @"remote" : @"app", @"top" : @8 } mutableCopy];
  if ([inside state] != NSOnState)
    q[@"where"] = @[ @"internet", @"lan", @"vm", @"unknown" ];
  NSMutableDictionary *s = [q mutableCopy];
  [s removeObjectForKey:@"top"];
  s[@"step"] = @([self spanStep]);
  [service fetch:q series:s];
}

- (void)changed:(id)sender
{
  NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
  [d setInteger:[span indexOfSelectedItem] forKey:@"span"];
  [d setInteger:[by indexOfSelectedItem] forKey:@"by"];
  [d setBool:[inside state] == NSOnState forKey:@"inside"];
  if (sender == by) {
    [open removeAllObjects];
    [self updateHeadings];
  }
  [self refresh:YES];
}

- (void)chooseSpan:(id)sender
{
  [span selectItemAtIndex:[sender tag]];
  [self changed:span];
}

- (void)chooseBy:(id)sender
{
  [by selectItemAtIndex:[sender tag]];
  [self changed:by];
}

- (NSString *)keyOf:(NSDictionary *)o
{
  return [self byRemote] ? [NSString stringWithFormat:@"%@|%@", o[@"remote"] ?: @"", o[@"where"] ?: @""]
                         : [NSString stringWithFormat:@"%@|%@", o[@"app"] ?: @"?", o[@"uid"] ?: @"-1"];
}

- (void)showMessage:(NSString *)text
{
  [message setStringValue:text];
  [message setHidden:NO];
  [scroll setHidden:YES];
}

- (void)fetched:(NSDictionary *)a
{
  NSString *problem = a[@"problem"];
  if (problem) {
    [total setStringValue:@""];
    [legend setHidden:YES];
    NSString *title, *text;
    if ([problem isEqual:@"missing"]) {
      title = _(@"The service that records the traffic (whitegated) isn't installed.");
      /* It comes with Olaireky: Build's catalog, or the package. */
      text = _(@"Install WhiteGate again: choose WhiteGate in Build's catalog, or install its package (whitegate-…-gershwin.pkg from whitegate-next's releases page).");
    } else if ([problem isEqual:@"old"]) {
      title = _(@"The service installed (whitegated) doesn't record the traffic.");
      text = _(@"Install WhiteGate again (Build's catalog, or its package).");
    } else if ([problem isEqual:@"error"]) {
      title = _(@"The service that records the traffic (whitegated) refused.");
      text = _(@"Its version may not suit this Olaireky: install WhiteGate again.");
    } else {
      title = _(@"Cannot reach the service that records the traffic (whitegated).");
      text = _(@"It may be stopped: sudo launchctl load /Local/Library/LaunchDaemons/org.whitegate.daemon.plist");
    }
    [self showMessage:[NSString stringWithFormat:@"%@\n\n%@\n\n%@", title, text, a[@"detail"] ?: @""]];
    [serviceLabel setStringValue:@""];
    return;
  }
  status = a[@"status"];
  NSDictionary *totals = a[@"totals"], *series = a[@"series"];
  until = [Words num:totals[@"until"]];
  since = until - [self spanSeconds];
  step = [Words num:series[@"step"]] ?: [self spanStep];
  NSMutableDictionary *ls = [NSMutableDictionary dictionary];
  for (NSDictionary *s in series[@"series"])
    ls[[self keyOf:s]] = s[@"points"] ?: @[];
  lines = ls;
  [legend setHidden:NO];
  NSFont *bold = [NSFont boldSystemFontOfSize:0];
  NSMutableAttributedString *tt = [[NSMutableAttributedString alloc] initWithString:_(@"Total  ") attributes:@{ NSFontAttributeName : bold }];
  [tt appendAttributedString:Arrows([Words num:totals[@"rx"]], [Words num:totals[@"tx"]], bold)];
  [total setAttributedStringValue:tt];

  NSArray *rows = totals[@"rows"] ?: @[];
  scale = 1;
  for (NSDictionary *o in rows)
    scale = MAX(scale, [Words total:o]);
  NSMutableArray *ns = [NSMutableArray array];
  NSUInteger shown = [rows count] > TOP + 1 ? TOP : [rows count];
  for (NSUInteger i = 0; i < shown; i++)
    [ns addObject:[self node:rows[i] rest:NO]];
  if ([rows count] > shown) {
    long long rx = 0, tx = 0;
    NSArray *restRows = [rows subarrayWithRange:NSMakeRange(shown, [rows count] - shown)];
    for (NSDictionary *o in restRows) {
      rx += [Words num:o[@"rx"]];
      tx += [Words num:o[@"tx"]];
    }
    [ns addObject:[self node:@{ @"rx" : @(rx), @"tx" : @(tx), @"rows" : restRows, @"count" : @([restRows count]) } rest:YES]];
  }
  nodes = ns;
  if ([nodes count]) {
    [message setHidden:YES];
    [scroll setHidden:NO];
  } else {
    [self showMessage:_(@"Nothing sent or received in this time.")];
  }
  NSString *selected = [list selectedRow] >= 0 ? [list itemAtRow:[list selectedRow]][@"key"] : nil;
  reloading = YES;
  [list reloadData];
  for (NSDictionary *n in nodes)
    if ([open containsObject:n[@"key"]])
      [list expandItem:n];
  reloading = NO;
  if (selected) {
    for (NSInteger r = 0; r < [list numberOfRows]; r++)
      if ([[list itemAtRow:r][@"key"] isEqual:selected]) {
        [list selectRow:r byExtendingSelection:NO];
        break;
      }
  }

  NSMutableArray *notes = [NSMutableArray array];
  if ([totals[@"only_yours"] boolValue])
    [notes addObject:_(@"Not an administrator: only the programs you run")];
  if ([inside state] != NSOnState)
    [notes addObject:_(@"Not counting inside this computer")];
  [note setStringValue:[notes componentsJoinedByString:@"  ·  "]];
  NSMutableString *sv = [NSMutableString stringWithFormat:@"whitegated %@", status[@"version"] ?: @"?"];
  NSDictionary *u = status[@"usage"];
  if ([Words num:u[@"memory"]] > 0)
    [sv appendFormat:@"  ·  %@ CPU %.1f%%  ·  %@%@", _(@"load"), [u[@"cpu"] doubleValue], _(@"memory "),
                     [Words bytes:[Words num:u[@"memory"]]]];
  [sv appendString:@"  ·  "];
  [sv appendString:Japanese() ? [NSString stringWithFormat:@"%d 秒ごとに更新", [self every]]
                              : [NSString stringWithFormat:@"updated every %d s", [self every]]];
  [serviceLabel setStringValue:sv];
}

/* ------------------------------------------------------------------ rows */
- (NSString *)summary:(NSDictionary *)o
{
  BOOL remote = [self byRemote];
  NSArray *raw = o[remote ? @"apps" : @"remotes"] ?: @[];
  NSArray *parts = [Words merged:raw byApp:remote];
  long long t = [Words total:o];
  NSMutableArray *shown = [NSMutableArray array];
  for (NSUInteger i = 0; i < [parts count] && i < 2; i++)
    [shown addObject:[NSString stringWithFormat:@"%@ %@", remote ? [Words name:parts[i]] : [Words peer:parts[i]],
                                                [Words percent:[Words total:parts[i]] of:t]]];
  long long count = o[remote ? @"app_count" : @"remote_count"] ? [Words num:o[remote ? @"app_count" : @"remote_count"]] : [raw count];
  long long more = count - ((long long)[raw count] - (long long)[parts count]) - (long long)[shown count];
  if (more > 0)
    [shown addObject:Japanese() ? [NSString stringWithFormat:@"他 %lld", more] : [NSString stringWithFormat:@"%lld more", more]];
  return [shown componentsJoinedByString:@" · "];
}

- (NSDictionary *)node:(NSDictionary *)o rest:(BOOL)rest
{
  BOOL remote = [self byRemote];
  NSMutableDictionary *n = [@{ @"kind" : @"row", @"o" : o } mutableCopy];
  NSMutableArray *points = [NSMutableArray array];
  if (rest) {
    n[@"key"] = @"|other rows|";
    n[@"text"] = Japanese() ? [NSString stringWithFormat:@"その他（%@ 件）", o[@"count"]] : [NSString stringWithFormat:@"Other (%@)", o[@"count"]];
    NSMutableArray *names = [NSMutableArray array];
    NSMutableDictionary *slots = [NSMutableDictionary dictionary];
    for (NSDictionary *r in o[@"rows"]) {
      if ([names count] < 4)
        [names addObject:remote ? [Words peer:r] : [Words name:r]];
      for (NSArray *p in lines[[self keyOf:r]]) {
        NSArray *s = slots[p[0]] ?: @[ p[0], @0, @0 ];
        slots[p[0]] = @[ p[0], @([Words num:s[1]] + [Words num:p[1]]), @([Words num:s[2]] + [Words num:p[2]]) ];
      }
    }
    for (id k in [[slots allKeys] sortedArrayUsingSelector:@selector(compare:)])
      [points addObject:slots[k]];
    n[@"parts"] = [names componentsJoinedByString:@" · "];
  } else {
    n[@"key"] = [self keyOf:o];
    n[@"text"] = remote ? [Words peer:o] : [Words name:o];
    NSImage *img = remote ? [Words placeIcon:o[@"where"]] : [Words programIcon:o];
    if (img)
      n[@"image"] = img;
    [points addObjectsFromArray:lines[n[@"key"]] ?: @[]];
    n[@"parts"] = [self summary:o];
  }
  n[@"points"] = points;
  n[@"scale"] = @(scale);
  n[@"children"] = [self children:o rest:rest];
  return n;
}

/* An opened row: its other ends (or programs) with how much each, and its ports. */
- (NSArray *)children:(NSDictionary *)o rest:(BOOL)rest
{
  BOOL remote = [self byRemote];
  /* In the other ends of a program; or the programs of an other end (and of "Other", the rows themselves). */
  BOOL apps = rest ? !remote : remote;
  NSArray *raw = o[remote ? @"apps" : @"remotes"] ?: @[];
  NSArray *parts = rest ? o[@"rows"] : [Words merged:raw byApp:remote];
  long long t = [Words total:o];
  long long sc = rest ? scale : MAX(1, t);
  NSMutableArray *out = [NSMutableArray array];
  for (NSUInteger i = 0; i < [parts count] && i < (rest ? 30 : 8); i++) {
    NSDictionary *p = parts[i];
    NSMutableDictionary *c = [@{ @"kind" : @"part", @"o" : p, @"scale" : @(sc), @"thin" : @YES,
                                 @"key" : [NSString stringWithFormat:@"%@/%lu", [self keyOf:o], (unsigned long)i] } mutableCopy];
    c[@"text"] = apps ? [Words name:p] : [Words peer:p];
    NSImage *img = apps ? [Words programIcon:p] : [Words placeIcon:p[@"where"]];
    if (img)
      c[@"image"] = img;
    c[@"percent"] = [Words percent:[Words total:p] of:t];
    NSString *where = p[@"where"];
    if (!apps && where && ![where isEqual:@"internet"] && ![where isEqual:@"unknown"])
      c[@"parts"] = [Words place:where];
    [out addObject:c];
  }
  long long count = o[remote ? @"app_count" : @"remote_count"] ? [Words num:o[remote ? @"app_count" : @"remote_count"]] : [raw count];
  if (!rest && count > (long long)[raw count])
    [out addObject:@{ @"kind" : @"line", @"key" : @"more",
                      @"text" : Japanese() ? [NSString stringWithFormat:@"…ほか %lld 件", count - (long long)[raw count]]
                                           : [NSString stringWithFormat:@"… and %lld more", count - (long long)[raw count]] }];
  /* The ports, a row each (a line across the columns would be cut off at the first). */
  NSArray *ports = o[@"ports"];
  if (!rest && [ports count]) {
    [out addObject:@{ @"kind" : @"line", @"key" : @"ports", @"text" : _(@"By port:") }];
    NSUInteger i = 0;
    for (NSDictionary *p in ports) {
      long long port = [Words num:p[@"port"]];
      NSString *proto = p[@"proto"] ?: @"?";
      NSString *use = [Words portUse:port proto:proto];
      NSString *dir = [p[@"dir"] isEqual:@"in"] ? _(@" (incoming)") : @"";
      NSString *what = port == 0 ? [[proto uppercaseString] stringByAppendingString:_(@" (no fixed other end)")]
                                 : [NSString stringWithFormat:@"%lld/%@%@%@", port, proto, use ? [@" " stringByAppendingString:use] : @"", dir];
      [out addObject:@{ @"kind" : @"part", @"o" : p, @"scale" : @(MAX(1, t)), @"thin" : @YES, @"text" : what,
                        @"percent" : [Words percent:[Words total:p] of:t],
                        @"key" : [NSString stringWithFormat:@"%@/port%lu", [self keyOf:o], (unsigned long)i++] }];
    }
  }
  return out;
}

/* ------------------------------------------------------------------ outline view */
- (NSInteger)outlineView:(NSOutlineView *)v numberOfChildrenOfItem:(id)item
{
  return item ? [item[@"children"] count] : [nodes count];
}

- (id)outlineView:(NSOutlineView *)v child:(NSInteger)i ofItem:(id)item
{
  return item ? item[@"children"][i] : nodes[i];
}

- (BOOL)outlineView:(NSOutlineView *)v isItemExpandable:(id)item
{
  return [item[@"children"] count] > 0;
}

- (id)outlineView:(NSOutlineView *)v objectValueForTableColumn:(NSTableColumn *)col byItem:(id)item
{
  NSString *c = [col identifier];
  NSDictionary *o = item[@"o"];
  BOOL line = [item[@"kind"] isEqual:@"line"];
  if ([c isEqual:@"name"])
    return @{ @"text" : item[@"text"] ?: @"", @"image" : item[@"image"] ?: [NSNull null], @"dim" : @(line || [item[@"dim"] boolValue]),
              @"noicon" : @(line) };
  if (line)
    return nil;
  if ([c isEqual:@"bar"])
    return @{ @"rx" : o[@"rx"] ?: @0, @"tx" : o[@"tx"] ?: @0, @"scale" : item[@"scale"] ?: @1, @"thin" : item[@"thin"] ?: @NO };
  if ([c isEqual:@"rx"])
    return [@"↓ " stringByAppendingString:[Words bytes:[Words num:o[@"rx"]]]];
  if ([c isEqual:@"tx"])
    return [@"↑ " stringByAppendingString:[Words bytes:[Words num:o[@"tx"]]]];
  if ([c isEqual:@"spark"])
    return item[@"percent"] ?: @{ @"points" : item[@"points"] ?: @[], @"since" : @(since), @"until" : @(until), @"step" : @(step) };
  if ([c isEqual:@"parts"])
    return @{ @"text" : item[@"parts"] ?: @"", @"dim" : @YES, @"noicon" : @YES };
  return nil;
}

- (void)outlineView:(NSOutlineView *)v willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)col item:(id)item
{
  NSString *c = [col identifier];
  if ([c isEqual:@"rx"] && [cell respondsToSelector:@selector(setTextColor:)])
    [cell setTextColor:[RxColor() shadowWithLevel:0.15]];
  else if ([c isEqual:@"tx"] && [cell respondsToSelector:@selector(setTextColor:)])
    [cell setTextColor:[TxColor() shadowWithLevel:0.25]];
  else if ([c isEqual:@"spark"] && [cell respondsToSelector:@selector(setTextColor:)])
    [cell setTextColor:[NSColor darkGrayColor]];
}

- (BOOL)outlineView:(NSOutlineView *)v shouldEditTableColumn:(NSTableColumn *)col item:(id)item
{
  return NO;
}

/* A line spanning the row (the ports) reads across the columns. */
- (void)outlineViewItemDidExpand:(NSNotification *)n
{
  NSString *k = [[n userInfo] objectForKey:@"NSObject"][@"key"];
  if (k)
    [open addObject:k];
}

- (void)outlineViewItemDidCollapse:(NSNotification *)n
{
  NSString *k = [[n userInfo] objectForKey:@"NSObject"][@"key"];
  if (k && !reloading)
    [open removeObject:k];
}

/* A click on a row opens it (the triangle alone is small). */
- (void)clicked:(id)sender
{
  NSInteger r = [list clickedRow] >= 0 ? [list clickedRow] : [list selectedRow];
  if (r < 0)
    return;
  id item = [list itemAtRow:r];
  if ([list levelForItem:item] != 0 || ![item[@"children"] count])
    return;
  if ([list isItemExpanded:item])
    [list collapseItem:item];
  else
    [list expandItem:item];
}

/* Copy: the selected row as text. */
- (void)copy:(id)sender
{
  NSInteger r = [list selectedRow];
  if (r < 0)
    return;
  NSDictionary *item = [list itemAtRow:r], *o = item[@"o"];
  NSString *s = o ? [NSString stringWithFormat:@"%@\t↓%@\t↑%@", item[@"text"], [Words bytes:[Words num:o[@"rx"]]], [Words bytes:[Words num:o[@"tx"]]]]
                  : item[@"text"];
  NSPasteboard *pb = [NSPasteboard generalPasteboard];
  [pb declareTypes:@[ NSStringPboardType ] owner:nil];
  [pb setString:s forType:NSStringPboardType];
}

@end
