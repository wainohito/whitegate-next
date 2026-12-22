/* Which programs may connect out: divert(4) (nextbsd-kernel#475).
 *
 * pf hands whitegated the first packet of each new connection going out
 * (TCP: the SYN; UDP: a packet that matches no state), and holds nothing
 * else: the rest of an allowed connection never leaves the kernel.
 *
 *   anchor "flows"                    whitegate/flows: the decided connections
 *   pass out quick ... DHCP ...       never asked (as for coming in), nor the
 *   pass out quick ... to { multicast, broadcast }    local network's own talk
 *   pass out quick on IFS proto tcp flags S/SA no state divert-to 127.0.0.1 port 8668
 *   pass out quick on IFS proto udp no state divert-to 127.0.0.1 port 8668
 *
 * For each packet whitegated finds the program, from the socket that sent
 * it: the program is still waiting for its connection, so the socket is
 * surely there. Then, by what was chosen for the program:
 *
 * - "allow" (the Internet and the local network), or "lan" (the local
 *   network only) and the other end is on it: a rule for exactly this
 *   connection goes into whitegate/flows
 *   ("pass out quick ... keep state"), and the packet is put back. pf
 *   matches it to that rule and keeps state, so every later packet of the
 *   connection passes on the state, in the kernel.
 * - "deny", or "lan" to the Internet: TCP, the same with "block return":
 *   pf answers the program
 *   with a reset. UDP, whitegated answers it itself, an ICMP "port
 *   unreachable" put in as if it came from the other end (pf's own does
 *   not reach a socket of this computer). Either way the program is told
 *   at once, instead of waiting for a timeout.
 * - nothing chosen yet: as the mode says (WhiteGate's modes, as on Linux):
 *   "normal" (Protect): if WhiteGate is running to ask (AskOutbound,
 *   below), the packet is held while it asks, and the answer is kept for
 *   the program; "Only this time" lets that process connect until it
 *   ends, without keeping anything. No answer in HOLD_SECS, or nobody to
 *   ask: refused, for as long as that process runs. "hard" (Strict):
 *   refused, nothing asked. Programs of the system (kind "system") pass
 *   unless chosen otherwise, in either.
 *
 * In "log" (Log only) nothing is diverted: connections are only recorded
 * (Flows.m). Going from it to protecting, the apps in the record can be
 * allowed as they were used (WGDivertAllowRecorded).
 *
 * A connection's rule is needed only until pf keeps its state, and pf
 * makes the state while the packet is put back (in the sendto): so
 * whitegate/flows holds only the rules of the connections decided last,
 * each load replacing the one before (the states stay: pf keeps a rule
 * that is taken out for as long as a state has it). Loading costs pfctl
 * once per decision, a few ms, whatever the number of connections.
 *
 * pf drops what it diverts while no one reads the divert port, so the
 * divert rules are loaded only while the socket is open, and taken out
 * when whitegated quits (PF.m). Kept in outbound.plist:
 *
 *   { mode = log | normal | hard; apps = { APP = allow | lan | deny; }; } */
#import "WG.h"

#include <errno.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <sys/user.h>
#include <signal.h>
#include <unistd.h>

#ifndef PF_DIVERT
#define PF_DIVERT 44 /* sys/socket.h, FreeBSD 14 and later */
#endif

#define DIVERT_PORT 8668
#define FLOWS_ANCHOR @"whitegate/flows"
#define HOLD_SECS 120 /* WhiteGate refuses at 30 s; this, if it is gone meanwhile */
#define ASKER_SECS 8 /* how long after its last AskOutbound a window counts as open */
#define LOOK_TRIES 10
#define LOOK_RETRY 0.05
#define RECENT_MAX 100
#define HELD_MAX 16 /* packets held for one connection */

/* A packet waiting: for its program to be found, or for an answer. */
@interface WGHeld : NSObject {
@public
  NSMutableArray *packets; /* of NSData: the first, and what followed it before the answer */
  struct sockaddr_in sa;
  WGTuple t;
  WGProc *proc; /* nil: not found yet; for a helper, its application */
  WGProc *via;  /* the helper that sent it, or nil */
  NSString *query; /* the name a DNS question asks for, or nil */
  int tries;
  int64_t since; /* monotonic µs */
  uint32_t ask;  /* the number of its question, 0 if none */
}
@end
@implementation WGHeld
@end

