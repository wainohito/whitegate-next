/* How much each program sent and received, and to where, over time: kept in
 * SQLite (traffic.sqlite) for Olaireky and WhiteGate. The same tables and
 * answers as WhiteGate's other versions, so one screen reads them all, and
 * the file of the versions before is read as it is.
 *
 * Bytes are what TCP and UDP carried (Flows.m): the packets less their IP
 * and TCP/UDP headers.
 *
 * Three tables of the same columns, one row per time slot, program (and the
 * user running it), protocol, direction, other end and port:
 *   minutes  60 s slots, kept 2 days
 *   hours    3600 s slots, kept 90 days
 *   days     local days, kept 730 days
 * The other end ("remote") is the name the program asked for where known
 * (DNS), else the address. */
#import "WG.h"

#include <sqlite3.h>
#include <time.h>

#define KEEP_MINUTES (2 * 86400)
#define KEEP_HOURS (90 * 86400)
#define KEEP_DAYS (730 * 86400)

static sqlite3 *db;
static NSMutableDictionary *pending;  /* key -> sum (NSMutableDictionary) */
static NSMutableDictionary *programs; /* "app|uid" -> WGProc (the latest seen) */
static int64_t lastPrune;

static BOOL Exec(NSString *sql)
{
  char *err = NULL;
  if (sqlite3_exec(db, [sql UTF8String], NULL, NULL, &err) != SQLITE_OK) {
    NSLog(@"traffic: %s", err ? err : sqlite3_errmsg(db));
    sqlite3_free(err);
    return NO;
  }
  return YES;
}

static sqlite3_stmt *Prepare(NSString *sql)
{
  sqlite3_stmt *st = NULL;
  if (sqlite3_prepare_v2(db, [sql UTF8String], -1, &st, NULL) != SQLITE_OK) {
    NSLog(@"traffic: %s", sqlite3_errmsg(db));
    return NULL;
  }
  return st;
}

static void BindText(sqlite3_stmt *st, int i, NSString *v)
{
  if ([v isKindOfClass:[NSString class]])
    sqlite3_bind_text(st, i, [v UTF8String], -1, SQLITE_TRANSIENT);
  else
    sqlite3_bind_null(st, i);
}

static NSString *Col(sqlite3_stmt *st, int i)
{
  const unsigned char *s = sqlite3_column_text(st, i);
  return s ? [NSString stringWithUTF8String:(const char *)s] : nil;
}

#define COLUMNS                                                                                                   \
  @"t INTEGER NOT NULL, app_id INTEGER NOT NULL, proto TEXT NOT NULL, dir TEXT NOT NULL,"                         \
   " remote TEXT NOT NULL, port INTEGER NOT NULL,"                                                                \
   " ip TEXT, host TEXT, host_from TEXT, place TEXT, known TEXT,"                                                 \
   " rx INTEGER NOT NULL DEFAULT 0, tx INTEGER NOT NULL DEFAULT 0, flows INTEGER NOT NULL DEFAULT 0,"             \
   " PRIMARY KEY (t, app_id, proto, dir, remote, port)"

BOOL WGTrafficInit(NSString *path)
{
  pending = [NSMutableDictionary dictionary];
  programs = [NSMutableDictionary dictionary];
  if (sqlite3_open([path fileSystemRepresentation], &db) != SQLITE_OK) {
    NSLog(@"traffic: %@: %s", path, db ? sqlite3_errmsg(db) : "cannot open");
    sqlite3_close(db);
    db = NULL;
    return NO;
  }
  sqlite3_busy_timeout(db, 2000);
  NSString *schema = [NSString stringWithFormat:
    @"PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;"
     "CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT);"
     "CREATE TABLE IF NOT EXISTS apps ("
     " id INTEGER PRIMARY KEY, app TEXT NOT NULL, uid INTEGER NOT NULL,"
     " name TEXT, name_ja TEXT, kind TEXT, exe TEXT, desktop TEXT, icon TEXT, package TEXT, unit TEXT,"
     " first INTEGER, last INTEGER, UNIQUE (app, uid));"
     "CREATE TABLE IF NOT EXISTS minutes (%@) WITHOUT ROWID;"
     "CREATE TABLE IF NOT EXISTS hours (%@) WITHOUT ROWID;"
     "CREATE TABLE IF NOT EXISTS days (%@) WITHOUT ROWID;"
     "CREATE TABLE IF NOT EXISTS usage (t INTEGER PRIMARY KEY, cpu REAL, memory INTEGER, flows INTEGER);"
     "INSERT OR IGNORE INTO meta VALUES ('schema', '1');",
    COLUMNS, COLUMNS, COLUMNS];
  if (!Exec(schema)) {
    sqlite3_close(db);
    db = NULL;
    return NO;
  }
  return YES;
}

