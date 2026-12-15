# WhiteGate for Gershwin (NextBSD), everything with one gmake (Build.app
# runs it so):
#   gmake && sudo -E gmake install
#
#   WhiteGate.app, Olaireky.app     /System/Applications
#   WhiteGate.gsmenuextra           /System/Library/MenuExtras
#   whitegated (a LaunchDaemon)     /Local/Library/WhiteGate
#   whitegatectl                    /Local/bin
# The records stay in /Local/Library/WhiteGate/State, which every boot
# environment shares; uninstalling leaves them. Installing does not turn on
# pf: choose Manage... in WhiteGate's Waiting for connections tab.

# The windows; Build.app takes the application's name from the first.
SUBPROJECTS = WhiteGate Olaireky MenuExtra whitegatectl whitegated

VERSION != cat VERSION

# Where GNUstep's makefiles are, also in a shell without GNUstep.sh.
ifeq ($(GNUSTEP_MAKEFILES),)
GNUSTEP_MAKEFILES := $(shell gnustep-config --variable=GNUSTEP_MAKEFILES 2>/dev/null)
endif
ifeq ($(GNUSTEP_MAKEFILES),)
GNUSTEP_MAKEFILES := $(firstword $(wildcard /System/Library/Makefiles))
endif
ifeq ($(GNUSTEP_MAKEFILES),)
$(error GNUstep's makefiles were not found: run . /System/Library/Makefiles/GNUstep.sh first)
endif
# GNUstep's tools (plmerge and the like) are on the PATH only after GNUstep.sh.
GS = . $(GNUSTEP_MAKEFILES)/GNUstep.sh &&
DOMAIN = GNUSTEP_INSTALLATION_DOMAIN=SYSTEM
APPS = WhiteGate Olaireky MenuExtra

LIBEXEC = /Local/Library/WhiteGate
STATE = $(LIBEXEC)/State
BIN = /Local/bin
DAEMONS = /Local/Library/LaunchDaemons
PLIST = $(DAEMONS)/org.whitegate.daemon.plist
# What WhiteGate 0.3 (glib and D-Bus) put there besides.
OLD = /usr/local/etc/dbus-1/system.d/org.whitegate.Daemon1.conf

all:
	$(GS) for d in $(SUBPROJECTS); do $(MAKE) -C $$d all WG_VERSION=$(VERSION) || exit 1; done

install:
	@for p in whitegate olaireky; do \
	  if pkg info -e $$p 2>/dev/null; then \
	    echo "$$p is installed from its package: remove it first (sudo pkg delete $$p)."; \
	    echo "The records stay, and this WhiteGate takes them over."; \
	    exit 1; fi; done
	$(GS) for d in $(APPS); do $(MAKE) -C $$d install $(DOMAIN) || exit 1; done
	install -d $(LIBEXEC) $(STATE) $(BIN) $(DAEMONS)
	chmod 700 $(STATE)
	install -m 755 whitegated/obj/whitegated $(LIBEXEC)/whitegated.new
	mv -f $(LIBEXEC)/whitegated.new $(LIBEXEC)/whitegated
	install -m 755 whitegatectl/obj/whitegatectl $(BIN)/whitegatectl
	-launchctl unload $(PLIST) 2>/dev/null
	sed "s|@LIBEXEC@|$(LIBEXEC)|g" org.whitegate.daemon.plist.in > $(PLIST)
	chmod 644 $(PLIST)
	rm -f $(OLD)
	launchctl load $(PLIST)

uninstall:
	-launchctl unload $(PLIST)
	rm -f $(PLIST) $(LIBEXEC)/whitegated $(BIN)/whitegatectl
	$(GS) for d in $(APPS); do $(MAKE) -C $$d uninstall $(DOMAIN) || exit 1; done
	@echo "The records stay in $(STATE)."

clean:
	$(GS) for d in $(SUBPROJECTS); do $(MAKE) -C $$d clean || exit 1; done

.PHONY: all install uninstall clean
