/* The local time zone's name, for GNUstep. GNUstep takes it from TZ, or
 * from /etc/localtime when that is a link into /usr/share/zoneinfo. The
 * installer's tzsetup (FreeBSD's) copies the zone file instead, and keeps
 * its name in /var/db/zoneinfo: without TZ, GNUstep then compares the
 * zone files one by one, and warns at every start that the time zone has
 * no name. WGTimeZoneFromSystem, first thing in main, sets TZ from
 * /var/db/zoneinfo when TZ is not set and /etc/localtime is no link (the
 * same zone either way, for libc too). */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static inline void WGTimeZoneFromSystem(void)
{
  struct stat st;
  if (getenv("TZ") || (lstat("/etc/localtime", &st) == 0 && S_ISLNK(st.st_mode)))
    return;
  FILE *f = fopen("/var/db/zoneinfo", "r");
  if (!f)
    return;
  char name[128], path[192];
  if (fgets(name, sizeof(name), f)) {
    name[strcspn(name, "\r\n")] = 0;
    snprintf(path, sizeof(path), "/usr/share/zoneinfo/%s", name);
    if (name[0] && name[0] != '/' && !strstr(name, "..") && access(path, R_OK) == 0)
      setenv("TZ", name, 0);
  }
  fclose(f);
}
