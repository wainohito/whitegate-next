/* The socket WhiteGate's programs ask on (../Common/WGMessage.h).
 *
 * Anyone may read what is about their own programs and the computer's
 * connections. A change (clearing the log, turning recording or the
 * inbound rules on or off, a program's rule, a note) needs root, or an
 * administrator (wheel) in one of WhiteGate's own programs: another
 * program running as the same person (a script, something downloaded)
 * cannot turn WhiteGate off or let itself in. More programs may be listed
 * in /etc/whitegate/trusted-programs, one path a line, or in a file of
 * /etc/whitegate/trusted-programs.d. Over SSH: sudo whitegatectl.
 *
 * Connections are read and written without waiting (the run loop says
 * when), so one slow program holds up nobody. */
#import "WG.h"
#import "WGMessage.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <netinet/in.h>
#include <pwd.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/ucred.h>
#include <sys/un.h>
#include <unistd.h>

#ifndef WG_VERSION
#define WG_VERSION "0"
#endif

static int64_t started;

/* --- Who asks --- */

BOOL WGAdministrator(uid_t uid)
{
  if (uid == 0)
    return YES;
  struct passwd *pw = getpwuid(uid);
  struct group *gr = getgrnam("wheel");
  if (!pw || !gr)
    return NO;
  /* The groups the system gives the person (NextBSD names them in its
   * directory, not all in /etc/group's member lists). */
  gid_t groups[256];
  int n = 256;
  if (getgrouplist(pw->pw_name, pw->pw_gid, groups, &n) != -1) {
    for (int i = 0; i < n; i++) {
      if (groups[i] == gr->gr_gid)
        return YES;
    }
  }
  if (pw->pw_gid == gr->gr_gid)
    return YES;
  for (char **m = gr->gr_mem; m && *m; m++) {
    if (strcmp(*m, pw->pw_name) == 0)
      return YES;
  }
  return NO;
}

static BOOL ListedIn(NSString *file, NSString *exe)
{
  NSString *text = [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:NULL];
  for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
    NSString *l = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([l hasPrefix:@"/"] && [l isEqual:exe])
      return YES;
  }
  return NO;
}

/* WhiteGate's window and its menu bar item (which runs inside Menu), where
 * Build (the SYSTEM domain) or the package puts them. */
static BOOL TrustedProgram(int pid)
{
  NSString *exe = WGExeOfPID(pid);
  if (!exe)
    return NO;
  static NSArray *builtin;
  if (!builtin)
    builtin = @[ @"/System/Applications/WhiteGate.app/WhiteGate", @"/usr/local/share/whitegate/WhiteGate.app/WhiteGate",
                 @"/System/Library/CoreServices/Applications/Menu.app/Menu" ];
  if ([builtin containsObject:exe] || ListedIn(@"/etc/whitegate/trusted-programs", exe))
    return YES;
  NSString *dir = @"/etc/whitegate/trusted-programs.d";
  for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL]) {
    if (![name hasPrefix:@"."] && ListedIn([dir stringByAppendingPathComponent:name], exe))
      return YES;
  }
  NSLog(@"refused a change from %@ (pid %d): not one of WhiteGate's own programs", exe, pid);
  return NO;
}

/* --- What is asked --- */