BOOL WGTrafficReady(void)
{
  return db != NULL;
}

static int64_t DayStart(int64_t t)
{
  time_t tt = (time_t)t;
  struct tm tm;
  if (!localtime_r(&tt, &tm))
    return t - t % 86400;
  tm.tm_hour = tm.tm_min = tm.tm_sec = 0;
  tm.tm_isdst = -1;
  const time_t s = mktime(&tm);
  return s == (time_t)-1 ? t - t % 86400 : (int64_t)s;
}

/* ---- Counting ---- */

void WGTrafficAdd(int64_t t, WGProc *p, NSDictionary *g, int64_t rx, int64_t tx, BOOL newFlow)
{
  if (!db || (rx <= 0 && tx <= 0 && !newFlow))
    return;
  NSString *app = p.appID ?: @"(unknown)";
  programs[[NSString stringWithFormat:@"%@|%lld", app, (long long)p.uid]] = [p copy];
  t -= t % 60;
  NSString *k = [NSString stringWithFormat:@"%lld|%@|%lld|%@|%@|%@|%@", (long long)t, app, (long long)p.uid,
                                           g[@"proto"], g[@"dir"], g[@"remote"], g[@"port"]];
  NSMutableDictionary *s = pending[k];
  if (!s) {
    s = [NSMutableDictionary dictionary];
    s[@"t"] = @(t);
    s[@"app"] = app;
    s[@"uid"] = @(p.uid);
    s[@"proto"] = g[@"proto"];
    s[@"dir"] = g[@"dir"];
    s[@"remote"] = g[@"remote"];
    s[@"port"] = g[@"port"];
    s[@"rx"] = @0;
    s[@"tx"] = @0;
    s[@"flows"] = @0;
    pending[k] = s;
  }
  /* The latest description of the other end. */
  for (NSString *key in @[ @"ip", @"host", @"host_from" ]) {
    if (g[key])
      s[key] = g[key];
  }
  s[@"place"] = g[@"place"];
  s[@"rx"] = @([s[@"rx"] longLongValue] + MAX(rx, 0));
  s[@"tx"] = @([s[@"tx"] longLongValue] + MAX(tx, 0));
  s[@"flows"] = @([s[@"flows"] longLongValue] + (newFlow ? 1 : 0));
}

static void Prune(int64_t now)
{
  NSString *sql = [NSString stringWithFormat:
    @"BEGIN;"
     "DELETE FROM minutes WHERE t < %lld;"
     "DELETE FROM hours WHERE t < %lld;"
     "DELETE FROM days WHERE t < %lld;"
     "DELETE FROM usage WHERE t < %lld;"
     "DELETE FROM apps WHERE id NOT IN (SELECT app_id FROM days UNION SELECT app_id FROM hours"
     " UNION SELECT app_id FROM minutes);"
     "COMMIT;",
    (long long)(now - KEEP_MINUTES), (long long)(now - KEEP_HOURS), (long long)(now - KEEP_DAYS),
    (long long)(now - KEEP_MINUTES)];
  if (!Exec(sql))
    Exec(@"ROLLBACK");
}

/* Writes what was counted since the last time, in one transaction. Kept
 * for the next time if it cannot be written, rather than lost. */
