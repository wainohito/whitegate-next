# whitegated: installed in /Local/Library/WhiteGate (shared by every boot
# environment), not in a GNUstep domain.
include $(GNUSTEP_MAKEFILES)/common.make

TOOL_NAME = whitegated
whitegated_OBJC_FILES = main.m Net.m DNS.m State.m Proc.m AppInfo.m Sock.m Store.m Notes.m \
	Traffic.m Flows.m Trace.m PF.m Divert.m Server.m ../Common/WGMessage.m
whitegated_INCLUDE_DIRS = -I../Common -I/usr/local/include
whitegated_OBJCFLAGS = -fobjc-arc -Wall -DWG_VERSION=\"$(WG_VERSION)\"
whitegated_LIB_DIRS = -L/usr/local/lib
whitegated_TOOL_LIBS = -lpcap -lsqlite3
WG_VERSION ?= $(shell cat ../VERSION)

# The tool is built here; the top GNUmakefile puts it in place.
whitegated_STANDARD_INSTALL = no

include $(GNUSTEP_MAKEFILES)/tool.make
