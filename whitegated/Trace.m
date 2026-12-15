/* Who sent what, as it happens, from DTrace (compiled into NextBSD's
 * kernel).
 *
 * A program is named from the socket that holds its connection (Sock.m),
 * but a short one is gone before whitegated looks: a DNS question is asked
 * and answered in a few milliseconds, and host, fetch or a script's curl
 * end soon after. The kernel knows who sends at the moment it sends, so
 * dtrace(1) reports, for each new connection from here, the process, its
 * parent and its user, and for each program started, the file it runs and
 * its arguments. From these a program is named after it is gone.
 *
 * dtrace runs as whitegated's child and ends with it (the proc:::exit
 * clause). Without it (no dtrace, or the kernel refuses), connections are
 * named from their sockets only, as before. */
#import "WG.h"

#include <netinet/in.h>
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <string.h>
#include <unistd.h>

#define DTRACE @"/usr/sbin/dtrace"
#define SEND_KEEP 120     /* seconds a connection's sender is kept */
#define EXEC_KEEP 600     /* seconds a program start is kept after it ended */
#define RESTART_AFTER 30  /* seconds before dtrace is started again */
#define LINE_MAX_LEN 4096

static NSTask *task;
static int readFd = -1;
static NSMutableData *pendingBytes;
/* "proto lport remote rport" -> sender: pid, ppid, uid, comm, at. */
static NSMutableDictionary *senders;
/* pid -> program started: path, args, ppid, uid, comm, at. */
static NSMutableDictionary *starts;
static int64_t lastPrune;
static BOOL stopping;

static NSString *Script(void)
{
  /* tcp:::connect-request and udp:::send fire in the sending thread, so
   * pid and execname are the sender's. UDP is summed in the kernel and
   * reported twice a second, so a busy sender costs one line. dtrace reads
   * the kernel's buffers (one per CPU) twice a second too: more often
   * costs more than the rest of whitegated. The buffers are small: each is
   * one per CPU, and DTrace's own sizes (4 MB) would hold about 250 MB of
   * the kernel's memory on 16 CPUs for a few lines a second. */
  return [NSString stringWithFormat:@
    "#pragma D option quiet\n"
    "#pragma D option switchrate=2hz\n"
    "#pragma D option aggrate=2hz\n"
    "#pragma D option bufsize=64k\n"
    "#pragma D option aggsize=128k\n"
    "#pragma D option dynvarsize=256k\n"
    "proc:::exec { self->path = stringof(args[0]); }\n"
    "proc:::exec-success /self->path != NULL/ {\n"
    "  printf(\"E\\t%%d\\t%%d\\t%%d\\t%%s\\t%%s\\t%%s\\n\", pid, ppid, uid, execname, self->path,\n"
    "         curpsinfo->pr_psargs);\n"
    "  self->path = 0;\n"
    "}\n"
    "proc:::exec-failure { self->path = 0; }\n"
    "tcp:::connect-request {\n"
    "  printf(\"C\\ttcp\\t%%d\\t%%d\\t%%d\\t%%s\\t%%d\\t%%s\\t%%d\\n\", pid, ppid, uid, execname,\n"
    "         args[4]->tcp_sport, args[2]->ip_daddr, args[4]->tcp_dport);\n"
    "}\n"
    "udp:::send {\n"
    "  @u[pid, ppid, uid, execname, args[4]->udp_sport, args[2]->ip_daddr, args[4]->udp_dport] = count();\n"
    "}\n"
    "tick-500ms {\n"
    "  printa(\"C\\tudp\\t%%d\\t%%d\\t%%d\\t%%s\\t%%d\\t%%s\\t%%d\\t%%@d\\n\", @u);\n"
    "  trunc(@u);\n"
    "}\n"
    "proc:::exit /pid == %d/ { exit(0); }\n",
    (int)getpid()];
}

static NSString *Key(uint8_t proto, uint16_t lport, NSString *remote, uint16_t rport)
{
  return [NSString stringWithFormat:@"%@ %u %@ %u", WGProtoName(proto), lport, remote, rport];
}

/* An address as dtrace prints it, the way Net.m writes it. */
static NSString *Normal(NSString *text)
{
  uint8_t a[16];
  if (inet_pton(AF_INET, [text UTF8String], a) == 1)
    return WGAddrString(AF_INET, a);
  if (inet_pton(AF_INET6, [text UTF8String], a) == 1)
    return WGAddrString(AF_INET6, a);
  return text;
}

static void Line(NSString *line)
{
  NSArray *f = [line componentsSeparatedByString:@"\t"];
  NSNumber *now = @(WGNow());
  if ([f count] >= 7 && [f[0] isEqual:@"E"]) {
    starts[@([f[1] intValue])] = @{ @"ppid" : @([f[2] intValue]), @"uid" : @([f[3] longLongValue]),
                                    @"comm" : f[4], @"path" : f[5], @"args" : f[6], @"at" : now };
  } else if ([f count] >= 10 && [f[0] isEqual:@"C"]) {
    const uint8_t proto = [f[1] isEqual:@"tcp"] ? IPPROTO_TCP : IPPROTO_UDP;
    NSString *key = Key(proto, (uint16_t)[f[6] intValue], Normal(f[7]), (uint16_t)[f[8] intValue]);
    senders[key] = @{ @"pid" : @([f[2] intValue]), @"ppid" : @([f[3] intValue]),
                      @"uid" : @([f[4] longLongValue]), @"comm" : f[5], @"at" : now };
  }
}

static BOOL Alive(int pid)
{
  return pid > 0 && (kill(pid, 0) == 0 || errno == EPERM);
}

