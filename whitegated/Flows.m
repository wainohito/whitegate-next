/* The connections of this computer as packets on its interfaces (bpf,
 * through libpcap):
 *
 * - DNS answers (from port 53) are read whole, for the names (DNS.m).
 * - Every TCP and UDP packet's headers are read, and counted to its
 *   connection: what the programs carried, without the IP and TCP/UDP
 *   headers.
 * - A connection first seen is named (its program, from the socket that
 *   holds it) right after the packets that came together, while the socket
 *   is surely there, and goes in the log (Store.m).
 * - The bytes go to Traffic.m every POLL_SECS, and when it ends.
 *
 * Which way a connection goes: from here when this computer sent its
 * first packet, unless (TCP) that packet answers a service waiting here: a
 * connection already open when whitegated started, seen half-way.
 *
 * The capture descriptors are watched by the run loop (NSRunLoop's
 * -addEvent:type:watcher:forMode:), so everything runs on one thread. */
#import "WG.h"

#include <sys/types.h>
#include <sys/socket.h>
#include <sys/resource.h>
#include <sys/sysctl.h>
#include <sys/user.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>
#include <pcap.h>
#include <string.h>
#include <unistd.h>

#define POLL_SECS 10
#define IDLE_SECS 120
#define HEAD_SNAP 160
#define DNS_SNAP 4096
#define NAME_TRIES 8
#define NAME_RETRY 0.15

/* One connection. */
@interface WGFlow : NSObject {
@public
  WGTuple t;  /* as seen from here */
  BOOL out;
  WGProc *proc; /* nil: not named yet */
  NSString *host;
  int64_t rx, tx; /* not yet counted */
  BOOL counted;   /* its start counted */
  BOOL ended;     /* FIN or RST seen */
  int tries;      /* times its program was looked for in vain */
  int64_t last;   /* monotonic time of its last packet */
}
@end
@implementation WGFlow
@end

/* One interface: two captures, all packets' headers and DNS answers. */
@interface WGCapture : NSObject <RunLoopEvents> {
@public
  NSString *name;
  pcap_t *pkts, *dns;
  int dltPkts, dltDns;
  BOOL seen; /* still there at the last look */
}
- (void)stop;
@end

static NSMutableDictionary *captures; /* name -> WGCapture */
static NSMutableDictionary *flows;    /* key -> WGFlow */
static NSMutableSet *locals;          /* this computer's addresses, as strings */
static NSMutableArray *pending;       /* keys of flows to name */
static NSTimer *nameTimer, *pollTimer, *lookTimer;
static double cpuPercent;
static int64_t memoryBytes;

/* The same key either way: the two ends in a fixed order. */
static NSString *FlowKey(const WGTuple *t)
{
  NSString *l = WGAddrString(t->family, t->local), *r = WGAddrString(t->family, t->remote);
  NSComparisonResult c = [l compare:r];
  if (c == NSOrderedAscending || (c == NSOrderedSame && t->lport <= t->rport))
    return [NSString stringWithFormat:@"%u|%@|%u|%@|%u", t->proto, l, t->lport, r, t->rport];
  return [NSString stringWithFormat:@"%u|%@|%u|%@|%u", t->proto, r, t->rport, l, t->lport];
}

static void RefreshLocals(void)
{
  [locals removeAllObjects];
  struct ifaddrs *ifs = NULL;
  if (getifaddrs(&ifs) != 0)
    return;
  for (struct ifaddrs *i = ifs; i; i = i->ifa_next) {
    if (!i->ifa_addr)
      continue;
    const int f = i->ifa_addr->sa_family;
    const void *a = f == AF_INET    ? (const void *)&((struct sockaddr_in *)i->ifa_addr)->sin_addr
                    : f == AF_INET6 ? (const void *)&((struct sockaddr_in6 *)i->ifa_addr)->sin6_addr
                                    : NULL;
    if (a)
      [locals addObject:WGAddrString(f, a)];
  }
  freeifaddrs(ifs);
}

