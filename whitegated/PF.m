/* Who may connect from outside, with pf.
 *
 * A choice per program waiting for connections (its record key, app):
 * "any" (every network), "lan" (the networks this computer is on) or
 * "none", and "any" for a while (until, then back). Kept in inbound.plist
 * in the state folder:
 *
 *   { on = YES; pf_was_on = NO;
 *     services = { APP = { accept = lan; until = 0; back = ""; }; }; }
 *
 * The rules go in the pf anchor "whitegate". NextBSD has no pf.conf and pf
 * is off: when the main ruleset is empty, it is given one line that reads
 * the anchor, and pf is turned on; when WhiteGate's rules are no longer
 * wanted, the anchor is emptied, and pf turned off again if it was off
 * before. Main rules from elsewhere are left alone (and the anchor is then
 * not read: that is reported, not changed).
 *
 * What is refused: new TCP connections and UDP packets coming in, on the
 * network interfaces, to the ports of the programs not chosen for: from the
 * LAN passed for "lan", the rest dropped. Answers to what this computer
 * sent pass (the anchor keeps state for everything going out), and so does
 * every port nobody waits on.
 * Never refused: DHCP (67, 68, 546, 547 udp), whose answers come before
 * this computer knows its network. Turning it on keeps the programs
 * waiting then working on the LAN; one that starts waiting later is
 * refused until someone chooses. */
#import "WG.h"

#include <fcntl.h>
#include <ifaddrs.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>
#include <net/if.h>
#include <netinet/in.h>
#include <sys/socket.h>

#define ANCHOR @"whitegate"
#define PFCTL @"/sbin/pfctl"

static BOOL on, pfWasOn, weTurnedPFOn;
static NSMutableDictionary *services; /* app -> { accept; until?; back?; } */
static NSString *problem;             /* why the rules are not working, or nil */
static NSString *loaded;              /* the anchor's rules as last loaded */
static NSTimer *tick;

static NSArray *AlwaysOpen(void)
{
  return @[ @"67/udp", @"68/udp", @"546/udp", @"547/udp" ];
}

static BOOL Valid(NSString *accept)
{
  return [accept isEqual:@"any"] || [accept isEqual:@"lan"] || [accept isEqual:@"none"];
}

static int Openness(NSString *accept)
{
  return [accept isEqual:@"any"] ? 2 : [accept isEqual:@"lan"] ? 1 : 0;
}

static void SetProblem(NSString *p)
{
  if (p == problem || [p isEqual:problem])
    return;
  problem = [p copy];
  if (p)
    NSLog(@"pf: %@", p);
}

/* --- Kept --- */

static void Save(void)
{
  WGStateSave(@"inbound", @{ @"on" : @(on), @"pf_was_on" : @(pfWasOn), @"services" : services });
}

static void Load(void)
{
  NSDictionary *o = WGStateLoad(@"inbound");
  services = [NSMutableDictionary dictionary];
  if ([o isKindOfClass:[NSDictionary class]]) {
    on = [o[@"on"] boolValue];
    pfWasOn = [o[@"pf_was_on"] boolValue];
    NSDictionary *s = o[@"services"];
    for (NSString *app in [s isKindOfClass:[NSDictionary class]] ? s : @{}) {
      NSDictionary *r = s[app];
      if ([r isKindOfClass:[NSDictionary class]] && Valid(r[@"accept"]))
        services[app] = [@{ @"accept" : r[@"accept"], @"until" : @([r[@"until"] longLongValue]),
                            @"back" : [r[@"back"] isKindOfClass:[NSString class]] ? r[@"back"] : @"" } mutableCopy];
    }
  }
  /* The package of the version before stopped managing pf when it was
   * removed, and left this to say it had been: this one takes it up. */
  NSString *again = [WGStateDir() stringByAppendingPathComponent:@"manage-again"];
  if ([[NSFileManager defaultManager] fileExistsAtPath:again]) {
    on = YES;
    Save();
    [[NSFileManager defaultManager] removeItemAtPath:again error:NULL];
    NSLog(@"pf: managed again, as before the package of the version before was removed");
  }
}

/* --- pfctl --- */

