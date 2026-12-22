#import "Words.h"

#include <pwd.h>

NSColor *RxColor(void)
{
  return [NSColor colorWithCalibratedRed:0x2a / 255.0 green:0x7a / 255.0 blue:0xf0 / 255.0 alpha:1];
}

NSColor *TxColor(void)
{
  return [NSColor colorWithCalibratedRed:0xf5 / 255.0 green:0x92 / 255.0 blue:0x2a / 255.0 alpha:1];
}

static NSString *Str(id v)
{
  return [v isKindOfClass:[NSString class]] ? v : nil;
}

/* The most sent and received first. */
static NSInteger MostFirst(id a, id b, void *ctx)
{
  long long x = [Words total:a], y = [Words total:b];
  return x > y ? NSOrderedAscending : x < y ? NSOrderedDescending : NSOrderedSame;
}

@implementation Words

+ (long long)num:(id)v
{
  return [v respondsToSelector:@selector(longLongValue)] ? [v longLongValue] : 0;
}

+ (long long)total:(NSDictionary *)o
{
  return [self num:o[@"rx"]] + [self num:o[@"tx"]];
}

+ (NSString *)name:(NSDictionary *)o
{
  NSString *ja = Str(o[@"name_ja"]);
  if (Japanese() && [ja length])
    return ja;
  NSString *n = Str(o[@"name"]);
  if ([n isEqual:@"(unknown)"])
    return _(@"(unknown program)");
  if ([n isEqual:@"(system)"])
    return _(@"(the system)");
  if ([n isEqual:@"(closed)"]) /* someone tried a port nothing listens on (WhiteGate's words) */
    return _(@"Closed port");
  if ([n isEqual:@"DNS lookups"])
    return _(@"Name lookups (DNS)");
  return [n length] ? n : (Str(o[@"app"]) ?: @"?");
}

+ (NSString *)place:(NSString *)where
{
  if ([where isEqual:@"local"])
    return _(@"This computer");
  if ([where isEqual:@"lan"])
    return _(@"Local network");
  if ([where isEqual:@"unknown"])
    return _(@"Not told");
  return _(@"Internet");
}

+ (NSString *)peer:(NSDictionary *)o
{
  NSString *r = Str(o[@"remote"]);
  return [r length] ? r : _(@"(not told)");
}

+ (NSString *)portUse:(long long)port proto:(NSString *)proto
{
  switch (port) {
  case 443: return [proto isEqual:@"tcp"] ? _(@"Web (encrypted)") : _(@"Web (QUIC)");
  case 80: return @"Web";
  case 53: return _(@"Name lookup");
  case 853: return _(@"Encrypted DNS");
  case 123: return _(@"Clock");
  case 22: return @"SSH";
  case 25: case 465: case 587: case 993: case 995: case 143: case 110: return _(@"Mail");
  case 5353: case 1900: case 3702: return _(@"Finding devices");
  case 445: case 139: case 2049: return _(@"File sharing");
  case 5900: case 3389: return _(@"Screen sharing");
  case 631: return _(@"Printing");
  default: return nil;
  }
}

+ (NSString *)bytes:(long long)n
{
  if (n < 1000)
    return [NSString stringWithFormat:@"%lld B", n];
  double v = n;
  NSArray *units = @[ @"KB", @"MB", @"GB", @"TB" ];
  for (NSUInteger i = 0; i < 4; i++) {
    v /= 1000;
    if (v < 999.5 || i == 3)
      return [NSString stringWithFormat:(v < 9.95 ? @"%.1f %@" : @"%.0f %@"), v, units[i]];
  }
  return [NSString stringWithFormat:@"%lld B", n];
}

+ (NSString *)percent:(long long)part of:(long long)whole
{
  if (whole <= 0)
    return @"";
  long long p = part * 100 / whole;
  return p == 0 && part > 0 ? @"<1%" : [NSString stringWithFormat:@"%lld%%", p];
}