static BOOL IsLocal(int family, const uint8_t *a)
{
  return WGAddrIsLoopback(family, a) || [locals containsObject:WGAddrString(family, a)];
}

/* Whether a service waits here on a port: TCP listening, or UDP bound to
 * the port and talking to anyone. */
static BOOL Serving(uint8_t proto, uint16_t port)
{
  const int families[] = { AF_INET, AF_INET6 };
  for (int f = 0; f < 2; f++) {
    NSData *socks = WGSockDump(families[f], proto, proto == IPPROTO_TCP ? 1u << WG_TCP_LISTEN : ~0u);
    const WGSock *s = [socks bytes];
    for (NSUInteger i = 0; i < [socks length] / sizeof(WGSock); i++) {
      if (s[i].t.lport == port && s[i].t.rport == 0)
        return YES;
    }
  }
  return NO;
}

/* The program of a connection: the process holding its socket. NO while
 * there is none yet: a connection from outside has no socket of its own
 * until the handshake is done, and none held by a process until the
 * service accepts it. last: settle for unknown. */
static BOOL NameFlow(WGFlow *f, BOOL last)
{
  uint32_t sid = 0;
  uid_t uid = 0;
  const BOOL found = WGSockLookup(&f->t, &sid, &uid);
  WGProc *p = found ? [WGProc forSocket:sid] : nil;
  if (!p && !last)
    return NO;
  if (!p)
    p = [WGProc unknownWithUID:sid ? (int64_t)uid : -1];
  f->proc = p;
  if (!f->host && f->out)
    f->host = WGDNSName(f->t.family, f->t.remote);
  /* This computer talking to itself is not in the log. */
  if (!WGAddrIsLoopback(f->t.family, f->t.remote))
    WGStoreAdd(p, f->out ? @"out" : @"in", &f->t, f->host);
  return YES;
}

@interface WGFlowTimers : NSObject
@end
@implementation WGFlowTimers

+ (void)name:(NSTimer *)timer
{
  nameTimer = nil;
  WGFilesRefresh(NO);
  NSMutableArray *again = [NSMutableArray array];
  for (NSString *k in pending) {
    WGFlow *f = flows[k];
    if (!f || f->proc)
      continue;
    if (!NameFlow(f, f->tries >= NAME_TRIES)) {
      f->tries++;
      [again addObject:k];
    }
  }
  pending = again;
  if ([pending count])
    nameTimer = [NSTimer scheduledTimerWithTimeInterval:NAME_RETRY target:self selector:@selector(name:)
                                               userInfo:nil repeats:NO];
}

/* whitegated's own CPU time (seconds) and memory (resident, bytes). */
static void SelfUsage(double *cpu, int64_t *mem)
{
  struct rusage ru;
  *cpu = 0;
  *mem = 0;
  if (getrusage(RUSAGE_SELF, &ru) == 0)
    *cpu = ru.ru_utime.tv_sec + ru.ru_stime.tv_sec + (ru.ru_utime.tv_usec + ru.ru_stime.tv_usec) / 1e6;
  int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid() };
  struct kinfo_proc kp;
  size_t len = sizeof(kp);
  if (sysctl(mib, 4, &kp, &len, NULL, 0) == 0)
    *mem = (int64_t)kp.ki_rssize * getpagesize();
}

static void Count(WGFlow *f)
{
  if (!f->proc)
    NameFlow(f, YES);
  if (f->rx == 0 && f->tx == 0 && f->counted)
    return;
  NSString *ip = WGAddrString(f->t.family, f->t.remote);
  NSString *place = IsLocal(f->t.family, f->t.remote)       ? @"local"
                    : WGAddrIsLAN(f->t.family, f->t.remote) ? @"lan"
                                                            : @"internet";
  NSMutableDictionary *g = [NSMutableDictionary dictionary];
  g[@"proto"] = WGProtoName(f->t.proto);
  g[@"dir"] = f->out ? @"out" : @"in";
  g[@"remote"] = [f->host length] ? f->host : ip;
  g[@"port"] = @(f->out ? f->t.rport : f->t.lport);
  g[@"ip"] = ip;
  if (f->host) {
    g[@"host"] = f->host;
    g[@"host_from"] = @"dns";
  }
  g[@"place"] = place;
  WGTrafficAdd(WGNow(), f->proc, g, f->rx, f->tx, !f->counted);
  f->counted = YES;
  f->rx = f->tx = 0;
}