/* Runs pfctl with args, input on its standard input; its exit status, and
 * what it wrote: on standard output when outText is asked for, else on
 * standard error (only one is read, so neither can fill and hang it).
 * Waited for here, not with NSTask: its waitUntilExit looks at the child
 * every 0.1 s and runs the run loop meanwhile, so a new connection going
 * out would wait up to that long for its rule, and the divert socket
 * would be read again inside it. */
static int Pfctl(NSString *input, NSArray *args, NSString **outText, NSString **errText)
{
  if (outText)
    *outText = @"";
  int in[2], out[2];
  if (pipe(in) < 0)
    return -1;
  if (pipe(out) < 0) {
    close(in[0]);
    close(in[1]);
    return -1;
  }
  const char *argv[[args count] + 2];
  argv[0] = [PFCTL fileSystemRepresentation];
  for (NSUInteger i = 0; i < [args count]; i++)
    argv[i + 1] = [args[i] UTF8String];
  argv[[args count] + 1] = NULL;
  posix_spawn_file_actions_t fa;
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_adddup2(&fa, in[0], 0);
  posix_spawn_file_actions_adddup2(&fa, out[1], outText ? 1 : 2);
  posix_spawn_file_actions_addopen(&fa, outText ? 2 : 1, "/dev/null", O_WRONLY, 0);
  posix_spawn_file_actions_addclose(&fa, in[1]);
  posix_spawn_file_actions_addclose(&fa, out[0]);
  pid_t pid;
  extern char **environ;
  const int err = posix_spawn(&pid, argv[0], &fa, NULL, (char *const *)argv, environ);
  posix_spawn_file_actions_destroy(&fa);
  close(in[0]);
  close(out[1]);
  if (err) {
    close(in[1]);
    close(out[0]);
    if (errText)
      *errText = [NSString stringWithFormat:@"pfctl could not start: %s", strerror(err)];
    return -1;
  }
  /* (pfctl reads all its input before it says anything.) */
  NSData *inData = [input dataUsingEncoding:NSUTF8StringEncoding];
  const uint8_t *p = [inData bytes];
  for (size_t left = [inData length]; left > 0;) {
    const ssize_t n = write(in[1], p, left);
    if (n < 0 && errno == EINTR)
      continue;
    if (n <= 0)
      break;
    p += n;
    left -= (size_t)n;
  }
  close(in[1]);
  NSMutableData *data = [NSMutableData data];
  uint8_t buf[16384];
  for (;;) {
    const ssize_t n = read(out[0], buf, sizeof(buf));
    if (n < 0 && errno == EINTR)
      continue;
    if (n <= 0)
      break;
    [data appendBytes:buf length:(NSUInteger)n];
  }
  close(out[0]);
  int status = 0;
  while (waitpid(pid, &status, 0) < 0 && errno == EINTR)
    ;
  NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
  if (outText)
    *outText = text;
  else if (errText)
    *errText = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

/* For Divert.m: pfctl with input; its status, and what it said wrong. */
int WGPfctlRun(NSString *input, NSArray *args, NSString **errText)
{
  return Pfctl(input, args, NULL, errText);
}

static BOOL PFEnabled(void)
{
  NSString *out = nil;
  Pfctl(nil, @[ @"-s", @"info" ], &out, NULL);
  return [out rangeOfString:@"Status: Enabled"].location != NSNotFound;
}

/* Whether the main ruleset reads the anchor; when the main ruleset is empty
 * (no pf.conf on NextBSD), it is given the line that does. */
static BOOL AnchorPoint(void)
{
  NSString *line = [NSString stringWithFormat:@"anchor \"%@\"", ANCHOR];
  NSString *rules = nil;
  Pfctl(nil, @[ @"-s", @"rules" ], &rules, NULL);
  if ([rules rangeOfString:line].location != NSNotFound)
    return YES;
  if ([[rules stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length]) {
    SetProblem(@"pf already has rules from elsewhere, which do not read WhiteGate's");
    return NO;
  }
  /* (pfctl warns that /etc/pf.os is missing: OS fingerprints, not used.) */
  Pfctl([line stringByAppendingString:@"\n"], @[ @"-f", @"-" ], NULL, NULL);
  Pfctl(nil, @[ @"-s", @"rules" ], &rules, NULL);
  if ([rules rangeOfString:line].location == NSNotFound) {
    SetProblem(@"pf did not take the line that reads WhiteGate's rules");
    return NO;
  }
  return YES;
}

/* --- What is waiting --- */

/* The programs waiting for connections from other computers (not those
 * bound to the loopback address only): { app; port = "22/tcp"; }. */
static NSArray *Waiting(void)
{
  NSMutableArray *out = [NSMutableArray array];
  NSMutableSet *seen = [NSMutableSet set];
  const int families[] = { AF_INET, AF_INET6 };
  for (int f = 0; f < 2; f++) {
    for (int pi = 0; pi < 2; pi++) {
      const uint8_t proto = pi == 0 ? IPPROTO_TCP : IPPROTO_UDP;
      NSData *socks = WGSockDump(families[f], proto, proto == IPPROTO_TCP ? 1u << WG_TCP_LISTEN : ~0u);
      const WGSock *s = [socks bytes];
      for (NSUInteger i = 0; i < [socks length] / sizeof(WGSock); i++) {
        if ((proto == IPPROTO_UDP && (s[i].t.rport != 0 || s[i].t.lport == 0)) ||
            WGAddrIsLoopback(s[i].t.family, s[i].t.local))
          continue;
        WGProc *p = [WGProc forSocket:s[i].sid];
        if (!p)
          continue; /* gone, or not known yet: next time */
        NSString *port = [NSString stringWithFormat:@"%u/%@", s[i].t.lport, WGProtoName(proto)];
        NSString *key = [NSString stringWithFormat:@"%@ %@", p.appID, port];
        if (![seen containsObject:key]) {
          [seen addObject:key];
          [out addObject:@{ @"app" : p.appID, @"port" : port }];
        }
      }
    }
  }
  return out;
}

static NSString *AcceptOf(NSString *app)
{
  return services[app][@"accept"] ?: @"none";
}

/* --- The rules --- */

/* The network interfaces that are up (not lo0), and the networks this
 * computer is on, as "192.168.72.0/24"; fe80::/10 always. */
static void Interfaces(NSMutableArray *ifs, NSMutableArray *nets)
{
  [nets addObject:@"fe80::/10"];
  struct ifaddrs *all = NULL;
  if (getifaddrs(&all) != 0)
    return;
  for (struct ifaddrs *a = all; a; a = a->ifa_next) {
    if (!a->ifa_addr || !(a->ifa_flags & IFF_UP) || (a->ifa_flags & IFF_LOOPBACK))
      continue;
    const int fam = a->ifa_addr->sa_family;
    if (fam != AF_INET && fam != AF_INET6)
      continue;
    NSString *name = [NSString stringWithUTF8String:a->ifa_name];
    if (![ifs containsObject:name])
      [ifs addObject:name];
    if (!a->ifa_netmask)
      continue;
    uint8_t addr[16], mask[16];
    const int len = fam == AF_INET ? 4 : 16;
    memcpy(addr,
           fam == AF_INET ? (void *)&((struct sockaddr_in *)a->ifa_addr)->sin_addr
                          : (void *)&((struct sockaddr_in6 *)a->ifa_addr)->sin6_addr,
           len);
    memcpy(mask,
           fam == AF_INET ? (void *)&((struct sockaddr_in *)a->ifa_netmask)->sin_addr
                          : (void *)&((struct sockaddr_in6 *)a->ifa_netmask)->sin6_addr,
           len);
    if (fam == AF_INET6 && addr[0] == 0xfe && (addr[1] & 0xc0) == 0x80)
      continue; /* link-local: fe80::/10 already */
    int bits = 0;
    for (int i = 0; i < len; i++) {
      addr[i] &= mask[i];
      for (int b = 7; b >= 0 && ((mask[i] >> b) & 1); b--)
        bits++;
    }
    NSString *net = [NSString stringWithFormat:@"%@/%d", WGAddrString(fam, addr), bits];
    if (![nets containsObject:net])
      [nets addObject:net];
  }
  freeifaddrs(all);
}

/* "{ a b c }", or "a" alone. */
static NSString *ListOf(NSArray *items, NSString *sep)
{
  if ([items count] == 1)
    return items[0];
  return [NSString stringWithFormat:@"{ %@ }", [items componentsJoinedByString:sep]];
}

/* The anchor's rules, from what each waiting port gets: when programs share
 * a port, the most open of theirs. With the rules for going out (Divert.m)
 * when they are on. */
static NSString *Ruleset(NSArray *ws)
{
  NSMutableDictionary *ports = [NSMutableDictionary dictionary]; /* "22/tcp" -> accept */
  for (NSDictionary *w in ws) {
    if ([AlwaysOpen() containsObject:w[@"port"]])
      continue;
    NSString *a = AcceptOf(w[@"app"]), *had = ports[w[@"port"]];
    if (!had || Openness(a) > Openness(had))
      ports[w[@"port"]] = a;
  }
  NSMutableString *s = [NSMutableString stringWithString:@"# WhiteGate: who may connect to the programs waiting here.\n"];
  NSMutableArray *ifs = [NSMutableArray array], *nets = [NSMutableArray array];
  Interfaces(ifs, nets);
  if ([ifs count] == 0)
    return s;
  [ifs sortUsingSelector:@selector(compare:)];
  NSString *onIfs = ListOf(ifs, @" "), *from = ListOf(nets, @", ");
  /* What this computer sends is remembered (pf's default rule keeps no
   * state), so that the answers pass even to a port that waits: ntpd asks
   * from 123, and the time servers answer to 123. */
  [s appendFormat:@"pass out on %@ all keep state\n", onIfs];
  [s appendString:WGDivertRules(onIfs)];
  for (NSString *proto in @[ @"tcp", @"udp" ]) {
    NSString *flags = [proto isEqual:@"tcp"] ? @" flags S/SA" : @"";
    for (int pass = 1; pass >= 0; pass--) {
      /* pass: the "lan" ports, from the LAN; then block: "lan" and "none". */
      NSMutableArray *nums = [NSMutableArray array];
      for (NSString *port in ports) {
        NSArray *parts = [port componentsSeparatedByString:@"/"];
        NSString *a = ports[port];
        if ([parts[1] isEqual:proto] && ([a isEqual:@"lan"] || (!pass && [a isEqual:@"none"])))
          [nums addObject:@([parts[0] intValue])];
      }
      if (![nums count])
        continue;
      [nums sortUsingSelector:@selector(compare:)];
      NSString *pl = ListOf([nums valueForKey:@"stringValue"], @" ");
      if (pass)
        [s appendFormat:@"pass in quick on %@ proto %@ from %@ to any port %@%@ keep state\n", onIfs, proto, from, pl,
                        flags];
      else
        [s appendFormat:@"block drop in quick on %@ proto %@ from any to any port %@%@\n", onIfs, proto, pl, flags];
    }
  }
  return s;
}

/* --- Applying --- */

static void TakeDown(void)
{
  Pfctl(nil, @[ @"-a", ANCHOR, @"-F", @"rules" ], NULL, NULL);
  loaded = nil;
  if (weTurnedPFOn || (!pfWasOn && PFEnabled()))
    Pfctl(nil, @[ @"-d" ], NULL, NULL);
  weTurnedPFOn = NO;
}

/* Ends what was for a while; whether anything changed. */
static BOOL Expire(void)
{
  const int64_t now = WGNow();
  BOOL changed = NO;
  for (NSString *app in services) {
    NSMutableDictionary *r = services[app];
    const int64_t until = [r[@"until"] longLongValue];
    if (until && until <= now) {
      r[@"accept"] = Valid(r[@"back"]) ? r[@"back"] : @"none";
      r[@"until"] = @0;
      r[@"back"] = @"";
      changed = YES;
    }
  }
  return changed;
}

BOOL WGPFApply(void)
{
  if (!services)
    return YES; /* before WGPFInit */
  BOOL changed = Expire();
  if (!on && !WGDivertWanted()) {
    if (changed)
      Save();
    if (loaded)
      TakeDown();
    SetProblem(nil);
    return YES;
  }
  /* Only going out managed: nothing refused coming in. */
  NSArray *ws = on ? Waiting() : @[];
  /* New programs waiting: refused until someone chooses. */
  for (NSDictionary *w in ws) {
    if (!services[w[@"app"]] && ![AlwaysOpen() containsObject:w[@"port"]]) {
      services[w[@"app"]] = [@{ @"accept" : @"none", @"until" : @0, @"back" : @"" } mutableCopy];
      NSLog(@"pf: %@ waits on %@: refused from outside until chosen", w[@"app"], w[@"port"]);
      changed = YES;
    }
  }
  if (changed)
    Save();
  NSString *text = Ruleset(ws);
  if (!PFEnabled()) {
    Pfctl(nil, @[ @"-e" ], NULL, NULL);
    weTurnedPFOn = PFEnabled();
  }
  if (!AnchorPoint())
    return NO;
  if (![text isEqual:loaded]) {
    NSString *err = nil;
    if (Pfctl(text, @[ @"-a", ANCHOR, @"-f", @"-" ], NULL, &err) == 0) {
      loaded = text;
      SetProblem(nil);
    } else {
      SetProblem([err length] ? err : @"pf did not take WhiteGate's rules");
      return NO;
    }
  } else {
    SetProblem(PFEnabled() ? nil : @"pf is off");
  }
  return YES;
}

@interface WGPFTimer : NSObject
@end
@implementation WGPFTimer
+ (void)tick:(NSTimer *)t
{
  WGPFApply();
}
@end

void WGPFInit(void)
{
  Load();
  /* New listeners, the end of "for a while", changed addresses: every 15 s. */
  tick = [NSTimer scheduledTimerWithTimeInterval:15 target:[WGPFTimer class] selector:@selector(tick:) userInfo:nil
                                         repeats:YES];
}

void WGPFRemove(void)
{
  [tick invalidate];
  tick = nil;
  /* Quitting (launchd stops it, or the computer shuts down): the rules go
   * with it, and pf back as it was. Started again, it loads them. */
  if (on || loaded)
    TakeDown();
}

NSDictionary *WGPFState(BOOL admin)
{
  NSMutableDictionary *o = [NSMutableDictionary dictionary];
  o[@"on"] = @(on);
  o[@"working"] = @(on && loaded && !problem);
  if (problem)
    o[@"problem"] = problem;
  NSMutableDictionary *s = [NSMutableDictionary dictionary];
  for (NSString *app in services) {
    NSDictionary *r = services[app];
    s[app] = [r[@"until"] longLongValue] ? @{ @"accept" : r[@"accept"], @"until" : r[@"until"] }
                                          : @{ @"accept" : r[@"accept"] };
  }
  o[@"services"] = s;
  o[@"always_open"] = AlwaysOpen();
  if (admin)
    o[@"pf"] = loaded ?: @"";
  return o;
}

/* Turning it on: the programs waiting now keep working on the LAN. */
void WGPFSetOn(BOOL want)
{
  if (want && !on) {
    pfWasOn = PFEnabled();
    for (NSDictionary *w in Waiting()) {
      if (!services[w[@"app"]])
        services[w[@"app"]] = [@{ @"accept" : @"lan", @"until" : @0, @"back" : @"" } mutableCopy];
    }
  }
  on = want;
  Save();
  WGPFApply();
}

/* accept for good, or "any" for some minutes (then back to what it was). */
BOOL WGPFSetRule(NSString *app, NSString *accept, unsigned minutes, NSString **error)
{
  if (!Valid(accept)) {
    *error = @"accept is any, lan or none";
    return NO;
  }
  NSDictionary *before = services[app];
  if (minutes > 0) {
    NSString *back = before ? ([before[@"until"] longLongValue] ? before[@"back"] : before[@"accept"]) : @"none";
    services[app] = [@{ @"accept" : @"any", @"until" : @(WGNow() + (int64_t)minutes * 60), @"back" : back ?: @"none" }
      mutableCopy];
  } else {
    services[app] = [@{ @"accept" : accept, @"until" : @0, @"back" : @"" } mutableCopy];
  }
  Save();
  WGPFApply();
  return YES;
}