static int dfd = -1;
static NSString *mode;             /* log, normal or hard */
#define on (![mode isEqual:@"log"])
static NSMutableDictionary *thisRun; /* pid -> allow | deny: only this time, while it runs */
static NSString *problem;
static NSMutableDictionary *apps;   /* appID -> allow | deny */
static NSMutableDictionary *held;   /* flow key -> WGHeld */
static NSMutableArray *recent;      /* what was decided last: newest first */
static NSString *pinsLoaded;        /* the flows anchor as last loaded */
static int64_t askerSeen;           /* monotonic µs of the last AskOutbound of a window */
static uint32_t lastAsk;
static NSTimer *tick, *lookTimer;

int WGPfctlRun(NSString *input, NSArray *args, NSString **errText); /* PF.m */

static NSString *Key(const WGTuple *t)
{
  return [NSString stringWithFormat:@"%u %@ %u %@ %u", t->proto, WGAddrString(t->family, t->local), t->lport,
                                    WGAddrString(t->family, t->remote), t->rport];
}

static void Save(void)
{
  WGStateSave(@"outbound", @{ @"mode" : mode, @"apps" : apps });
}

static BOOL Verdict(id v)
{
  return [v isEqual:@"allow"] || [v isEqual:@"lan"] || [v isEqual:@"deny"];
}

static void Load(void)
{
  NSDictionary *o = WGStateLoad(@"outbound");
  apps = [NSMutableDictionary dictionary];
  mode = @"log";
  if ([o isKindOfClass:[NSDictionary class]]) {
    /* (0.5.0 before its modes kept on = YES | NO.) */
    id m = o[@"mode"];
    mode = [m isEqual:@"normal"] || [m isEqual:@"hard"] ? m : [o[@"on"] boolValue] ? @"normal" : @"log";
    NSDictionary *a = o[@"apps"];
    for (NSString *app in [a isKindOfClass:[NSDictionary class]] ? a : @{}) {
      if (Verdict(a[app]))
        apps[app] = a[app];
    }
  }
}

static void SetProblem(NSString *p)
{
  if (p == problem || [p isEqual:problem])
    return;
  problem = [p copy];
  if (p)
    NSLog(@"outbound: %@", p);
}

/* --- The divert socket --- */

/* Whether this kernel has divert sockets (options IPDIVERT). Without
 * them WhiteGate only records: the mode kept stays for a kernel that has
 * them (another boot environment, say). */
static BOOL Supported(void)
{
  static int known = -1;
  if (known < 0) {
    int fd = socket(PF_DIVERT, SOCK_RAW, 0);
    if (fd >= 0) {
      close(fd);
      known = 1;
    } else
      known = errno == EPROTONOSUPPORT || errno == EAFNOSUPPORT || errno == EPFNOSUPPORT ? 0 : 1;
  }
  return known == 1;
}

static BOOL Open(void)
{
  if (dfd >= 0)
    return YES;
  int fd = socket(PF_DIVERT, SOCK_RAW, 0);
  if (fd < 0) {
    SetProblem(errno == EPROTONOSUPPORT || errno == EAFNOSUPPORT
                 ? @"this kernel has no divert sockets (options IPDIVERT, nextbsd-kernel#475), so WhiteGate records only (Log only)"
                 : [NSString stringWithFormat:@"no divert socket: %s", strerror(errno)]);
    return NO;
  }
  struct sockaddr_in sa = { .sin_len = sizeof(sa), .sin_family = AF_INET, .sin_port = htons(DIVERT_PORT) };
  if (bind(fd, (struct sockaddr *)&sa, sizeof(sa)) != 0) {
    SetProblem([NSString stringWithFormat:@"divert port %d: %s", DIVERT_PORT, strerror(errno)]);
    close(fd);
    return NO;
  }
  int size = 1 << 20;
  setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, sizeof(size));
  fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
  dfd = fd;
  return YES;
}

/* --- The rules of the connections decided --- */

static BOOL LinkLocal(const WGTuple *t)
{
  return t->family == AF_INET6 && ((t->remote[0] == 0xfe && (t->remote[1] & 0xc0) == 0x80) ||
                                   (t->local[0] == 0xfe && (t->local[1] & 0xc0) == 0x80));
}

static NSString *PinRule(const WGTuple *t, BOOL allow)
{
  NSString *proto = WGProtoName(t->proto);
  /* A link-local address means nothing to pf without its interface: the
   * ports alone, then (this computer's port is the socket's own). */
  NSString *ends = LinkLocal(t) ? [NSString stringWithFormat:@"from any port %u to any port %u", t->lport, t->rport]
                                : [NSString stringWithFormat:@"from %@ port %u to %@ port %u",
                                                             WGAddrString(t->family, t->local), t->lport,
                                                             WGAddrString(t->family, t->remote), t->rport];
  if (allow)
    return [NSString stringWithFormat:@"pass out quick %@proto %@ %@%@ keep state", LinkLocal(t) ? @"inet6 " : @"", proto, ends,
                                      t->proto == IPPROTO_TCP ? @" flags S/SA" : @""];
  return [NSString stringWithFormat:@"block return out quick %@proto %@ %@", LinkLocal(t) ? @"inet6 " : @"", proto, ends];
}

