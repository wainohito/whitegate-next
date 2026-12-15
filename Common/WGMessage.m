#import "WGMessage.h"

#include <arpa/inet.h>
#include <errno.h>
#include <string.h>
#include <unistd.h>

static BOOL WriteAll(int fd, const uint8_t *p, size_t n)
{
  while (n > 0) {
    ssize_t w = write(fd, p, n);
    if (w < 0 && errno == EINTR)
      continue;
    if (w <= 0)
      return NO;
    p += w;
    n -= (size_t)w;
  }
  return YES;
}

/* n bytes, or NO: the end (*eof) or an error. */
static BOOL ReadAll(int fd, uint8_t *p, size_t n, BOOL *eof)
{
  size_t got = 0;
  *eof = NO;
  while (got < n) {
    ssize_t r = read(fd, p + got, n - got);
    if (r < 0 && errno == EINTR)
      continue;
    if (r == 0 && got == 0) {
      *eof = YES;
      return NO;
    }
    if (r <= 0)
      return NO;
    got += (size_t)r;
  }
  return YES;
}

BOOL WGWriteMessage(int fd, id plist, NSString **error)
{
  NSString *why = nil;
  NSData *body = [NSPropertyListSerialization dataFromPropertyList:plist
                                                            format:NSPropertyListBinaryFormat_v1_0
                                                  errorDescription:&why];
  if (!body) {
    *error = why ?: @"not a property list";
    return NO;
  }
  if ([body length] > WG_MESSAGE_MAX) {
    *error = @"message too long";
    return NO;
  }
  uint32_t n = htonl((uint32_t)[body length]);
  if (!WriteAll(fd, (const uint8_t *)&n, 4) || !WriteAll(fd, [body bytes], [body length])) {
    *error = [NSString stringWithUTF8String:strerror(errno)];
    return NO;
  }
  return YES;
}

id WGReadMessage(int fd, NSString **error)
{
  uint32_t n = 0;
  BOOL eof = NO;
  *error = nil;
  if (!ReadAll(fd, (uint8_t *)&n, 4, &eof)) {
    if (!eof)
      *error = errno ? [NSString stringWithUTF8String:strerror(errno)] : @"connection closed";
    return nil;
  }
  n = ntohl(n);
  if (n == 0 || n > WG_MESSAGE_MAX) {
    *error = @"bad message length";
    return nil;
  }
  NSMutableData *body = [NSMutableData dataWithLength:n];
  if (!ReadAll(fd, [body mutableBytes], n, &eof)) {
    *error = @"message cut short";
    return nil;
  }
  NSString *why = nil;
  id plist = [NSPropertyListSerialization propertyListFromData:body
                                              mutabilityOption:NSPropertyListImmutable
                                                        format:NULL
                                              errorDescription:&why];
  if (!plist)
    *error = why ?: @"not a property list";
  return plist;
}
