################################################################################
#
# pl-firmware
#
################################################################################

PL_FIRMWARE_VERSION = local
PL_FIRMWARE_SITE = $(BR2_EXTERNAL_KR260_PATH)/../../core
PL_FIRMWARE_SITE_METHOD = local
# Only the build outputs and the overlay source are needed
PL_FIRMWARE_OVERRIDE_SRCDIR_RSYNC_EXCLUSIONS = --exclude build --exclude .Xil
PL_FIRMWARE_DEPENDENCIES = host-dtc

define PL_FIRMWARE_BUILD_CMDS
	@test -f $(@D)/out/core.bin || \
		{ echo "core/out/core.bin missing: run make in core/ first"; exit 1; }
	$(HOST_DIR)/bin/dtc -@ -I dts -O dtb -o $(@D)/core.dtbo $(@D)/dts/core.dtso
endef

define PL_FIRMWARE_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0644 $(@D)/out/core.bin $(TARGET_DIR)/lib/firmware/core.bin
	$(INSTALL) -D -m 0644 $(@D)/core.dtbo $(TARGET_DIR)/lib/firmware/core.dtbo
endef

$(eval $(generic-package))