+ (NSArray *)merged:(NSArray *)parts byApp:(BOOL)byApp
{
  NSMutableArray *out = [NSMutableArray array];
  NSMutableDictionary *at = [NSMutableDictionary dictionary];
  for (NSDictionary *p in parts) {
    NSString *key = byApp ? [NSString stringWithFormat:@"%@|%@", p[@"app"], p[@"uid"] ?: @"-1"] : [self peer:p];
    NSNumber *i = at[key];
    if (i) {
      NSMutableDictionary *m = [out[[i unsignedIntegerValue]] mutableCopy];
      m[@"rx"] = @([self num:m[@"rx"]] + [self num:p[@"rx"]]);
      m[@"tx"] = @([self num:m[@"tx"]] + [self num:p[@"tx"]]);
      out[[i unsignedIntegerValue]] = m;
    } else {
      at[key] = @([out count]);
      [out addObject:p];
    }
  }
  return [out sortedArrayUsingFunction:MostFirst context:NULL];
}

/* Where the other end is, drawn: a globe, a house, a screen, a question mark. */
+ (NSImage *)placeIcon:(NSString *)where
{
  static NSMutableDictionary *cache;
  if (!cache)
    cache = [NSMutableDictionary dictionary];
  NSString *k = where ?: @"internet";
  if (cache[k])
    return cache[k];
  NSImage *img = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
  [img lockFocus];
  [[NSColor colorWithCalibratedWhite:0.25 alpha:1] set];
  NSBezierPath *p = [NSBezierPath bezierPath];
  [p setLineWidth:1.2];
  /* GNUstep draws with y going up. */
  if ([k isEqual:@"local"]) {
    [p appendBezierPathWithRect:NSMakeRect(2, 5, 12, 8.5)];
    [p moveToPoint:NSMakePoint(8, 5)];
    [p lineToPoint:NSMakePoint(8, 2.5)];
    [p moveToPoint:NSMakePoint(5, 2.5)];
    [p lineToPoint:NSMakePoint(11, 2.5)];
  } else if ([k isEqual:@"lan"]) {
    [p moveToPoint:NSMakePoint(1.5, 8)];
    [p lineToPoint:NSMakePoint(8, 13.5)];
    [p lineToPoint:NSMakePoint(14.5, 8)];
    [p appendBezierPathWithRect:NSMakeRect(3.5, 2, 9, 6.5)];
    [p appendBezierPathWithRect:NSMakeRect(7, 2, 2, 4)];
  } else if ([k isEqual:@"unknown"]) {
    [p appendBezierPathWithOvalInRect:NSMakeRect(1.5, 1.5, 13, 13)];
    NSDictionary *a = @{ NSFontAttributeName : [NSFont boldSystemFontOfSize:10] };
    [@"?" drawAtPoint:NSMakePoint(5.2, 2) withAttributes:a];
  } else {
    [p appendBezierPathWithOvalInRect:NSMakeRect(1.5, 1.5, 13, 13)];
    [p appendBezierPathWithOvalInRect:NSMakeRect(5, 1.5, 6, 13)];
    [p moveToPoint:NSMakePoint(1.5, 8)];
    [p lineToPoint:NSMakePoint(14.5, 8)];
  }
  [p stroke];
  [img unlockFocus];
  cache[k] = img;
  return img;
}

/* The program's icon: its bundle's, or its desktop file's Icon= (a path, or
 * a name looked for in the usual places), else none. */
+ (NSImage *)programIcon:(NSDictionary *)o
{
  return [self programIcon:o size:16];
}

