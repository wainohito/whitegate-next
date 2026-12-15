#import "WGService.h"
#import "WGMessage.h"

#include <errno.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

@implementation WGService

+ (BOOL)installed
{
  NSFileManager *fm = [NSFileManager defaultManager];
  /* gmake install (Build), and the package (/usr/local: NextBSD's pkg
   * puts a package that is not NextBSD's own only there). */
  return [fm fileExistsAtPath:@"/Local/Library/WhiteGate/whitegated"] ||
         [fm fileExistsAtPath:@"/usr/local/libexec/whitegate/whitegated"];
}

static NSString *Errno(void)
{
  return [NSString stringWithUTF8String:strerror(errno)];
}

+ (id)call:(NSString *)method args:(NSArray *)args problem:(NSString **)problem detail:(NSString **)detail
{
  NSString *p = nil, *d = @"";
  id result = nil;
  int fd = socket(AF_UNIX, SOCK_STREAM, 0);
  struct sockaddr_un sun;
  memset(&sun, 0, sizeof(sun));
  sun.sun_family = AF_UNIX;
  strlcpy(sun.sun_path, WG_SOCKET_PATH, sizeof(sun.sun_path));
  if (fd < 0) {
    p = @"error";
    d = Errno();
  } else if (connect(fd, (struct sockaddr *)&sun, sizeof(sun)) != 0) {
    p = [self installed] ? @"stopped" : @"missing";
    d = Errno();
  } else {
    struct timeval tv = { 30, 0 };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
    NSDictionary *request = args ? @{ @"method" : method, @"args" : args } : @{ @"method" : method };
    NSString *why = nil;
    NSDictionary *reply = nil;
    if (WGWriteMessage(fd, request, &why))
      reply = WGReadMessage(fd, &why);
    if (![reply isKindOfClass:[NSDictionary class]]) {
      p = @"stopped";
      d = why ?: @"no answer";
    } else if (reply[@"error"]) {
      p = [reply[@"code"] isEqual:@"NotAllowed"] ? @"refused" : @"error";
      d = [reply[@"error"] description];
    } else {
      result = reply[@"result"] ?: [NSNull null];
    }
  }
  if (fd >= 0)
    close(fd);
  if (problem)
    *problem = p;
  if (detail)
    *detail = d;
  return result;
}

@end