/* Loads whitegate/flows with these rules (in place of what it had), if
 * that changes it; whether pf has them. */
static BOOL LoadPins(NSArray *rules)
{
  NSMutableString *text = [NSMutableString string];
  for (NSString *r in rules)
    [text appendFormat:@"%@\n", r];
  if ([text isEqual:pinsLoaded])
    return YES;
  NSString *err = nil;
  if (WGPfctlRun(text, @[ @"-a", FLOWS_ANCHOR, @"-f", @"-" ], &err) == 0) {
    pinsLoaded = text;
    return YES;
  }
  NSLog(@"outbound: pf did not take the connections' rules: %@", err);
  return NO;
}

static void Remember(WGHeld *h, NSString *verdict, NSString *why)
{
  WGProc *p = h->proc;
  NSMutableDictionary *r = [[p plist] mutableCopy] ?: [NSMutableDictionary dictionary];
  r[@"verdict"] = verdict;
  r[@"why"] = why;
  r[@"proto"] = WGProtoName(h->t.proto);
  r[@"ip"] = WGAddrString(h->t.family, h->t.remote);
  r[@"port"] = @(h->t.rport);
  NSString *host = WGDNSName(h->t.family, h->t.remote);
  if (host)
    r[@"host"] = host;
  if (h->query)
    r[@"query"] = h->query;
  if (h->via)
    r[@"via"] = h->via.exe;
  r[@"time"] = @(WGNow());
  [recent insertObject:r atIndex:0];
  while ([recent count] > RECENT_MAX)
    [recent removeLastObject];
  NSLog(@"outbound: %@ %@ to %@ port %u/%@ (%@; %.1f ms, %d looks)", [verdict isEqual:@"allow"] ? @"allowed" : @"refused",
        p.exe ?: p.appID, host ?: r[@"ip"], h->t.rport, r[@"proto"], why,
        (double)(WGMonotonic() - h->since) / 1000.0, h->tries);
}

/* Decides the held packets in list (allow or deny), with one load of the
 * rules for all of them, and puts them back. */
static NSString *InterfaceOf(int family, const uint8_t *addr);

static void PutBack(WGHeld *h)
{
  if (LinkLocal(&h->t)) {
    /* Out again, a link-local address needs its interface, in the
     * address as the kernel keeps it (ip6_output takes it out again). */
    NSString *ifname = InterfaceOf(h->t.family, h->t.local);
    const unsigned idx = ifname ? if_nametoindex([ifname UTF8String]) : 0;
    NSMutableArray *scoped = [NSMutableArray array];
    for (NSData *d in h->packets) {
      NSMutableData *m = [d mutableCopy];
      uint8_t *p = [m mutableBytes];
      for (int off = 8; off <= 24 && [m length] >= 40; off += 16) {
        if (p[off] == 0xfe && (p[off + 1] & 0xc0) == 0x80) {
          p[off + 2] = (uint8_t)(idx >> 8);
          p[off + 3] = (uint8_t)idx;
        }
      }
      [scoped addObject:m];
    }
    h->packets = scoped;
  }
  /* (EACCES: pf blocked it, as a refusal's rule says: it answered the
   * program with a reset, which is the point.) */
  for (NSData *d in h->packets)
    if (sendto(dfd, [d bytes], [d length], 0, (struct sockaddr *)&h->sa, sizeof(h->sa)) < 0 && errno != EACCES)
      NSLog(@"outbound: a packet could not be put back: %s", strerror(errno));
}

/* The interface an address of this computer is on, or nil. */
static NSString *InterfaceOf(int family, const uint8_t *addr)
{
  struct ifaddrs *all = NULL;
  NSString *name = nil;
  if (getifaddrs(&all) != 0)
    return nil;
  for (struct ifaddrs *a = all; a && !name; a = a->ifa_next) {
    if (!a->ifa_addr || a->ifa_addr->sa_family != family)
      continue;
    uint8_t mine[16];
    memcpy(mine,
           family == AF_INET ? (const void *)&((struct sockaddr_in *)a->ifa_addr)->sin_addr
                             : (const void *)&((struct sockaddr_in6 *)a->ifa_addr)->sin6_addr,
           family == AF_INET ? 4 : 16);
    WGClearScope(family, mine);
    if (memcmp(mine, addr, family == AF_INET ? 4 : 16) == 0)
      name = [NSString stringWithUTF8String:a->ifa_name];
  }
  freeifaddrs(all);
  return name;
}