+ (NSImage *)programIcon:(NSDictionary *)o size:(CGFloat)size
{
  static NSMutableDictionary *cache;
  if (!cache)
    cache = [NSMutableDictionary dictionary];
  NSString *icon = Str(o[@"icon"]);
  if (![icon length])
    return nil;
  NSString *key = [NSString stringWithFormat:@"%@@%g", icon, size];
  id hit = cache[key];
  if (hit)
    return hit == [NSNull null] ? nil : hit;
  NSMutableArray *paths = [NSMutableArray array];
  if ([icon hasPrefix:@"/"]) {
    [paths addObject:icon];
  } else {
    for (NSString *size in @[ @"16x16", @"22x22", @"24x24", @"32x32", @"48x48", @"64x64", @"128x128" ])
      for (NSString *ext in @[ @"png", @"xpm" ])
        [paths addObject:[NSString stringWithFormat:@"/usr/share/icons/hicolor/%@/apps/%@.%@", size, icon, ext]];
    [paths addObject:[NSString stringWithFormat:@"/usr/share/pixmaps/%@.png", icon]];
    [paths addObject:[NSString stringWithFormat:@"/usr/share/pixmaps/%@.xpm", icon]];
  }
  NSImage *img = nil;
  for (NSString *path in paths) {
    if ([[NSFileManager defaultManager] fileExistsAtPath:path] && (img = [[NSImage alloc] initWithContentsOfFile:path]))
      break;
  }
  if (img) {
    [img setScalesWhenResized:YES];
    [img setSize:NSMakeSize(size, size)];
  }
  cache[key] = img ?: (id)[NSNull null];
  return img;
}

+ (NSString *)placeOf:(NSDictionary *)o
{
  NSString *ip = Str(o[@"ip"]);
  if ([ip hasPrefix:@"127."] || [ip isEqual:@"::1"])
    return @"local";
  return [o[@"lan"] boolValue] ? @"lan" : @"internet";
}

+ (NSString *)other:(NSDictionary *)o
{
  NSString *h = Str(o[@"host"]);
  return [h length] ? h : (Str(o[@"ip"]) ?: @"?");
}

+ (NSString *)port:(long long)port proto:(NSString *)proto
{
  NSString *use = [self portUse:port proto:proto];
  NSString *p = [NSString stringWithFormat:@"%lld/%@", port, proto ?: @"?"];
  return use ? [NSString stringWithFormat:@"%@ %@", p, use] : p;
}

+ (NSString *)when:(long long)secs
{
  if (secs <= 0)
    return @"";
  NSDate *d = [NSDate dateWithTimeIntervalSince1970:secs];
  NSCalendarDate *c = [d dateWithCalendarFormat:nil timeZone:nil];
  NSCalendarDate *now = [NSCalendarDate calendarDate];
  NSString *hm = [c descriptionWithCalendarFormat:@"%H:%M"];
  long day = [c dayOfCommonEra], today = [now dayOfCommonEra];
  if (day == today)
    return [NSString stringWithFormat:@"%@ %@", _(@"Today"), hm];
  if (day == today - 1)
    return [NSString stringWithFormat:@"%@ %@", _(@"Yesterday"), hm];
  return [c descriptionWithCalendarFormat:@"%m/%d %H:%M"];
}

+ (NSString *)runsAs:(id)uid
{
  if (![uid respondsToSelector:@selector(intValue)])
    return _(@"not known");
  int u = [uid intValue];
  if (u < 1000)
    return [NSString stringWithFormat:@"%@ (uid %d)", _(@"the system"), u];
  return _(@"a person who logged in");
}

+ (NSString *)users:(NSArray *)uids
{
  NSMutableArray *names = [NSMutableArray array];
  for (id u in uids) {
    if (![u respondsToSelector:@selector(intValue)])
      continue;
    struct passwd *pw = getpwuid((uid_t)[u intValue]);
    [names addObject:pw ? [NSString stringWithUTF8String:pw->pw_name] : [NSString stringWithFormat:@"uid %d", [u intValue]]];
  }
  return [names componentsJoinedByString:_(@", ")];
}

+ (NSString *)runsAsOf:(NSDictionary *)p
{
  NSArray *uids = [p[@"uids"] isKindOfClass:[NSArray class]] ? p[@"uids"] : nil;
  if ([uids count] > 1)
    return [self users:uids];
  return [self runsAs:p[@"uid"] ?: [uids firstObject]];
}

+ (NSString *)reach:(NSString *)local
{
  if ([local hasPrefix:@"127."] || [local isEqual:@"::1"])
    return _(@"only this computer");
  if (![local length] || [local isEqual:@"0.0.0.0"] || [local isEqual:@"::"] || [local isEqual:@"*"])
    return _(@"every network (all of this computer's addresses)");
  return _(@"the network of that address");
}

@end
