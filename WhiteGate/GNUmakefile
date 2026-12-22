# WhiteGate.app: which programs used the network and with whom, what is
# connected now, and who may connect from outside.
include $(GNUSTEP_MAKEFILES)/common.make

APP_NAME = WhiteGate
WhiteGate_OBJC_FILES = main.m Controller.m ListPane.m Ask.m Detail.m Question.m \
	../Common/Words.m ../Common/WGLocal.m ../Common/WGMenu.m ../Common/WGDaemon.m ../Common/WGService.m ../Common/WGMessage.m
WhiteGate_RESOURCE_FILES = WhiteGate.png
WhiteGate_LANGUAGES = English Japanese
WhiteGate_LOCALIZED_RESOURCE_FILES = Localizable.strings
WhiteGate_MAIN_MODEL_FILE =
WhiteGate_APPLICATION_ICON = WhiteGate.png
WhiteGate_INCLUDE_DIRS = -I../Common
ADDITIONAL_OBJCFLAGS += -fobjc-arc -Wall -Wno-unused-parameter

include $(GNUSTEP_MAKEFILES)/application.make
include ../Common/release.make