static uint16_t Checksum(const uint8_t *p, size_t n, uint32_t sum)
{
  for (size_t i = 0; i + 1 < n; i += 2)
    sum += (uint32_t)(p[i] << 8 | p[i + 1]);
  if (n & 1)
    sum += (uint32_t)(p[n - 1] << 8);
  while (sum >> 16)
    sum = (sum & 0xffff) + (sum >> 16);
  return (uint16_t)~sum;
}

/* Tells the program behind h's UDP packet that no one is there: an ICMP
 * port unreachable from the other end, put in as received on the
 * interface of its address. */
static void Unreachable(WGHeld *h)
{
  NSString *ifname = InterfaceOf(h->t.family, h->t.local);
  NSData *orig = h->packets[0];
  if (!ifname || [ifname length] >= sizeof(((struct sockaddr_in *)0)->sin_zero))
    return;
  uint8_t pkt[1280];
  size_t n;
  memset(pkt, 0, sizeof(pkt));
  if (h->t.family == AF_INET) {
    const size_t quote = MIN([orig length], (size_t)((((const uint8_t *)[orig bytes])[0] & 15) * 4 + 8));
    n = 20 + 8 + quote;
    pkt[0] = 0x45;
    pkt[2] = (uint8_t)(n >> 8);
    pkt[3] = (uint8_t)n;
    pkt[8] = 64;
    pkt[9] = IPPROTO_ICMP;
    memcpy(pkt + 12, h->t.remote, 4);
    memcpy(pkt + 16, h->t.local, 4);
    const uint16_t ipsum = Checksum(pkt, 20, 0);
    pkt[10] = (uint8_t)(ipsum >> 8);
    pkt[11] = (uint8_t)ipsum;
    pkt[20] = 3; /* destination unreachable */
    pkt[21] = 3; /* port unreachable */
    memcpy(pkt + 28, [orig bytes], quote);
    const uint16_t sum = Checksum(pkt + 20, n - 20, 0);
    pkt[22] = (uint8_t)(sum >> 8);
    pkt[23] = (uint8_t)sum;
  } else {
    const size_t quote = MIN([orig length], sizeof(pkt) - 48);
    const size_t plen = 8 + quote;
    n = 40 + plen;
    pkt[0] = 0x60;
    pkt[4] = (uint8_t)(plen >> 8);
    pkt[5] = (uint8_t)plen;
    pkt[6] = 58; /* ICMPv6 */
    pkt[7] = 64;
    memcpy(pkt + 8, h->t.remote, 16);
    memcpy(pkt + 24, h->t.local, 16);
    pkt[40] = 1; /* destination unreachable */
    pkt[41] = 4; /* port unreachable */
    memcpy(pkt + 48, [orig bytes], quote);
    uint32_t pseudo = 0;
    for (int i = 8; i < 40; i += 2)
      pseudo += (uint32_t)(pkt[i] << 8 | pkt[i + 1]);
    pseudo += (uint32_t)plen + 58;
    const uint16_t sum = Checksum(pkt + 40, plen, pseudo);
    pkt[42] = (uint8_t)(sum >> 8);
    pkt[43] = (uint8_t)sum;
  }
  /* Coming in (an address that is not INADDR_ANY), on ifname. */
  struct sockaddr_in sa = { .sin_len = sizeof(sa), .sin_family = AF_INET, .sin_port = h->sa.sin_port };
  sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  memcpy(sa.sin_zero, [ifname UTF8String], [ifname length]);
  if (sendto(dfd, pkt, n, 0, (struct sockaddr *)&sa, sizeof(sa)) < 0)
    NSLog(@"outbound: the refusal could not be told to the program: %s", strerror(errno));
}

