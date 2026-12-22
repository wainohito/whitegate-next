/* Addresses, packets and clocks. */
#import "WG.h"

#include <arpa/inet.h>
#include <netinet/in.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>

NSString *WGAddrString(int family, const uint8_t *addr)
{
  char buf[INET6_ADDRSTRLEN];
  if (!inet_ntop(family, addr, buf, sizeof(buf)))
    return @"?";
  return [NSString stringWithUTF8String:buf];
}

BOOL WGAddrIsLoopback(int family, const uint8_t *a)
{
  if (family == AF_INET)
    return a[0] == 127;
  static const uint8_t one[16] = { [15] = 1 };
  if (memcmp(a, one, 16) == 0)
    return YES;
  /* ::ffff:127.x.x.x */
  static const uint8_t mapped[12] = { [10] = 0xff, [11] = 0xff };
  return memcmp(a, mapped, 12) == 0 && a[12] == 127;
}

BOOL WGAddrIsAny(int family, const uint8_t *a)
{
  static const uint8_t zero[16];
  return memcmp(a, zero, family == AF_INET ? 4 : 16) == 0;
}

/* Private, link-local and multicast addresses: the local network. */
BOOL WGAddrIsLAN(int family, const uint8_t *a)
{
  if (family == AF_INET)
    return a[0] == 10 || (a[0] == 172 && (a[1] & 0xf0) == 16) || (a[0] == 192 && a[1] == 168) ||
           (a[0] == 169 && a[1] == 254) || (a[0] >= 224 && a[0] <= 239) || (a[0] == 100 && (a[1] & 0xc0) == 64) ||
           a[0] == 127 || (a[0] == 255 && a[1] == 255 && a[2] == 255 && a[3] == 255);
  return (a[0] & 0xfe) == 0xfc ||                /* fc00::/7 */
         (a[0] == 0xfe && (a[1] & 0xc0) == 0x80) || /* fe80::/10 */
         a[0] == 0xff || WGAddrIsLoopback(family, a);
}

NSString *WGProtoName(uint8_t proto)
{
  return proto == IPPROTO_TCP ? @"tcp" : proto == IPPROTO_UDP ? @"udp" : @"?";
}

BOOL WGParsePacket(const uint8_t *p, int len, WGTuple *t, const uint8_t **l4, int *l4len, const uint8_t **src,
                   const uint8_t **dst)
{
  if (len < 20)
    return NO;
  int off;
  if ((p[0] >> 4) == 4) {
    t->family = AF_INET;
    off = (p[0] & 15) * 4;
    t->proto = p[9];
    *src = p + 12;
    *dst = p + 16;
  } else if ((p[0] >> 4) == 6 && len >= 40) {
    t->family = AF_INET6;
    off = 40;
    t->proto = p[6];
    *src = p + 8;
    *dst = p + 24;
  } else {
    return NO;
  }
  if ((t->proto != IPPROTO_TCP && t->proto != IPPROTO_UDP) || len < off + 8)
    return NO;
  *l4 = p + off;
  *l4len = len - off;
  return YES;
}

void WGTupleFill(WGTuple *t, const uint8_t *src, const uint8_t *dst, const uint8_t *l4, BOOL out)
{
  const size_t alen = t->family == AF_INET ? 4 : 16;
  const uint16_t sport = (uint16_t)((l4[0] << 8) | l4[1]), dport = (uint16_t)((l4[2] << 8) | l4[3]);
  memcpy(t->local, out ? src : dst, alen);
  memcpy(t->remote, out ? dst : src, alen);
  t->lport = out ? sport : dport;
  t->rport = out ? dport : sport;
}

void WGClearScope(int family, uint8_t *addr)
{
  if (family == AF_INET6 && addr[0] == 0xfe && (addr[1] & 0xc0) == 0x80)
    addr[2] = addr[3] = 0;
}

int64_t WGNow(void)
{
  return (int64_t)time(NULL);
}

int64_t WGMonotonic(void)
{
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000000 + ts.tv_nsec / 1000;
}