BOOL WGTrafficFlush(void)
{
  if (!db || [pending count] == 0)
    return YES;
  const int64_t now = WGNow();
  BOOL ok = Exec(@"BEGIN");
  NSMutableDictionary *ids = [NSMutableDictionary dictionary]; /* "app|uid" -> id */
  sqlite3_stmt *app = ok ? Prepare(
    @"INSERT INTO apps (app, uid, name, name_ja, kind, exe, desktop, icon, package, unit, first, last)"
     " VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL, ?, ?)"
     " ON CONFLICT (app, uid) DO UPDATE SET name = excluded.name, name_ja = excluded.name_ja,"
     "  kind = excluded.kind, exe = COALESCE(excluded.exe, exe), desktop = COALESCE(excluded.desktop, desktop),"
     "  icon = COALESCE(excluded.icon, icon), last = excluded.last"
     " RETURNING id") : NULL;
  ok = ok && app;
  for (NSString *key in programs) {
    if (!ok)
      break;
    WGProc *p = programs[key];
    sqlite3_reset(app);
    BindText(app, 1, p.appID ?: @"(unknown)");
    sqlite3_bind_int64(app, 2, p.uid);
    BindText(app, 3, p.name);
    BindText(app, 4, p.nameJa);
    BindText(app, 5, p.kind);
    BindText(app, 6, p.exe);
    BindText(app, 7, p.desktop);
    BindText(app, 8, p.icon);
    sqlite3_bind_int64(app, 9, now);
    sqlite3_bind_int64(app, 10, now);
    if (sqlite3_step(app) == SQLITE_ROW) {
      ids[key] = @(sqlite3_column_int64(app, 0));
      sqlite3_step(app);
    } else {
      NSLog(@"traffic: %s", sqlite3_errmsg(db));
      ok = NO;
    }
  }
  sqlite3_finalize(app);
  NSArray *tables = @[ @"minutes", @"hours", @"days" ];
  for (NSUInteger i = 0; ok && i < 3; i++) {
    sqlite3_stmt *st = Prepare([NSString stringWithFormat:
      @"INSERT INTO %@ (t, app_id, proto, dir, remote, port, ip, host, host_from, place, rx, tx, flows)"
       " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
       " ON CONFLICT (t, app_id, proto, dir, remote, port) DO UPDATE SET"
       "  ip = COALESCE(excluded.ip, ip), host = COALESCE(excluded.host, host),"
       "  host_from = COALESCE(excluded.host_from, host_from), place = excluded.place,"
       "  rx = rx + excluded.rx, tx = tx + excluded.tx, flows = flows + excluded.flows",
      tables[i]]);
    ok = st != NULL;
    for (NSDictionary *s in [pending objectEnumerator]) {
      if (!ok)
        break;
      NSNumber *id = ids[[NSString stringWithFormat:@"%@|%@", s[@"app"], s[@"uid"]]];
      if (!id)
        continue;
      const int64_t t0 = [s[@"t"] longLongValue];
      const int64_t t = i == 0 ? t0 : i == 1 ? t0 - t0 % 3600 : DayStart(t0);
      sqlite3_reset(st);
      sqlite3_bind_int64(st, 1, t);
      sqlite3_bind_int64(st, 2, [id longLongValue]);
      BindText(st, 3, s[@"proto"]);
      BindText(st, 4, s[@"dir"]);
      BindText(st, 5, s[@"remote"]);
      sqlite3_bind_int64(st, 6, [s[@"port"] longLongValue]);
      BindText(st, 7, s[@"ip"]);
      BindText(st, 8, s[@"host"]);
      BindText(st, 9, s[@"host_from"]);
      BindText(st, 10, s[@"place"]);
      sqlite3_bind_int64(st, 11, [s[@"rx"] longLongValue]);
      sqlite3_bind_int64(st, 12, [s[@"tx"] longLongValue]);
      sqlite3_bind_int64(st, 13, [s[@"flows"] longLongValue]);
      if (sqlite3_step(st) != SQLITE_DONE) {
        NSLog(@"traffic: %s", sqlite3_errmsg(db));
        ok = NO;
      }
    }
    sqlite3_finalize(st);
  }
  if (ok && Exec(@"COMMIT")) {
    [pending removeAllObjects];
    [programs removeAllObjects];
  } else {
    Exec(@"ROLLBACK");
    return NO;
  }
  if (now - lastPrune >= 3600) {
    lastPrune = now;
    Prune(now);
  }
  return YES;
}

