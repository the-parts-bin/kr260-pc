################################################################################
#
# imgui
#
################################################################################

IMGUI_VERSION = v1.92.9b
IMGUI_SITE = $(call github,ocornut,imgui,$(IMGUI_VERSION))
IMGUI_LICENSE = MIT
IMGUI_LICENSE_FILES = LICENSE.txt
IMGUI_INSTALL_STAGING = YES
IMGUI_INSTALL_TARGET = NO

define IMGUI_INSTALL_STAGING_CMDS
	$(INSTALL) -d $(STAGING_DIR)/usr/src/imgui/backends
	$(INSTALL) -m 0644 $(@D)/*.cpp $(@D)/*.h $(STAGING_DIR)/usr/src/imgui/
	$(INSTALL) -m 0644 $(@D)/backends/imgui_impl_sdl2.* \
		$(@D)/backends/imgui_impl_opengl3* \
		$(STAGING_DIR)/usr/src/imgui/backends/
endef

$(eval $(generic-package))
