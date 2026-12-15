/* What to call a program. A GNUstep application is named by its bundle
 * (Info-gnustep.plist, and the Japanese name in
 * Japanese.lproj/InfoPlist.strings); other programs by their desktop file.
 * Looked up once per program and kept. */
#import "WG.h"

/* One program's: desktop, name, name_ja, icon, browser. */
static NSMutableDictionary *byExec;  /* program base name -> info */
static NSMutableDictionary *bundles; /* bundle path -> info */

/* The program of a desktop file's Exec line: the first word that is not
 * env or a VAR=value. */
static NSString *ExecProgram(NSString *exec)
{
  for (NSString *word in [exec componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]) {
    NSString *w = [word stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\"'"]];
    if (![w length] || [w isEqual:@"env"] || [w rangeOfString:@"="].location != NSNotFound)
      continue;
    return [w lastPathComponent];
  }
  return nil;
}

/* The [Desktop Entry] group of a desktop file: key -> value. */
static NSDictionary *DesktopEntry(NSString *path)
{
  NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
  if (!text)
    return nil;
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  BOOL in = NO;
  for (NSString *raw in [text componentsSeparatedByString:@"\n"]) {
    NSString *line = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([line hasPrefix:@"["]) {
      in = [line isEqual:@"[Desktop Entry]"];
      continue;
    }
    NSRange eq = [line rangeOfString:@"="];
    if (!in || [line hasPrefix:@"#"] || eq.location == NSNotFound)
      continue;
    NSString *k = [[line substringToIndex:eq.location]
      stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *v = [[line substringFromIndex:eq.location + 1]
      stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!d[k])
      d[k] = v;
  }
  return d;
}

static void IndexDir(NSString *dir)
{
  for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL]) {
    if (![f hasSuffix:@".desktop"])
      continue;
    NSDictionary *e = DesktopEntry([dir stringByAppendingPathComponent:f]);
    NSString *prog = e[@"TryExec"] ? [e[@"TryExec"] lastPathComponent] : ExecProgram(e[@"Exec"]);
    if (![prog length] || byExec[prog])
      continue;
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    info[@"desktop"] = f;
    if (e[@"Name"])
      info[@"name"] = e[@"Name"];
    NSString *ja = e[@"Name[ja]"] ?: e[@"Name[ja_JP]"];
    if (ja && ![ja isEqual:e[@"Name"]])
      info[@"name_ja"] = ja;
    if (e[@"Icon"])
      info[@"icon"] = e[@"Icon"];
    if ([e[@"Categories"] rangeOfString:@"WebBrowser"].location != NSNotFound)
      info[@"browser"] = @YES;
    byExec[prog] = info;
  }
}

void WGAppInfoInit(void)
{
  byExec = [NSMutableDictionary dictionary];
  bundles = [NSMutableDictionary dictionary];
  IndexDir(@"/usr/local/share/applications");
  IndexDir(@"/usr/share/applications");
}

NSString *WGBundleOf(NSString *exe)
{
  NSRange app = exe ? [exe rangeOfString:@".app/"] : NSMakeRange(NSNotFound, 0);
  return app.location != NSNotFound ? [exe substringToIndex:app.location + 4] : nil;
}

/* A property list or strings file, in any of its forms and encodings. */
static NSDictionary *ReadPlist(NSString *path)
{
  NSData *data = [NSData dataWithContentsOfFile:path];
  if (!data)
    return nil;
  id o = [NSPropertyListSerialization propertyListFromData:data
                                          mutabilityOption:NSPropertyListImmutable
                                                    format:NULL
                                          errorDescription:NULL];
  if (![o isKindOfClass:[NSDictionary class]]) {
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!text)
      text = [[NSString alloc] initWithData:data encoding:NSUnicodeStringEncoding];
    o = text ? [text propertyListFromStringsFileFormat] : nil;
  }
  return [o isKindOfClass:[NSDictionary class]] ? o : nil;
}

static NSDictionary *BundleInfo(NSString *bundle)
{
  NSDictionary *d = bundles[bundle];
  if (d)
    return d;
  NSString *res = [bundle stringByAppendingPathComponent:@"Resources"];
  NSDictionary *info = ReadPlist([res stringByAppendingPathComponent:@"Info-gnustep.plist"])
    ?: ReadPlist([res stringByAppendingPathComponent:@"Info.plist"]);
  NSMutableDictionary *out = [NSMutableDictionary dictionary];
  NSString *name = info[@"ApplicationName"] ?: info[@"CFBundleName"]
    ?: [[bundle lastPathComponent] stringByDeletingPathExtension];
  out[@"name"] = name;
  NSDictionary *ja = ReadPlist([res stringByAppendingPathComponent:@"Japanese.lproj/InfoPlist.strings"]);
  NSString *nameJa = ja[@"ApplicationName"] ?: ja[@"CFBundleName"];
  if (nameJa && ![nameJa isEqual:name])
    out[@"name_ja"] = nameJa;
  NSString *icon = info[@"NSIcon"] ?: info[@"ApplicationIcon"];
  if ([icon isKindOfClass:[NSString class]]) {
    NSString *path = [res stringByAppendingPathComponent:icon];
    for (NSString *ext in @[ @"", @".tiff", @".tif", @".png" ]) {
      NSString *try = [path stringByAppendingString:ext];
      BOOL dir = NO;
      if ([[NSFileManager defaultManager] fileExistsAtPath:try isDirectory:&dir] && !dir) {
        out[@"icon"] = try;
        break;
      }
    }
  }
  bundles[bundle] = out;
  return out;
}

void WGAppInfoFill(WGProc *p)
{
  NSString *bundle = WGBundleOf(p.exe);
  NSDictionary *d = bundle ? BundleInfo(bundle) : (byExec[[p.exe lastPathComponent] ?: @""] ?: byExec[p.comm ?: @""]);
  if (d) {
    p.desktop = d[@"desktop"];
    p.name = d[@"name"];
    p.nameJa = d[@"name_ja"];
    p.icon = d[@"icon"];
    p.browser = [d[@"browser"] boolValue];
  }
  if (!p.name)
    p.name = p.exe ? [p.exe lastPathComponent] : (p.comm ?: @"?");
}
