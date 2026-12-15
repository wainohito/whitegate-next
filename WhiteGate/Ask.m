#import "Ask.h"
#import "WGDaemon.h"
#import "Words.h"

#include <sys/utsname.h>

static NSString *const BrowserKey = @"Browser";

static NSString *Str(id v)
{
  return [v isKindOfClass:[NSString class]] ? v : nil;
}

static long long Num(id v)
{
  return [Words num:v];
}

/* The system the person sees: NextBSD and its release, with Gershwin. */
static NSString *OSName(void)
{
  struct utsname u;
  NSString *os = uname(&u) == 0 ? [NSString stringWithFormat:@"%s %s", u.sysname, u.release] : @"BSD";
  BOOL gershwin = [[NSFileManager defaultManager] fileExistsAtPath:@"/System/Library/CoreServices/Applications/Menu.app"];
  if (!gershwin)
    return os;
  return Japanese() ? [NSString stringWithFormat:@"%@（Gershwin デスクトップ）", os]
                    : [NSString stringWithFormat:@"%@ (the Gershwin desktop)", os];
}

static NSString *PlaceName(NSString *place)
{
  if ([place isEqual:@"local"])
    return _(@"this computer itself");
  if ([place isEqual:@"lan"])
    return _(@"the local network");
  return _(@"the Internet");
}

@implementation Ask

+ (NSArray *)services
{
  return @[ @[ @"ChatGPT", @"https://chatgpt.com/?q=" ], @[ @"Claude", @"https://claude.ai/new?q=" ],
            @[ @"Copilot", @"https://copilot.microsoft.com/?q=" ], @[ @"Gemini", @"https://gemini.google.com/app" ] ];
}

+ (NSString *)questionFor:(NSDictionary *)p records:(NSArray *)records listening:(NSArray *)listening
{
  BOOL ja = Japanese();
  NSMutableArray *l = [NSMutableArray array];
  NSString *name = [Words name:p];
  NSString *exe = Str(p[@"exe"]);
  id uid = p[@"uid"];
  if (ja) {
    [l addObject:@"パソコンで、次のプログラムの通信が記録されました。何をするプログラムか、何のための通信か、止めても困らないものかを、初心者にも分かるように教えてください。"];
    [l addObject:@""];
    [l addObject:[@"■ プログラム：" stringByAppendingString:name]];
    if (exe)
      [l addObject:[@"  ・実行ファイル：" stringByAppendingString:exe]];
    [l addObject:[NSString stringWithFormat:@"  ・種類：%@",
                                            [p[@"kind"] isEqual:@"app"] ? @"ユーザーのアプリ" : @"OS（システム）のプログラム"]];
    if ([uid isKindOfClass:[NSNumber class]])
      [l addObject:[NSString stringWithFormat:@"  ・動かしているユーザー：%@",
                                              [uid intValue] < 1000 ? [NSString stringWithFormat:@"システム（uid %@）", uid]
                                                                    : @"ログインしているユーザー"]];
  } else {
    [l addObject:@"My computer recorded network activity by the program below. Please explain, for a beginner, what the program does, what the connections are for, and whether it is safe to stop them."];
    [l addObject:@""];
    [l addObject:[@"- Program: " stringByAppendingString:name]];
    if (exe)
      [l addObject:[@"  - Executable: " stringByAppendingString:exe]];
    [l addObject:[NSString stringWithFormat:@"  - Kind: %@",
                                            [p[@"kind"] isEqual:@"app"] ? @"an app the user runs" : @"a system program"]];
    if ([uid isKindOfClass:[NSNumber class]])
      [l addObject:[NSString stringWithFormat:@"  - Runs as: %@",
                                              [uid intValue] < 1000 ? [NSString stringWithFormat:@"the system (uid %@)", uid]
                                                                    : @"the logged-in user"]];
  }
  if ([records count]) {
    [l addObject:ja ? @"■ 通信先：" : @"- Connections:"];
    NSUInteger n = 0;
    for (NSDictionary *r in records) {
      if (n++ == 12)
        break;
      NSString *host = Str(r[@"host"]) ?: Str(r[@"ip"]) ?: @"?";
      BOOL in = [r[@"dir"] isEqual:@"in"];
      NSString *place = PlaceName([Words placeOf:r]);
      if (ja)
        [l addObject:[NSString stringWithFormat:@"  ・%@ %@ %lld/%@（%@）%lld 回", in ? @"外から" : @"→", host,
                                                Num(r[@"port"]), Str(r[@"proto"]) ?: @"?", place, Num(r[@"count"])]];
      else
        [l addObject:[NSString stringWithFormat:@"  - %@ %@ port %lld/%@ (%@), %lld times", in ? @"from" : @"to", host,
                                                Num(r[@"port"]), Str(r[@"proto"]) ?: @"?", place, Num(r[@"count"])]];
    }
    if ([records count] > 12)
      [l addObject:ja ? [NSString stringWithFormat:@"  ・ほか %lu 件", (unsigned long)[records count] - 12]
                      : [NSString stringWithFormat:@"  - and %lu more", (unsigned long)[records count] - 12]];
  }
  if ([listening count]) {
    [l addObject:ja ? @"■ 待ち受け：" : @"- Waiting for connections on:"];
    NSUInteger n = 0;
    for (NSDictionary *s in listening) {
      if (n++ == 8)
        break;
      [l addObject:[NSString stringWithFormat:ja ? @"  ・%@ %lld/%@" : @"  - %@ port %lld/%@", Str(s[@"local"]) ?: @"?",
                                              Num(s[@"lport"]), Str(s[@"proto"]) ?: @"?"]];
    }
  }
  [l addObject:[(ja ? @"■ OS：" : @"- OS: ") stringByAppendingString:OSName()]];
  [l addObject:@""];
  if (ja) {
    [l addObject:@"最後に、このプログラムの説明を次の形で、2〜3 文の日本語にまとめてください。"];
    [l addObject:@"名前：（分かりやすい呼び名）"];
    [l addObject:@"説明：（何をするプログラムか、なぜ通信するのか）"];
  } else {
    [l addObject:@"Finally, sum the program up in two or three sentences, in this form:"];
    [l addObject:@"Name: (a plain name for it)"];
    [l addObject:@"About: (what it does, and why it connects)"];
  }
  return [l componentsJoinedByString:@"\n"];
}