static void Decide(NSArray *list, NSArray *verdicts, NSArray *whys)
{
  if (![list count])
    return;
  NSMutableArray *back = [NSMutableArray array], *rules = [NSMutableArray array];
  for (NSUInteger i = 0; i < [list count]; i++) {
    WGHeld *h = list[i];
    const BOOL allow = [verdicts[i] isEqual:@"allow"];
    Remember(h, verdicts[i], whys[i]);
    [held removeObjectForKey:Key(&h->t)];
    if (!allow && h->t.proto == IPPROTO_UDP) {
      /* Not put back: answered here. Its next packet is asked about
       * again, and answered the same from the choice kept. */
      Unreachable(h);
      continue;
    }
    [rules addObject:PinRule(&h->t, allow)];
    [back addObject:h];
  }
  if ([back count] && !LoadPins(rules)) {
    /* A packet put back without its rule would pass: the refused stay
     * out (the program tries again, and is refused again). */
    NSMutableArray *refused = [NSMutableArray array];
    for (NSUInteger i = 0; i < [list count]; i++)
      if (![verdicts[i] isEqual:@"allow"])
        [refused addObject:list[i]];
    [back removeObjectsInArray:refused];
  }
  /* Back where they were going (out, the address as recvfrom gave it):
   * pf takes them from the rules just loaded, and diverts them no more. */
  for (WGHeld *h in back)
    PutBack(h);
}

static BOOL AskerThere(void)
{
  return askerSeen && WGMonotonic() - askerSeen < (int64_t)ASKER_SECS * 1000000;
}

static int ParentOf(int pid)
{
  struct kinfo_proc kp;
  size_t len = sizeof(kp);
  int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, pid };
  if (sysctl(mib, 4, &kp, &len, NULL, 0) != 0 || len != sizeof(kp))
    return 0;
  return kp.ki_ppid;
}

/* A helper an application starts from a library (WebKit's
 * WPENetworkProcess, say), or from the system's (git-remote-http, which
 * git runs when Software installs an app), connects for the application:
 * the question is about the application, the one the person knows. Only
 * helpers, and only a person's: a program started in Terminal is not
 * Terminal's, and sshd-session, with no application above it, stays the
 * system's. */
static WGProc *Responsible(WGProc *p)
{
  if ([p.appID hasSuffix:@".app"] || (![p.kind isEqual:@"app"] && p.uid < 1000))
    return p;
  static NSArray *libraries;
  if (!libraries)
    libraries = @[ @"/System/Library/Libraries/", @"/Library/Libraries/", @"/Local/Library/Libraries/", @"/usr/libexec/",
                   @"/usr/local/libexec/", @"/usr/local/lib/" ];
  BOOL helper = NO;
  for (NSString *dir in libraries)
    if ([p.exe hasPrefix:dir])
      helper = YES;
  if (!helper)
    return p;
  int pid = p.pid;
  for (int up = 0; up < 6; up++) {
    pid = ParentOf(pid);
    if (pid <= 1)
      break;
    WGProc *q = [WGProc forPID:pid];
    if (q && [q.appID hasSuffix:@".app"] && q.uid == p.uid)
      return q;
  }
  return p;
}

/* The name asked for in a DNS question (UDP to port 53), or nil. */
static NSString *DNSQuery(WGHeld *h)
{
  if (h->t.proto != IPPROTO_UDP || h->t.rport != 53)
    return nil;
  NSData *d = h->packets[0];
  const uint8_t *p = [d bytes];
  const size_t n = [d length];
  const size_t ip = h->t.family == AF_INET ? (size_t)(p[0] & 15) * 4 : 40;
  size_t o = ip + 8 + 12; /* UDP header, DNS header */
  if (n < o + 1 || (p[ip + 8 + 4] << 8 | p[ip + 8 + 5]) < 1)
    return nil;
  NSMutableArray *labels = [NSMutableArray array];
  while (o < n && p[o] && p[o] < 64 && o + 1 + p[o] <= n) {
    NSString *l = [[NSString alloc] initWithBytes:p + o + 1 length:p[o] encoding:NSUTF8StringEncoding];
    if (!l)
      return nil;
    [labels addObject:l];
    o += 1 + p[o];
  }
  return [labels count] ? [labels componentsJoinedByString:@"."] : nil;
}

/* What to do with h, its program known: allow, deny, or nil (ask). */
static NSString *VerdictOf(WGHeld *h, NSString **why)
{
  NSString *once = thisRun[@(h->proc.pid)];
  if (once) {
    *why = [once isEqual:@"allow"] ? @"only this time" : @"refused while it runs";
    return once;
  }
  NSString *chosen = apps[h->proc.appID];
  if ([chosen isEqual:@"lan"]) {
    const BOOL lan = WGAddrIsLAN(h->t.family, h->t.remote);
    *why = lan ? @"chosen: the local network" : @"chosen: the local network only";
    return lan ? @"allow" : @"deny";
  }
  if (chosen) {
    *why = @"chosen";
    return chosen;
  }
  if ([h->proc.kind isEqual:@"system"]) {
    *why = @"system";
    return @"allow";
  }
  if ([mode isEqual:@"hard"]) {
    *why = @"strict";
    return @"deny";
  }
  if (!AskerThere()) {
    /* Refused while this process runs: asked about when it starts again
     * with someone to ask. */
    *why = @"nobody to ask";
    if (h->proc.pid > 0)
      thisRun[@(h->proc.pid)] = @"deny";
    return @"deny";
  }
  return nil;
}

