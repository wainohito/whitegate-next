/* whitegatectl: WhiteGate from the command line (logged in over SSH, say).
 * Changes need sudo.
 *
 *   whitegatectl status
 *   whitegatectl on | off                  record connections, or not
 *   whitegatectl mode [off | log | protect | strict] [--from-record]
 *                                          WhiteGate's mode (protect and
 *                                          strict need divert(4))
 *   whitegatectl traffic [1h|24h|7d|30d] [apps|hosts] [--inside]
 *                                          how much each program (or other
 *                                          end) sent and received
 *   whitegatectl inbound                   who may connect from outside
 *   whitegatectl inbound on | off
 *   whitegatectl inbound PROGRAM any|lan|none [MINUTES]
 *   whitegatectl outbound                  which programs may connect out
 *   whitegatectl outbound on | off         protect, or log only
 *   whitegatectl outbound PROGRAM allow|lan|deny|ask
 *   whitegatectl call METHOD [ARG...]      ask whitegated anything (its
 *                                          answer as a property list) */
#import <Foundation/Foundation.h>
#import "WGService.h"
#import "WGTimeZone.h"

#include <locale.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

static id Call(NSString *method, NSArray *args)
{
  NSString *problem = nil, *detail = nil;
  id r = [WGService call:method args:args problem:&problem detail:&detail];
  if (r)
    return r;
  if ([problem isEqual:@"refused"])
    fprintf(stderr, "whitegatectl: this needs an administrator: run it with sudo.\n");
  else if ([problem isEqual:@"missing"])
    fprintf(stderr, "whitegatectl: WhiteGate's service isn't installed.\n");
  else if ([problem isEqual:@"stopped"])
    fprintf(stderr, "whitegatectl: WhiteGate's service isn't running "
                    "(sudo launchctl load /Local/Library/LaunchDaemons/org.whitegate.daemon.plist).\n");
  else
    fprintf(stderr, "whitegatectl: %s\n", [detail UTF8String]);
  exit(1);
}

static void Print(NSString *s)
{
  printf("%s\n", [s UTF8String]);
}

/* Bytes as people read them: 938 B, 1.5 MB (decimal, as Olaireky shows them). */
static NSString *Bytes(long long n)
{
  static const char *const units[] = { "B", "kB", "MB", "GB", "TB" };
  double v = (double)n;
  int u = 0;
  while (v >= 1000 && u < 4) {
    v /= 1000;
    u++;
  }
  return u == 0 ? [NSString stringWithFormat:@"%lld B", n]
                : [NSString stringWithFormat:v < 10 ? @"%.1f %s" : @"%.0f %s", v, units[u]];
}

/* s cut or padded to the given width on screen (wide characters count two). */
static NSString *Fit(NSString *s, int width)
{
  NSData *d = [s dataUsingEncoding:NSUTF32LittleEndianStringEncoding];
  const uint32_t *c = [d bytes];
  const NSUInteger n = [d length] / 4;
  int total = 0;
  for (NSUInteger i = 0; i < n; i++)
    total += MAX(wcwidth((wchar_t)c[i]), 1);
  NSMutableString *o = [NSMutableString string];
  int w = 0;
  for (NSUInteger i = 0; i < n; i++) {
    const int cw = MAX(wcwidth((wchar_t)c[i]), 1);
    if (total > width && w + cw > width - 1) {
      [o appendString:@"…"];
      w++;
      break;
    }
    uint32_t one = c[i];
    [o appendString:[[NSString alloc] initWithBytes:&one length:4 encoding:NSUTF32LittleEndianStringEncoding]];
    w += cw;
  }
  while (w++ < width)
    [o appendString:@" "];
  return o;
}

static NSString *Clock(long long t)
{
  NSDateFormatter *f = [NSDateFormatter new];
  [f setDateFormat:@"HH:mm:ss"];
  return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:t]];
}

