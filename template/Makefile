
THEOS ?= $(HOME)/theos
include $(THEOS)/makefiles/common.mk

ARCHS = arm64

TWEAK_NAME = PuniPuniMod
PuniPuniMod_FILES = Tweak.xm
PuniPuniMod_CFLAGS = -fobjc-arc
PuniPuniMod_LDFLAGS += r16Menu/libr16Menu.dylib

include $(THEOS_MAKE_PATH)/tweak.mk
