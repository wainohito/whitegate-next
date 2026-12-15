/* WhiteGate: how whitegated and its programs talk.
 *
 * whitegated (root) listens on a Unix domain socket, WG_SOCKET_PATH. A
 * program connects, sends one request and reads one reply on the same
 * connection, and may send the next. Each message is 4 bytes of length
 * (big-endian) and a property list of that many bytes:
 *
 *   request: { method = "GetStatus"; args = ( ... ); }
 *   reply:   { result = ...; }  or  { error = "..."; code = "NotAllowed"; }
 *
 * Who asks is known from the socket (LOCAL_PEERCRED): whitegated decides
 * from that who may change what. */
#import <Foundation/Foundation.h>

#define WG_SOCKET_PATH "/var/run/whitegate.sock"
#define WG_MESSAGE_MAX (64 * 1024 * 1024)

/* Writes one message; NO with *error set when it cannot. */
BOOL WGWriteMessage(int fd, id plist, NSString **error);

/* Reads one message: nil at the end of the connection (*error nil) or on
 * an error (*error set). */
id WGReadMessage(int fd, NSString **error);