/* Goes through the held packets: those whose program is now known get
 * their verdict, or a question; those asked too long are dropped. */
static void Look(void)
{
  NSMutableArray *list = [NSMutableArray array], *verdicts = [NSMutableArray array], *whys = [NSMutableArray array];
  BOOL refreshed = NO, again = NO;
  const int64_t now = WGMonotonic();
  for (NSString *k in [held allKeys]) {
    WGHeld *h = held[k];
    if (h->ask) {
      if (now - h->since > (int64_t)HOLD_SECS * 1000000) {
        /* No answer: refused while the process runs, as WhiteGate does
         * when its question times out. */
        if (h->proc.pid > 0)
          thisRun[@(h->proc.pid)] = @"deny";
        [list addObject:h];
        [verdicts addObject:@"deny"];
        [whys addObject:@"no answer"];
      }
      continue;
    }
    if (!h->proc) {
      if (!refreshed) {
        WGFilesRefresh(YES);
        refreshed = YES;
      }
      uint32_t sid = 0;
      uid_t uid = 0;
      WGSockLookup(&h->t, &sid, &uid);
      h->proc = WGProcOf(&h->t, sid, uid, ++h->tries >= LOOK_TRIES);
      if (!h->proc) {
        again = YES;
        continue;
      }
      WGProc *app = Responsible(h->proc);
      if (app != h->proc) {
        h->via = h->proc;
        h->proc = app;
      }
      h->query = DNSQuery(h);
    }
    NSString *why = nil, *v = VerdictOf(h, &why);
    if (v) {
      [list addObject:h];
      [verdicts addObject:v];
      [whys addObject:why];
    } else {
      h->ask = ++lastAsk;
      h->since = now;
      NSLog(@"outbound: asking about %@", h->proc.exe ?: h->proc.appID);
    }
  }
  Decide(list, verdicts, whys);
  [lookTimer invalidate];
  lookTimer = nil;
  if (again)
    lookTimer = [NSTimer scheduledTimerWithTimeInterval:LOOK_RETRY target:[WGHeld class] selector:@selector(look:)
                                               userInfo:nil repeats:NO];
}

@implementation WGHeld (Timers)
+ (void)look:(NSTimer *)t
{
  lookTimer = nil;
  Look();
}
+ (void)tick:(NSTimer *)t
{
  /* Questions not answered. */
  if ([held count])
    Look();
  /* "Only this time" ends with the process. */
  for (NSNumber *pid in [thisRun allKeys])
    if (kill([pid intValue], 0) != 0 && errno == ESRCH)
      [thisRun removeObjectForKey:pid];
}
@end

/* --- Reading the divert socket --- */

@interface WGDivertReader : NSObject <RunLoopEvents>
@end
@implementation WGDivertReader
- (void)receivedEvent:(void *)data type:(RunLoopEventType)type extra:(void *)extra forMode:(NSString *)mode
{
  uint8_t buf[65536];
  BOOL any = NO;
  for (;;) {
    struct sockaddr_in sa;
    socklen_t salen = sizeof(sa);
    ssize_t n = recvfrom(dfd, buf, sizeof(buf), 0, (struct sockaddr *)&sa, &salen);
    if (n <= 0)
      break;
    WGTuple t;
    const uint8_t *l4, *src, *dst;
    int l4len;
    memset(&t, 0, sizeof(t));
    if (!WGParsePacket(buf, (int)n, &t, &l4, &l4len, &src, &dst)) {
      /* Not TCP or UDP: nothing to decide, back it goes. */
      sendto(dfd, buf, (size_t)n, 0, (struct sockaddr *)&sa, salen);
      continue;
    }
    WGTupleFill(&t, src, dst, l4, YES);
    WGClearScope(t.family, t.local);
    WGClearScope(t.family, t.remote);
    NSString *k = Key(&t);
    WGHeld *h = held[k];
    if (h) {
      /* The same connection again (a SYN sent again, a second datagram):
       * kept with the first, to go when it goes. */
      if ([h->packets count] < HELD_MAX)
        [h->packets addObject:[NSData dataWithBytes:buf length:(NSUInteger)n]];
      continue;
    }
    h = [WGHeld new];
    h->packets = [NSMutableArray arrayWithObject:[NSData dataWithBytes:buf length:(NSUInteger)n]];
    h->sa = sa;
    h->t = t;
    h->since = WGMonotonic();
    held[k] = h;
    any = YES;
  }
  if (any)
    Look();
}
@end

