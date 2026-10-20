################################################################################
#
# r5-firmware
#
################################################################################

R5_FIRMWARE_VERSION = local
R5_FIRMWARE_SITE = $(BR2_EXTERNAL_KR260_PATH)/../../r5
R5_FIRMWARE_SITE_METHOD = local

R5_FIRMWARE_MAKE_OPTS = CROSS="$(call qstrip,$(BR2_PACKAGE_R5_FIRMWARE_CROSS))"

define R5_FIRMWARE_BUILD_CMDS
	$(MAKE) -C $(@D) $(R5_FIRMWARE_MAKE_OPTS)
endef

define R5_FIRMWARE_INSTALL_TARGET_CMDS
	$(MAKE) -C $(@D) $(R5_FIRMWARE_MAKE_OPTS) DESTDIR=$(TARGET_DIR) install
endef

$(eval $(generic-package))
