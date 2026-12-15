/* The state folder (/Local/Library/WhiteGate/State: /Local is shared by
 * every boot environment, so the records stay through an update of
 * NextBSD). Files are property lists: log.plist, notes.plist,
 * inbound.plist, settings.plist, and traffic.sqlite.
 *
 * The versions before (whitegate 0.3, glib) kept JSON (log.json, ...).
 * The first time a file is wanted it is read from there and written as a
 * property list; the JSON stays, so that version can still read it. */
#import "WG.h"

#include <sys/stat.h>

static NSString *dir;
static NSString *mode;

NSString *WGStateDir(void)
{
  return dir;
}

static NSString *PathOf(NSString *name, NSString *ext)
{
  return [dir stringByAppendingPathComponent:[name stringByAppendingPathExtension:ext]];
}

/* JSON's null has no place in a property list: left out. */
static id WithoutNull(id o)
{
  if ([o isKindOfClass:[NSDictionary class]]) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (id k in o) {
      id v = WithoutNull([o objectForKey:k]);
      if (v)
        d[k] = v;
    }
    return d;
  }
  if ([o isKindOfClass:[NSArray class]]) {
    NSMutableArray *a = [NSMutableArray array];
    for (id v in o) {
      id w = WithoutNull(v);
      if (w)
        [a addObject:w];
    }
    return a;
  }
  return o == [NSNull null] ? nil : o;
}

id WGStateLoad(NSString *name)
{
  NSData *data = [NSData dataWithContentsOfFile:PathOf(name, @"plist")];
  if (data) {
    id o = [NSPropertyListSerialization propertyListFromData:data
                                            mutabilityOption:NSPropertyListMutableContainersAndLeaves
                                                      format:NULL
                                            errorDescription:NULL];
    if (o)
      return o;
    NSLog(@"%@.plist cannot be read", name);
  }
  data = [NSData dataWithContentsOfFile:PathOf(name, @"json")];
  if (!data)
    return nil;
  id o = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:NULL];
  o = WithoutNull(o);
  if (o) {
    NSLog(@"%@.json of the version before: kept as %@.plist from now on", name, name);
    WGStateSave(name, o);
  }
  return o;
}

BOOL WGStateSave(NSString *name, id plist)
{
  NSString *why = nil;
  NSData *data = [NSPropertyListSerialization dataFromPropertyList:plist
                                                            format:NSPropertyListXMLFormat_v1_0
                                                  errorDescription:&why];
  NSString *path = PathOf(name, @"plist");
  if (!data || ![data writeToFile:path atomically:YES]) {
    NSLog(@"could not save %@: %@", path, why ?: @"cannot write");
    return NO;
  }
  chmod([path fileSystemRepresentation], 0600);
  return YES;
}

void WGStateInit(NSString *d)
{
  dir = [d copy];
  [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
  chmod([dir fileSystemRepresentation], 0700);
  NSDictionary *settings = WGStateLoad(@"settings");
  if (!settings) {
    /* The versions before kept the mode in rules.json. */
    NSData *rules = [NSData dataWithContentsOfFile:PathOf(@"rules", @"json")];
    NSDictionary *o = rules ? [NSJSONSerialization JSONObjectWithData:rules options:0 error:NULL] : nil;
    settings = [o isKindOfClass:[NSDictionary class]] ? @{ @"mode" : o[@"mode"] ?: @"log" } : @{};
  }
  /* Only recording here: a mode that stops connections (from Linux) is not kept. */
  mode = [settings[@"mode"] isEqual:@"off"] ? @"off" : @"log";
}

NSString *WGMode(void)
{
  return mode;
}

void WGSetMode(NSString *m)
{
  mode = [m isEqual:@"off"] ? @"off" : @"log";
  WGStateSave(@"settings", @{ @"mode" : mode });
}