/* The command a Gershwin placeholder app stands for: one whose program is
 * OnDemand, with Resources/Install.plist naming the package and the
 * command it runs once installed (postinstall_command, per system in
 * os_overrides). OnDemand does not pass what it is given on: it takes it
 * for a file to install. @[ program, arguments... ], or nil. */
static NSArray *PlaceholderCommand(NSString *app)
{
  NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:
                                        [app stringByAppendingPathComponent:@"Resources/Install.plist"]];
  if (!plist)
    return nil;
  NSString *command = Str(plist[@"postinstall_command"]);
  struct utsname u;
  NSString *os = uname(&u) == 0 ? [[NSString stringWithUTF8String:u.sysname] lowercaseString] : @"";
  /* NextBSD is FreeBSD underneath. */
  if ([os isEqual:@"nextbsd"])
    os = @"freebsd";
  NSDictionary *mine = plist[@"os_overrides"][os];
  if ([mine isKindOfClass:[NSDictionary class]] && Str(mine[@"postinstall_command"]))
    command = mine[@"postinstall_command"];
  NSMutableArray *words = [NSMutableArray array];
  for (NSString *w in [command componentsSeparatedByString:@" "])
    if ([w length])
      [words addObject:w];
  return [words count] ? words : nil;
}

static BOOL Run(NSString *program, NSArray *args)
{
  if (![[NSFileManager defaultManager] isExecutableFileAtPath:program])
    return NO;
  @try {
    [NSTask launchedTaskWithLaunchPath:program arguments:args];
  } @catch (NSException *e) {
    return NO;
  }
  return YES;
}

/* Starts browser (an .app, or a program such as /usr/local/bin/firefox)
 * with url. */