void WGTrafficClear(void)
{
  if (!db)
    return;
  [pending removeAllObjects];
  [programs removeAllObjects];
  Exec(@"BEGIN; DELETE FROM minutes; DELETE FROM hours; DELETE FROM days; DELETE FROM usage;"
        " DELETE FROM apps; COMMIT;");
}

void WGTrafficUsage(int64_t t, double cpu, int64_t memory, int64_t flows)
{
  if (!db)
    return;
  sqlite3_stmt *st = Prepare(@"INSERT OR REPLACE INTO usage VALUES (?, ?, ?, ?)");
  if (st) {
    sqlite3_bind_int64(st, 1, t - t % 60);
    sqlite3_bind_double(st, 2, cpu);
    sqlite3_bind_int64(st, 3, memory);
    sqlite3_bind_int64(st, 4, flows);
    sqlite3_step(st);
    sqlite3_finalize(st);
  }
}

/* ---- Reading ---- */

/* A question to the tables (an object: ARC keeps its strings). */
@interface Query : NSObject {
@public
  int64_t since, until, top, step;
  NSString *by, *app, *places; /* places: "|internet|lan|", or nil for all */
  NSString *table;
  int64_t tableStep, from;
  uid_t uid;
  BOOL admin;
}
@end
@implementation Query
@end

static int64_t Int(NSDictionary *o, NSString *k, int64_t def)
{
  id v = o[k];
  return [v respondsToSelector:@selector(longLongValue)] ? [v longLongValue] : def;
}

/* args: a dictionary (or, from the programs of the versions before, its
 * JSON): since, until?, top?, step?, by?, app?, where? */
