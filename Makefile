ifeq ($(TARGET_DEVICE),ipad)
    ARCHS = armv7
    TARGET := iphone:clang:9.3:8.4
    LIBDIR = libs-ios8
    CXXLIB = stdc++
    PACKAGE_BUILDNAME = ipad
else
    ARCHS = arm64
    TARGET := iphone:clang:12.4:12.0
    LIBDIR = libs-ios12
    CXXLIB = c++
    PACKAGE_BUILDNAME = iphone
endif

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = LegacyNuvioTV
STASH_APP = /var/stash/Applications/$(APPLICATION_NAME).app

# Fuentes recursivas, excluyendo los frameworks y la salida de Theos
SRC_DIRS = App Core Auth Sync Stores Addons Catalog Library Settings Player Downloads
LegacyNuvioTV_FILES = $(foreach d,$(SRC_DIRS),$(wildcard $(d)/*.m))
LegacyNuvioTV_INCLUDE_DIRS = $(addprefix -I,$(SRC_DIRS))

LegacyNuvioTV_FRAMEWORKS = UIKit AVFoundation AVKit Foundation QuartzCore CoreText Security CFNetwork AudioToolbox OpenGLES CoreGraphics VideoToolbox CoreMedia CoreVideo MediaAccessibility CoreImage
LegacyNuvioTV_LIBRARIES = $(CXXLIB) xml2 z bz2 iconv
LegacyNuvioTV_CFLAGS = -fobjc-arc -F$(LIBDIR) $(LegacyNuvioTV_INCLUDE_DIRS) -Wno-error=undef-prefix -Wno-deprecated-declarations
LegacyNuvioTV_LDFLAGS = -F$(LIBDIR) -ObjC -framework MobileVLCKit -rpath @executable_path/Frameworks
LegacyNuvioTV_CODESIGN_FLAGS = -SSupport/LegacyNuvioTV.entitlements

include $(THEOS_MAKE_PATH)/application.mk

before-all::
	@if [ ! -d "$(LIBDIR)/MobileVLCKit.framework" ]; then \
		echo "ERROR: falta $(LIBDIR)/MobileVLCKit.framework. Ver README.md, seccion 'Dependencias'."; \
		exit 1; \
	fi
internal-application-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/Frameworks$(ECHO_END)
	$(ECHO_NOTHING)cp -R $(LIBDIR)/MobileVLCKit.framework $(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/Frameworks/$(ECHO_END)
	$(ECHO_NOTHING)$(THEOS)/bin/ldid/ldid -SSupport/LegacyNuvioTV.entitlements $(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/Frameworks/MobileVLCKit.framework/MobileVLCKit$(ECHO_END)

ifeq ($(TARGET_DEVICE),ipad)
after-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/var/stash/Applications$(ECHO_END)
	$(ECHO_NOTHING)mv $(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app $(THEOS_STAGING_DIR)/var/stash/Applications/$(ECHO_END)
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/DEBIAN$(ECHO_END)
	$(ECHO_NOTHING)printf '#!/bin/sh\nrm -rf /Applications/$(APPLICATION_NAME).app\nln -s $(STASH_APP) /Applications/$(APPLICATION_NAME).app\nuicache\nexit 0\n' > $(THEOS_STAGING_DIR)/DEBIAN/postinst$(ECHO_END)
	$(ECHO_NOTHING)chmod 755 $(THEOS_STAGING_DIR)/DEBIAN/postinst$(ECHO_END)
endif

ifeq ($(TARGET_DEVICE),ipad)
after-install::
	install.exec "chown -R root:wheel /var/stash/Applications/LegacyNuvioTV.app; chmod 755 /var/stash/Applications/LegacyNuvioTV.app /var/stash/Applications/LegacyNuvioTV.app/LegacyNuvioTV; chmod 644 /var/stash/Applications/LegacyNuvioTV.app/*.png /var/stash/Applications/LegacyNuvioTV.app/Info.plist; uicache -p /var/stash/Applications/LegacyNuvioTV.app; killall -9 SpringBoard"
endif