+ (BOOL)launch:(NSString *)browser url:(NSURL *)url
{
  NSString *u = [url absoluteString];
  if (![[browser pathExtension] isEqual:@"app"])
    return Run(browser, @[ u ]);
  NSArray *command = PlaceholderCommand(browser);
  if (command) {
    NSString *program = command[0];
    NSArray *args = [[command subarrayWithRange:NSMakeRange(1, [command count] - 1)] arrayByAddingObject:u];
    if (Run(program, args))
      return YES;
    /* Not installed yet: the app (OnDemand) offers to install it. */
    [[NSWorkspace sharedWorkspace] launchApplication:browser];
    NSAlert *a = [[NSAlert alloc] init];
    [a setMessageText:[NSString stringWithFormat:_(@"%@ is not installed yet."),
                                                [[browser lastPathComponent] stringByDeletingPathExtension]]];
    [a setInformativeText:_(@"Once it is installed, click Open in Browser again. The question is on the clipboard too.")];
    [a runModal];
    return YES;
  }
  return Run([[NSBundle bundleWithPath:browser] executablePath], @[ u ]);
}

+ (BOOL)chooseBrowser
{
  NSOpenPanel *panel = [NSOpenPanel openPanel];
  [panel setTitle:_(@"Choose a Browser")];
  [panel setPrompt:_(@"Choose")];
  [panel setCanChooseFiles:YES];
  [panel setCanChooseDirectories:NO];
  [panel setAllowsMultipleSelection:NO];
  [panel setTreatsFilePackagesAsDirectories:NO];
  NSString *start = [[NSFileManager defaultManager] fileExistsAtPath:@"/usr/local/bin/firefox"] ? @"/usr/local/bin" : @"/Applications";
  [panel setDirectory:start];
  if ([panel runModalForTypes:nil] != NSOKButton)
    return NO;
  NSString *path = [[panel filenames] firstObject];
  if (!path)
    return NO;
  [[NSUserDefaults standardUserDefaults] setObject:path forKey:BrowserKey];
  return YES;
}

+ (void)openURL:(NSURL *)url
{
  NSString *browser = [[NSUserDefaults standardUserDefaults] stringForKey:BrowserKey];
  if (browser && [self launch:browser url:url])
    return;
  if (!browser && [[NSWorkspace sharedWorkspace] openURL:url])
    return;
  /* No browser is set up for the system, or the one chosen is gone. */
  NSAlert *alert = [[NSAlert alloc] init];
  [alert setMessageText:_(@"Which browser should open it?")];
  [alert setInformativeText:browser
                              ? [NSString stringWithFormat:_(@"%@ could not be started. Choose the browser to use; WhiteGate will use it from now on."), browser]
                              : _(@"No browser is set up to open web pages. Choose the browser to use (an app, or a program such as /usr/local/bin/firefox); WhiteGate will use it from now on.")];
  [alert addButtonWithTitle:_(@"Choose...")];
  [alert addButtonWithTitle:_(@"Cancel")];
  if ([alert runModal] != NSAlertFirstButtonReturn || ![self chooseBrowser])
    return;
  browser = [[NSUserDefaults standardUserDefaults] stringForKey:BrowserKey];
  if (![self launch:browser url:url]) {
    NSAlert *no = [[NSAlert alloc] init];
    [no setMessageText:_(@"The browser could not be started.")];
    [no setInformativeText:browser ?: @""];
    [no runModal];
  }
}

@end

#pragma mark - The panel

@interface AskPanel () <NSWindowDelegate>
@end

static NSMutableDictionary *panels; /* app -> its AskPanel */
/* Panels closed and replaced: kept, never freed. A closed window's views
 * may still be pointed at (the input method's client, the window server),
 * and freeing them crashed the app once the answer was kept. */
static NSMutableArray *closed;

@implementation AskPanel {
  NSPanel *panel;
  NSString *app, *title;
  WGDaemon *daemon;
  NSTextView *question, *answer;
  NSPopUpButton *service;
  NSTextField *problem;
  NSButton *remember;
}

