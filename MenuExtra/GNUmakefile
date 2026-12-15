# WhiteGate.gsmenuextra: WhiteGate in Gershwin's menu bar.
include $(GNUSTEP_MAKEFILES)/common.make

BUNDLE_NAME = WhiteGate
BUNDLE_EXTENSION = .gsmenuextra
WhiteGate_PRINCIPAL_CLASS = WGMenuExtra
WhiteGate_OBJC_FILES = WGMenuExtra.m ../Common/WGLocal.m ../Common/WGDaemon.m ../Common/WGService.m ../Common/WGMessage.m
WhiteGate_LANGUAGES = English Japanese
WhiteGate_LOCALIZED_RESOURCE_FILES = Localizable.strings
WhiteGate_INCLUDE_DIRS = -I../Common
BUNDLE_INSTALL_DIR = $(GNUSTEP_LIBRARY)/MenuExtras
WhiteGate_BUNDLE_LIBS = -lgnustep-gui -lgnustep-base
ADDITIONAL_OBJCFLAGS += -fobjc-arc -Wall -Wno-unused-parameter

include $(GNUSTEP_MAKEFILES)/bundle.make