static NSArray *Sockets(BOOL listeners)
{
  NSMutableArray *out = [NSMutableArray array];
  NSMutableDictionary *cache = [NSMutableDictionary dictionary]; /* sid -> plist of its program */
  const int families[] = { AF_INET, AF_INET6 };
  for (int f = 0; f < 2; f++) {
    for (int pi = 0; pi < 2; pi++) {
      const uint8_t proto = pi == 0 ? IPPROTO_TCP : IPPROTO_UDP;
      const uint32_t states = proto == IPPROTO_TCP ? (listeners ? 1u << WG_TCP_LISTEN
                                                                : (1u << WG_TCP_ESTABLISHED) | (1u << WG_TCP_SYN_SENT))
                                                   : ~0u;
      NSData *socks = WGSockDump(families[f], proto, states);
      const WGSock *s = [socks bytes];
      for (NSUInteger i = 0; i < [socks length] / sizeof(WGSock); i++) {
        const WGTuple *t = &s[i].t;
        if (listeners) {
          if (proto == IPPROTO_UDP && (t->rport != 0 || t->lport == 0))
            continue; /* connected, or not bound */
        } else if ((proto == IPPROTO_UDP && t->rport == 0) || WGAddrIsLoopback(t->family, t->remote)) {
          continue; /* not connected, or inside this computer */
        }
        NSDictionary *proc = cache[@(s[i].sid)];
        if (!proc) {
          WGProc *p = listeners ? [WGProc forSocket:s[i].sid] : WGProcOf(t, s[i].sid, s[i].uid, NO);
          if (!p)
            p = [WGProc unknownWithUID:s[i].uid];
          proc = [p plist];
          cache[@(s[i].sid)] = proc;
        }
        NSMutableDictionary *o = [proc mutableCopy];
        o[@"proto"] = WGProtoName(proto);
        o[@"local"] = WGAddrString(t->family, t->local);
        o[@"lport"] = @(t->lport);
        if (listeners) {
          /* Who can reach it: only this computer, or others too. */
          o[@"reach"] = WGAddrIsLoopback(t->family, t->local) ? @"local" : @"network";
        } else {
          o[@"ip"] = WGAddrString(t->family, t->remote);
          o[@"port"] = @(t->rport);
          NSString *host = WGDNSName(t->family, t->remote);
          if (host)
            o[@"host"] = host;
          o[@"lan"] = @(WGAddrIsLAN(t->family, t->remote));
          o[@"state"] = s[i].state == WG_TCP_SYN_SENT ? @"connecting" : @"open";
        }
        [out addObject:o];
      }
    }
  }
  return out;
}

static NSDictionary *Status(void)
{
  NSMutableDictionary *o = [NSMutableDictionary dictionary];
  /* WhiteGate's mode: off, log, normal (protect) or hard (strict). */
  o[@"mode"] = [WGMode() isEqual:@"off"] ? @"off" : WGDivertMode();
  o[@"since"] = @(started);
  o[@"names"] = @(WGDNSCount());
  o[@"version"] = @WG_VERSION;
  /* What this whitegated can do, for the programs that use it. */
  o[@"api"] = @3;
  NSMutableArray *features = [NSMutableArray array];
  if (WGTrafficReady())
    [features addObject:@"traffic"];
  [features addObject:@"outbound"];
  o[@"features"] = features;
  o[@"usage"] = WGFlowsUsage();
  return o;
}

static id Arg(NSArray *args, NSUInteger i, Class cls)
{
  id v = [args count] > i ? args[i] : nil;
  return [v isKindOfClass:cls] ? v : nil;
}

static NSDictionary *Error(NSString *code, NSString *text)
{
  return @{ @"error" : text, @"code" : code };
}