+ (void)poll:(NSTimer *)timer
{
  static int polls;
  const int64_t now = WGMonotonic();
  for (NSString *k in [flows allKeys]) {
    WGFlow *f = flows[k];
    Count(f);
    if (f->ended || now - f->last > (int64_t)IDLE_SECS * 1000000)
      [flows removeObjectForKey:k];
  }
  /* Every minute: whitegated's own load, and the minutes to the file. */
  if (++polls % (60 / POLL_SECS) == 0) {
    static double lastCpu = -1;
    static int64_t lastAt;
    double cpu;
    int64_t mem;
    SelfUsage(&cpu, &mem);
    if (lastCpu >= 0 && now > lastAt) {
      cpuPercent = (cpu - lastCpu) * 100.0 * 1000000 / (double)(now - lastAt);
      memoryBytes = mem;
      WGTrafficUsage(WGNow(), cpuPercent, mem, (int64_t)[flows count]);
    }
    lastCpu = cpu;
    lastAt = now;
    if (!WGTrafficFlush())
      NSLog(@"cannot save the traffic (kept for the next time)");
  }
}

@end

/* One TCP or UDP packet: counted to its connection. */
static void Packet(const uint8_t *ip, int caplen, int wirelen)
{
  if ([WGMode() isEqual:@"off"])
    return;
  WGTuple t;
  memset(&t, 0, sizeof(t));
  const uint8_t *l4, *src, *dst;
  int l4len;
  if (!WGParsePacket(ip, caplen, &t, &l4, &l4len, &src, &dst))
    return;
  const BOOL fromHere = IsLocal(t.family, src);
  if (!fromHere && !IsLocal(t.family, dst))
    return; /* passing through */
  WGTupleFill(&t, src, dst, l4, fromHere);
  /* What the program carried: the IP packet's length less the headers. */
  int iplen, head;
  if (t.family == AF_INET) {
    iplen = (ip[2] << 8) | ip[3];
    head = (ip[0] & 15) * 4;
  } else {
    iplen = ((ip[4] << 8) | ip[5]) + 40;
    head = 40;
  }
  if (iplen <= 0)
    iplen = wirelen;
  head += t.proto == IPPROTO_TCP ? (l4len >= 13 ? (l4[12] >> 4) * 4 : 20) : 8;
  const int64_t carried = iplen > head ? iplen - head : 0;
  NSString *key = FlowKey(&t);
  WGFlow *f = flows[key];
  if (!f) {
    f = [WGFlow new];
    f->t = t;
    f->out = fromHere;
    if (t.proto == IPPROTO_TCP && l4len >= 14) {
      const uint8_t flags = l4[13];
      if ((flags & 0x12) == 0x12)
        f->out = !fromHere; /* a SYN-ACK: the other end began */
      else if (!(flags & 0x02) && fromHere && Serving(IPPROTO_TCP, t.lport))
        f->out = NO; /* half-way: an answer from a service here */
    }
    /* UDP: whoever sent first began it. A service's port says nothing:
     * ntpd asks the time from port 123, where it also answers. */
    flows[key] = f;
    /* At once if its socket is there: a DNS question's is gone as soon as
     * the answer came. Else again in a moment. */
    if (!NameFlow(f, NO)) {
      [pending addObject:key];
      if (!nameTimer)
        nameTimer = [NSTimer scheduledTimerWithTimeInterval:NAME_RETRY target:[WGFlowTimers class]
                                                   selector:@selector(name:) userInfo:nil repeats:NO];
    }
  }
  if (fromHere)
    f->tx += carried;
  else
    f->rx += carried;
  f->last = WGMonotonic();
  if (t.proto == IPPROTO_TCP && l4len >= 14 && (l4[13] & 0x05))
    f->ended = YES; /* FIN or RST: counted at the next poll, then dropped */
}

