/* whitegated for Gershwin (NextBSD): what its parts share.
 *
 * whitegated notes which program opens which connection, to where, and
 * how much it carries; which programs wait for connections; and keeps
 * who may connect from outside (pf); and, with divert(4) in the kernel
 * (nextbsd-kernel#475), which programs may connect out. Started
 * by launchd as root; asked by WhiteGate's programs over a Unix socket
 * (Server.m, ../Common/WGMessage.h). */
#import <Foundation/Foundation.h>

#include <stdint.h>
#include <sys/types.h>

/* A connection as seen from here: ports in host byte order, addresses as
 * 4 or 16 bytes. */
typedef struct {
  int family;    /* AF_INET or AF_INET6 */
  uint8_t proto; /* IPPROTO_TCP or IPPROTO_UDP */
  uint8_t local[16], remote[16];
  uint16_t lport, rport;
} WGTuple;

/* The TCP states the parts ask for (the kernel's, netinet/tcp_fsm.h). */
#define WG_TCP_LISTEN 1      /* TCPS_LISTEN */
#define WG_TCP_SYN_SENT 2    /* TCPS_SYN_SENT */
#define WG_TCP_ESTABLISHED 4 /* TCPS_ESTABLISHED */

/* A socket of the computer: sid is Sock.m's number for it. */
typedef struct {
  WGTuple t;
  uint8_t state;
  uint32_t sid;
  uid_t uid;
} WGSock;

/* --- Net.m --- */
NSString *WGAddrString(int family, const uint8_t *addr);
BOOL WGAddrIsLoopback(int family, const uint8_t *addr);
BOOL WGAddrIsLAN(int family, const uint8_t *addr);
BOOL WGAddrIsAny(int family, const uint8_t *addr);
/* A link-local IPv6 address without the interface the kernel puts in it. */
void WGClearScope(int family, uint8_t *addr);
NSString *WGProtoName(uint8_t proto);
BOOL WGParsePacket(const uint8_t *p, int len, WGTuple *t, const uint8_t **l4, int *l4len,
                   const uint8_t **src, const uint8_t **dst);
void WGTupleFill(WGTuple *t, const uint8_t *src, const uint8_t *dst, const uint8_t *l4, BOOL out);
/* Seconds since 1970, and a clock that only goes forward (µs). */
int64_t WGNow(void);
int64_t WGMonotonic(void);

/* --- Proc.m: the program behind a socket --- */
@interface WGProc : NSObject <NSCopying>
@property (nonatomic) int pid;
@property (nonatomic) int64_t uid; /* -1: not known */
@property (nonatomic, copy) NSString *exe, *comm, *cmdline;
@property (nonatomic, copy) NSString *kind;  /* "app", "system", "unknown" or "none" */
@property (nonatomic, copy) NSString *appID; /* what records are grouped by */
@property (nonatomic, copy) NSString *desktop, *name, *nameJa, *icon;
@property (nonatomic) BOOL browser;
+ (WGProc *)forPID:(int)pid;
/* From what is known of a process that may have ended (Trace.m). */
+ (WGProc *)withPID:(int)pid exe:(NSString *)exe argv:(NSArray *)argv uid:(int64_t)uid ppid:(int)ppid
               comm:(NSString *)comm;
+ (WGProc *)forSocket:(uint32_t)sid;
/* A stand-in: "(system)" or "(unknown)". */
+ (WGProc *)unknownWithUID:(int64_t)uid;
+ (WGProc *)named:(NSString *)app name:(NSString *)name kind:(NSString *)kind;
/* As the answers give a program: app, kind, name, ... */
- (NSMutableDictionary *)plist;
@end
NSString *WGExeOfPID(int pid);
/* The program of a connection: the service it came to, the process holding
 * its socket (sid, 0 if none), the one DTrace saw send, or the DHCP client.
 * nil if none yet; with last, a stand-in instead. */
WGProc *WGProcOf(const WGTuple *t, uint32_t sid, uid_t uid, BOOL last);

/* --- Trace.m: who sends, as it happens (dtrace) --- */
void WGTraceStart(void);
void WGTraceStop(void);
/* The program DTrace saw open this connection from here, or nil. */
WGProc *WGTraceProc(const WGTuple *t);

/* --- AppInfo.m: what to call a program --- */
void WGAppInfoInit(void);
void WGAppInfoFill(WGProc *p);
/* The .app bundle a program is in, or nil. */
NSString *WGBundleOf(NSString *exe);

