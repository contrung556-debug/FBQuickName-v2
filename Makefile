TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = Facebook

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FBQuickName
FBQuickName_FILES = Tweak.xm
FBQuickName_CFLAGS = -fobjc-arc
FBQuickName_FRAMEWORKS = UIKit

include $(THEOS_MAKE_PATH)/tweak.mk