static int LinkHeader(int dlt, const uint8_t *p, int caplen)
{
  switch (dlt) {
  case DLT_EN10MB: {
    if (caplen < 14)
      return -1;
    int off = 12;
    uint16_t type = (uint16_t)((p[off] << 8) | p[off + 1]);
    while ((type == 0x8100 || type == 0x88a8) && caplen >= off + 6) {
      off += 4;
      type = (uint16_t)((p[off] << 8) | p[off + 1]);
    }
    return (type == 0x0800 || type == 0x86dd) ? off + 2 : -1;
  }
  case DLT_NULL:
  case DLT_LOOP:
    return caplen >= 4 ? 4 : -1;
  case DLT_RAW:
    return 0;
  default:
    return -1;
  }
}

static void OnPacket(u_char *user, const struct pcap_pkthdr *h, const u_char *bytes)
{
  const int off = LinkHeader((int)(intptr_t)user, bytes, (int)h->caplen);
  if (off >= 0)
    Packet(bytes + off, (int)h->caplen - off, (int)h->len - off);
}

static void OnDNSPacket(u_char *user, const struct pcap_pkthdr *h, const u_char *bytes)
{
  const int off = LinkHeader((int)(intptr_t)user, bytes, (int)h->caplen);
  if (off < 0)
    return;
  WGTuple t;
  memset(&t, 0, sizeof(t));
  const uint8_t *l4, *src, *dst;
  int l4len;
  if (!WGParsePacket(bytes + off, (int)h->caplen - off, &t, &l4, &l4len, &src, &dst))
    return;
  if (t.proto == IPPROTO_UDP && l4len > 8) {
    WGDNSFeed(l4 + 8, (size_t)(l4len - 8));
  } else if (t.proto == IPPROTO_TCP && l4len > 20) {
    const int hl = (l4[12] >> 4) * 4;
    if (l4len > hl + 2)
      WGDNSFeed(l4 + hl + 2, (size_t)(l4len - hl - 2));
  }
}

static pcap_t *OpenCapture(NSString *ifname, int snap, const char *filter, int *dlt)
{
  char err[PCAP_ERRBUF_SIZE];
  pcap_t *p = pcap_create([ifname UTF8String], err);
  if (!p) {
    NSLog(@"%@: %s", ifname, err);
    return NULL;
  }
  pcap_set_snaplen(p, snap);
  pcap_set_promisc(p, 0);
  pcap_set_immediate_mode(p, 1);
  pcap_set_buffer_size(p, 2 * 1024 * 1024);
  if (pcap_activate(p) < 0) {
    NSLog(@"%@: %s", ifname, pcap_geterr(p));
    pcap_close(p);
    return NULL;
  }
  struct bpf_program prog;
  if (pcap_compile(p, &prog, filter, 1, PCAP_NETMASK_UNKNOWN) != 0 || pcap_setfilter(p, &prog) != 0) {
    NSLog(@"%@: filter: %s", ifname, pcap_geterr(p));
    pcap_close(p);
    return NULL;
  }
  pcap_freecode(&prog);
  pcap_setnonblock(p, 1, err);
  *dlt = pcap_datalink(p);
  return p;
}

@implementation WGCapture

- (void)watch:(pcap_t *)p
{
  const int fd = pcap_get_selectable_fd(p);
  if (fd >= 0)
    [[NSRunLoop currentRunLoop] addEvent:(void *)(intptr_t)fd type:ET_RDESC watcher:self
                                 forMode:NSDefaultRunLoopMode];
}

- (void)unwatch:(pcap_t *)p
{
  const int fd = pcap_get_selectable_fd(p);
  if (fd >= 0)
    [[NSRunLoop currentRunLoop] removeEvent:(void *)(intptr_t)fd type:ET_RDESC forMode:NSDefaultRunLoopMode
                                        all:YES];
}

