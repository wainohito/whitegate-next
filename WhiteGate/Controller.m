/* WhiteGate's window: the apps and the system's programs that used the
 * network, with where each connected; the connections now; and who waits
 * for connections from outside. The tabs are those of the macOS and Linux
 * windows. */
#import "Controller.h"
#import "Ask.h"
#import "Detail.h"
#import "Question.h"
#import "ListPane.h"
#import "Words.h"
#import "WGMenu.h"

#include <string.h>
#include <sys/sysctl.h>
#include <unistd.h>

static const NSTimeInterval EVERY = 5;

/* Opening at login: loginwindow's session starts the apps of
 * ~/Library/LoginWindow/SessionApps (else of its own SessionApps) in
 * order, the last in the foreground. WhiteGate goes just before that
 * one, in the person's own list (a copy of the system's at first). */
#define SYSTEM_SESSION_APPS @"/System/Library/CoreServices/loginwindow.app/Resources/SessionApps"

static NSString *SessionAppsPath(void)
{
  return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/LoginWindow/SessionApps"];
}

/* A line's app, without its comment and spaces. */
static NSString *SessionApp(NSString *line)
{
  NSRange hash = [line rangeOfString:@"#"];
  if (hash.location != NSNotFound)
    line = [line substringToIndex:hash.location];
  return [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

static BOOL IsWhiteGate(NSString *app)
{
  return [app isEqual:@"WhiteGate.app"] || [app isEqual:@"WhiteGate"];
}

static BOOL OpensAtLogin(void)
{
  NSString *text = [NSString stringWithContentsOfFile:SessionAppsPath() encoding:NSUTF8StringEncoding error:NULL];
  for (NSString *l in [text componentsSeparatedByString:@"\n"])
    if (IsWhiteGate(SessionApp(l)))
      return YES;
  return NO;
}

static NSString *SetOpensAtLogin(BOOL on)
{
  NSString *path = SessionAppsPath();
  NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL]
                     ?: [NSString stringWithContentsOfFile:SYSTEM_SESSION_APPS encoding:NSUTF8StringEncoding error:NULL]
                     ?: @"Dock.app\nWorkspace.app\n";
  NSMutableArray *lines = [NSMutableArray array];
  for (NSString *l in [text componentsSeparatedByString:@"\n"])
    if (!IsWhiteGate(SessionApp(l)))
      [lines addObject:l];
  while ([lines count] && ![[lines lastObject] length])
    [lines removeLastObject];
  if (on) {
    NSInteger last = -1;
    for (NSUInteger i = 0; i < [lines count]; i++)
      if ([SessionApp(lines[i]) length])
        last = (NSInteger)i;
    /* Before the foreground app (Workspace), which keeps the session. */
    [lines insertObject:@"WhiteGate.app" atIndex:last < 0 ? [lines count] : (NSUInteger)last];
    if (last < 0)
      [lines addObject:@"Workspace.app"];
  }
  NSString *out = [[lines componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"];
  NSError *err = nil;
  [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent]
                            withIntermediateDirectories:YES attributes:nil error:NULL];
  if (![out writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&err])
    return [err localizedDescription] ?: path;
  return nil;
}

/* Started by loginwindow's session (opening at login): then no window,
 * only the Dock icon and the questions. */
static BOOL StartedAtLogin(void)
{
  int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ARGS, (int)getppid() };
  char buf[4096];
  size_t len = sizeof(buf);
  if (sysctl(mib, 4, buf, &len, NULL, 0) != 0)
    return NO;
  const char *want = "loginwindow.app/Resources/session";
  /* Its arguments, each ending in a NUL. */
  for (size_t i = 0; i < len;) {
    const size_t n = strnlen(buf + i, len - i);
    if (n < len - i && strstr(buf + i, want))
      return YES;
    i += n + 1;
  }
  return NO;
}

static NSTextField *Label(NSRect r, NSString *text)
{
  NSTextField *t = [[NSTextField alloc] initWithFrame:r];
  [t setStringValue:text ?: @""];
  [t setEditable:NO];
  [t setSelectable:NO];
  [t setBezeled:NO];
  [t setDrawsBackground:NO];
  return t;
}

static NSString *Str(id v)
{
  return [v isKindOfClass:[NSString class]] ? v : nil;
}

static long long Num(id v)
{
  return [Words num:v];
}

/* Orders for sorting (functions: GNUstep marks the block-taking sorts as
 * not portable). */
static NSInteger NewestFirst(id a, id b, void *ctx)
{
  long long x = Num(a[@"last"]), y = Num(b[@"last"]);
  return x > y ? NSOrderedAscending : x < y ? NSOrderedDescending : NSOrderedSame;
}

static NSInteger ByName(id x, id y, void *ctx)
{
  return [x[@"name"] localizedCaseInsensitiveCompare:y[@"name"]];
}

/* A program's listeners: by port, then address. */
static NSInteger ByPortAddress(id x, id y, void *ctx)
{
  long long p = Num(x[@"lport"]), q = Num(y[@"lport"]);
  return p < q ? NSOrderedAscending : p > q ? NSOrderedDescending
                                             : [Str(x[@"local"]) ?: @"" compare:Str(y[@"local"]) ?: @""];
}

/* Rows of programs waiting: by their first port, then name. */
static NSInteger ByPortName(id x, id y, void *ctx)
{
  long long p = [x[@"lport"] longLongValue], q = [y[@"lport"] longLongValue];
  return p < q ? NSOrderedAscending : p > q ? NSOrderedDescending : [x[@"name"] compare:y[@"name"]];
}

/* The programs of the record, newest first: each with what it is, the
 * places it connected to and who ran it (uids). One program, whoever ran
 * it. */
static NSArray *Programs(NSArray *log)
{
  NSMutableDictionary *by = [NSMutableDictionary dictionary];
  NSMutableArray *order = [NSMutableArray array];
  for (NSDictionary *e in log) {
    if (![e isKindOfClass:[NSDictionary class]] || !Str(e[@"app"]))
      continue;
    NSString *key = e[@"app"];
    NSMutableDictionary *p = by[key];
    if (!p) {
      p = [e mutableCopy];
      p[@"key"] = key;
      p[@"entries"] = [NSMutableArray array];
      p[@"uids"] = [NSMutableArray array];
      p[@"last"] = @0;
      by[key] = p;
      [order addObject:p];
    }
    [p[@"entries"] addObject:e];
    NSMutableArray *uids = [NSMutableArray arrayWithObjects:e[@"uid"], nil];
    if ([e[@"uids"] isKindOfClass:[NSArray class]])
      [uids addObjectsFromArray:e[@"uids"]];
    for (id u in uids) {
      if ([u isKindOfClass:[NSNumber class]] && ![p[@"uids"] containsObject:u])
        [p[@"uids"] addObject:u];
    }
    /* What it is, as its newest record says: older ones keep what the
     * version that wrote them thought. */
    if (Num(e[@"last"]) > Num(p[@"last"]) && Str(e[@"kind"]))
      p[@"kind"] = e[@"kind"];
    if (Num(e[@"last"]) > Num(p[@"last"]))
      p[@"last"] = e[@"last"];
  }
  for (NSMutableDictionary *p in order) {
    p[@"entries"] = [p[@"entries"] sortedArrayUsingFunction:NewestFirst context:NULL];
    p[@"uids"] = [p[@"uids"] sortedArrayUsingSelector:@selector(compare:)];
  }
  return [order sortedArrayUsingFunction:NewestFirst context:NULL];
}

@interface ProgramsTab : NSObject
@property (readonly) NSView *view;
@property (readonly) ListPane *list, *places;
- (instancetype)initWithFrame:(NSRect)frame system:(BOOL)system;
- (void)show:(NSArray *)programs;
/* What an AI said of each program (app -> note), shown with it. */
@property (nonatomic, copy) NSDictionary *notes;
/* What was chosen for each program connecting out (app -> allow | lan |
 * deny), shown in the list and in its pop-up. */
@property (nonatomic, copy) NSDictionary *rules;
/* Told -askAI: by the Ask an AI button, and -chooseOutbound:verdict:. */
@property (weak) id owner;
@end

@interface NSObject (ProgramsTabOwner)
- (void)chooseOutbound:(NSString *)app verdict:(NSString *)verdict;
@end

/* What a program may do connecting out, as the list says it. */
static NSString *Allowed(NSString *v, BOOL sys)
{
  return [v isEqual:@"allow"] ? _(@"Internet") : [v isEqual:@"lan"] ? _(@"LAN only")
       : [v isEqual:@"deny"]  ? _(@"No network")
       : sys                  ? _(@"The system's")
                              : _(@"Not set");
}

/* The pop-up's items, in order. */
static NSArray *Verdicts(void)
{
  return @[ @"ask", @"allow", @"lan", @"deny" ];
}

@implementation ProgramsTab {
  BOOL system;
  NSArray *programs, *all;
  NSView *detail;
  NSTextField *mayLabel;
  NSPopUpButton *may;
  NSImageView *icon;
  NSTextField *title, *exe, *runs, *heading, *none;
  NSScrollView *aboutBox;
  NSTextView *about;
  NSButton *ask;
}

- (instancetype)initWithFrame:(NSRect)frame system:(BOOL)sys
{
  if (!(self = [super init]))
    return nil;
  system = sys;
  NSSplitView *split = [[NSSplitView alloc] initWithFrame:frame];
  [split setVertical:YES];
  [split setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  _view = split;
  const CGFloat W = frame.size.width, H = frame.size.height, L = 380;

  _list = [[ListPane alloc] initWithFrame:NSMakeRect(0, 0, L, H)
                                  columns:@[ @[ @"icon", @"", @22 ],
                                             @[ @"name", sys ? _(@"Program") : _(@"App"), @150 ],
                                             @[ @"allowed", _(@"Allowed"), @96 ],
                                             @[ @"last", _(@"Last"), @96 ] ]
                                 autosave:sys ? @"WGSystemList2" : @"WGAppList2"];
  [_list setTarget:self];
  [_list setAction:@selector(chose:)];
  [split addSubview:[_list view]];

  detail = [[NSView alloc] initWithFrame:NSMakeRect(L + 8, 0, W - L - 8, H)];
  [detail setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  const CGFloat DW = W - L - 8;
  icon = [[NSImageView alloc] initWithFrame:NSMakeRect(12, H - 62, 48, 48)];
  [icon setImageScaling:NSImageScaleProportionallyUpOrDown];
  [icon setAutoresizingMask:NSViewMinYMargin];
  [detail addSubview:icon];
  title = Label(NSMakeRect(70, H - 40, DW - 230, 26), @"");
  [title setFont:[NSFont boldSystemFontOfSize:17]];
  exe = Label(NSMakeRect(70, H - 62, DW - 80, 20), @"");
  runs = Label(NSMakeRect(12, H - 92, DW - 24, 20), @"");
  /* What it may do connecting out (as on Linux: May talk to). */
  mayLabel = Label(NSMakeRect(12, H - 122, 120, 20), _(@"May talk to:"));
  [mayLabel setAutoresizingMask:NSViewMinYMargin];
  [detail addSubview:mayLabel];
  may = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(136, H - 126, 300, 26) pullsDown:NO];
  [may addItemsWithTitles:@[ sys ? _(@"Not set (the system's: allowed)") : _(@"Not set yet (asks first)"),
                             _(@"The Internet and the local network"), _(@"The local network only"),
                             _(@"Nothing (blocked)") ]];
  [may setTarget:self];
  [may setAction:@selector(chooseMay:)];
  [may setAutoresizingMask:NSViewMinYMargin];
  [detail addSubview:may];
  /* What an AI said of it, when the person kept the answer. */
  NSTextView *aboutText;
  aboutBox = AboutBox(NSMakeRect(12, H - 200, DW - 24, 70), &aboutText);
  about = aboutText;
  [detail addSubview:aboutBox];
  heading = Label(NSMakeRect(12, H - 222, DW - 24, 20), _(@"Where it connected"));
  [heading setFont:[NSFont boldSystemFontOfSize:0]];
  ask = [[NSButton alloc] initWithFrame:NSMakeRect(DW - 150, H - 44, 140, 26)];
  [ask setBezelStyle:NSRoundedBezelStyle];
  [ask setTitle:_(@"Ask an AI...")];
  [ask setTarget:self];
  [ask setAction:@selector(askAI:)];
  [ask setAutoresizingMask:NSViewMinXMargin | NSViewMinYMargin];
  [detail addSubview:ask];
  for (NSTextField *t in @[ title, exe, runs, heading ]) {
    [t setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
    [detail addSubview:t];
  }
  [exe setSelectable:YES];
  _places = [[ListPane alloc] initWithFrame:NSMakeRect(12, 10, DW - 24, H - 238)
                                    columns:@[ @[ @"icon", @"", @22 ], @[ @"place", _(@"Place"), @100 ],
                                               @[ @"other", _(@"Other end"), @180 ],
                                               @[ @"port", _(@"Port"), @160 ],
                                               @[ @"count", _(@"Times"), @44 ],
                                               @[ @"last", _(@"Last"), @96 ] ]
                                   autosave:@"WGPlaces"];
  [detail addSubview:[_places view]];
  none = Label(NSMakeRect(20, H / 2 - 20, DW - 40, 40),
               sys ? _(@"Choose a program of the system.")
                   : _(@"Choose an app."));
  [none setAlignment:NSCenterTextAlignment];
  [none setTextColor:[NSColor darkGrayColor]];
  [none setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin | NSViewMaxYMargin];
  [detail addSubview:none];
  [split addSubview:detail];
  [split adjustSubviews];
  [[_list view] setFrameSize:NSMakeSize(L, H)];
  [detail setFrameSize:NSMakeSize(W - L - [split dividerThickness], H)];
  [self chose:nil];
  return self;
}

- (void)show:(NSArray *)everything
{
  all = everything;
  NSMutableArray *mine = [NSMutableArray array], *rows = [NSMutableArray array];
  for (NSDictionary *p in all) {
    BOOL app = [p[@"kind"] isEqual:@"app"];
    if (app == system)
      continue;
    [mine addObject:p];
    [rows addObject:@{ @"key" : p[@"key"], @"app" : Str(p[@"app"]) ?: @"", @"icon" : [Words programIcon:p] ?: [NSNull null],
                       @"name" : [Words name:p], @"allowed" : Allowed(_rules[p[@"key"]], system),
                       @"last" : [Words when:Num(p[@"last"])] }];
  }
  programs = mine;
  [_list setRows:rows];
  [self chose:nil];
}

- (void)chose:(id)sender
{
  NSString *key = [_list chosen][@"key"];
  NSDictionary *p = nil;
  for (NSDictionary *q in programs)
    if ([q[@"key"] isEqual:key])
      p = q;
  for (NSView *v in @[ icon, title, exe, runs, mayLabel, may, aboutBox, heading, ask, [_places view] ])
    [v setHidden:p == nil];
  [none setHidden:p != nil];
  if (!p) {
    [_places setRows:@[]];
    return;
  }
  NSString *file = Str(p[@"exe"]);
  NSImage *generic = [file hasPrefix:@"/"] ? [[NSWorkspace sharedWorkspace] iconForFile:file] : nil;
  [icon setImage:[Words programIcon:p size:48] ?: generic];
  [title setStringValue:[Words name:p]];
  [exe setStringValue:Str(p[@"exe"]) ?: Str(p[@"app"]) ?: @""];
  [runs setStringValue:[NSString stringWithFormat:@"%@: %@", _(@"Runs as"),
                                                  [Words runsAsOf:p]]];
  NSUInteger i = [Verdicts() indexOfObject:_rules[p[@"key"]] ?: @"ask"];
  [may selectItemAtIndex:i == NSNotFound ? 0 : (NSInteger)i];
  [about setString:NoteText(_notes[Str(p[@"app"]) ?: @""])
                          ?: _(@"No explanation yet: Ask an AI... finds out what it is, and WhiteGate remembers the answer.")];
  NSMutableArray *rows = [NSMutableArray array];
  for (NSDictionary *e in p[@"entries"]) {
    NSString *place = [Words placeOf:e];
    BOOL in = [e[@"dir"] isEqual:@"in"];
    NSString *other = [(in ? @"← " : @"→ ") stringByAppendingString:[Words other:e]];
    [rows addObject:@{ @"key" : [NSString stringWithFormat:@"%@|%@|%@|%@", e[@"dir"], e[@"ip"], e[@"port"], e[@"proto"]],
                       @"icon" : [Words placeIcon:place], @"place" : [Words place:place], @"other" : other,
                       @"port" : [Words port:Num(e[@"port"]) proto:Str(e[@"proto"])],
                       @"count" : [NSString stringWithFormat:@"%lld", Num(e[@"count"])],
                       @"last" : [Words when:Num(e[@"last"])] }];
  }
  [_places setRows:rows];
}

- (void)setRules:(NSDictionary *)r
{
  if ([r isEqual:_rules])
    return;
  _rules = [r copy];
  if (all)
    [self show:all];
}

- (void)chooseMay:(id)sender
{
  NSString *key = [_list chosen][@"key"];
  NSInteger i = [may indexOfSelectedItem];
  if (![key length] || i < 0 || i >= (NSInteger)[Verdicts() count])
    return;
  [_owner chooseOutbound:key verdict:Verdicts()[i]];
}

- (void)setNotes:(NSDictionary *)n
{
  if ([n isEqual:_notes])
    return;
  _notes = [n copy];
  [self chose:nil];
}

- (void)askAI:(id)sender
{
  [_owner askAI:sender];
}

- (void)showDetails:(id)sender
{
  [_owner showDetails:sender];
}

@end

@interface Controller ()
- (NSString *)acceptOf:(NSDictionary *)l;
- (BOOL)alwaysOpen:(NSDictionary *)l;
- (NSInteger)acceptIndexOf:(NSDictionary *)l;
- (void)showInbound;
- (void)programChosen:(id)sender;
- (void)askAI:(id)sender;
- (void)showDetails:(id)sender;
@end

@implementation Controller {
  NSWindow *window;
  NSTabView *tabs;
  ProgramsTab *apps, *system;
  ListPane *now, *listening, *waitsOn;
  /* The listeners of each program (app key -> rows of waitsOn). */
  NSDictionary *listenersOf;
  NSTextField *status, *reachNote;
  /* WhiteGate's mode, at the top as on Linux: what it does now, and
   * the pop-up to change it (Start protecting... from Log only). */
  NSTextField *bannerTitle, *bannerText;
  NSPopUpButton *modeButton;
  NSButton *startButton;
  NSString *mode;
  NSMutableSet *answered;
  /* Who may connect from outside (pf): GetInbound's answer, the line above
   * the list with its button, and the choice for the chosen program. */
  NSDictionary *inbound;
  NSTextField *inboundText, *said;
  NSButton *inboundButton;
  WGDaemon *daemon;
  NSTimer *timer;
  /* Programs connecting out, asked about (AskOutbound) every second while
   * the window is open: its own connection, so the lists never wait. */
  WGDaemon *asker;
  NSTimer *askTimer;
  BOOL asking;
  NSDictionary *outbound;
  /* What whitegated last said: the record, who waits, the connections
   * now (each kept by its program), and what an AI said of each. */
  NSArray *lastLog, *lastListeners;
  NSMutableDictionary *sources;
  NSDictionary *notes;
  /* The program whose details (or Ask an AI) are to open once the
   * record and the listeners are in: @{ app, ask }. */
  NSDictionary *pending;
}

- (void)applicationDidFinishLaunching:(NSNotification *)n
{
  daemon = [[WGDaemon alloc] initWithClient:self];
  [self buildMenu];
  [self buildWindow];
  if (!StartedAtLogin())
    [window makeKeyAndOrderFront:nil];
  [self refresh:nil];
  timer = [NSTimer scheduledTimerWithTimeInterval:EVERY target:self selector:@selector(refresh:) userInfo:nil repeats:YES];
  asker = [[WGDaemon alloc] initWithClient:self];
  askTimer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(askOutbound:) userInfo:nil
                                             repeats:YES];
}

/* Asked even while a question is open: whitegated then knows someone is
 * there to ask (the programs connecting meanwhile wait for their turn). */
- (void)askOutbound:(id)sender
{
  [asker ask:@[ @"AskOutbound" ]];
}

/* A program connecting out that nothing was chosen for: whitegated holds
 * its connection until the answer (refused after 30 seconds). */
- (void)question:(NSDictionary *)q
{
  if (asking || ![Str(q[@"app"]) length] || [answered containsObject:q[@"ask"] ?: @0])
    return;
  asking = YES;
  if (!answered)
    answered = [NSMutableSet set];
  [answered addObject:q[@"ask"] ?: @0];
  __weak Controller *me = self;
  [QuestionPanel ask:q daemon:asker done:^(NSString *error) {
    Controller *c = me;
    if (!c)
      return;
    c->asking = NO;
    if (error)
      [c->status setStringValue:error];
    [c refresh:nil];
  }];
}

/* Running with its window closed it still asks (in Protect mode, with no
 * one to ask a program not chosen for is refused). */
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app
{
  return NO;
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible
{
  [window makeKeyAndOrderFront:nil];
  return NO;
}

- (void)showWindow:(id)sender
{
  [window makeKeyAndOrderFront:nil];
}

- (void)toggleOpenAtLogin:(id)sender
{
  NSString *error = SetOpensAtLogin(!OpensAtLogin());
  if (error)
    NSRunAlertPanel(@"WhiteGate", @"%@\n%@", _(@"OK"), nil, nil, _(@"The setting couldn't be changed:"), error);
  [sender setState:OpensAtLogin() ? NSOnState : NSOffState];
}

/* Protecting needs someone to ask: WhiteGate opens at login from now on. */
- (void)openAtLoginToAsk
{
  if (!OpensAtLogin())
    SetOpensAtLogin(YES);
  NSMenu *view = [[[NSApp mainMenu] itemWithTitle:_(@"View")] submenu];
  [[view itemWithTitle:_(@"Open at Login")] setState:OpensAtLogin() ? NSOnState : NSOffState];
}

- (void)buildMenu
{
  NSMenu *view = [[NSMenu alloc] initWithTitle:_(@"View")];
  [[view addItemWithTitle:_(@"Refresh") action:@selector(refresh:) keyEquivalent:@"r"] setTarget:self];
  [[view addItemWithTitle:_(@"WhiteGate Window") action:@selector(showWindow:) keyEquivalent:@"0"] setTarget:self];
  [view addItem:[NSMenuItem separatorItem]];
  NSMenuItem *login = (NSMenuItem *)[view addItemWithTitle:_(@"Open at Login") action:@selector(toggleOpenAtLogin:)
                                              keyEquivalent:@""];
  [login setTarget:self];
  [login setState:OpensAtLogin() ? NSOnState : NSOffState];
  WGSetMainMenu(@[ view ]);
}

- (void)buildWindow
{
  const CGFloat W = 960, H = 600;
  window = [[NSWindow alloc] initWithContentRect:NSMakeRect(120, 140, W, H)
                                       styleMask:NSTitledWindowMask | NSClosableWindowMask |
                                                 NSMiniaturizableWindowMask | NSResizableWindowMask
                                         backing:NSBackingStoreBuffered
                                           defer:NO];
  [window setTitle:@"WhiteGate"];
  [window setMinSize:NSMakeSize(820, 460)];
  [window setReleasedWhenClosed:NO];
  NSView *cv = [window contentView];

  /* The mode, always in sight. */
  const CGFloat B = 62;
  bannerTitle = Label(NSMakeRect(14, H - 30, W - 380, 20), @"");
  [bannerTitle setFont:[NSFont boldSystemFontOfSize:0]];
  bannerText = Label(NSMakeRect(14, H - 54, W - 380, 20), @"");
  [bannerText setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
  for (NSTextField *t in @[ bannerTitle, bannerText ]) {
    [t setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
    [cv addSubview:t];
  }
  NSTextField *modeLabel = Label(NSMakeRect(W - 360, H - 30, 100, 20), _(@"Mode:"));
  [modeLabel setAlignment:NSRightTextAlignment];
  [modeLabel setAutoresizingMask:NSViewMinXMargin | NSViewMinYMargin];
  [cv addSubview:modeLabel];
  modeButton = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(W - 252, H - 34, 238, 26) pullsDown:NO];
  [modeButton addItemsWithTitles:@[ _(@"Off"), _(@"Log only"), _(@"Protect (ask first)"), _(@"Strict") ]];
  [modeButton setTarget:self];
  [modeButton setAction:@selector(modeChosen:)];
  [modeButton setAutoenablesItems:NO];
  [modeButton setEnabled:NO];
  [modeButton setAutoresizingMask:NSViewMinXMargin | NSViewMinYMargin];
  [cv addSubview:modeButton];
  startButton = [[NSButton alloc] initWithFrame:NSMakeRect(W - 252, H - 60, 238, 24)];
  [startButton setBezelStyle:NSRoundedBezelStyle];
  [startButton setTitle:_(@"Start protecting…")];
  [startButton setTarget:self];
  [startButton setAction:@selector(startProtecting:)];
  [startButton setHidden:YES];
  [startButton setAutoresizingMask:NSViewMinXMargin | NSViewMinYMargin];
  [cv addSubview:startButton];

  tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(8, 28, W - 16, H - 34 - B)];
  [tabs setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  [tabs setDelegate:self];
  NSRect r = [tabs contentRect];
  r.origin = NSZeroPoint;
  r = NSInsetRect(r, 6, 6);

  apps = [[ProgramsTab alloc] initWithFrame:r system:NO];
  system = [[ProgramsTab alloc] initWithFrame:r system:YES];
  now = [[ListPane alloc] initWithFrame:r
                                columns:@[ @[ @"icon", @"", @22 ], @[ @"name", _(@"Program"), @200 ],
                                           @[ @"place", _(@"Place"), @110 ],
                                           @[ @"other", _(@"Other end"), @260 ],
                                           @[ @"port", _(@"Port"), @190 ],
                                           @[ @"local", _(@"This end"), @150 ] ]
                               autosave:@"WGNow"];

  NSView *lv = [[NSView alloc] initWithFrame:r];
  [lv setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  const CGFloat lw = r.size.width, lh = r.size.height;
  inboundText = Label(NSMakeRect(0, lh - 26, lw - 180, 20), @"");
  [inboundText setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
  [lv addSubview:inboundText];
  inboundButton = [[NSButton alloc] initWithFrame:NSMakeRect(lw - 170, lh - 30, 170, 26)];
  [inboundButton setBezelStyle:NSRoundedBezelStyle];
  [inboundButton setTitle:_(@"Manage...")];
  [inboundButton setTarget:self];
  [inboundButton setAction:@selector(toggleInbound:)];
  [inboundButton setEnabled:NO];
  [inboundButton setAutoresizingMask:NSViewMinXMargin | NSViewMinYMargin];
  [lv addSubview:inboundButton];
  /* One row a program: who may connect is chosen per program (what pf
   * is given are its ports, whichever they are now). Its ports and
   * addresses are in the list under it, for the chosen program. */
  /* The two lists in a split view: the divider between them moves. */
  NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 68, lw, lh - 104)];
  [split setVertical:NO];
  [split setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  listening = [[ListPane alloc] initWithFrame:NSMakeRect(0, 0, lw, lh - 222)
                                      columns:@[ @[ @"icon", @"", @22 ], @[ @"name", _(@"Program"), @200 ],
                                                 @[ @"port", _(@"Ports"), @150 ],
                                                 @[ @"reach", _(@"Who can reach it"), @300 ],
                                                 @[ @"accept", _(@"Accepts"), @170,
                                                    @[ _(@"anyone"), _(@"the LAN only"),
                                                       _(@"no one"), _(@"Anyone, for an hour") ] ] ]
                                     autosave:@"WGListeningPrograms2"];
  [listening setTarget:self];
  [listening setAction:@selector(programChosen:)];
  [listening setChoiceAction:@selector(chooseAccept:)];
  [split addSubview:[listening view]];
  waitsOn = [[ListPane alloc] initWithFrame:NSMakeRect(0, 0, lw, 112)
                                    columns:@[ @[ @"port", _(@"Port"), @220 ],
                                               @[ @"local", _(@"Waiting on"), @260 ],
                                               @[ @"reach", _(@"Who can reach it"), @360 ] ]
                                   autosave:@"WGWaitsOn"];
  [split addSubview:[waitsOn view]];
  [split adjustSubviews];
  [split setAutosaveName:@"WGListeningSplit"];
  [lv addSubview:split];
  said = Label(NSMakeRect(0, 44, lw, 20), @"");
  [said setTextColor:[NSColor redColor]];
  [said setAutoresizingMask:NSViewWidthSizable | NSViewMaxYMargin];
  [lv addSubview:said];
  reachNote = Label(NSMakeRect(0, 0, lw, 40),
                    _(@"0.0.0.0 and :: mean all of this computer's addresses. While WhiteGate manages it, who may connect is as the Accepts column says; whether they can be reached from the Internet also depends on your router. Connections from inside this computer always pass."));
  [reachNote setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
  [reachNote setAutoresizingMask:NSViewWidthSizable | NSViewMaxYMargin];
  [[reachNote cell] setWraps:YES];
  [lv addSubview:reachNote];

  /* Details and Ask an AI, for the program of a row: double-click, or
   * the menu of the right button (as on macOS). */
  [apps setOwner:self];
  [system setOwner:self];
  for (ListPane *l in @[ [apps list], [system list], now, listening ]) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    [[menu addItemWithTitle:_(@"Show Details") action:@selector(showDetails:) keyEquivalent:@""] setTarget:self];
    [[menu addItemWithTitle:_(@"Ask an AI...") action:@selector(askAI:) keyEquivalent:@""] setTarget:self];
    [l setMenu:menu];
    [l setDoubleAction:@selector(showDetails:)];
  }
  [now setTarget:self];
  NSArray *items = @[ @[ @"apps", _(@"Apps"), [apps view] ],
                      @[ @"system", _(@"System"), [system view] ],
                      @[ @"now", _(@"Now"), [now view] ],
                      @[ @"listening", _(@"Waiting for connections"), lv ] ];
  for (NSArray *i in items) {
    NSTabViewItem *t = [[NSTabViewItem alloc] initWithIdentifier:i[0]];
    [t setLabel:i[1]];
    NSView *holder = [[NSView alloc] initWithFrame:[tabs contentRect]];
    [holder setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [holder addSubview:i[2]];
    [t setView:holder];
    [tabs addTabViewItem:t];
  }
  NSString *last = [[NSUserDefaults standardUserDefaults] stringForKey:@"tab"];
  if (last && [tabs indexOfTabViewItemWithIdentifier:last] != NSNotFound)
    [tabs selectTabViewItemWithIdentifier:last];
  [cv addSubview:tabs];

  status = Label(NSMakeRect(10, 5, W - 20, 18), _(@"Asking whitegated..."));
  [status setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
  [status setAutoresizingMask:NSViewWidthSizable | NSViewMaxYMargin];
  [cv addSubview:status];
  /* Last: the saved size is then applied to the views already in the
   * window, which follow it. Set before them, a window saved smaller than
   * W x H kept views of W x H, cut off at the top (the tabs, the first
   * rows). */
  [window setFrameAutosaveName:@"WhiteGate"];
}

- (void)tabView:(NSTabView *)v didSelectTabViewItem:(NSTabViewItem *)item
{
  [[NSUserDefaults standardUserDefaults] setObject:[item identifier] forKey:@"tab"];
  [self refresh:nil];
}

- (void)refresh:(id)sender
{
  NSString *tab = [[tabs selectedTabViewItem] identifier];
  /* The connections with the listeners: one to a port waiting for
   * connections came from outside. */
  NSMutableArray *what = [NSMutableArray arrayWithObject:@"GetStatus"];
  [what addObjectsFromArray:[tab isEqual:@"now"] ? @[ @"GetListeners", @"GetConnections" ]
                          : [tab isEqual:@"listening"] ? @[ @"GetInbound", @"GetListeners" ] : @[ @"GetLog" ]];
  [what addObject:@"GetNotes"];
  [what addObject:@"GetOutbound"];
  /* For the details to open: the whole record and who waits. */
  if (pending)
    for (NSString *m in @[ @"GetLog", @"GetListeners" ])
      if (![what containsObject:m])
        [what addObject:m];
  [daemon ask:what];
}

- (void)daemonAnswered:(NSDictionary *)a problem:(NSString *)problem detail:(NSString *)detail
{
  if (problem) {
    NSString *why = [problem isEqual:@"missing"]
                      ? _(@"whitegated, WhiteGate's service, is not installed.")
                    : [problem isEqual:@"stopped"]
                      ? _(@"whitegated, WhiteGate's service, is not running.")
                      : [NSString stringWithFormat:@"%@ %@", _(@"whitegated did not answer:"), detail];
    [status setStringValue:why];
    return;
  }
  id qs = a[@"AskOutbound"];
  if ([qs isKindOfClass:[NSArray class]] && [qs count] && !asking && [qs[0] isKindOfClass:[NSDictionary class]])
    [self performSelector:@selector(question:) withObject:qs[0] afterDelay:0];
  id ob = a[@"GetOutbound"];
  if ([ob isKindOfClass:[NSDictionary class]]) {
    outbound = ob;
    NSDictionary *rules = [ob[@"apps"] isKindOfClass:[NSDictionary class]] ? ob[@"apps"] : @{};
    [apps setRules:rules];
    [system setRules:rules];
  }
  NSDictionary *st = a[@"GetStatus"];
  if ([st isKindOfClass:[NSDictionary class]]) {
    mode = Str(st[@"mode"]) ?: @"log";
    [self showMode];
    [status setStringValue:[NSString stringWithFormat:@"WhiteGate %@ · %@ %@", Str(st[@"version"]) ?: @"",
                                                      _(@"Recording since"), [Words when:Num(st[@"since"])]]];
  }
  if (!sources)
    sources = [NSMutableDictionary dictionary];
  id ns = a[@"GetNotes"];
  if ([ns isKindOfClass:[NSDictionary class]]) {
    notes = ns;
    [apps setNotes:notes];
    [system setNotes:notes];
  }
  id log = a[@"GetLog"];
  if ([log isKindOfClass:[NSArray class]]) {
    lastLog = log;
    NSArray *ps = Programs(log);
    [apps show:ps];
    [system show:ps];
  }
  id inb = a[@"GetInbound"];
  if ([inb isKindOfClass:[NSDictionary class]]) {
    inbound = inb;
    [self showInbound];
  }
  id ls = a[@"GetListeners"];
  if ([ls isKindOfClass:[NSArray class]]) {
    lastListeners = ls;
    for (NSDictionary *l in ls)
      if ([l isKindOfClass:[NSDictionary class]] && Str(l[@"app"]))
        sources[l[@"app"]] = l;
    [listening setRows:[self listenerRows:ls]];
    [self programChosen:nil];
  }
  id conns = a[@"GetConnections"];
  if ([conns isKindOfClass:[NSArray class]]) {
    for (NSDictionary *c in conns)
      if ([c isKindOfClass:[NSDictionary class]] && Str(c[@"app"]))
        sources[c[@"app"]] = c;
    [now setRows:[self connectionRows:conns listeners:[ls isKindOfClass:[NSArray class]] ? ls : @[]]];
  }
  if (pending && [log isKindOfClass:[NSArray class]] && [ls isKindOfClass:[NSArray class]]) {
    NSDictionary *p = pending;
    pending = nil;
    [self open:p[@"app"] ask:[p[@"ask"] boolValue]];
  }
}

/* The list of the tab in front. */
- (ListPane *)pane
{
  NSString *tab = [[tabs selectedTabViewItem] identifier];
  return [tab isEqual:@"apps"] ? [apps list] : [tab isEqual:@"system"] ? [system list]
       : [tab isEqual:@"now"]  ? now
                               : listening;
}

- (void)showDetails:(id)sender
{
  [self chosenProgramAsk:NO];
}

- (void)askAI:(id)sender
{
  [self chosenProgramAsk:YES];
}

/* Asks for the whole record and who waits now, then opens. */
- (void)chosenProgramAsk:(BOOL)ask
{
  NSString *app = Str([[self pane] chosen][@"app"]);
  if (![app length])
    return;
  pending = @{ @"app" : app, @"ask" : @(ask) };
  [self refresh:nil];
}

- (void)open:(NSString *)app ask:(BOOL)ask
{
  NSMutableArray *records = [NSMutableArray array], *waits = [NSMutableArray array];
  NSDictionary *program = nil;
  for (NSDictionary *p in Programs(lastLog))
    if ([p[@"app"] isEqual:app]) {
      program = program ?: p;
      [records addObjectsFromArray:p[@"entries"]];
    }
  for (NSDictionary *l in lastListeners)
    if ([l isKindOfClass:[NSDictionary class]] && [l[@"app"] isEqual:app])
      [waits addObject:l];
  program = program ?: [waits firstObject] ?: sources[app];
  if (!program)
    return;
  if (ask)
    [AskPanel showFor:program records:records listening:waits daemon:daemon];
  else
    [DetailPanel showFor:program records:records listening:waits note:notes[app] daemon:daemon];
}

- (NSArray *)connectionRows:(NSArray *)conns listeners:(NSArray *)ls
{
  NSMutableSet *waiting = [NSMutableSet set];
  for (NSDictionary *l in ls)
    if ([l isKindOfClass:[NSDictionary class]])
      [waiting addObject:[NSString stringWithFormat:@"%@/%lld", l[@"proto"], Num(l[@"lport"])]];
  NSMutableArray *rows = [NSMutableArray array];
  for (NSDictionary *c in conns) {
    if (![c isKindOfClass:[NSDictionary class]])
      continue;
    NSString *place = [Words placeOf:c];
    NSString *key = [NSString stringWithFormat:@"%@|%@|%@|%@|%@", c[@"proto"], c[@"local"], c[@"lport"], c[@"ip"], c[@"port"]];
    BOOL in = [c[@"dir"] isEqual:@"in"] ||
              (!c[@"dir"] && [waiting containsObject:[NSString stringWithFormat:@"%@/%lld", c[@"proto"], Num(c[@"lport"])]]);
    /* The port of the service: this end's when the other end came in. */
    long long port = in ? Num(c[@"lport"]) : Num(c[@"port"]);
    [rows addObject:@{ @"key" : key, @"app" : Str(c[@"app"]) ?: @"", @"icon" : [Words programIcon:c] ?: [NSNull null],
                       @"name" : [Words name:c],
                       @"place" : [Words place:place],
                       @"other" : [(in ? @"← " : @"→ ") stringByAppendingString:[Words other:c]],
                       @"port" : [Words port:port proto:Str(c[@"proto"])],
                       @"local" : [NSString stringWithFormat:@"%@ %lld", Str(c[@"local"]) ?: @"", Num(c[@"lport"])] }];
  }
  return [rows sortedArrayUsingFunction:ByName context:NULL];
}

/* How far a listener reaches: 0 this computer only, 1 the network of
 * one address, 2 every network. */
static int Reach(NSString *local)
{
  if ([local hasPrefix:@"127."] || [local isEqual:@"::1"])
    return 0;
  if (![local length] || [local isEqual:@"0.0.0.0"] || [local isEqual:@"::"] || [local isEqual:@"*"])
    return 2;
  return 1;
}

/* One row a program, its ports together; listenersOf keeps each one's
 * ports and addresses for the list under it. */
- (NSArray *)listenerRows:(NSArray *)ls
{
  NSMutableDictionary *byApp = [NSMutableDictionary dictionary];
  NSMutableDictionary *first = [NSMutableDictionary dictionary];
  for (NSDictionary *l in ls) {
    if (![l isKindOfClass:[NSDictionary class]])
      continue;
    NSString *app = Str(l[@"app"]) ?: Str(l[@"name"]) ?: @"?";
    NSMutableArray *mine = byApp[app];
    if (!mine) {
      mine = byApp[app] = [NSMutableArray array];
      first[app] = l;
    }
    [mine addObject:l];
  }
  NSMutableArray *rows = [NSMutableArray array];
  NSMutableDictionary *details = [NSMutableDictionary dictionary];
  for (NSString *app in byApp) {
    NSArray *mine = [byApp[app] sortedArrayUsingFunction:ByPortAddress context:NULL];
    NSMutableArray *ports = [NSMutableArray array], *detail = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    int reach = 0;
    BOOL outside = NO, onlyAlwaysOpen = YES;
    NSDictionary *widest = mine[0];
    for (NSDictionary *l in mine) {
      NSString *local = Str(l[@"local"]) ?: @"";
      NSString *port = [Words port:Num(l[@"lport"]) proto:Str(l[@"proto"])];
      /* In the program's row the bare port (its use is in the list under
       * it): the Accepts column must stay in sight. */
      NSString *bare = [NSString stringWithFormat:@"%lld/%@", Num(l[@"lport"]), Str(l[@"proto"]) ?: @"?"];
      NSString *key = [NSString stringWithFormat:@"%@|%@", port, local];
      if ([seen containsObject:key])
        continue;
      [seen addObject:key];
      if (![ports containsObject:bare])
        [ports addObject:bare];
      int r = Reach(local);
      if (r > reach) {
        reach = r;
        widest = l;
      }
      if (![l[@"reach"] isEqual:@"local"]) {
        outside = YES;
        if (![self alwaysOpen:l])
          onlyAlwaysOpen = NO;
      }
      [detail addObject:@{ @"key" : key, @"port" : port, @"local" : local, @"reach" : [Words reach:local] }];
    }
    details[app] = detail;
    NSDictionary *l = first[app];
    NSString *accept = nil;
    BOOL choosable = NO;
    if ([self inboundOn]) {
      if (!outside)
        accept = _(@"this computer only");
      else if (onlyAlwaysOpen)
        accept = _(@"always (DHCP)");
      else {
        accept = [self acceptOf:widest];
        choosable = YES;
      }
    }
    [rows addObject:@{ @"key" : app, @"app" : app, @"icon" : [Words programIcon:l] ?: [NSNull null],
                       @"name" : [Words name:l], @"port" : [ports componentsJoinedByString:@", "],
                       @"reach" : [Words reach:Str(widest[@"local"]) ?: @""], @"accept" : accept ?: @"",
                       @"lport" : @(Num(mine[0][@"lport"])),
                       /* The pop-up's item, where it can be chosen. */
                       @"acceptIndex" : choosable ? @([self acceptIndexOf:l]) : [NSNull null] }];
  }
  listenersOf = details;
  return [rows sortedArrayUsingFunction:ByPortName context:NULL];
}

/* The ports and addresses of the chosen program, under the list. */
- (void)programChosen:(id)sender
{
  NSString *app = [listening chosen][@"app"];
  [waitsOn setRows:app ? listenersOf[app] ?: @[] : @[]];
}

#pragma mark The mode

/* WhiteGate's icon in the colour of its mode, as WhiteGate's Dock icon on
 * Linux shows it (the green shield: protecting): red strict, amber log
 * only, grey off. The green of the shield takes the colour, as bright as
 * it was; the white letters stay. */
static NSImage *ModeIcon(NSString *mode)
{
  static NSMutableDictionary *made;
  static NSImage *base;
  if (!base)
    base = [NSApp applicationIconImage];
  if (!base || [mode isEqual:@"normal"])
    return base;
  if (!made)
    made = [NSMutableDictionary dictionary];
  if (made[mode])
    return made[mode];
  const CGFloat *rgb = [mode isEqual:@"hard"]  ? (const CGFloat[]){ 0.80, 0.20, 0.20 }
                       : [mode isEqual:@"log"] ? (const CGFloat[]){ 0.88, 0.63, 0.13 }
                                               : (const CGFloat[]){ 0.55, 0.55, 0.55 };
  NSBitmapImageRep *src = nil;
  for (NSImageRep *r in [base representations])
    if ([r isKindOfClass:[NSBitmapImageRep class]] && (!src || [r pixelsWide] > [src pixelsWide]))
      src = (NSBitmapImageRep *)r;
  if (!src)
    return base;
  const NSInteger w = [src pixelsWide], h = [src pixelsHigh];
  NSBitmapImageRep *dst = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h
                                                               bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
                                                                    isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
                                                                 bytesPerRow:w * 4 bitsPerPixel:32];
  unsigned char *out = [dst bitmapData];
  for (NSInteger y = 0; y < h; y++)
    for (NSInteger x = 0; x < w; x++) {
      NSColor *c = [[src colorAtX:x y:y] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
      CGFloat r = [c redComponent], g = [c greenComponent], b = [c blueComponent], a = [c alphaComponent];
      if (g - MAX(r, b) > 0.08) {
        /* Green: the new colour, as bright. */
        const CGFloat k = MIN(g / 0.60, 1.6);
        r = MIN(rgb[0] * k, 1), g = MIN(rgb[1] * k, 1), b = MIN(rgb[2] * k, 1);
      }
      unsigned char *px = out + (y * w + x) * 4;
      px[0] = (unsigned char)(r * a * 255 + 0.5);
      px[1] = (unsigned char)(g * a * 255 + 0.5);
      px[2] = (unsigned char)(b * a * 255 + 0.5);
      px[3] = (unsigned char)(a * 255 + 0.5);
    }
  NSImage *img = [[NSImage alloc] initWithSize:[base size]];
  [img addRepresentation:dst];
  made[mode] = img;
  return img;
}

- (void)showMode
{
  static NSString *shown;
  if (![shown isEqual:mode]) {
    shown = [mode copy];
    NSImage *icon = ModeIcon(mode);
    if (icon)
      [NSApp setApplicationIconImage:icon];
  }
  NSArray *modes = @[ @"off", @"log", @"normal", @"hard" ];
  NSUInteger i = [modes indexOfObject:mode];
  [modeButton selectItemAtIndex:i == NSNotFound ? 1 : (NSInteger)i];
  [modeButton setEnabled:YES];
  /* Protecting needs divert sockets in the kernel. */
  const BOOL supported = !outbound || [outbound[@"supported"] boolValue];
  [[modeButton itemAtIndex:2] setEnabled:supported];
  [[modeButton itemAtIndex:3] setEnabled:supported];
  [startButton setHidden:![mode isEqual:@"log"] || !supported];
  NSString *problem = Str(outbound[@"problem"]);
  BOOL protecting = [mode isEqual:@"normal"] || [mode isEqual:@"hard"];
  NSString *t, *x;
  if ([mode isEqual:@"off"]) {
    t = _(@"WhiteGate is off: nothing is checked or recorded.");
    x = _(@"Choose a mode to turn it on again.");
  } else if ([mode isEqual:@"log"] && !supported) {
    t = _(@"Log mode: recording only, nothing is blocked.");
    x = _(@"This kernel isn't supported (no divert sockets), so WhiteGate runs in Log only.");
  } else if ([mode isEqual:@"log"]) {
    t = _(@"Log mode: recording only, nothing is blocked. Use the computer as usual for a while.");
    x = _(@"Open the apps you use and check for software updates once. You can choose later what to allow.");
  } else if ([mode isEqual:@"hard"]) {
    t = _(@"Strict: only what is allowed can connect. Nothing is asked.");
    x = _(@"Allow a new app here before using it.");
  } else {
    t = _(@"Protecting: anything not allowed is asked about before it connects.");
    x = _(@"Change what is allowed in Apps, System and Waiting for connections.");
  }
  if (protecting && problem) {
    t = _(@"Connections going out cannot be stopped here.");
    x = problem;
  }
  [bannerTitle setStringValue:t];
  [bannerTitle setTextColor:protecting && problem ? [NSColor redColor] : [NSColor controlTextColor]];
  [bannerText setStringValue:x];
}

/* What went wrong changing the mode or a choice, or nothing; then the
 * window again. */
- (void (^)(NSString *))afterSetting
{
  __weak Controller *me = self;
  return ^(NSString *error) {
    Controller *c = me;
    if (!c)
      return;
    if (error)
      NSRunAlertPanel(@"WhiteGate", @"%@\n%@", _(@"OK"), nil, nil, _(@"The setting couldn't be changed:"), error);
    [c refresh:nil];
  };
}

/* As on Linux: from Log only, protecting starts from the record; off and
 * back to Log only are asked first. */
- (void)modeChosen:(id)sender
{
  NSString *want = @[ @"off", @"log", @"normal", @"hard" ][MAX(0, MIN(3, [modeButton indexOfSelectedItem]))];
  if ([want isEqual:mode])
    return;
  BOOL protecting = [mode isEqual:@"normal"] || [mode isEqual:@"hard"];
  if (([want isEqual:@"normal"] || [want isEqual:@"hard"]) && outbound && ![outbound[@"supported"] boolValue]) {
    NSRunAlertPanel(_(@"This kernel doesn't support it"), @"%@", _(@"OK"), nil, nil,
                    _(@"This kernel isn't supported (no divert sockets), so WhiteGate runs in Log only."));
    [self showMode];
    return;
  }
  if ([want isEqual:@"off"]) {
    if (NSRunAlertPanel(_(@"Turn WhiteGate off?"), @"%@", _(@"Turn off"), _(@"Cancel"), nil,
                        _(@"Every program can then connect anywhere, and nothing is recorded.")) != NSAlertDefaultReturn) {
      [self showMode];
      return;
    }
  } else if ([mode isEqual:@"log"]) {
    [self startProtectingIn:want];
    return;
  } else if ([want isEqual:@"log"] && protecting) {
    if (NSRunAlertPanel(_(@"Stop protecting and only record again?"), @"%@", _(@"Record only"), _(@"Cancel"), nil,
                        _(@"Nothing will be blocked until protection is started again.")) != NSAlertDefaultReturn) {
      [self showMode];
      return;
    }
  }
  if ([want isEqual:@"normal"] || [want isEqual:@"hard"])
    [self openAtLoginToAsk];
  [daemon setMode:want fromRecord:NO done:[self afterSetting]];
}

- (void)startProtecting:(id)sender
{
  [self startProtectingIn:@"normal"];
}

- (void)startProtectingIn:(NSString *)want
{
  if (NSRunAlertPanel(_(@"Start protecting with what was recorded?"), @"%@", _(@"Start"), _(@"Cancel"), nil,
                      [want isEqual:@"hard"]
                        ? _(@"The apps in the record may connect as they did: the Internet, or the local network only. A new app is refused until you allow it here.")
                        : _(@"The apps in the record may connect as they did: the Internet, or the local network only. A new app that tries to connect is asked about first; WhiteGate opens at login from now on, to ask.")) !=
      NSAlertDefaultReturn) {
    [self showMode];
    return;
  }
  [self openAtLoginToAsk];
  [daemon setMode:want fromRecord:YES done:[self afterSetting]];
}

- (void)chooseOutbound:(NSString *)app verdict:(NSString *)verdict
{
  [daemon setOutboundRule:app verdict:verdict done:[self afterSetting]];
}

#pragma mark Who may connect from outside

- (BOOL)inboundOn
{
  return [inbound[@"on"] boolValue];
}

- (BOOL)alwaysOpen:(NSDictionary *)l
{
  NSString *port = [NSString stringWithFormat:@"%lld/%@", Num(l[@"lport"]), Str(l[@"proto"]) ?: @""];
  id open = inbound[@"always_open"];
  return [open isKindOfClass:[NSArray class]] && [open containsObject:port];
}

/* What the Accepts column says for a listener; nil while not managed. */
- (NSString *)acceptOf:(NSDictionary *)l
{
  if (![self inboundOn])
    return nil;
  if ([l[@"reach"] isEqual:@"local"])
    return _(@"this computer only");
  if ([self alwaysOpen:l])
    return _(@"always (DHCP)");
  id services = inbound[@"services"];
  NSDictionary *rule = [services isKindOfClass:[NSDictionary class]] ? services[Str(l[@"app"]) ?: @""] : nil;
  NSString *a = [rule isKindOfClass:[NSDictionary class]] ? Str(rule[@"accept"]) : nil;
  if ([a isEqual:@"any"]) {
    long long until = Num(rule[@"until"]);
    if (until > 0) {
      NSDateFormatter *f = [[NSDateFormatter alloc] init];
      [f setDateFormat:@"HH:mm"];
      NSString *t = [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:until]];
      return [NSString stringWithFormat:_(@"anyone, until %@"), t];
    }
    return _(@"anyone");
  }
  if ([a isEqual:@"lan"])
    return _(@"the LAN only");
  return _(@"no one");
}

- (void)showInbound
{
  NSString *text = [self inboundOn]
                     ? _(@"WhiteGate decides who may connect to the programs below.")
                     : _(@"WhiteGate does not decide who may connect: it only shows them.");
  NSString *problem = Str(inbound[@"problem"]);
  if (problem && [self inboundOn])
    text = [NSString stringWithFormat:@"%@ %@%@", text, _(@"The rules cannot be put in place: "), problem];
  [inboundText setStringValue:text];
  [inboundText setTextColor:problem && [self inboundOn] ? [NSColor redColor] : [NSColor controlTextColor]];
  [inboundButton setTitle:[self inboundOn] ? _(@"Stop Managing") : _(@"Manage...")];
  [inboundButton setEnabled:YES];
}

/* The pop-up item of a listener's choice: anyone, the LAN only, no one,
 * anyone for a while. */
- (NSInteger)acceptIndexOf:(NSDictionary *)l
{
  id services = inbound[@"services"];
  NSDictionary *rule = [services isKindOfClass:[NSDictionary class]] ? services[Str(l[@"app"]) ?: @""] : nil;
  NSString *a = [rule isKindOfClass:[NSDictionary class]] ? Str(rule[@"accept"]) : nil;
  return [a isEqual:@"any"] ? (Num(rule[@"until"]) > 0 ? 3 : 0) : [a isEqual:@"lan"] ? 1 : 2;
}

/* After a change: what went wrong, or nothing; then the list again. */
- (void (^)(NSString *))afterChange
{
  __weak Controller *me = self;
  return ^(NSString *error) {
    Controller *c = me;
    if (!c)
      return;
    [c->said setStringValue:error ?: @""];
    [c refresh:nil];
  };
}

- (void)toggleInbound:(id)sender
{
  if ([self inboundOn]) {
    [daemon setInbound:NO done:[self afterChange]];
    return;
  }
  NSAlert *alert = [[NSAlert alloc] init];
  [alert setMessageText:_(@"Manage who may connect?")];
  [alert setInformativeText:_(@"The programs waiting now will accept connections from the LAN only. Those that start waiting later will not accept any until you choose. Connections from inside this computer always pass.")];
  [alert addButtonWithTitle:_(@"Manage")];
  [alert addButtonWithTitle:_(@"Cancel")];
  if ([alert runModal] == NSAlertFirstButtonReturn)
    [daemon setInbound:YES done:[self afterChange]];
}

- (void)chooseAccept:(id)sender
{
  NSDictionary *row = [listening choiceRow];
  if (![row[@"app"] length])
    return;
  NSInteger i = [listening choice];
  NSString *accept = i == 1 ? @"lan" : i == 2 ? @"none" : @"any";
  [daemon setInboundRule:row[@"app"] accept:accept minutes:i == 3 ? 60 : 0 done:[self afterChange]];
}

- (void)copy:(id)sender
{
  NSString *tab = [[tabs selectedTabViewItem] identifier];
  NSString *text = nil;
  if ([tab isEqual:@"now"])
    text = [now chosenText];
  else if ([tab isEqual:@"listening"])
    text = [window firstResponder] == [waitsOn table] ? [waitsOn chosenText] : [listening chosenText];
  else {
    ProgramsTab *p = [tab isEqual:@"apps"] ? apps : system;
    text = [window firstResponder] == [[p places] table] ? [[p places] chosenText] : [[p list] chosenText];
  }
  if (!text)
    return;
  NSPasteboard *pb = [NSPasteboard generalPasteboard];
  [pb declareTypes:@[ NSStringPboardType ] owner:nil];
  [pb setString:text forType:NSStringPboardType];
}

@end
