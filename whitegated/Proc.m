/* From a socket to the program behind it, through sysctl (kern.proc.*). */
#import "WG.h"

#include <ctype.h>
#include <string.h>
#include <sys/types.h>
#include <sys/sysctl.h>
#include <sys/user.h>
#include <netinet/in.h>

@implementation WGProc

- (instancetype)init
{
  if ((self = [super init]))
    _uid = -1;
  return self;
}

- (id)copyWithZone:(NSZone *)zone
{
  WGProc *c = [[WGProc allocWithZone:zone] init];
  c.pid = _pid;
  c.uid = _uid;
  c.exe = _exe;
  c.comm = _comm;
  c.cmdline = _cmdline;
  c.kind = _kind;
  c.appID = _appID;
  c.desktop = _desktop;
  c.name = _name;
  c.nameJa = _nameJa;
  c.icon = _icon;
  c.browser = _browser;
  return c;
}

+ (WGProc *)unknownWithUID:(int64_t)uid
{
  WGProc *p = [[WGProc alloc] init];
  p.uid = uid;
  p.kind = uid >= 0 && uid < 1000 ? @"system" : @"unknown";
  p.appID = uid == 0 ? @"(system)" : @"(unknown)";
  p.name = p.appID;
  return p;
}

+ (WGProc *)named:(NSString *)app name:(NSString *)name kind:(NSString *)kind
{
  WGProc *p = [self unknownWithUID:-1];
  p.appID = app;
  p.name = name;
  p.kind = kind;
  return p;
}

static void Put(NSMutableDictionary *d, NSString *k, NSString *v)
{
  if (v)
    d[k] = v;
}

- (NSMutableDictionary *)plist
{
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  Put(d, @"app", _appID);
  Put(d, @"kind", _kind);
  Put(d, @"name", _name);
  Put(d, @"name_ja", _nameJa);
  Put(d, @"desktop", _desktop);
  Put(d, @"icon", _icon);
  Put(d, @"exe", _exe);
  Put(d, @"cmdline", _cmdline);
  if (_browser)
    d[@"browser"] = @YES;
  if (_uid >= 0)
    d[@"uid"] = @(_uid);
  if (_pid)
    d[@"pid"] = @(_pid);
  return d;
}

/* Interpreters: the script they run names the program better. */
static BOOL Interpreter(const char *base)
{
  static const char *const names[] = { "python", "perl", "ruby", "node", "bash", "sh", "dash", "zsh", "lua",
                                       "php", "tclsh", "wish", NULL };
  for (int i = 0; names[i]; i++) {
    const size_t n = strlen(names[i]);
    if (strncmp(base, names[i], n) == 0 && (base[n] == 0 || isdigit((unsigned char)base[n]) || base[n] == '.'))
      return YES;
  }
  return NO;
}

/* The arguments of a process. */
static NSArray *ArgsOf(int pid)
{
  int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ARGS, pid };
  size_t len = 0;
  if (sysctl(mib, 4, NULL, &len, NULL, 0) != 0 || len == 0)
    return @[];
  NSMutableData *buf = [NSMutableData dataWithLength:len + 1];
  if (sysctl(mib, 4, [buf mutableBytes], &len, NULL, 0) != 0)
    return @[];
  NSMutableArray *args = [NSMutableArray array];
  const char *b = [buf bytes];
  for (size_t i = 0; i < len; i += strlen(b + i) + 1) {
    NSString *a = [NSString stringWithUTF8String:b + i];
    if (a)
      [args addObject:a];
  }
  return args;
}

static BOOL ProcInfo(int pid, struct kinfo_proc *kp)
{
  int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, pid };
  size_t len = sizeof(*kp);
  return sysctl(mib, 4, kp, &len, NULL, 0) == 0 && len == sizeof(*kp);
}

static BOOL UnderAny(NSString *exe, NSArray *dirs)
{
  for (NSString *d in dirs) {
    if ([exe hasPrefix:d])
      return YES;
  }
  return NO;
}