static void Prune(void)
{
  const int64_t now = WGNow();
  if (now - lastPrune < 30)
    return;
  lastPrune = now;
  for (NSString *k in [senders allKeys]) {
    if (now - [senders[k][@"at"] longLongValue] > SEND_KEEP)
      [senders removeObjectForKey:k];
  }
  for (NSNumber *pid in [starts allKeys]) {
    if (now - [starts[pid][@"at"] longLongValue] > EXEC_KEEP && !Alive([pid intValue]))
      [starts removeObjectForKey:pid];
  }
}

@interface WGTraceReader : NSObject <RunLoopEvents>
@end

static void Start(void);

@implementation WGTraceReader

+ (void)restart:(NSTimer *)timer
{
  if (!stopping && !task)
    Start();
}

- (void)receivedEvent:(void *)data type:(RunLoopEventType)type extra:(void *)extra forMode:(NSString *)mode
{
  uint8_t buf[16384];
  ssize_t n;
  while ((n = read(readFd, buf, sizeof(buf))) > 0)
    [pendingBytes appendBytes:buf length:(NSUInteger)n];
  /* Whole lines only; a part stays for the next read. */
  const char *b = [pendingBytes bytes];
  const NSUInteger len = [pendingBytes length];
  NSUInteger from = 0;
  for (NSUInteger i = 0; i < len; i++) {
    if (b[i] != '\n')
      continue;
    NSString *line = [[NSString alloc] initWithBytes:b + from length:i - from encoding:NSUTF8StringEncoding];
    if (line)
      Line(line);
    from = i + 1;
  }
  [pendingBytes replaceBytesInRange:NSMakeRange(0, from) withBytes:NULL length:0];
  if ([pendingBytes length] > LINE_MAX_LEN)
    [pendingBytes setLength:0];
  Prune();
  if (n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR)) {
    /* dtrace ended. */
    [[NSRunLoop currentRunLoop] removeEvent:(void *)(intptr_t)readFd type:ET_RDESC
                                    forMode:NSDefaultRunLoopMode all:YES];
    close(readFd);
    readFd = -1;
    if ([task isRunning])
      [task terminate];
    task = nil;
    if (!stopping) {
      NSLog(@"dtrace ended: short connections are named from their sockets only, until it starts again");
      [NSTimer scheduledTimerWithTimeInterval:RESTART_AFTER target:[WGTraceReader class]
                                     selector:@selector(restart:) userInfo:nil repeats:NO];
    }
  }
}

@end

static WGTraceReader *reader;

static void Start(void)
{
  if (![[NSFileManager defaultManager] isExecutableFileAtPath:DTRACE]) {
    NSLog(@"no %@: short connections are named from their sockets only", DTRACE);
    return;
  }
  NSPipe *pipe = [NSPipe pipe];
  task = [NSTask new];
  [task setLaunchPath:DTRACE];
  [task setArguments:@[ @"-n", Script() ]];
  [task setStandardOutput:pipe];
  [task setStandardError:[NSFileHandle fileHandleWithNullDevice]];
  [task setStandardInput:[NSFileHandle fileHandleWithNullDevice]];
  @try {
    [task launch];
  } @catch (NSException *e) {
    NSLog(@"cannot start dtrace: %@", [e reason]);
    task = nil;
    return;
  }
  readFd = dup([[pipe fileHandleForReading] fileDescriptor]);
  [[pipe fileHandleForReading] closeFile];
  fcntl(readFd, F_SETFL, fcntl(readFd, F_GETFL) | O_NONBLOCK);
  [[NSRunLoop currentRunLoop] addEvent:(void *)(intptr_t)readFd type:ET_RDESC watcher:reader
                               forMode:NSDefaultRunLoopMode];
}

void WGTraceStart(void)
{
  senders = [NSMutableDictionary dictionary];
  starts = [NSMutableDictionary dictionary];
  pendingBytes = [NSMutableData data];
  reader = [WGTraceReader new];
  Start();
}

void WGTraceStop(void)
{
  stopping = YES;
  if ([task isRunning])
    [task terminate];
}

/* The file a process ran: as it was started, else its parent's when it
 * was forked from it without starting another program, else the running
 * process's. nil if none is known. */
static NSString *PathOf(int pid, int ppid, NSString *comm)
{
  NSDictionary *s = starts[@(pid)];
  if ([s[@"path"] hasPrefix:@"/"])
    return s[@"path"];
  if (!s) {
    NSDictionary *ps = starts[@(ppid)];
    if ([ps[@"path"] hasPrefix:@"/"] && [ps[@"comm"] isEqual:comm])
      return ps[@"path"];
    NSString *exe = Alive(ppid) ? WGExeOfPID(ppid) : nil;
    if (exe && [[exe lastPathComponent] hasPrefix:comm])
      return exe;
  }
  return nil;
}

WGProc *WGTraceProc(const WGTuple *t)
{
  if (!senders)
    return nil;
  NSDictionary *s = senders[Key(t->proto, t->lport, WGAddrString(t->family, t->remote), t->rport)];
  if (!s)
    return nil;
  const int pid = [s[@"pid"] intValue], ppid = [s[@"ppid"] intValue];
  NSString *comm = s[@"comm"];
  /* Still running (and not a new process with the same number). */
  WGProc *p = [WGProc forPID:pid];
  if (p && [p.comm isEqual:comm])
    return p;
  NSDictionary *started = starts[@(pid)];
  NSArray *argv = [started[@"args"] length] ? [started[@"args"] componentsSeparatedByString:@" "] : nil;
  return [WGProc withPID:pid
                     exe:PathOf(pid, ppid, comm)
                    argv:argv
                     uid:[s[@"uid"] longLongValue]
                    ppid:ppid
                    comm:comm];
}
