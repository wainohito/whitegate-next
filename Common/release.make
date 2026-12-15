# The version the about panel shows, for WhiteGate.app and Olaireky.app.
#
# Gershwin's gnustep-make runs plistupdate on each application's
# Info-gnustep.plist, which sets ApplicationRelease to the day of the build
# and NSBuildVersion to the commit, looked up with /usr/bin/git only (NextBSD
# has git in /usr/local/bin), or else to "dev". Put WhiteGate's version and
# its commit there instead, and leave the commit out when the build is not
# from a git checkout. Include this after application.make.

WG_RELEASE := $(shell cat ../VERSION)
WG_COMMIT := $(shell git -C .. rev-parse --short HEAD 2>/dev/null)
WG_INFO_PLIST = $(APP_NAME).app/Resources/Info-gnustep.plist

after-all::
	-@if command -v plistupdate >/dev/null 2>&1; then \
	  if [ -n "$(WG_COMMIT)" ]; then \
	    plistupdate -q -d $(WG_RELEASE) -b $(WG_COMMIT) $(WG_INFO_PLIST); \
	  else \
	    plistupdate -q -n -d $(WG_RELEASE) $(WG_INFO_PLIST) && \
	    sed -i '' 's/ NSBuildVersion = dev;//' $(WG_INFO_PLIST); \
	  fi; \
	fi