static NSDictionary *Answer(NSDictionary *request, uid_t uid, int pid)
{
  if (![request isKindOfClass:[NSDictionary class]] || ![request[@"method"] isKindOfClass:[NSString class]])
    return Error(@"Invalid", @"A request is a dictionary with a method.");
  NSString *m = request[@"method"];
  NSArray *args = [request[@"args"] isKindOfClass:[NSArray class]] ? request[@"args"] : @[];
  static NSSet *changes;
  if (!changes)
    changes = [NSSet setWithObjects:@"ClearLog", @"SetEnabled", @"SetInbound", @"SetInboundRule", @"SaveNote",
                                       @"SetOutbound", @"SetOutboundRule", @"SetMode", nil];
  if ([changes containsObject:m] && uid != 0 && !(WGAdministrator(uid) && TrustedProgram(pid)))
    return Error(@"NotAllowed", @"Only an administrator, in WhiteGate's own window or with sudo, can change WhiteGate.");

  NSString *error = nil;
  id result = nil;
  if ([m isEqual:@"GetStatus"]) {
    result = Status();
  } else if ([m isEqual:@"GetLog"]) {
    result = WGStoreList();
  } else if ([m isEqual:@"GetConnections"] || [m isEqual:@"GetListeners"]) {
    result = Sockets([m isEqual:@"GetListeners"]);
  } else if ([m isEqual:@"GetNotes"]) {
    result = WGNotesAll();
  } else if ([m isEqual:@"GetInbound"]) {
    result = WGPFState(WGAdministrator(uid));
  } else if ([m isEqual:@"GetOutbound"]) {
    result = WGDivertState();
  } else if ([m isEqual:@"AskOutbound"]) {
    /* WhiteGate's window, open for an administrator: new programs are
     * held while it asks. Anyone else just reads the questions. */
    if (uid == 0 || (WGAdministrator(uid) && TrustedProgram(pid)))
      result = WGDivertAsk();
    else
      result = @[];
  } else if ([m isEqual:@"GetTraffic"] || [m isEqual:@"GetTrafficSeries"]) {
    /* (since, until?, top?, step?, by?, app?, where?): the totals, or
     * the bytes over time. Only the asker's own programs, unless an
     * administrator asks. */
    NSDictionary *q = [args count] ? args[0] : nil;
    result = [m isEqual:@"GetTraffic"] ? WGTrafficTotals(q, uid, WGAdministrator(uid), &error)
                                       : WGTrafficSeries(q, uid, WGAdministrator(uid), &error);
  } else if ([m isEqual:@"ClearLog"]) {
    WGStoreClear();
    WGTrafficClear();
    NSLog(@"the log was cleared (uid %u)", uid);
    result = @YES;
  } else if ([m isEqual:@"SetEnabled"]) {
    NSNumber *b = Arg(args, 0, [NSNumber class]);
    if (b) {
      WGSetMode([b boolValue] ? @"log" : @"off");
      NSLog(@"recording %@ (uid %u)", [b boolValue] ? @"on" : @"off", uid);
      result = @YES;
    }
  } else if ([m isEqual:@"SetInbound"]) {
    NSNumber *b = Arg(args, 0, [NSNumber class]);
    if (b) {
      WGPFSetOn([b boolValue]);
      NSLog(@"inbound rules %@ (uid %u)", [b boolValue] ? @"on" : @"off", uid);
      result = @YES;
    }
  } else if ([m isEqual:@"SetInboundRule"]) {
    NSString *app = Arg(args, 0, [NSString class]), *accept = Arg(args, 1, [NSString class]);
    NSNumber *minutes = Arg(args, 2, [NSNumber class]);
    if (app && accept && WGPFSetRule(app, accept, (unsigned)MAX([minutes intValue], 0), &error))
      result = @YES;
  } else if ([m isEqual:@"SetMode"]) {
    /* (mode, fromRecord?): off, log, normal or hard; from Log only, the
     * apps in the record may first connect as they did. */
    NSString *mode = Arg(args, 0, [NSString class]);
    NSNumber *fromRecord = Arg(args, 1, [NSNumber class]);
    static NSSet *modes;
    if (!modes)
      modes = [NSSet setWithObjects:@"off", @"log", @"normal", @"hard", nil];
    if ([modes containsObject:mode]) {
      const BOOL protect = [mode isEqual:@"normal"] || [mode isEqual:@"hard"];
      if (protect && [fromRecord boolValue])
        WGDivertAllowRecorded();
      WGSetMode([mode isEqual:@"off"] ? @"off" : @"log");
      if (WGDivertSetMode(protect ? mode : @"log"))
        result = @YES;
      else {
        error = WGDivertState()[@"problem"] ?: @"connections going out cannot be stopped here";
        if ([WGDivertState()[@"supported"] boolValue])
          WGDivertSetMode(@"log"); /* only recording, as it is */
      }
      NSLog(@"mode %@ (uid %u)%@", mode, uid, result ? @"" : @": not possible here");
    }
  } else if ([m isEqual:@"SetOutbound"]) {
    NSNumber *b = Arg(args, 0, [NSNumber class]);
    if (b) {
      if (WGDivertSetOn([b boolValue]))
        result = @YES;
      else
        error = WGDivertState()[@"problem"] ?: @"connections going out cannot be stopped here";
      NSLog(@"outbound rules %@ (uid %u)", [b boolValue] ? @"on" : @"off", uid);
    }
  } else if ([m isEqual:@"SetOutboundRule"]) {
    NSString *app = Arg(args, 0, [NSString class]), *verdict = Arg(args, 1, [NSString class]);
    if (app && verdict && WGDivertSetRule(app, verdict, &error))
      result = @YES;
  } else if ([m isEqual:@"SaveNote"]) {
    NSString *app = Arg(args, 0, [NSString class]), *answer = Arg(args, 1, [NSString class]),
             *source = Arg(args, 2, [NSString class]);
    if (app && answer && WGNotesSave(app, answer, source, &error))
      result = @YES;
  } else {
    return Error(@"Invalid", [NSString stringWithFormat:@"No such method: %@", m]);
  }
  if (!result)
    return Error(error ? @"Failed" : @"Invalid", error ?: @"Wrong arguments.");
  return @{ @"result" : result };
}

