#import "Detail.h"
#import "Ask.h"
#import "ListPane.h"
#import "Words.h"

static NSString *Str(id v)
{
  return [v isKindOfClass:[NSString class]] ? v : nil;
}

static long long Num(id v)
{
  return [Words num:v];
}

NSString *NoteText(NSDictionary *note)
{
  if (![note isKindOfClass:[NSDictionary class]] || !Str(note[@"about"]))
    return nil;
  NSString *plain = Str(note[@"plain"]);
  NSString *who = Str(note[@"source"]) ?: @"?";
  NSString *head = [NSString stringWithFormat:_(@"%@'s answer (%@)"), who,
                                              [Words when:Num(note[@"saved"])]];
  NSString *body = plain ? [NSString stringWithFormat:@"%@: %@", plain, note[@"about"]] : note[@"about"];
  return [NSString stringWithFormat:@"%@\n%@", head, body];
}

NSScrollView *AboutBox(NSRect frame, NSTextView **text)
{
  NSScrollView *s = [[NSScrollView alloc] initWithFrame:frame];
  [s setHasVerticalScroller:YES];
  [s setHasHorizontalScroller:NO];
  [s setAutohidesScrollers:YES];
  [s setBorderType:NSNoBorder];
  [s setDrawsBackground:NO];
  [s setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
  NSSize inside = [s contentSize];
  NSTextView *v = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, inside.width, inside.height)];
  [v setEditable:NO];
  [v setSelectable:YES];
  [v setRichText:NO];
  [v setDrawsBackground:NO];
  [v setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
  [v setVerticallyResizable:YES];
  [v setHorizontallyResizable:NO];
  [v setMinSize:NSMakeSize(0, inside.height)];
  [v setMaxSize:NSMakeSize(1e7, 1e7)];
  [v setAutoresizingMask:NSViewWidthSizable];
  [[v textContainer] setContainerSize:NSMakeSize(inside.width, 1e7)];
  [[v textContainer] setWidthTracksTextView:YES];
  [s setDocumentView:v];
  *text = v;
  return s;
}

static NSTextField *Text(NSRect r, NSString *s)
{
  NSTextField *t = [[NSTextField alloc] initWithFrame:r];
  [t setStringValue:s ?: @""];
  [t setEditable:NO];
  [t setSelectable:YES];
  [t setBezeled:NO];
  [t setDrawsBackground:NO];
  [[t cell] setWraps:YES];
  return t;
}

static NSMutableDictionary *panels; /* app -> its DetailPanel */
/* Panels closed and replaced: kept, never freed (as Ask.m's). */
static NSMutableArray *closed;

@interface DetailPanel () <NSWindowDelegate>
@end

@implementation DetailPanel {
  NSPanel *panel;
  NSString *app;
  NSDictionary *program;
  NSArray *records, *listening;
  WGDaemon *daemon;
  /* The lists' data sources: a table does not keep its own. */
  ListPane *places, *waits;
}

+ (void)showFor:(NSDictionary *)p records:(NSArray *)r listening:(NSArray *)l note:(NSDictionary *)note
         daemon:(WGDaemon *)d
{
  if (!panels)
    panels = [NSMutableDictionary dictionary];
  NSString *key = Str(p[@"app"]) ?: [Words name:p];
  if (!closed)
    closed = [NSMutableArray array];
  DetailPanel *old = panels[key];
  if (old) {
    [old->panel close];
    [closed addObject:old];
  }
  DetailPanel *a = [[DetailPanel alloc] initFor:p records:r listening:l note:note daemon:d];
  panels[key] = a;
  [a->panel makeKeyAndOrderFront:nil];
}