static NSString *ModeText(NSString *m)
{
  return [m isEqual:@"off"]      ? @"off (nothing recorded or stopped)"
       : [m isEqual:@"normal"] ? @"protect (programs not allowed are asked about before they connect)"
       : [m isEqual:@"hard"]   ? @"strict (only what is allowed can connect; nothing is asked)"
                               : @"log only (recording; nothing is stopped)";
}

/* whitegatectl mode [MODE] [--from-record] */
static void Mode(int argc, char **argv)
{
  if (argc < 3) {
    Print(ModeText(Call(@"GetStatus", nil)[@"mode"]));
    return;
  }
  NSString *m = [NSString stringWithUTF8String:argv[2]];
  NSDictionary *names = @{ @"protect" : @"normal", @"normal" : @"normal", @"strict" : @"hard", @"hard" : @"hard",
                           @"log" : @"log", @"off" : @"off" };
  if (!names[m]) {
    fprintf(stderr, "whitegatectl: the mode is off, log, protect or strict\n");
    exit(2);
  }
  const BOOL fromRecord = argc > 3 && strcmp(argv[3], "--from-record") == 0;
  Call(@"SetMode", @[ names[m], @(fromRecord) ]);
  Print([NSString stringWithFormat:@"Now %@.", ModeText(names[m])]);
}

static void Status(void)
{
  NSDictionary *o = Call(@"GetStatus", nil);
  Print([NSString stringWithFormat:@"WhiteGate %@: %@", o[@"version"], ModeText(o[@"mode"])]);
  NSDictionary *u = o[@"usage"];
  if (u)
    Print([NSString stringWithFormat:@"  %@ connections followed; %.1f%% CPU, %@ of memory", u[@"flows"],
                                     [u[@"cpu"] doubleValue], Bytes([u[@"memory"] longLongValue])]);
  NSDictionary *in = Call(@"GetInbound", nil);
  if ([in[@"on"] boolValue])
    Print([in[@"working"] boolValue]
            ? @"  inbound rules: on"
            : [NSString stringWithFormat:@"  inbound rules: on, but not working: %@", in[@"problem"] ?: @"?"]);
  else
    Print(@"  inbound rules: off");
}

static void Traffic(int argc, char **argv)
{
  const char *period = "24h";
  NSString *by = @"app";
  BOOL inside = NO;
  for (int i = 2; i < argc; i++) {
    if (strcmp(argv[i], "hosts") == 0)
      by = @"remote";
    else if (strcmp(argv[i], "apps") == 0)
      by = @"app";
    else if (strcmp(argv[i], "--inside") == 0)
      inside = YES;
    else
      period = argv[i];
  }
  const long long since = strcmp(period, "1h") == 0    ? 3600
                          : strcmp(period, "7d") == 0  ? 7 * 86400
                          : strcmp(period, "30d") == 0 ? 30 * 86400
                                                       : 86400;
  NSMutableDictionary *q = [@{ @"since" : @(-since), @"by" : by, @"top" : @1 } mutableCopy];
  if (!inside)
    q[@"where"] = @[ @"internet", @"lan", @"unknown" ];
  NSDictionary *o = Call(@"GetTraffic", @[ q ]);
  if (![o isKindOfClass:[NSDictionary class]]) {
    fprintf(stderr, "whitegatectl: the answer isn't understood.\n");
    exit(1);
  }
  Print([NSString stringWithFormat:@"The last %s%@: received %@, sent %@%@", period,
                                   inside ? @"" : @" (not counting this computer itself)",
                                   Bytes([o[@"rx"] longLongValue]), Bytes([o[@"tx"] longLongValue]),
                                   [o[@"only_yours"] boolValue] ? @" (your programs only)" : @""]);
  const BOOL apps = [by isEqual:@"app"];
  Print([NSString stringWithFormat:@"\n%@ %9s %9s  %@", Fit(apps ? @"PROGRAM" : @"OTHER END", 32), "RECEIVED", "SENT",
                                   apps ? @"MOSTLY WITH" : @"MOSTLY BY"]);
  NSArray *rows = o[@"rows"];
  for (NSUInteger i = 0; i < [rows count] && i < 30; i++) {
    NSDictionary *row = rows[i];
    NSString *name = apps ? row[@"name"] : row[@"remote"];
    NSArray *parts = row[apps ? @"remotes" : @"apps"];
    NSDictionary *top = [parts count] ? parts[0] : nil;
    NSString *with = (apps ? top[@"remote"] : top[@"name"]) ?: @"";
    const long long others = [row[apps ? @"remote_count" : @"app_count"] longLongValue] - 1;
    NSString *more = others > 0 ? [NSString stringWithFormat:@"%@ (+%lld)", with, others] : with;
    Print([NSString stringWithFormat:@"%@ %9s %9s  %@", Fit([name length] ? name : @"(no other end)", 32),
                                     [Bytes([row[@"rx"] longLongValue]) UTF8String],
                                     [Bytes([row[@"tx"] longLongValue]) UTF8String], more]);
  }
}