/* Where a program of this name is in the system's folders, for one that
 * ended before its file was known (comm is at most 19 characters). */
static NSString *StandardPath(NSString *comm)
{
  if (![comm length] || [comm rangeOfString:@"/"].location != NSNotFound)
    return nil;
  static NSArray *dirs;
  if (!dirs)
    dirs = @[ @"/bin", @"/sbin", @"/usr/bin", @"/usr/sbin", @"/usr/libexec", @"/libexec", @"/usr/local/bin",
              @"/usr/local/sbin", @"/usr/local/libexec", @"/System/Library/Tools" ];
  NSFileManager *fm = [NSFileManager defaultManager];
  for (NSString *d in dirs) {
    NSString *path = [d stringByAppendingPathComponent:comm];
    if ([fm isExecutableFileAtPath:path])
      return path;
  }
  return nil;
}

+ (WGProc *)forPID:(int)pid
{
  struct kinfo_proc kp;
  if (pid <= 0 || !ProcInfo(pid, &kp))
    return nil;
  return [self withPID:pid
                   exe:WGExeOfPID(pid)
                  argv:ArgsOf(pid)
                   uid:kp.ki_uid
                  ppid:kp.ki_ppid
                  comm:[NSString stringWithUTF8String:kp.ki_comm]];
}

+ (WGProc *)withPID:(int)pid exe:(NSString *)exe argv:(NSArray *)argv uid:(int64_t)uid ppid:(int)ppid
               comm:(NSString *)comm
{
  WGProc *p = [[WGProc alloc] init];
  p.pid = pid;
  p.uid = uid;
  p.comm = comm;
  p.exe = exe;
  if ([argv count]) {
    NSMutableString *joined = [NSMutableString string];
    for (NSString *a in argv) {
      if ([joined length] >= 300)
        break;
      if ([joined length])
        [joined appendString:@" "];
      [joined appendString:a];
    }
    p.cmdline = joined;
  }
  if (!p.exe)
    p.exe = [argv count] && [argv[0] hasPrefix:@"/"] ? argv[0] : StandardPath(comm);
  if (!p.exe)
    p.exe = [argv count] ? argv[0] : comm;
  if (Interpreter([[p.exe lastPathComponent] UTF8String])) {
    for (NSUInteger i = 1; i < [argv count]; i++) {
      NSString *a = argv[i];
      if ([a hasPrefix:@"-"]) {
        if ([a isEqual:@"-c"] || [a isEqual:@"-m"])
          break;
        continue;
      }
      BOOL dir = NO;
      if ([a rangeOfString:@"/"].location != NSNotFound &&
          [[NSFileManager defaultManager] fileExistsAtPath:a isDirectory:&dir] && !dir)
        p.exe = a;
      break;
    }
  }
  /* A person's programs are apps; a system account's, a program from a
   * folder of the system's services (sshd-session runs as the person who
   * logged in), or one started by launchd (parent 1) from a system
   * folder, the system's. */
  static NSArray *services, *system;
  if (!services) {
    services = @[ @"/sbin/", @"/usr/sbin/", @"/usr/libexec/", @"/libexec/", @"/System/Library/Tools/",
                  @"/usr/local/sbin/", @"/usr/local/libexec/" ];
    system = @[ @"/sbin/", @"/usr/sbin/", @"/usr/libexec/", @"/bin/", @"/usr/bin/", @"/System/Library/CoreServices/",
                @"/System/Library/Tools/", @"/System/Library/Libraries/", @"/usr/local/sbin/", @"/usr/local/libexec/" ];
  }
  const BOOL byLaunchd = ppid == 1;
  const BOOL sys = (p.uid >= 0 && p.uid < 1000) || UnderAny(p.exe, services) ||
                   (byLaunchd && UnderAny(p.exe, system) && [p.exe rangeOfString:@".app/"].location == NSNotFound);
  p.kind = sys ? @"system" : @"app";
  WGAppInfoFill(p);
  /* A GNUstep application is its bundle, whichever program in it runs. */
  p.appID = WGBundleOf(p.exe) ?: p.exe;
  return p;
}

