/* What was seen: one record per program, direction, protocol, other end
 * (by name where known) and port, with how often and when. Kept in memory
 * and saved as log.plist in the state folder:
 *
 *   ( { app; kind; name; name_ja?; desktop?; icon?; exe?; uid?; dir; proto;
 *       host?; ip; port; lan; count; first; last; } ... ) */
#import "WG.h"

#include <arpa/inet.h>
#include <sys/socket.h>

static NSMutableDictionary *recs; /* key -> record */
static const NSUInteger MAX_RECS = 5000;

static NSString *KeyOf(NSDictionary *r)
{
  NSString *host = [r[@"host"] length] ? r[@"host"] : (r[@"ip"] ?: @"");
  return [NSString stringWithFormat:@"%@|%@|%@|%@|%@", r[@"app"], r[@"dir"], r[@"proto"], host, r[@"port"]];
}

void WGStoreInit(void)
{
  recs = [NSMutableDictionary dictionary];
  NSArray *saved = WGStateLoad(@"log");
  if (![saved isKindOfClass:[NSArray class]])
    return;
  for (NSDictionary *o in saved) {
    if (![o isKindOfClass:[NSDictionary class]] || ![o[@"app"] isKindOfClass:[NSString class]])
      continue;
    NSMutableDictionary *r = [o mutableCopy];
    if (!r[@"dir"])
      r[@"dir"] = @"out";
    if (!r[@"proto"])
      r[@"proto"] = @"tcp";
    if (!r[@"ip"])
      r[@"ip"] = @"";
    if (!r[@"port"])
      r[@"port"] = @0;
    if ([r[@"host"] length] && [r[@"ip"] length])
      WGDNSRemember(r[@"ip"], r[@"host"]);
    recs[KeyOf(r)] = r;
  }
}

/* The least recently seen, when there are too many. */
static void Trim(void)
{
  if ([recs count] <= MAX_RECS)
    return;
  NSString *oldest = nil;
  int64_t when = INT64_MAX;
  for (NSString *k in recs) {
    const int64_t last = [recs[k][@"last"] longLongValue];
    if (last < when) {
      when = last;
      oldest = k;
    }
  }
  if (oldest)
    [recs removeObjectForKey:oldest];
}

void WGStoreAdd(WGProc *p, NSString *dir, const WGTuple *t, NSString *host)
{
  const BOOL out = [dir isEqual:@"out"];
  NSString *ip = WGAddrString(t->family, t->remote);
  NSMutableDictionary *probe = [NSMutableDictionary dictionary];
  probe[@"app"] = p.appID ?: @"(unknown)";
  probe[@"dir"] = dir;
  probe[@"proto"] = WGProtoName(t->proto);
  if (host)
    probe[@"host"] = host;
  probe[@"ip"] = ip;
  probe[@"port"] = @(out ? t->rport : t->lport);
  NSString *k = KeyOf(probe);
  const int64_t now = WGNow();
  NSMutableDictionary *r = recs[k];
  if (r) {
    r[@"ip"] = ip;
    /* What the program is, as this version names it: a record kept from a
     * version before says what that one thought. */
    NSDictionary *is = [p plist];
    for (NSString *key in @[ @"name", @"name_ja", @"desktop", @"icon", @"exe" ]) {
      if (is[key])
        r[key] = is[key];
    }
    /* An app a person ran stays one when root runs it too (sudo host); a
     * system service by its folder is the system's whoever runs it. */
    const BOOL systemByUser = [is[@"kind"] isEqual:@"system"] && p.uid >= 0 && p.uid < 1000;
    if (is[@"kind"] && !(systemByUser && [r[@"kind"] isEqual:@"app"]))
      r[@"kind"] = is[@"kind"];
  } else {
    r = [p plist];
    [r removeObjectsForKeys:@[ @"pid", @"cmdline", @"browser" ]];
    [r addEntriesFromDictionary:probe];
    r[@"lan"] = @(WGAddrIsLAN(t->family, t->remote));
    r[@"first"] = @(now);
    r[@"count"] = @0;
    recs[k] = r;
    Trim();
  }
  r[@"count"] = @([r[@"count"] longLongValue] + 1);
  r[@"last"] = @(now);
  /* Everyone who ran it to here (uid is the first). */
  if (p.uid >= 0) {
    NSMutableArray *uids = [r[@"uids"] isKindOfClass:[NSArray class]] ? [r[@"uids"] mutableCopy] : [NSMutableArray array];
    if ([r[@"uid"] isKindOfClass:[NSNumber class]] && ![uids containsObject:r[@"uid"]])
      [uids addObject:r[@"uid"]];
    if (![uids containsObject:@(p.uid)])
      [uids addObject:@(p.uid)];
    r[@"uids"] = uids;
  }
}

NSArray *WGStoreList(void)
{
  NSMutableArray *list = [NSMutableArray arrayWithCapacity:[recs count]];
  for (NSDictionary *r in [recs objectEnumerator]) {
    if (![r[@"host"] length] && [r[@"ip"] length]) {
      /* The answer may have come after the connection was noted. */
      uint8_t a[16];
      const int family = [r[@"ip"] rangeOfString:@":"].location != NSNotFound ? AF_INET6 : AF_INET;
      NSString *later = inet_pton(family, [r[@"ip"] UTF8String], a) == 1 ? WGDNSName(family, a) : nil;
      if (later) {
        NSMutableDictionary *named = [r mutableCopy];
        named[@"host"] = later;
        [list addObject:named];
        continue;
      }
    }
    [list addObject:r];
  }
  return list;
}

void WGStoreClear(void)
{
  [recs removeAllObjects];
  WGStoreSave();
}

void WGStoreSave(void)
{
  WGStateSave(@"log", [recs allValues]);
}