static void Inbound(int argc, char **argv)
{
  if (argc == 3 && (strcmp(argv[2], "on") == 0 || strcmp(argv[2], "off") == 0)) {
    Call(@"SetInbound", @[ @(strcmp(argv[2], "on") == 0) ]);
    Print(strcmp(argv[2], "on") == 0 ? @"Inbound rules on." : @"Inbound rules off.");
    return;
  }
  if (argc >= 4) {
    NSString *app = [NSString stringWithUTF8String:argv[2]];
    const int minutes = argc > 4 ? atoi(argv[4]) : 0;
    Call(@"SetInboundRule", @[ app, [NSString stringWithUTF8String:argv[3]], @(minutes) ]);
    Print(minutes > 0 ? [NSString stringWithFormat:@"%@: from anywhere for %d minutes.", app, minutes]
                      : [NSString stringWithFormat:@"%@: %s.", app, argv[3]]);
    return;
  }
  NSDictionary *o = Call(@"GetInbound", nil);
  Print([o[@"on"] boolValue] ? @"Inbound rules: on" : @"Inbound rules: off");
  if (o[@"problem"])
    Print([NSString stringWithFormat:@"  not working: %@", o[@"problem"]]);
  NSDictionary *services = o[@"services"];
  for (NSString *app in [[services allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
    NSDictionary *r = services[app];
    NSString *accept = r[@"accept"];
    NSString *said = [accept isEqual:@"any"] ? @"from anywhere" : [accept isEqual:@"lan"] ? @"from the LAN" : @"no one";
    if ([r[@"until"] longLongValue])
      said = [said stringByAppendingFormat:@" until %@", Clock([r[@"until"] longLongValue])];
    Print([NSString stringWithFormat:@"  %@ %@", Fit(app, 48), said]);
  }
}

static void Outbound(int argc, char **argv)
{
  if (argc == 3 && (strcmp(argv[2], "on") == 0 || strcmp(argv[2], "off") == 0)) {
    Call(@"SetOutbound", @[ @(strcmp(argv[2], "on") == 0) ]);
    Print(strcmp(argv[2], "on") == 0 ? @"Outbound rules on." : @"Outbound rules off.");
    return;
  }
  if (argc == 4) {
    NSString *app = [NSString stringWithUTF8String:argv[2]];
    Call(@"SetOutboundRule", @[ app, [NSString stringWithUTF8String:argv[3]] ]);
    Print([NSString stringWithFormat:@"%@: %s.", app, argv[3]]);
    return;
  }
  NSDictionary *o = Call(@"GetOutbound", nil);
  Print([NSString stringWithFormat:@"Outbound: %@%@", [o[@"mode"] isEqual:@"hard"] ? @"strict" : [o[@"mode"] isEqual:@"normal"] ? @"protect" : @"log only",
                                   o[@"supported"] && ![o[@"supported"] boolValue] ? @" (this kernel doesn't support stopping connections: it has no divert sockets)" : @""]);
  if (o[@"problem"] && [o[@"supported"] boolValue])
    Print([NSString stringWithFormat:@"  not working: %@", o[@"problem"]]);
  NSDictionary *apps = o[@"apps"];
  for (NSString *app in [[apps allKeys] sortedArrayUsingSelector:@selector(compare:)])
    Print([NSString stringWithFormat:@"  %@ %@", Fit(app, 48), [apps[app] isEqual:@"allow"] ? @"may connect" : [apps[app] isEqual:@"lan"] ? @"the local network only" : @"refused"]);
  NSArray *qs = o[@"questions"];
  for (NSDictionary *q in qs)
    Print([NSString stringWithFormat:@"  waiting for an answer: %@ to %@ port %@", q[@"app"], q[@"host"] ?: q[@"ip"],
                                     q[@"port"]]);
  NSArray *recent = o[@"recent"];
  if ([recent count])
    Print(@"\nLast decided:");
  for (NSUInteger i = 0; i < [recent count] && i < 15; i++) {
    NSDictionary *r = recent[i];
    Print([NSString stringWithFormat:@"  %@ %@ %@ %@ port %@/%@ (%@)", Clock([r[@"time"] longLongValue]),
                                     [r[@"verdict"] isEqual:@"allow"] ? @"allowed" : @"REFUSED", Fit(r[@"app"] ?: @"?", 32),
                                     r[@"query"] ? [NSString stringWithFormat:@"%@ (DNS: %@)", r[@"ip"], r[@"query"]] : (r[@"host"] ?: r[@"ip"]),
                                     r[@"port"], r[@"proto"], r[@"why"]]);
  }
}

/* An argument as a property list: 12, true, false, or text. */
static id ArgOf(const char *a)
{
  if (strcmp(a, "true") == 0 || strcmp(a, "false") == 0)
    return @(strcmp(a, "true") == 0);
  char *end = NULL;
  const long long v = strtoll(a, &end, 10);
  if (*a && end && !*end)
    return @(v);
  NSString *s = [NSString stringWithUTF8String:a];
  id plist = [s hasPrefix:@"{"] ? [s propertyList] : nil;
  return plist ?: s;
}

static void Usage(void)
{
  fprintf(stderr, "usage: whitegatectl status\n"
                  "       whitegatectl on | off\n"
                  "       whitegatectl traffic [1h|24h|7d|30d] [apps|hosts] [--inside]\n"
                  "       whitegatectl inbound [on | off | PROGRAM any|lan|none [MINUTES]]\n"
                  "       whitegatectl mode [off | log | protect | strict] [--from-record]\n"
                  "       whitegatectl outbound [on | off | PROGRAM allow|lan|deny|ask]\n"
                  "       whitegatectl call METHOD [ARG...]\n");
  exit(2);
}

int main(int argc, char **argv)
{
  WGTimeZoneFromSystem();
  @autoreleasepool {
    setlocale(LC_ALL, "");
    if (argc < 2)
      Usage();
    const char *cmd = argv[1];
    if (strcmp(cmd, "status") == 0) {
      Status();
    } else if (strcmp(cmd, "on") == 0 || strcmp(cmd, "off") == 0) {
      Call(@"SetEnabled", @[ @(strcmp(cmd, "on") == 0) ]);
      Print(strcmp(cmd, "on") == 0 ? @"Recording connections." : @"Not recording connections.");
    } else if (strcmp(cmd, "traffic") == 0) {
      Traffic(argc, argv);
    } else if (strcmp(cmd, "inbound") == 0) {
      Inbound(argc, argv);
    } else if (strcmp(cmd, "mode") == 0) {
      Mode(argc, argv);
    } else if (strcmp(cmd, "outbound") == 0) {
      Outbound(argc, argv);
    } else if (strcmp(cmd, "call") == 0 && argc >= 3) {
      NSMutableArray *args = [NSMutableArray array];
      for (int i = 3; i < argc; i++)
        [args addObject:ArgOf(argv[i])];
      Print([Call([NSString stringWithUTF8String:argv[2]], args) description]);
    } else {
      Usage();
    }
  }
  return 0;
}
