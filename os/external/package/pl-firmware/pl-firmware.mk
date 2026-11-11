################################################################################
#
# pl-firmware
#
################################################################################

PL_FIRMWARE_VERSION = local
PL_FIRMWARE_SITE = $(BR2_EXTERNAL_KR260_PATH)/../../core
PL_FIRMWARE_SITE_METHOD = local
# Only the bitstreams and the overlay source are needed: not the Vivado
# project, nor the other files in core/out
PL_FIRMWARE_OVERRIDE_SRCDIR_RSYNC_EXCLUSIONS = --exclude /build --exclude .Xil \
	--include /out/core.bin --include /out/bitstreams/ --include '/out/bitstreams/*.bin' \
	--exclude '/out/*'
PL_FIRMWARE_DEPENDENCIES = host-dtc

# The image's own bitstream is the XT's: core/out/bitstreams/xt.bin from the
# top-level make, or else whatever core/out/core.bin is. Every machine's
# bitstream in core/out/bitstreams goes onto the data partition
# (board/kr260/post-image.sh), where the machine profiles look for them.
PL_FIRMWARE_CORE = $(if $(wildcard $(@D)/out/bitstreams/xt.bin),out/bitstreams/xt.bin,out/core.bin)
PL_FIRMWARE_INSTALL_IMAGES = YES

define PL_FIRMWARE_BUILD_CMDS
	@test -f $(@D)/$(PL_FIRMWARE_CORE) || \
		{ echo "no bitstream: run make bitstreams (or make in core/) first"; exit 1; }
	$(HOST_DIR)/bin/dtc -@ -I dts -O dtb -o $(@D)/core.dtbo $(@D)/dts/core.dtso
endef

define PL_FIRMWARE_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0644 $(@D)/$(PL_FIRMWARE_CORE) $(TARGET_DIR)/lib/firmware/core.bin
	$(INSTALL) -D -m 0644 $(@D)/core.dtbo $(TARGET_DIR)/lib/firmware/core.dtbo
endef

define PL_FIRMWARE_INSTALL_IMAGES_CMDS
	rm -rf $(BINARIES_DIR)/data
	mkdir -p $(BINARIES_DIR)/data/pc/bitstreams
	for f in $(@D)/out/bitstreams/*.bin; do \
		[ -f "$$f" ] && $(INSTALL) -m 0644 "$$f" $(BINARIES_DIR)/data/pc/bitstreams/ || true; \
	done
endef

$(eval $(generic-package))
