################################################################################
#
# pcctl
#
################################################################################

PCCTL_VERSION = local
PCCTL_SITE = $(BR2_EXTERNAL_KR260_PATH)/../../sw/pcctl
PCCTL_SITE_METHOD = local
PCCTL_LICENSE = GPL-3.0-or-later

define PCCTL_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) $(TARGET_LDFLAGS) -Wall -Wextra -O2 \
		-o $(@D)/pcctl $(@D)/pcctl.c
endef

define PCCTL_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/pcctl $(TARGET_DIR)/usr/bin/pcctl
endef

$(eval $(generic-package))
