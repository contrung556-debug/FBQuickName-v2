TARGET := iphone:clang:latest:15.0
ARCHS := arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless
INSTALL_TARGET_PROCESSES = Facebook

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FBQuickName
FBQuickName_FILES = Tweak.xm
FBQuickName_CFLAGS = -fobjc-arc -Wall -Wextra
FBQuickName_FRAMEWORKS = UIKit

include $(THEOS_MAKE_PATH)/tweak.mk