static NSTextField *Text(NSRect r, NSString *s, BOOL small)
{
  NSTextField *t = [[NSTextField alloc] initWithFrame:r];
  [t setStringValue:s ?: @""];
  [t setEditable:NO];
  [t setSelectable:NO];
  [t setBezeled:NO];
  [t setDrawsBackground:NO];
  [[t cell] setWraps:YES];
  if (small)
    [t setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
  return t;
}

static NSTextView *Editor(NSView *parent, NSRect r, NSString *text, NSUInteger mask)
{
  NSScrollView *s = [[NSScrollView alloc] initWithFrame:r];
  [s setHasVerticalScroller:YES];
  [s setBorderType:NSBezelBorder];
  [s setAutoresizingMask:mask];
  NSTextView *v = [[NSTextView alloc] initWithFrame:[[s contentView] bounds]];
  [v setRichText:NO];
  [v setVerticallyResizable:YES];
  [v setHorizontallyResizable:NO];
  [v setAutoresizingMask:NSViewWidthSizable];
  [[v textContainer] setWidthTracksTextView:YES];
  [v setString:text ?: @""];
  [s setDocumentView:v];
  [parent addSubview:s];
  return v;
}

static NSButton *Button(NSView *parent, NSRect r, NSString *title, id target, SEL action, NSUInteger mask)
{
  NSButton *b = [[NSButton alloc] initWithFrame:r];
  [b setBezelStyle:NSRoundedBezelStyle];
  [b setTitle:title];
  [b setTarget:target];
  [b setAction:action];
  [b setAutoresizingMask:mask];
  [parent addSubview:b];
  return b;
}

+ (void)showFor:(NSDictionary *)program records:(NSArray *)records listening:(NSArray *)listening
         daemon:(WGDaemon *)daemon
{
  if (!panels)
    panels = [NSMutableDictionary dictionary];
  NSString *key = Str(program[@"app"]) ?: [Words name:program];
  if (!closed)
    closed = [NSMutableArray array];
  AskPanel *a = panels[key];
  if (a && ![a->panel isVisible]) {
    /* Asked again: a new question, from what is known now. */
    [closed addObject:a];
    a = nil;
  }
  if (!a) {
    a = [[AskPanel alloc] initFor:program records:records listening:listening daemon:daemon];
    panels[key] = a;
  }
  [a->panel makeKeyAndOrderFront:nil];
}

- (instancetype)initFor:(NSDictionary *)program records:(NSArray *)records listening:(NSArray *)listening
                 daemon:(WGDaemon *)d
{
  if (!(self = [super init]))
    return nil;
  daemon = d;
  app = Str(program[@"app"]) ?: [Words name:program];
  title = [Words name:program];
  const CGFloat W = 640, H = 600;
  panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(200, 160, W, H)
                                     styleMask:NSTitledWindowMask | NSClosableWindowMask | NSResizableWindowMask
                                       backing:NSBackingStoreBuffered
                                         defer:NO];
  [panel setTitle:[NSString stringWithFormat:_(@"Ask an AI about %@"), title]];
  [panel setMinSize:NSMakeSize(520, 480)];
  [panel setReleasedWhenClosed:NO];
  [panel setDelegate:self];
  NSView *cv = [panel contentView];
  const NSUInteger top = NSViewWidthSizable | NSViewMinYMargin, bottom = NSViewWidthSizable | NSViewMaxYMargin;

  NSTextField *warn = Text(NSMakeRect(16, H - 48, W - 32, 36),
                           _(@"This text will be sent to the service you choose. Check that it contains nothing you want to keep private."), NO);
  [warn setAutoresizingMask:top];
  [cv addSubview:warn];
  question = Editor(cv, NSMakeRect(16, 262, W - 32, H - 316),
                    [Ask questionFor:program records:records listening:listening],
                    NSViewWidthSizable | NSViewHeightSizable);
  [question setFont:[NSFont userFixedPitchFontOfSize:[NSFont smallSystemFontSize]]];

  NSTextField *to = Text(NSMakeRect(16, 228, 100, 20), _(@"Ask:"), NO);
  [to setAutoresizingMask:bottom];
  [cv addSubview:to];
  service = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(118, 224, 180, 26) pullsDown:NO];
  for (NSArray *s in [Ask services])
    [service addItemWithTitle:s[0]];
  NSString *last = [[NSUserDefaults standardUserDefaults] stringForKey:@"AskService"];
  if (last && [service indexOfItemWithTitle:last] >= 0)
    [service selectItemWithTitle:last];
  else
    [service selectItemWithTitle:@"Claude"];
  [service setAutoresizingMask:NSViewMaxYMargin];
  [cv addSubview:service];
  Button(cv, NSMakeRect(306, 224, 120, 26), _(@"Browser..."), self, @selector(chooseBrowser:),
         NSViewMaxYMargin);
  NSButton *go = Button(cv, NSMakeRect(W - 186, 224, 170, 26), _(@"Open in Browser"), self,
                        @selector(openInBrowser:), NSViewMinXMargin | NSViewMaxYMargin);
  [go setKeyEquivalent:@"\r"];

  NSBox *line = [[NSBox alloc] initWithFrame:NSMakeRect(16, 210, W - 32, 1)];
  [line setBoxType:NSBoxSeparator];
  [line setAutoresizingMask:bottom];
  [cv addSubview:line];

  NSTextField *paste = Text(NSMakeRect(16, 166, W - 32, 36),
                            _(@"Then paste the answer's last part (Name: ... About: ...) here, and WhiteGate will remember it:"), NO);
  [paste setAutoresizingMask:bottom];
  [cv addSubview:paste];
  answer = Editor(cv, NSMakeRect(16, 78, W - 32, 86), @"", bottom);
  problem = Text(NSMakeRect(16, 52, W - 32, 22), @"", YES);
  [problem setTextColor:[NSColor redColor]];
  [problem setAutoresizingMask:bottom];
  [cv addSubview:problem];
  NSTextField *shown = Text(NSMakeRect(16, 14, W - 260, 34),
                            _(@"It is shown as that service's answer, apart from WhiteGate's own explanations."), YES);
  [shown setAutoresizingMask:NSViewWidthSizable | NSViewMaxYMargin];
  [cv addSubview:shown];
  Button(cv, NSMakeRect(W - 236, 16, 100, 26), _(@"Close"), self, @selector(close:),
         NSViewMinXMargin | NSViewMaxYMargin);
  remember = Button(cv, NSMakeRect(W - 128, 16, 112, 26), _(@"Remember"), self, @selector(remember:),
                    NSViewMinXMargin | NSViewMaxYMargin);
  return self;
}