+ (WGProc *)forSocket:(uint32_t)sid
{
  const int pid = sid ? WGPIDOfSocket(sid) : 0;
  WGProc *p = pid ? [self forPID:pid] : nil;
  if (pid && !p) {
    /* Gone since kern.file was read: read it again. */
    WGFilesRefresh(YES);
    const int again = WGPIDOfSocket(sid);
    p = again && again != pid ? [self forPID:again] : nil;
  }
  return p;
}

@end

NSString *WGExeOfPID(int pid)
{
  int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PATHNAME, pid };
  char path[4096];
  size_t len = sizeof(path);
  if (sysctl(mib, 4, path, &len, NULL, 0) != 0 || len <= 1)
    return nil;
  path[sizeof(path) - 1] = 0;
  return [NSString stringWithUTF8String:path];
}

/* The programs waiting for TCP connections, by port: port -> sid. Read
 * again at most once a second. */
static NSDictionary *Listeners(void)
{
  static NSDictionary *cache;
  static int64_t readAt;
  const int64_t now = WGMonotonic();
  if (cache && now - readAt < 1000000)
    return cache;
  NSMutableDictionary *byPort = [NSMutableDictionary dictionary];
  const int families[] = { AF_INET, AF_INET6 };
  for (int f = 0; f < 2; f++) {
    NSData *socks = WGSockDump(families[f], IPPROTO_TCP, 1u << WG_TCP_LISTEN);
    const WGSock *s = [socks bytes];
    for (NSUInteger i = 0; i < [socks length] / sizeof(WGSock); i++) {
      if (!byPort[@(s[i].t.lport)])
        byPort[@(s[i].t.lport)] = @(s[i].sid);
    }
  }
  cache = byPort;
  readAt = now;
  return cache;
}

/* The DHCP client, for its answers: NextBSD's ipconfigd takes them
 * without a socket on the port, so no socket names it. */
static WGProc *DHCPClient(const WGTuple *t)
{
  const BOOL v4 = t->family == AF_INET && t->lport == 68 && t->rport == 67;
  const BOOL v6 = t->family == AF_INET6 && t->lport == 546 && t->rport == 547;
  if (t->proto != IPPROTO_UDP || !(v4 || v6))
    return nil;
  int mib[3] = { CTL_KERN, KERN_PROC, KERN_PROC_PROC };
  size_t len = 0;
  if (sysctl(mib, 3, NULL, &len, NULL, 0) != 0)
    return nil;
  len += len / 8;
  NSMutableData *buf = [NSMutableData dataWithLength:len];
  if (sysctl(mib, 3, [buf mutableBytes], &len, NULL, 0) != 0)
    return nil;
  const struct kinfo_proc *kp = [buf bytes];
  static const char *const clients[] = { "ipconfigd", "dhclient", "dhcpcd", NULL };
  for (int c = 0; clients[c]; c++) {
    for (size_t i = 0; i < len / sizeof(*kp); i++) {
      if (strcmp(kp[i].ki_comm, clients[c]) == 0) {
        WGProc *p = [WGProc forPID:kp[i].ki_pid];
        if (p)
          return p;
      }
    }
  }
  return nil;
}

WGProc *WGProcOf(const WGTuple *t, uint32_t sid, uid_t uid, BOOL last)
{
  WGProc *p = nil;
  /* A connection to a service here is the service's, whichever of its
   * processes took it (sshd, not sshd-session or sshd-auth): the program
   * WhiteGate lets in. */
  if (t->proto == IPPROTO_TCP) {
    NSNumber *listener = Listeners()[@(t->lport)];
    if (listener)
      p = [WGProc forSocket:[listener unsignedIntValue]];
  }
  if (!p && sid)
    p = [WGProc forSocket:sid];
  if (!p)
    p = WGTraceProc(t);
  if (!p)
    p = DHCPClient(t);
  if (!p && last)
    p = [WGProc unknownWithUID:sid ? (int64_t)uid : -1];
  return p;
}
