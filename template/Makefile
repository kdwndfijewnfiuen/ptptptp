
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = @@PROJECTNAME@@

ARCHS = arm64

$(TWEAK_NAME)_FILES = Tweak.xm MemoryPatch.cpp

$(TWEAK_NAME)_CFLAGS = -fobjc-arc
$(TWEAK_NAME)_LDFLAGS += r16menu/libr16Menu.dylib

include $(THEOS_MAKE_PATH)/tweak.mk