- (void)chooseBrowser:(id)sender
{
  [Ask chooseBrowser];
}

- (void)openInBrowser:(id)sender
{
  NSString *text = [question string];
  NSString *name = [service titleOfSelectedItem];
  [[NSUserDefaults standardUserDefaults] setObject:name forKey:@"AskService"];
  /* On the clipboard too: Gemini takes no question in its address. */
  NSPasteboard *pb = [NSPasteboard generalPasteboard];
  [pb declareTypes:@[ NSStringPboardType ] owner:nil];
  [pb setString:text forType:NSStringPboardType];
  NSString *base = nil;
  for (NSArray *s in [Ask services])
    if ([s[0] isEqual:name])
      base = s[1];
  if (!base)
    return;
  NSString *url = base;
  if ([base hasSuffix:@"?q="]) {
    NSMutableCharacterSet *allowed = [[NSCharacterSet URLQueryAllowedCharacterSet] mutableCopy];
    [allowed removeCharactersInString:@"&+=?#"];
    url = [base stringByAppendingString:[text stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @""];
  }
  [Ask openURL:[NSURL URLWithString:url]];
}

- (void)remember:(id)sender
{
  NSString *text = [[answer string] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (![text length]) {
    [problem setStringValue:_(@"Paste the answer first.")];
    return;
  }
  [remember setEnabled:NO];
  [problem setStringValue:@""];
  __weak AskPanel *me = self;
  [daemon saveNote:app answer:text source:[service titleOfSelectedItem] done:^(NSString *error) {
    AskPanel *a = me;
    if (!a)
      return;
    [a->remember setEnabled:YES];
    if (error)
      [a->problem setStringValue:error];
    else
      [a->panel performClose:nil];
  }];
}

- (void)close:(id)sender
{
  [panel performClose:nil];
}

- (void)windowWillClose:(NSNotification *)n
{
  /* The text views let go of the keyboard (and the input method). */
  [panel makeFirstResponder:nil];
}

@end
