# Olaireky.app: which app sent and received how much, and with whom.
include $(GNUSTEP_MAKEFILES)/common.make

APP_NAME = Olaireky
Olaireky_OBJC_FILES = main.m Controller.m Service.m Cells.m \
	../Common/Words.m ../Common/WGLocal.m ../Common/WGMenu.m ../Common/WGService.m ../Common/WGMessage.m
Olaireky_RESOURCE_FILES = Olaireky.png
Olaireky_LANGUAGES = English Japanese
Olaireky_LOCALIZED_RESOURCE_FILES = Localizable.strings
Olaireky_MAIN_MODEL_FILE =
Olaireky_APPLICATION_ICON = Olaireky.png
Olaireky_INCLUDE_DIRS = -I../Common
ADDITIONAL_OBJCFLAGS += -fobjc-arc -Wall -Wno-unused-parameter -DOLAIREKY_VERSION=\"$(shell cat ../VERSION)\"

include $(GNUSTEP_MAKEFILES)/application.make
include ../Common/release.make