- (instancetype)initFor:(NSDictionary *)p records:(NSArray *)r listening:(NSArray *)l note:(NSDictionary *)note
                 daemon:(WGDaemon *)d
{
  if (!(self = [super init]))
    return nil;
  program = p;
  records = r ?: @[];
  listening = l ?: @[];
  daemon = d;
  app = Str(p[@"app"]) ?: [Words name:p];
  const CGFloat W = 760, H = 580;
  panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(160, 140, W, H)
                                     styleMask:NSTitledWindowMask | NSClosableWindowMask | NSResizableWindowMask
                                       backing:NSBackingStoreBuffered
                                         defer:NO];
  [panel setTitle:[Words name:p]];
  [panel setMinSize:NSMakeSize(560, 420)];
  [panel setReleasedWhenClosed:NO];
  [panel setDelegate:self];
  NSView *cv = [panel contentView];
  const NSUInteger top = NSViewWidthSizable | NSViewMinYMargin;

  NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect(16, H - 64, 48, 48)];
  NSString *file = Str(p[@"exe"]);
  NSImage *generic = [file hasPrefix:@"/"] ? [[NSWorkspace sharedWorkspace] iconForFile:file] : nil;
  [icon setImage:[Words programIcon:p size:48] ?: generic];
  [icon setImageScaling:NSImageScaleProportionallyUpOrDown];
  [icon setAutoresizingMask:NSViewMinYMargin];
  [cv addSubview:icon];
  NSTextField *title = Text(NSMakeRect(74, H - 42, W - 250, 26), [Words name:p]);
  [title setFont:[NSFont boldSystemFontOfSize:17]];
  NSTextField *exe = Text(NSMakeRect(74, H - 64, W - 250, 20), file ?: app);
  NSTextField *runs = Text(NSMakeRect(16, H - 92, W - 32, 20),
                           [NSString stringWithFormat:@"%@: %@", _(@"Runs as"),
                                                      [Words runsAs:p[@"uid"]]]);
  NSString *about = NoteText(note)
                      ?: _(@"No explanation yet. Ask an AI... finds out what it is, and WhiteGate remembers the answer.");
  NSTextView *aboutText;
  [cv addSubview:AboutBox(NSMakeRect(16, H - 170, W - 32, 70), &aboutText)];
  [aboutText setString:about];
  for (NSTextField *t in @[ title, exe, runs ]) {
    [t setAutoresizingMask:top];
    [cv addSubview:t];
  }
  NSButton *ask = [[NSButton alloc] initWithFrame:NSMakeRect(W - 166, H - 46, 150, 26)];
  [ask setBezelStyle:NSRoundedBezelStyle];
  [ask setTitle:_(@"Ask an AI...")];
  [ask setTarget:self];
  [ask setAction:@selector(ask:)];
  [ask setAutoresizingMask:NSViewMinXMargin | NSViewMinYMargin];
  [cv addSubview:ask];

  NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(16, 52, W - 32, H - 230)];
  [split setVertical:NO];
  [split setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  places = [[ListPane alloc] initWithFrame:NSMakeRect(0, 0, W - 32, (H - 230) * 0.62)
                                             columns:@[ @[ @"icon", @"", @22 ], @[ @"place", _(@"Place"), @100 ],
                                                        @[ @"other", _(@"Other end"), @220 ],
                                                        @[ @"port", _(@"Port"), @170 ],
                                                        @[ @"count", _(@"Times"), @50 ],
                                                        @[ @"last", _(@"Last"), @110 ] ]
                                            autosave:@"WGDetailPlaces"];
  NSMutableArray *rows = [NSMutableArray array];
  for (NSDictionary *e in records) {
    NSString *place = [Words placeOf:e];
    BOOL in = [e[@"dir"] isEqual:@"in"];
    [rows addObject:@{ @"key" : [NSString stringWithFormat:@"%@|%@|%@|%@", e[@"dir"], e[@"ip"], e[@"port"], e[@"proto"]],
                       @"icon" : [Words placeIcon:place], @"place" : [Words place:place],
                       @"other" : [(in ? @"← " : @"→ ") stringByAppendingString:[Words other:e]],
                       @"port" : [Words port:Num(e[@"port"]) proto:Str(e[@"proto"])],
                       @"count" : [NSString stringWithFormat:@"%lld", Num(e[@"count"])],
                       @"last" : [Words when:Num(e[@"last"])] }];
  }
  [places setRows:rows];
  [split addSubview:[places view]];
  waits = [[ListPane alloc] initWithFrame:NSMakeRect(0, 0, W - 32, (H - 230) * 0.38)
                                            columns:@[ @[ @"port", _(@"Waiting on port"), @220 ],
                                                       @[ @"local", _(@"Address"), @220 ],
                                                       @[ @"reach", _(@"Who can reach it"), @260 ] ]
                                           autosave:@"WGDetailWaits"];
  NSMutableArray *wrows = [NSMutableArray array];
  for (NSDictionary *s in listening) {
    NSString *local = Str(s[@"local"]) ?: @"";
    NSString *port = [Words port:Num(s[@"lport"]) proto:Str(s[@"proto"])];
    [wrows addObject:@{ @"key" : [NSString stringWithFormat:@"%@|%@", port, local], @"port" : port, @"local" : local,
                        @"reach" : [Words reach:local] }];
  }
  [waits setRows:wrows];
  [split addSubview:[waits view]];
  [split adjustSubviews];
  [cv addSubview:split];

  NSButton *close = [[NSButton alloc] initWithFrame:NSMakeRect(W - 116, 14, 100, 26)];
  [close setBezelStyle:NSRoundedBezelStyle];
  [close setTitle:_(@"Close")];
  [close setKeyEquivalent:@"\e"];
  [close setTarget:panel];
  [close setAction:@selector(performClose:)];
  [close setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
  [cv addSubview:close];
  return self;
}

- (void)ask:(id)sender
{
  [AskPanel showFor:program records:records listening:listening daemon:daemon];
}

- (void)windowWillClose:(NSNotification *)n
{
  [panel makeFirstResponder:nil];
}

@end
