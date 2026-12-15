/* What the person has had explained about a program ("Ask an AI"), kept so
 * the window can show it next time: notes.plist in the state folder, by
 * the program's record key ("app"):
 *
 *   { APP = { plain = "a plain name" (or absent); about = "..."; source = "Claude"; saved = 1797140000; }; }
 *
 * Kept apart from anything WhiteGate itself says about a program, and
 * always shown as someone's answer (source). */
#import "WG.h"

static NSMutableDictionary *notes;

void WGNotesInit(void)
{
  id o = WGStateLoad(@"notes");
  notes = [o isKindOfClass:[NSDictionary class]] ? [o mutableCopy] : [NSMutableDictionary dictionary];
}

/* The value after "Name:" / "名前：" and the like, or nil. */
static NSString *Value(NSString *line, NSArray *labels)
{
  for (NSString *label in labels) {
    if (![line hasPrefix:label])
      continue;
    NSString *rest = [line substringFromIndex:[label length]];
    if ([rest hasPrefix:@"："] || [rest hasPrefix:@":"])
      rest = [rest substringFromIndex:1];
    else
      continue;
    return [rest stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
  }
  return nil;
}

/* Reads an answer in the form the question asks for:
 *   名前：…  /  Name: …
 *   説明：…  /  About: … (and the lines after it)
 * Anything else is taken whole as the explanation. */
static BOOL Parse(NSString *text, NSString **plain, NSString **about)
{
  NSArray *nameLabels = @[ @"名前", @"Name" ], *aboutLabels = @[ @"説明", @"About" ];
  NSMutableString *a = [NSMutableString string];
  BOOL inAbout = NO;
  *plain = nil;
  for (NSString *raw in [text componentsSeparatedByString:@"\n"]) {
    NSString *line = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *v;
    if ((v = Value(line, nameLabels))) {
      *plain = [v length] ? v : nil;
      inAbout = NO;
    } else if ((v = Value(line, aboutLabels))) {
      [a setString:v];
      inAbout = YES;
    } else if (inAbout && [line length]) {
      if ([a length])
        [a appendString:@" "];
      [a appendString:line];
    }
  }
  if (![a length])
    [a setString:[text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
  *about = a;
  if (![a length]) {
    *plain = nil;
    *about = nil;
    return NO;
  }
  return YES;
}

/* Keeps answer as what source said about app; an empty answer forgets. */
BOOL WGNotesSave(NSString *app, NSString *answer, NSString *source, NSString **error)
{
  if (![app length]) {
    *error = @"no program";
    return NO;
  }
  NSString *plain = nil, *about = nil;
  if (![answer length] || !Parse(answer, &plain, &about)) {
    [notes removeObjectForKey:app];
  } else {
    NSMutableDictionary *n = [NSMutableDictionary dictionary];
    if (plain)
      n[@"plain"] = plain;
    n[@"about"] = about;
    n[@"source"] = [source length] ? source : @"?";
    n[@"saved"] = @(WGNow());
    notes[app] = n;
  }
  if (!WGStateSave(@"notes", notes)) {
    *error = @"the notes could not be saved";
    return NO;
  }
  return YES;
}

NSDictionary *WGNotesAll(void)
{
  return notes;
}