/* --- Connections --- */

@interface WGClient : NSObject <RunLoopEvents> {
@public
  int fd;
  uid_t uid;
  int pid;
  NSMutableData *in, *out;
  BOOL writing;
}
@end

@interface WGListener : NSObject <RunLoopEvents> {
@public
  int fd;
}
@end

static WGListener *listener;
static NSMutableSet *clients;

@implementation WGClient

- (void)close
{
  NSRunLoop *rl = [NSRunLoop currentRunLoop];
  [rl removeEvent:(void *)(intptr_t)fd type:ET_RDESC forMode:NSDefaultRunLoopMode all:YES];
  if (writing)
    [rl removeEvent:(void *)(intptr_t)fd type:ET_WDESC forMode:NSDefaultRunLoopMode all:YES];
  close(fd);
  fd = -1;
  [clients removeObject:self];
}

- (void)flush
{
  while ([out length]) {
    const ssize_t w = write(fd, [out bytes], [out length]);
    if (w < 0 && errno == EINTR)
      continue;
    if (w < 0 && errno == EAGAIN)
      break;
    if (w <= 0) {
      [self close];
      return;
    }
    [out replaceBytesInRange:NSMakeRange(0, (NSUInteger)w) withBytes:NULL length:0];
  }
  const BOOL want = [out length] > 0;
  if (want != writing) {
    NSRunLoop *rl = [NSRunLoop currentRunLoop];
    if (want)
      [rl addEvent:(void *)(intptr_t)fd type:ET_WDESC watcher:self forMode:NSDefaultRunLoopMode];
    else
      [rl removeEvent:(void *)(intptr_t)fd type:ET_WDESC forMode:NSDefaultRunLoopMode all:YES];
    writing = want;
  }
}

- (void)reply:(NSDictionary *)reply
{
  NSString *why = nil;
  id plist = reply;
  NSData *body = [NSPropertyListSerialization dataFromPropertyList:plist
                                                            format:NSPropertyListBinaryFormat_v1_0
                                                  errorDescription:&why];
  if (!body) {
    NSLog(@"cannot send an answer: %@", why);
    body = [NSPropertyListSerialization dataFromPropertyList:Error(@"Failed", @"The answer could not be sent.")
                                                      format:NSPropertyListBinaryFormat_v1_0
                                            errorDescription:NULL];
  }
  const uint32_t n = htonl((uint32_t)[body length]);
  [out appendBytes:&n length:4];
  [out appendData:body];
  [self flush];
}

