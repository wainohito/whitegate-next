/* Names for addresses, from the DNS answers the computer receives: the
 * name a program asked for (www.example.com), not the CNAME it led to. */
#import "WG.h"

#include <arpa/inet.h>
#include <string.h>
#include <sys/socket.h>

static NSMutableDictionary *names;   /* "4:hex" -> name */
static NSMutableDictionary *expires; /* same key -> NSNumber (monotonic µs; 0: from the record) */
static const int64_t MIN_TTL = 3600LL * 1000000; /* a program may connect much later */

static NSString *Key(int family, const uint8_t *addr)
{
  const size_t n = family == AF_INET ? 4 : 16;
  NSMutableString *s = [NSMutableString stringWithString:family == AF_INET ? @"4:" : @"6:"];
  for (size_t i = 0; i < n; i++)
    [s appendFormat:@"%02x", addr[i]];
  return s;
}

static void Init(void)
{
  if (!names) {
    names = [NSMutableDictionary dictionary];
    expires = [NSMutableDictionary dictionary];
  }
}

/* A name known from before (the saved record): used until a fresh DNS
 * answer says otherwise. A program may still connect to an address it
 * looked up before whitegated started, and the person should see a name. */
void WGDNSRemember(NSString *ip, NSString *name)
{
  Init();
  uint8_t a[16];
  const int family = [ip rangeOfString:@":"].location != NSNotFound ? AF_INET6 : AF_INET;
  if (![name length] || inet_pton(family, [ip UTF8String], a) != 1)
    return;
  NSString *k = Key(family, a);
  if (!names[k]) {
    names[k] = name;
    expires[k] = @0;
  }
}

NSUInteger WGDNSCount(void)
{
  return [names count];
}

/* A name at msg[*pos], with compression; *pos moves past it. */
static BOOL ReadName(const uint8_t *msg, size_t len, size_t *pos, char *out, size_t outlen)
{
  size_t p = *pos, o = 0;
  BOOL jumped = NO;
  int hops = 0;
  while (p < len) {
    const uint8_t c = msg[p];
    if (c == 0) {
      if (!jumped)
        *pos = p + 1;
      if (o == 0 && outlen > 1)
        out[o++] = '.';
      out[o > 1 && out[o - 1] == '.' ? o - 1 : o] = 0;
      return YES;
    }
    if ((c & 0xc0) == 0xc0) {
      if (p + 1 >= len || ++hops > 16)
        return NO;
      if (!jumped)
        *pos = p + 2;
      jumped = YES;
      p = ((size_t)(c & 0x3f) << 8) | msg[p + 1];
      continue;
    }
    if (c > 63 || p + 1 + c > len || o + c + 1 >= outlen)
      return NO;
    memcpy(out + o, msg + p + 1, c);
    o += c;
    out[o++] = '.';
    p += 1 + c;
  }
  return NO;
}

void WGDNSFeed(const uint8_t *msg, size_t len)
{
  Init();
  if (len < 12 || !(msg[2] & 0x80)) /* not a response */
    return;
  const unsigned qd = (msg[4] << 8) | msg[5], an = (msg[6] << 8) | msg[7];
  if (qd != 1 || an == 0)
    return;
  size_t pos = 12;
  char qname[256];
  if (!ReadName(msg, len, &pos, qname, sizeof(qname)) || pos + 4 > len)
    return;
  pos += 4; /* QTYPE, QCLASS */
  NSString *asked = [[NSString stringWithUTF8String:qname] lowercaseString];
  if (!asked)
    return;
  const int64_t now = WGMonotonic();
  for (unsigned i = 0; i < an && pos < len; i++) {
    char rname[256];
    if (!ReadName(msg, len, &pos, rname, sizeof(rname)) || pos + 10 > len)
      return;
    const unsigned type = (msg[pos] << 8) | msg[pos + 1];
    const uint32_t ttl = ((uint32_t)msg[pos + 4] << 24) | ((uint32_t)msg[pos + 5] << 16) |
                         ((uint32_t)msg[pos + 6] << 8) | msg[pos + 7];
    const unsigned rdlen = (msg[pos + 8] << 8) | msg[pos + 9];
    pos += 10;
    if (pos + rdlen > len)
      return;
    if ((type == 1 && rdlen == 4) || (type == 28 && rdlen == 16)) {
      NSString *k = Key(type == 1 ? AF_INET : AF_INET6, msg + pos);
      const int64_t life = MAX((int64_t)ttl * 1000000, MIN_TTL);
      names[k] = asked;
      expires[k] = @(now + life);
    }
    pos += rdlen;
  }
  /* Keep the table from growing without end. */
  if ([names count] > 20000) {
    for (NSString *k in [expires allKeys]) {
      if ([expires[k] longLongValue] < now) {
        [names removeObjectForKey:k];
        [expires removeObjectForKey:k];
      }
    }
  }
}

NSString *WGDNSName(int family, const uint8_t *addr)
{
  /* An expired answer still names the address better than nothing. */
  return names ? names[Key(family, addr)] : nil;
}