static WGDivertReader *reader;

/* --- For PF.m --- */

/* The rules that send new connections going out to whitegated, for the
 * anchor (after its "pass out ... keep state"), or "" when off. */
NSString *WGDivertRules(NSString *onIfs)
{
  if (!on || dfd < 0)
    return @"";
  return [NSString stringWithFormat:@"# Connections going out: the first packet of each new one is asked about.\n"
                                    @"anchor \"flows\"\n"
                                    @"pass out quick on %@ proto udp from any port { 68 546 } to any keep state\n"
                                    @"pass out quick on %@ to { 224.0.0.0/4, 255.255.255.255, ff00::/8 } keep state\n"
                                    @"pass out quick on %@ proto tcp all flags S/SA no state divert-to 127.0.0.1 port %d\n"
                                    @"pass out quick on %@ proto udp all no state divert-to 127.0.0.1 port %d\n",
                                    onIfs, onIfs, onIfs, DIVERT_PORT, onIfs, DIVERT_PORT];
}

BOOL WGDivertWanted(void)
{
  return on && dfd >= 0;
}

/* --- Started and stopped --- */

static void StartReading(void)
{
  if (!Open())
    return;
  SetProblem(nil);
  if (!reader) {
    reader = [WGDivertReader new];
    [[NSRunLoop currentRunLoop] addEvent:(void *)(intptr_t)dfd type:ET_RDESC watcher:reader
                                 forMode:NSDefaultRunLoopMode];
  }
}

static void StopReading(void)
{
  if (dfd < 0)
    return;
  /* What is held goes out as it would have without WhiteGate. */
  for (WGHeld *h in [held allValues])
    PutBack(h);
  [held removeAllObjects];
  [[NSRunLoop currentRunLoop] removeEvent:(void *)(intptr_t)dfd type:ET_RDESC forMode:NSDefaultRunLoopMode all:YES];
  reader = nil;
  close(dfd);
  dfd = -1;
}

void WGDivertInit(void)
{
  Load();
  held = [NSMutableDictionary dictionary];
  recent = [NSMutableArray array];
  thisRun = [NSMutableDictionary dictionary];
  if (on)
    StartReading();
  tick = [NSTimer scheduledTimerWithTimeInterval:1 target:[WGHeld class] selector:@selector(tick:) userInfo:nil
                                         repeats:YES];
}

/* Quitting: PF.m has taken the divert rules out first. */
void WGDivertStop(void)
{
  [tick invalidate];
  tick = nil;
  StopReading();
  WGPfctlRun(nil, @[ @"-a", FLOWS_ANCHOR, @"-F", @"rules" ], NULL);
}

/* --- For Server.m --- */

NSString *WGDivertMode(void)
{
  return Supported() ? mode : @"log";
}

/* log, normal or hard; whether connections going out can be stopped
 * (with divert sockets in the kernel), or need not be. */
BOOL WGDivertSetMode(NSString *m)
{
  if (![m isEqual:@"normal"] && ![m isEqual:@"hard"])
    m = @"log";
  if (![m isEqual:@"log"] && !Supported()) {
    /* Nothing changes: the mode kept is for a kernel that has them. */
    SetProblem(@"this kernel has no divert sockets (options IPDIVERT, nextbsd-kernel#475), so WhiteGate records only (Log only)");
    return NO;
  }
  mode = m;
  const BOOL want = on;
  Save();
  NSLog(@"outbound: mode %@", mode);
  if (want) {
    /* Strict now: what waits for an answer is refused as nothing is asked. */
    if ([mode isEqual:@"hard"] && [held count]) {
      for (WGHeld *h in [held allValues])
        h->ask = 0;
      Look();
    }
    StartReading();
    WGPFApply();
  } else {
    WGPFApply(); /* the divert rules out, before no one reads */
    StopReading();
    LoadPins(@[]);
  }
  return !want || dfd >= 0;
}

BOOL WGDivertSetOn(BOOL want)
{
  return WGDivertSetMode(want ? @"normal" : @"log");
}

/* Protecting from the record (Log only before): each app in it that
 * nothing was chosen for may connect as it did, the Internet or the
 * local network only. How many were allowed. */