- (void)receivedEvent:(void *)data type:(RunLoopEventType)type extra:(void *)extra forMode:(NSString *)mode
{
  if (type == ET_WDESC) {
    [self flush];
    return;
  }
  uint8_t buf[16384];
  const ssize_t r = read(fd, buf, sizeof(buf));
  if (r < 0 && (errno == EINTR || errno == EAGAIN))
    return;
  if (r <= 0) {
    [self close];
    return;
  }
  [in appendBytes:buf length:(NSUInteger)r];
  /* Each whole request in turn. */
  while ([in length] >= 4 && fd >= 0) {
    uint32_t n;
    memcpy(&n, [in bytes], 4);
    n = ntohl(n);
    if (n == 0 || n > 1024 * 1024) {
      [self close]; /* not one of ours */
      return;
    }
    if ([in length] < 4 + n)
      break;
    NSData *body = [in subdataWithRange:NSMakeRange(4, n)];
    [in replaceBytesInRange:NSMakeRange(0, 4 + n) withBytes:NULL length:0];
    id request = [NSPropertyListSerialization propertyListFromData:body
                                                  mutabilityOption:NSPropertyListImmutable
                                                            format:NULL
                                                  errorDescription:NULL];
    @autoreleasepool {
      NSDictionary *reply;
      @try {
        reply = Answer(request, uid, pid);
      } @catch (NSException *e) {
        NSLog(@"%@: %@", [request isKindOfClass:[NSDictionary class]] ? request[@"method"] : @"?", e);
        reply = Error(@"Failed", [e reason] ?: @"failed");
      }
      [self reply:reply];
    }
  }
}

@end

@implementation WGListener

- (void)receivedEvent:(void *)data type:(RunLoopEventType)type extra:(void *)extra forMode:(NSString *)mode
{
  const int c = accept(fd, NULL, NULL);
  if (c < 0)
    return;
  struct xucred cr;
  socklen_t len = sizeof(cr);
  memset(&cr, 0, sizeof(cr));
  if (getsockopt(c, SOL_LOCAL, LOCAL_PEERCRED, &cr, &len) != 0 || cr.cr_version != XUCRED_VERSION) {
    close(c);
    return;
  }
  fcntl(c, F_SETFL, fcntl(c, F_GETFL) | O_NONBLOCK);
  fcntl(c, F_SETFD, FD_CLOEXEC);
  WGClient *client = [WGClient new];
  client->fd = c;
  client->uid = cr.cr_uid;
  client->pid = cr.cr_pid;
  client->in = [NSMutableData data];
  client->out = [NSMutableData data];
  [clients addObject:client];
  [[NSRunLoop currentRunLoop] addEvent:(void *)(intptr_t)c type:ET_RDESC watcher:client forMode:NSDefaultRunLoopMode];
}

@end

BOOL WGServerStart(void)
{
  started = WGNow();
  clients = [NSMutableSet set];
  const int fd = socket(AF_UNIX, SOCK_STREAM, 0);
  struct sockaddr_un sun;
  memset(&sun, 0, sizeof(sun));
  sun.sun_family = AF_UNIX;
  strlcpy(sun.sun_path, WG_SOCKET_PATH, sizeof(sun.sun_path));
  unlink(WG_SOCKET_PATH);
  const mode_t old = umask(0);
  const BOOL ok = fd >= 0 && bind(fd, (struct sockaddr *)&sun, sizeof(sun)) == 0;
  umask(old);
  if (!ok || chmod(WG_SOCKET_PATH, 0666) != 0 || listen(fd, 16) != 0) {
    NSLog(@"%s: %s", WG_SOCKET_PATH, strerror(errno));
    if (fd >= 0)
      close(fd);
    return NO;
  }
  fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
  fcntl(fd, F_SETFD, FD_CLOEXEC);
  listener = [WGListener new];
  listener->fd = fd;
  [[NSRunLoop currentRunLoop] addEvent:(void *)(intptr_t)fd type:ET_RDESC watcher:listener
                               forMode:NSDefaultRunLoopMode];
  return YES;
}

void WGServerStop(void)
{
  if (!listener)
    return;
  [[NSRunLoop currentRunLoop] removeEvent:(void *)(intptr_t)listener->fd type:ET_RDESC
                                  forMode:NSDefaultRunLoopMode all:YES];
  close(listener->fd);
  unlink(WG_SOCKET_PATH);
  for (WGClient *c in [clients allObjects])
    [c close];
  listener = nil;
}
