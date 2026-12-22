/* The sockets of the computer, from the kernel's lists
 * (net.inet.tcp.pcblist, net.inet.udp.pcblist), and which process holds
 * each (kern.file).
 *
 * A socket is the kernel address of its struct socket; each address gets a
 * small number of its own (sid), which the rest of whitegated keeps. */
#import "WG.h"

/* In this order: in_pcb.h shows struct xinpcb only after socketvar.h. */
#include <sys/types.h>
#include <sys/socket.h>
#include <sys/socketvar.h>
#include <sys/file.h>
#include <sys/sysctl.h>
#include <net/route.h>
#include <netinet/in.h>
#include <netinet/in_pcb.h>
#include <netinet/tcp_fsm.h>
#include <netinet/tcp_var.h>
#include <errno.h>
#include <string.h>

static NSMutableDictionary *addrSid; /* kernel address -> sid */
static NSMutableDictionary *sidAddr; /* sid -> kernel address */
static uint32_t nextSid = 1;
static NSMutableDictionary *addrPid; /* kernel address of a socket -> pid */
static int64_t filesRead;            /* when kern.file was last read (monotonic µs) */

void WGSockInit(void)
{
  addrSid = [NSMutableDictionary dictionary];
  sidAddr = [NSMutableDictionary dictionary];
  addrPid = [NSMutableDictionary dictionary];
}

_Static_assert(WG_TCP_LISTEN == TCPS_LISTEN && WG_TCP_SYN_SENT == TCPS_SYN_SENT &&
                 WG_TCP_ESTABLISHED == TCPS_ESTABLISHED,
               "WG_TCP_* are the kernel's states");

static uint32_t SidFor(uint64_t addr)
{
  NSNumber *k = @(addr);
  NSNumber *v = addrSid[k];
  if (v)
    return [v unsignedIntValue];
  /* Forget them all when there are many: closed sockets' numbers. */
  if ([addrSid count] > 65536) {
    [addrSid removeAllObjects];
    [sidAddr removeAllObjects];
  }
  const uint32_t sid = nextSid++;
  if (nextSid == 0)
    nextSid = 1;
  addrSid[k] = @(sid);
  sidAddr[@(sid)] = k;
  return sid;
}

static NSData *ReadSysctl(const char *name)
{
  for (int tries = 0; tries < 5; tries++) {
    size_t n = 0;
    if (sysctlbyname(name, NULL, &n, NULL, 0) != 0)
      return nil;
    n += n / 4 + 4096; /* room for what opens meanwhile */
    NSMutableData *buf = [NSMutableData dataWithLength:n];
    if (sysctlbyname(name, [buf mutableBytes], &n, NULL, 0) == 0) {
      [buf setLength:n];
      return buf;
    }
    if (errno != ENOMEM)
      return nil;
  }
  return nil;
}

static void FillTuple(WGSock *s, const struct xinpcb *xi, uint8_t proto)
{
  const struct in_conninfo *c = &xi->inp_inc;
  s->t.proto = proto;
  s->t.lport = ntohs(c->inc_lport);
  s->t.rport = ntohs(c->inc_fport);
  if (xi->inp_vflag & INP_IPV6) {
    s->t.family = AF_INET6;
    memcpy(s->t.local, &c->inc6_laddr, 16);
    memcpy(s->t.remote, &c->inc6_faddr, 16);
    /* The kernel keeps a link-local address with its interface in it;
     * packets carry it without. */
    WGClearScope(AF_INET6, s->t.local);
    WGClearScope(AF_INET6, s->t.remote);
  } else {
    s->t.family = AF_INET;
    memcpy(s->t.local, &c->inc_laddr, 4);
    memcpy(s->t.remote, &c->inc_faddr, 4);
  }
}