/* --- Sock.m: the sockets (net.inet.*.pcblist) and who holds them --- */
void WGSockInit(void);
/* Sockets of one family and protocol in the given states (1 << WG_TCP_*;
 * UDP sockets have no state). An NSData of WGSock. */
NSData *WGSockDump(int family, uint8_t proto, uint32_t states);
BOOL WGSockLookup(const WGTuple *t, uint32_t *sid, uid_t *uid);
int WGPIDOfSocket(uint32_t sid);
void WGFilesRefresh(BOOL now);

/* --- DNS.m: names of addresses, from the DNS answers seen --- */
void WGDNSFeed(const uint8_t *msg, size_t len);
NSString *WGDNSName(int family, const uint8_t *addr);
void WGDNSRemember(NSString *ip, NSString *name);
NSUInteger WGDNSCount(void);

/* --- State.m: the files in the state folder --- */
/* name.plist, or (once, then written as name.plist) name.json of the
 * versions before; nil if neither. */
id WGStateLoad(NSString *name);
BOOL WGStateSave(NSString *name, id plist);
NSString *WGStateDir(void);
void WGStateInit(NSString *dir);
/* "log" (recording) or "off". */
NSString *WGMode(void);
void WGSetMode(NSString *mode);

/* --- Store.m: what was seen, by program, direction and other end --- */
void WGStoreInit(void);
void WGStoreAdd(WGProc *p, NSString *dir, const WGTuple *t, NSString *host);
NSArray *WGStoreList(void);
void WGStoreClear(void);
void WGStoreSave(void);

/* --- Notes.m: what the person had an AI explain about a program --- */
void WGNotesInit(void);
BOOL WGNotesSave(NSString *app, NSString *answer, NSString *source, NSString **error);
NSDictionary *WGNotesAll(void);

/* --- Traffic.m: bytes over time (traffic.sqlite) --- */
BOOL WGTrafficInit(NSString *path);
BOOL WGTrafficReady(void);
/* target: proto, dir, remote, port, ip, host, host_from, place. */
void WGTrafficAdd(int64_t t, WGProc *p, NSDictionary *target, int64_t rx, int64_t tx, BOOL newFlow);
BOOL WGTrafficFlush(void);
void WGTrafficClear(void);
void WGTrafficUsage(int64_t t, double cpu, int64_t memory, int64_t flows);
NSDictionary *WGTrafficTotals(NSDictionary *args, uid_t uid, BOOL admin, NSString **error);
NSDictionary *WGTrafficSeries(NSDictionary *args, uid_t uid, BOOL admin, NSString **error);

/* --- Flows.m: the packets on the interfaces (bpf) --- */
BOOL WGFlowsStart(void);
void WGFlowsStop(void);
NSDictionary *WGFlowsUsage(void);

/* --- PF.m: who may connect from outside --- */
void WGPFInit(void);
BOOL WGPFApply(void);
void WGPFRemove(void);
NSDictionary *WGPFState(BOOL admin);
void WGPFSetOn(BOOL on);
BOOL WGPFSetRule(NSString *app, NSString *accept, unsigned minutes, NSString **error);

/* --- Divert.m: which programs may connect out (divert(4)) --- */
void WGDivertInit(void);
void WGDivertStop(void);
/* The anchor's rules that divert new connections going out, or "". */
NSString *WGDivertRules(NSString *onIfs);
BOOL WGDivertWanted(void);
BOOL WGDivertSetOn(BOOL on);
/* log (nothing stopped), normal (asks) or hard (refuses what is not
 * allowed). */
NSString *WGDivertMode(void);
BOOL WGDivertSetMode(NSString *mode);
NSUInteger WGDivertAllowRecorded(void);
/* allow, lan, deny, or ask (the choice forgotten); answering, once or
 * deny-once. */
BOOL WGDivertSetRule(NSString *app, NSString *verdict, NSString **error);
NSDictionary *WGDivertState(void);
/* WhiteGate's window asks: the questions waiting for an answer. */
NSArray *WGDivertAsk(void);

/* --- Server.m: the socket WhiteGate's programs ask on --- */
BOOL WGServerStart(void);
void WGServerStop(void);
/* Whether uid is an administrator: root, or in the group wheel. */
BOOL WGAdministrator(uid_t uid);