NSUInteger WGDivertAllowRecorded(void)
{
  NSMutableDictionary *seen = [NSMutableDictionary dictionary];
  for (NSDictionary *e in WGStoreList()) {
    NSString *app = e[@"app"];
    if (![e[@"dir"] isEqual:@"out"] || ![app isKindOfClass:[NSString class]] || [app hasPrefix:@"("] ||
        [e[@"kind"] isEqual:@"system"] || apps[app])
      continue;
    if (![e[@"lan"] boolValue] || !seen[app])
      seen[app] = [e[@"lan"] boolValue] ? @"lan" : @"allow";
  }
  [apps addEntriesFromDictionary:seen];
  Save();
  NSLog(@"outbound: %lu apps of the record may connect as they did", (unsigned long)[seen count]);
  return [seen count];
}

/* allow, lan, deny, or ask (the choice forgotten); or, for the processes
 * of app waiting for an answer, once (allowed only this time: while they
 * run, nothing kept) or deny-once (refused while they run: the question
 * timed out). The packets held for app go as now chosen. */
BOOL WGDivertSetRule(NSString *app, NSString *verdict, NSString **error)
{
  const BOOL once = [verdict isEqual:@"once"] || [verdict isEqual:@"deny-once"];
  if (!Verdict(verdict) && ![verdict isEqual:@"ask"] && !once) {
    *error = @"the choice is allow, lan, deny or ask (or, answering, once or deny-once)";
    return NO;
  }
  if (once) {
    for (WGHeld *h in [held allValues])
      if (h->proc && [h->proc.appID isEqual:app] && h->proc.pid > 0)
        thisRun[@(h->proc.pid)] = [verdict isEqual:@"once"] ? @"allow" : @"deny";
  } else {
    if ([verdict isEqual:@"ask"])
      [apps removeObjectForKey:app];
    else
      apps[app] = verdict;
    Save();
    /* A new choice wins over "only this time". */
    for (WGHeld *h in [held allValues])
      if (h->proc && [h->proc.appID isEqual:app])
        [thisRun removeObjectForKey:@(h->proc.pid)];
  }
  NSLog(@"outbound: %@ is %@", app, [verdict isEqual:@"ask"] ? @"asked about" : verdict);
  if ([verdict isEqual:@"ask"])
    return YES;
  NSMutableArray *list = [NSMutableArray array], *verdicts = [NSMutableArray array], *whys = [NSMutableArray array];
  for (WGHeld *h in [held allValues]) {
    if (!h->proc || ![h->proc.appID isEqual:app])
      continue;
    NSString *why = nil, *v = VerdictOf(h, &why);
    if (!v)
      continue;
    [list addObject:h];
    [verdicts addObject:v];
    [whys addObject:h->ask ? [@"answered: " stringByAppendingString:why] : why];
  }
  Decide(list, verdicts, whys);
  return YES;
}

static NSInteger ByAsk(id a, id b, void *ctx)
{
  const uint32_t x = ((WGHeld *)a)->ask, y = ((WGHeld *)b)->ask;
  return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
}

static NSArray *Questions(void)
{
  NSMutableArray *out = [NSMutableArray array];
  NSMutableSet *seen = [NSMutableSet set];
  NSArray *hs = [[held allValues] sortedArrayUsingFunction:ByAsk context:NULL];
  for (WGHeld *h in hs) {
    if (!h->ask || [seen containsObject:h->proc.appID])
      continue; /* one question a program */
    [seen addObject:h->proc.appID];
    NSMutableDictionary *q = [[h->proc plist] mutableCopy];
    q[@"ask"] = @(h->ask);
    q[@"proto"] = WGProtoName(h->t.proto);
    q[@"ip"] = WGAddrString(h->t.family, h->t.remote);
    q[@"port"] = @(h->t.rport);
    q[@"lan"] = @(WGAddrIsLAN(h->t.family, h->t.remote));
    NSString *host = WGDNSName(h->t.family, h->t.remote);
    if (host)
      q[@"host"] = host;
    if (h->query)
      q[@"query"] = h->query;
    if (h->via)
      q[@"via"] = h->via.exe;
    [out addObject:q];
  }
  return out;
}

NSDictionary *WGDivertState(void)
{
  NSMutableDictionary *o = [NSMutableDictionary dictionary];
  o[@"on"] = @(on);
  o[@"mode"] = WGDivertMode();
  o[@"supported"] = @(Supported());
  o[@"working"] = @(on && dfd >= 0 && !problem);
  if (problem)
    o[@"problem"] = problem;
  o[@"apps"] = [apps copy];
  o[@"this_run"] = @([thisRun count]);
  o[@"questions"] = Questions();
  o[@"recent"] = [recent copy];
  return o;
}

/* WhiteGate's window, open: it asks the questions. */
NSArray *WGDivertAsk(void)
{
  askerSeen = WGMonotonic();
  return Questions();
}