NSData *WGSockDump(int family, uint8_t proto, uint32_t states)
{
  NSMutableData *out = [NSMutableData data];
  NSData *data = ReadSysctl(proto == IPPROTO_TCP ? "net.inet.tcp.pcblist" : "net.inet.udp.pcblist");
  const char *buf = [data bytes];
  const size_t len = [data length];
  if (!data || len < sizeof(struct xinpgen))
    return out;
  size_t off = ((const struct xinpgen *)buf)->xig_len;
  while (off + sizeof(struct xinpgen) <= len) {
    const ksize_t rec = *(const ksize_t *)(buf + off);
    if (rec <= sizeof(struct xinpgen))
      break; /* the closing xinpgen */
    const struct xinpcb *xi;
    int state = TCPS_ESTABLISHED;
    if (proto == IPPROTO_TCP) {
      const struct xtcpcb *xt = (const struct xtcpcb *)(buf + off);
      xi = &xt->xt_inp;
      state = xt->t_state;
    } else {
      xi = (const struct xinpcb *)(buf + off);
    }
    off += rec;
    const int fam = (xi->inp_vflag & INP_IPV6) ? AF_INET6 : AF_INET;
    if (fam != family)
      continue; /* a dual-stack socket bound to :: shows as IPv6 only */
    WGSock s;
    memset(&s, 0, sizeof(s));
    FillTuple(&s, xi, proto);
    s.state = proto == IPPROTO_TCP ? (uint8_t)state : TCPS_CLOSED;
    if (proto == IPPROTO_TCP && !(states & (1u << s.state)))
      continue;
    s.uid = xi->xi_socket.so_uid;
    s.sid = SidFor(xi->xi_socket.xso_so);
    [out appendBytes:&s length:sizeof(s)];
  }
  return out;
}

/* Matching ends: the same addresses and ports, a wildcard local address
 * matching any (a UDP socket bound to *:port answers from the one used). */
static BOOL Same(const WGTuple *want, const WGTuple *have, BOOL exact)
{
  if (want->proto != have->proto || want->lport != have->lport)
    return NO;
  if (exact) {
    const size_t n = want->family == AF_INET ? 4 : 16;
    return want->family == have->family && want->rport == have->rport &&
           memcmp(want->remote, have->remote, n) == 0 &&
           (memcmp(want->local, have->local, n) == 0 || WGAddrIsAny(have->family, have->local));
  }
  /* Unconnected UDP: bound to the port, sending to anyone. */
  return have->rport == 0 && (have->family == want->family || have->family == AF_INET6);
}

BOOL WGSockLookup(const WGTuple *t, uint32_t *sid, uid_t *uid)
{
  const BOOL loose = t->proto == IPPROTO_UDP;
  const int families[] = { t->family, t->family == AF_INET ? AF_INET6 : AF_INET };
  for (int pass = 0; pass < (loose ? 2 : 1); pass++) {
    for (int f = 0; f < 2; f++) {
      NSData *socks = WGSockDump(families[f], t->proto, ~0u);
      const WGSock *s = [socks bytes];
      const NSUInteger n = [socks length] / sizeof(WGSock);
      for (NSUInteger i = 0; i < n; i++) {
        if (Same(t, &s[i].t, pass == 0)) {
          *sid = s[i].sid;
          *uid = s[i].uid;
          return YES;
        }
      }
    }
  }
  return NO;
}

/* kern.file: every open descriptor, with the data it points to (for a
 * socket, its struct socket). Read again at most ten times a second. */
static void ReadFiles(void)
{
  const int64_t now = WGMonotonic();
  if (now - filesRead < 100 * 1000)
    return;
  filesRead = now;
  [addrPid removeAllObjects];
  NSData *data = ReadSysctl("kern.file");
  const char *buf = [data bytes];
  const size_t len = [data length];
  for (size_t off = 0; off + sizeof(struct xfile) <= len;) {
    const struct xfile *xf = (const struct xfile *)(buf + off);
    if (xf->xf_size <= 0)
      break;
    off += xf->xf_size;
    if (xf->xf_type != DTYPE_SOCKET || !xf->xf_data)
      continue;
    /* The first holder: a socket passed down to children (a service's
     * workers) is named after the one that made it. */
    NSNumber *k = @((uint64_t)xf->xf_data);
    if (!addrPid[k])
      addrPid[k] = @(xf->xf_pid);
  }
}

int WGPIDOfSocket(uint32_t sid)
{
  NSNumber *addr = sidAddr[@(sid)];
  if (!addr)
    return 0;
  /* Kernel addresses are used again as soon as a socket closes: a reading
   * older than a moment may name a process long gone. */
  ReadFiles();
  NSNumber *pid = addrPid[addr];
  if (!pid) {
    filesRead = 0; /* opened since the last reading */
    ReadFiles();
    pid = addrPid[addr];
  }
  return [pid intValue];
}

void WGFilesRefresh(BOOL now)
{
  if (now)
    filesRead = 0;
  ReadFiles();
}