static BOOL QueryParse(id args, Query *q, BOOL series, NSString **error)
{
  const int64_t now = WGNow();
  if ([args isKindOfClass:[NSString class]] && [args length])
    args = [NSJSONSerialization JSONObjectWithData:[args dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL]
      ?: @"";
  if (args && ![args isKindOfClass:[NSDictionary class]] && !([args isKindOfClass:[NSString class]] && ![args length])) {
    *error = @"The question isn't a dictionary.";
    return NO;
  }
  NSDictionary *o = [args isKindOfClass:[NSDictionary class]] ? args : @{};
  q->since = Int(o, @"since", -3600);
  q->until = Int(o, @"until", now);
  q->top = Int(o, @"top", 3);
  q->step = Int(o, @"step", 0);
  q->by = [o[@"by"] isKindOfClass:[NSString class]] ? o[@"by"] : @"app";
  q->app = [o[@"app"] isKindOfClass:[NSString class]] ? o[@"app"] : nil;
  q->places = nil;
  if ([o[@"where"] isKindOfClass:[NSArray class]]) {
    NSMutableString *s = [NSMutableString stringWithString:@"|"];
    for (id p in o[@"where"]) {
      if ([p isKindOfClass:[NSString class]])
        [s appendFormat:@"%@|", p];
    }
    q->places = s;
  }
  if (q->since < 0)
    q->since += now;
  const BOOL byOK = [q->by isEqual:@"app"] || [q->by isEqual:@"remote"] || (series && [q->by isEqual:@"total"]);
  if (!byOK) {
    *error = series ? @"by: app, remote or total" : @"by: app or remote";
    return NO;
  }
  /* The finest table that still holds since. */
  if (q->since >= now - KEEP_MINUTES) {
    q->table = @"minutes";
    q->tableStep = 60;
  } else if (q->since >= now - KEEP_HOURS) {
    q->table = @"hours";
    q->tableStep = 3600;
  } else {
    q->table = @"days";
    q->tableStep = 86400;
  }
  q->from = q->tableStep == 86400 ? DayStart(q->since) : q->since - q->since % q->tableStep;
  return YES;
}

/* The rows a query looks at: its time, program, user and places. */
#define WHERE                                                                                                     \
  @" WHERE s.t >= ?1 AND s.t < ?2 AND (?3 IS NULL OR a.app = ?3) AND (?4 OR a.uid = ?5)"                          \
   " AND (?6 IS NULL OR instr(?6, '|' || s.place || '|') > 0)"
/* A program's columns, for rows grouped by a.app: one program, whoever ran
 * it (its user only when there was one: -1 otherwise), and what it is as
 * its newest row says. */
#define APP_COLUMNS                                                                                            \
  @"a.app, CASE WHEN COUNT(DISTINCT a.uid) = 1 THEN MIN(a.uid) ELSE -1 END, MAX(a.name), MAX(a.name_ja),"   \
   " (SELECT k.kind FROM apps k WHERE k.app = a.app ORDER BY k.last DESC LIMIT 1),"                           \
   " MAX(a.exe), MAX(a.desktop), MAX(a.icon), MAX(a.package), MAX(a.unit)"
#define APP_COUNT 10

static sqlite3_stmt *SelectRows(Query *q, NSString *columns, NSString *rest)
{
  sqlite3_stmt *st = Prepare([NSString stringWithFormat:@"SELECT %@ FROM %@ s JOIN apps a ON a.id = s.app_id%@ %@",
                                                        columns, q->table, WHERE, rest]);
  if (st) {
    sqlite3_bind_int64(st, 1, q->from);
    sqlite3_bind_int64(st, 2, q->until);
    BindText(st, 3, q->app);
    sqlite3_bind_int(st, 4, q->admin);
    sqlite3_bind_int64(st, 5, q->uid);
    BindText(st, 6, q->places);
  }
  return st;
}

static void SetStr(NSMutableDictionary *o, NSString *k, NSString *v)
{
  if (v)
    o[k] = v;
}

/* The program in columns from..from+APP_COUNT-1, as the other answers give it. */
static NSMutableDictionary *AppPlist(sqlite3_stmt *st, int from)
{
  NSMutableDictionary *o = [NSMutableDictionary dictionary];
  NSArray *names = @[ @"app", @"", @"name", @"name_ja", @"kind", @"exe", @"desktop", @"icon", @"package", @"unit" ];
  for (int i = 0; i < APP_COUNT; i++) {
    if ([names[i] length])
      SetStr(o, names[i], Col(st, from + i));
  }
  if (!o[@"name"])
    o[@"name"] = o[@"app"] ?: @"?";
  if (!o[@"kind"])
    o[@"kind"] = @"unknown";
  const int64_t uid = sqlite3_column_int64(st, from + 1);
  if (uid >= 0)
    o[@"uid"] = @(uid);
  return o;
}

/* The other end in columns from..from+4: remote, place, ip, host, host_from. */
static NSMutableDictionary *RemotePlist(sqlite3_stmt *st, int from)
{
  NSMutableDictionary *o = [NSMutableDictionary dictionary];
  o[@"remote"] = Col(st, from) ?: @"";
  o[@"where"] = Col(st, from + 1) ?: @"unknown";
  SetStr(o, @"ip", Col(st, from + 2));
  SetStr(o, @"host", Col(st, from + 3));
  SetStr(o, @"host_from", Col(st, from + 4));
  return o;
}

/* "0,5000" (GROUP_CONCAT) as numbers, smallest first. */
static NSArray *UIDs(NSString *list)
{
  NSMutableArray *out = [NSMutableArray array];
  for (NSString *u in [list componentsSeparatedByString:@","]) {
    if ([u length] && [u longLongValue] >= 0 && ![out containsObject:@([u longLongValue])])
      [out addObject:@([u longLongValue])];
  }
  return [out sortedArrayUsingSelector:@selector(compare:)];
}

#define REMOTE_COLUMNS @"s.remote, s.place, MAX(s.ip), MAX(s.host), MAX(s.host_from)"
#define SUMS @"SUM(s.rx), SUM(s.tx)"
#define ORDER @"ORDER BY SUM(s.rx) + SUM(s.tx) DESC"

/* The totals from since to until, by "app" (each with its top other ends)
 * or by "remote" (each with the programs that talked to it), most bytes
 * first. A program run by two users is one program, with both in uids. */
NSDictionary *WGTrafficTotals(NSDictionary *args, uid_t uid, BOOL admin, NSString **error)
{
  Query *q = [Query new];
  if (!db) {
    *error = @"The traffic is not kept (see whitegated's log).";
    return nil;
  }
  if (!QueryParse(args, q, NO, error))
    return nil;
  q->uid = uid;
  q->admin = admin;
  WGTrafficFlush();
  const BOOL byApp = [q->by isEqual:@"app"];
  NSMutableArray *rows = [NSMutableArray array];
  NSMutableDictionary *groups = [NSMutableDictionary dictionary];
  int64_t rx = 0, tx = 0;
  /* The groups. */
  sqlite3_stmt *st = byApp
    ? SelectRows(q, [NSString stringWithFormat:@"a.app, %@, %@, SUM(s.flows), COUNT(DISTINCT s.remote || '|' || s.place),"
                                                " GROUP_CONCAT(DISTINCT a.uid)",
                                                APP_COLUMNS, SUMS],
                 [NSString stringWithFormat:@"GROUP BY a.app %@", ORDER])
    : SelectRows(q, [NSString stringWithFormat:@"s.remote || '|' || s.place, %@, %@, SUM(s.flows), COUNT(DISTINCT a.app)",
                                                REMOTE_COLUMNS, SUMS],
                 [NSString stringWithFormat:@"GROUP BY s.remote, s.place %@", ORDER]);
  const int n = byApp ? 1 + APP_COUNT : 6;
  while (st && sqlite3_step(st) == SQLITE_ROW) {
    NSMutableDictionary *o = byApp ? AppPlist(st, 1) : RemotePlist(st, 1);
    const int64_t r = sqlite3_column_int64(st, n), t = sqlite3_column_int64(st, n + 1);
    rx += r;
    tx += t;
    o[@"rx"] = @(r);
    o[@"tx"] = @(t);
    o[@"flows"] = @(sqlite3_column_int64(st, n + 2));
    o[byApp ? @"remote_count" : @"app_count"] = @(sqlite3_column_int64(st, n + 3));
    if (byApp)
      o[@"uids"] = UIDs(Col(st, n + 4));
    o[byApp ? @"remotes" : @"apps"] = [NSMutableArray array];
    o[@"ports"] = [NSMutableArray array];
    groups[Col(st, 0) ?: @""] = o;
    [rows addObject:o];
  }
  sqlite3_finalize(st);
  /* Each group's parts: its top other ends (or programs), most first. */
  st = byApp
    ? SelectRows(q, [NSString stringWithFormat:@"a.app, %@, %@", REMOTE_COLUMNS, SUMS],
                 @"GROUP BY a.app, s.remote, s.place ORDER BY a.app, SUM(s.rx) + SUM(s.tx) DESC")
    : SelectRows(q, [NSString stringWithFormat:@"s.remote || '|' || s.place, %@, %@", APP_COLUMNS, SUMS],
                 @"GROUP BY s.remote, s.place, a.app ORDER BY s.remote, s.place, SUM(s.rx) + SUM(s.tx) DESC");
  const int m = byApp ? 6 : 1 + APP_COUNT;
  while (st && sqlite3_step(st) == SQLITE_ROW) {
    NSMutableArray *parts = groups[Col(st, 0) ?: @""][byApp ? @"remotes" : @"apps"];
    if (parts && (int64_t)[parts count] < q->top) {
      NSMutableDictionary *o = byApp ? RemotePlist(st, 1) : AppPlist(st, 1);
      o[@"rx"] = @(sqlite3_column_int64(st, m));
      o[@"tx"] = @(sqlite3_column_int64(st, m + 1));
      [parts addObject:o];
    }
  }
  sqlite3_finalize(st);
  /* And its ports. */
  st = SelectRows(q,
                  [NSString stringWithFormat:@"%@, s.proto, s.dir, s.port, %@",
                                             byApp ? @"a.app" : @"s.remote || '|' || s.place", SUMS],
                  byApp ? @"GROUP BY a.app, s.proto, s.dir, s.port ORDER BY a.app, SUM(s.rx) + SUM(s.tx) DESC"
                        : @"GROUP BY s.remote, s.place, s.proto, s.dir, s.port ORDER BY s.remote, s.place, "
                           "SUM(s.rx) + SUM(s.tx) DESC");
  while (st && sqlite3_step(st) == SQLITE_ROW) {
    NSMutableArray *ports = groups[Col(st, 0) ?: @""][@"ports"];
    if (ports && (int64_t)[ports count] < q->top)
      [ports addObject:@{ @"proto" : Col(st, 1) ?: @"", @"dir" : Col(st, 2) ?: @"",
                          @"port" : @(sqlite3_column_int64(st, 3)), @"rx" : @(sqlite3_column_int64(st, 4)),
                          @"tx" : @(sqlite3_column_int64(st, 5)) }];
  }
  sqlite3_finalize(st);
  NSMutableDictionary *out = [NSMutableDictionary dictionary];
  out[@"since"] = @(q->since);
  out[@"until"] = @(q->until);
  out[@"step"] = @(q->tableStep);
  out[@"by"] = q->by;
  out[@"rx"] = @(rx);
  out[@"tx"] = @(tx);
  if (!admin)
    out[@"only_yours"] = @YES;
  out[@"rows"] = rows;
  return out;
}

/* The bytes over time, slot by slot (step seconds, at least the table's),
 * by "app", by "remote" (and place) or as one "total"; app: only that
 * program. Slots with nothing are left out. */
NSDictionary *WGTrafficSeries(NSDictionary *args, uid_t uid, BOOL admin, NSString **error)
{
  Query *q = [Query new];
  if (!db) {
    *error = @"The traffic is not kept (see whitegated's log).";
    return nil;
  }
  if (!QueryParse(args, q, YES, error))
    return nil;
  q->uid = uid;
  q->admin = admin;
  WGTrafficFlush();
  const int64_t step = MAX(q->step, q->tableStep);
  const BOOL days = q->tableStep == 86400 && step == 86400;
  const int by = [q->by isEqual:@"app"] ? 0 : [q->by isEqual:@"remote"] ? 1 : 2;
  sqlite3_stmt *st =
    by == 0 ? SelectRows(q, [NSString stringWithFormat:@"s.t, a.app, %@, %@", APP_COLUMNS, SUMS],
                         @"GROUP BY s.t, a.app ORDER BY s.t")
    : by == 1 ? SelectRows(q, [NSString stringWithFormat:@"s.t, s.remote || '|' || s.place, %@, %@", REMOTE_COLUMNS, SUMS],
                           @"GROUP BY s.t, s.remote, s.place ORDER BY s.t")
              : SelectRows(q, [NSString stringWithFormat:@"s.t, '', %@", SUMS], @"GROUP BY s.t ORDER BY s.t");
  const int n = by == 0 ? 2 + APP_COUNT : by == 1 ? 7 : 2;
  NSMutableArray *order = [NSMutableArray array];
  NSMutableDictionary *lines = [NSMutableDictionary dictionary];
  while (st && sqlite3_step(st) == SQLITE_ROW) {
    NSString *key = Col(st, 1) ?: @"";
    NSMutableDictionary *l = lines[key];
    if (!l) {
      l = [NSMutableDictionary dictionary];
      l[@"info"] = by == 0 ? AppPlist(st, 2) : by == 1 ? RemotePlist(st, 2) : [NSMutableDictionary dictionary];
      l[@"points"] = [NSMutableArray array];
      lines[key] = l;
      [order addObject:l];
    }
    const int64_t t = sqlite3_column_int64(st, 0);
    /* Days are slots of their own (local days are not all 86400 s long). */
    const int64_t slot = days ? t : t - t % step;
    NSMutableArray *points = l[@"points"];
    NSMutableArray *last = [points lastObject];
    if (!last || [last[0] longLongValue] != slot) {
      last = [NSMutableArray arrayWithObjects:@(slot), @0, @0, nil];
      [points addObject:last];
    }
    last[1] = @([last[1] longLongValue] + sqlite3_column_int64(st, n));
    last[2] = @([last[2] longLongValue] + sqlite3_column_int64(st, n + 1));
  }
  sqlite3_finalize(st);
  NSMutableArray *series = [NSMutableArray array];
  for (NSMutableDictionary *l in order) {
    NSMutableDictionary *info = l[@"info"];
    info[@"points"] = l[@"points"];
    [series addObject:info];
  }
  return @{ @"since" : @(q->since), @"until" : @(q->until), @"step" : @(step), @"series" : series };
}