- (void)receivedEvent:(void *)data type:(RunLoopEventType)type extra:(void *)extra forMode:(NSString *)mode
{
  const BOOL isDNS = dns && (int)(intptr_t)data == pcap_get_selectable_fd(dns);
  /* The DNS answers first: a name must be known before the connection it
   * led to is named. */
  if (dns)
    pcap_dispatch(dns, -1, OnDNSPacket, (u_char *)(intptr_t)dltDns);
  if (!isDNS && pkts && pcap_dispatch(pkts, -1, OnPacket, (u_char *)(intptr_t)dltPkts) < 0)
    NSLog(@"%@: %s", name, pcap_geterr(pkts));
}

- (void)stop
{
  if (pkts) {
    [self unwatch:pkts];
    pcap_close(pkts);
    pkts = NULL;
  }
  if (dns) {
    [self unwatch:dns];
    pcap_close(dns);
    dns = NULL;
  }
}

@end

@interface WGFlowTimers (Interfaces)
+ (void)look:(NSTimer *)timer;
@end

@implementation WGFlowTimers (Interfaces)

/* The interfaces that are up: new ones are opened, gone ones closed. */
+ (void)look:(NSTimer *)timer
{
  RefreshLocals();
  for (WGCapture *c in [captures objectEnumerator])
    c->seen = NO;
  struct ifaddrs *ifs = NULL;
  if (getifaddrs(&ifs) == 0) {
    for (struct ifaddrs *a = ifs; a; a = a->ifa_next) {
      if (!(a->ifa_flags & IFF_UP) || !a->ifa_addr ||
          (a->ifa_addr->sa_family != AF_INET && a->ifa_addr->sa_family != AF_INET6))
        continue;
      NSString *ifname = [NSString stringWithUTF8String:a->ifa_name];
      WGCapture *c = captures[ifname];
      if (c) {
        c->seen = YES;
        continue;
      }
      c = [WGCapture new];
      c->name = ifname;
      c->seen = YES;
      c->pkts = OpenCapture(ifname, HEAD_SNAP, "tcp or udp", &c->dltPkts);
      c->dns = OpenCapture(ifname, DNS_SNAP, "(udp or tcp) and src port 53", &c->dltDns);
      if (c->pkts)
        [c watch:c->pkts];
      if (c->dns)
        [c watch:c->dns];
      captures[ifname] = c;
      NSLog(@"watching %@", ifname);
    }
    freeifaddrs(ifs);
  }
  for (NSString *k in [captures allKeys]) {
    WGCapture *c = captures[k];
    if (!c->seen) {
      [c stop];
      [captures removeObjectForKey:k];
    }
  }
}

@end

BOOL WGFlowsStart(void)
{
  captures = [NSMutableDictionary dictionary];
  flows = [NSMutableDictionary dictionary];
  locals = [NSMutableSet set];
  pending = [NSMutableArray array];
  double cpu;
  SelfUsage(&cpu, &memoryBytes);
  [WGFlowTimers look:nil];
  if ([captures count] == 0) {
    NSLog(@"no interface could be watched");
    return NO;
  }
  lookTimer = [NSTimer scheduledTimerWithTimeInterval:30 target:[WGFlowTimers class] selector:@selector(look:)
                                             userInfo:nil repeats:YES];
  pollTimer = [NSTimer scheduledTimerWithTimeInterval:POLL_SECS target:[WGFlowTimers class]
                                             selector:@selector(poll:) userInfo:nil repeats:YES];
  return YES;
}

void WGFlowsStop(void)
{
  if (!flows)
    return;
  [WGFlowTimers poll:nil];
  WGTrafficFlush();
  for (WGCapture *c in [captures objectEnumerator])
    [c stop];
  [captures removeAllObjects];
}

NSDictionary *WGFlowsUsage(void)
{
  return @{ @"cpu" : @(cpuPercent), @"memory" : @(memoryBytes), @"flows" : @([flows count]) };
}
