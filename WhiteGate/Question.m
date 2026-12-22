/* The question about a program connecting out (Question.h). */
#import "Question.h"
#import "Ask.h"
#import "WGDaemon.h"
#import "Words.h"

static const int WAIT_SECS = 30;

static NSString *Str(id v)
{
  return [v isKindOfClass:[NSString class]] ? v : nil;
}

static NSTextField *Text(NSRect r, NSString *s, NSFont *font)
{
  NSTextField *t = [[NSTextField alloc] initWithFrame:r];
  [t setStringValue:s ?: @""];
  [t setEditable:NO];
  [t setSelectable:NO];
  [t setBezeled:NO];
  [t setDrawsBackground:NO];
  if (font)
    [t setFont:font];
  return t;
}

@implementation QuestionPanel {
  NSPanel *panel;
  NSDictionary *q;
  WGDaemon *daemon;
  void (^done)(NSString *);
  NSTextField *countdown;
  NSTimer *timer;
  int left;
  BOOL answered;
}

static QuestionPanel *current;

+ (void)ask:(NSDictionary *)q daemon:(WGDaemon *)daemon done:(void (^)(NSString *))done
{
  if (current)
    return;
  current = [[QuestionPanel alloc] initWith:q daemon:daemon done:done];
}

- (NSButton *)button:(NSString *)title frame:(NSRect)r action:(SEL)a
{
  NSButton *b = [[NSButton alloc] initWithFrame:r];
  [b setBezelStyle:NSRoundedBezelStyle];
  [b setTitle:title];
  [b setTarget:self];
  [b setAction:a];
  [[panel contentView] addSubview:b];
  return b;
}

- (instancetype)initWith:(NSDictionary *)question daemon:(WGDaemon *)d done:(void (^)(NSString *))block
{
  if (!(self = [super init]))
    return nil;
  q = question;
  daemon = d;
  done = block;
  left = WAIT_SECS;
  const CGFloat W = 580, H = 262;
  panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, W, H)
                                     styleMask:NSTitledWindowMask
                                       backing:NSBackingStoreBuffered
                                         defer:NO];
  [panel setTitle:[NSString stringWithFormat:@"WhiteGate — %@", _(@"Connection check")]];
  [panel setReleasedWhenClosed:NO];
  [panel setLevel:NSFloatingWindowLevel];
  NSView *cv = [panel contentView];

  NSString *app = Str(q[@"app"]) ?: @"?";
  NSString *name = Str(q[@"name"]) ?: [app lastPathComponent];
  NSString *query = Str(q[@"query"]);
  NSString *ip = Str(q[@"ip"]) ?: @"?";
  NSString *to = Str(q[@"host"]) ?: ip;
  NSString *place = [Words place:[Words placeOf:q]];

  NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect(16, H - 66, 48, 48)];
  [icon setImageScaling:NSImageScaleProportionallyUpOrDown];
  NSString *exe = Str(q[@"exe"]);
  [icon setImage:[Words programIcon:q size:48]
                   ?: ([exe hasPrefix:@"/"] ? [[NSWorkspace sharedWorkspace] iconForFile:exe] : nil)];
  [cv addSubview:icon];

  /* Its first connection is mostly a DNS question: the name it asks for
   * says more than the name server it asks. */
  NSFont *bold = [NSFont boldSystemFontOfSize:14];
  [cv addSubview:Text(NSMakeRect(76, H - 36, W - 92, 20),
                      [NSString stringWithFormat:query ? _(@"%@ wants to look up") : _(@"%@ wants to connect to"), name], bold)];
  [cv addSubview:Text(NSMakeRect(76, H - 58, W - 92, 20), query ?: to, bold)];

  NSString *use = [Words port:[Words num:q[@"port"]] proto:Str(q[@"proto"])];
  NSString *program = Str(q[@"via"]) ? [NSString stringWithFormat:_(@"%@ (through %@)"), exe ?: app, q[@"via"]] : (exe ?: app);
  NSArray *rows = @[ @[ _(@"Other end"), [NSString stringWithFormat:@"%@ (%@)", to, place] ],
                     @[ _(@"IP address"), ip ],
                     @[ _(@"Use"), use ],
                     @[ _(@"Path"), program ] ];
  CGFloat y = H - 86;
  for (NSArray *r in rows) {
    NSTextField *k = Text(NSMakeRect(76, y, 96, 18), r[0], nil);
    [k setTextColor:[NSColor darkGrayColor]];
    [cv addSubview:k];
    NSTextField *v = Text(NSMakeRect(176, y, W - 192, 18), r[1], nil);
    [cv addSubview:v];
    y -= 20;
  }
  BOOL system = [q[@"kind"] isEqual:@"system"];
  [cv addSubview:Text(NSMakeRect(76, y - 4, W - 92, 18),
                      system ? _(@"This program has not been allowed yet.") : _(@"This app has not been allowed yet."), nil)];
  countdown = Text(NSMakeRect(16, 46, W - 32, 18), @"", nil);
  [cv addSubview:countdown];
  [self showLeft];

  [self button:_(@"What is this? Ask an AI…") frame:NSMakeRect(12, 10, 200, 28) action:@selector(askAI:)];
  NSButton *allow = [self button:_(@"Allow") frame:NSMakeRect(W - 112, 10, 100, 28) action:@selector(allow:)];
  [self button:_(@"Only this time") frame:NSMakeRect(W - 224, 10, 108, 28) action:@selector(once:)];
  NSButton *refuse = [self button:_(@"Refuse") frame:NSMakeRect(W - 336, 10, 108, 28) action:@selector(refuse:)];
  /* Return refuses: a key pressed by mistake lets nothing through. */
  [refuse setKeyEquivalent:@"\r"];
  [allow setKeyEquivalent:@""];
  [panel setDefaultButtonCell:[refuse cell]];

  [panel center];
  [NSApp activateIgnoringOtherApps:YES];
  [panel makeKeyAndOrderFront:nil];
  timer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
  return self;
}

- (void)showLeft
{
  [countdown setStringValue:left >= 0 ? [NSString stringWithFormat:_(@"Refused automatically in %d s."), left]
                                      : _(@"Waiting for your answer (the program waits too).")];
}

- (void)tick:(NSTimer *)t
{
  if (left < 0)
    return;
  if (--left <= 0) {
    /* Not answered: refused while it runs, nothing kept. */
    [self answer:@"deny-once"];
    return;
  }
  [self showLeft];
}

- (void)answer:(NSString *)verdict
{
  if (answered)
    return;
  answered = YES;
  [timer invalidate];
  timer = nil;
  [panel orderOut:nil];
  void (^block)(NSString *) = done;
  [daemon setOutboundRule:Str(q[@"app"]) ?: @"" verdict:verdict done:^(NSString *error) {
    current = nil;
    if (block)
      block(error);
  }];
}

- (void)allow:(id)sender
{
  [self answer:@"allow"];
}

- (void)once:(id)sender
{
  [self answer:@"once"];
}

- (void)refuse:(id)sender
{
  [self answer:@"deny"];
}

/* Looking it up takes longer than 30 seconds: the question waits. */
- (void)askAI:(id)sender
{
  left = -1;
  [self showLeft];
  NSMutableDictionary *where = [NSMutableDictionary dictionary];
  for (NSString *k in @[ @"ip", @"host", @"port", @"proto", @"lan" ])
    if (q[k])
      where[k] = q[k];
  where[@"dir"] = @"out";
  where[@"count"] = @1;
  [AskPanel showFor:q records:@[ where ] listening:@[] daemon:daemon];
}

@end
