################################################################################
#
# pc-roms
#
################################################################################

PC_ROMS_VERSION = local
PC_ROMS_SITE = $(BR2_EXTERNAL_KR260_PATH)/../../scripts
PC_ROMS_SITE_METHOD = local
PC_ROMS_LICENSE = GPL-3.0 (GLaBIOS), GPL-2.0 (XTIDE Universal BIOS), GPL-2.0-or-later (font), \
	LGPL-2.1-or-later (Bochs VGABIOS, from MartyPC's tree), LGPL-3.0 (SeaBIOS), \
	proprietary (the IBM, Phoenix, Tseng and S3 BIOSes, fetched from 86Box's ROM collection \
	into the user's own image; not redistributable)

PC_ROMS_TOP = $(BR2_EXTERNAL_KR260_PATH)/../..
PC_ROMS_CACHE = $(or $(PC_CACHE),$(PC_ROMS_TOP)/cache)
# XTIDE Universal BIOS settings (ROMVARS, as XTIDECFG would set them):
# boot drive 00h (A:) first, as an XT without the card; it goes on to the
# hard disk when there is no floppy
PC_ROMS_XUB_SETTINGS = --set 49=00

# The vendor BIOSes: fetched (scripts/fetch.manifest), the AT ones' two
# EPROMs joined
PC_ROMS_VENDOR = roms/ibm5170-u27.bin roms/ibm5170-u47.bin roms/phoenix-a286-even.bin \
	roms/phoenix-a286-odd.bin roms/ibm-ega.rom roms/et4000-tseng-v801.rom roms/s3-trio64vp-phoenix.rom

# SeaBIOS for the PCI machines, built by tools/seabios with the host's
# compiler (outside Buildroot's cross-compilation environment)
PC_ROMS_HOST_ENV = env -i PATH=/usr/local/bin:/usr/bin:/bin HOME="$(HOME)" PC_CACHE="$(PC_ROMS_CACHE)"

define PC_ROMS_BUILD_CMDS
	$(PC_ROMS_TOP)/scripts/fetch.sh bios/GLABIOS_0.4.2_8X.ROM roms/ide_xt_r638.bin roms/ide_at_r638.bin \
		fonts/int10_memory.cpp martypc $(PC_ROMS_VENDOR)
	python3 -I $(PC_ROMS_TOP)/scripts/mkinterleave.py $(PC_ROMS_CACHE)/roms/ibm5170-u27.bin \
		$(PC_ROMS_CACHE)/roms/ibm5170-u47.bin $(@D)/ibm5170.rom
	python3 -I $(PC_ROMS_TOP)/scripts/mkinterleave.py $(PC_ROMS_CACHE)/roms/phoenix-a286-even.bin \
		$(PC_ROMS_CACHE)/roms/phoenix-a286-odd.bin $(@D)/phoenix-a286.rom
	$(PC_ROMS_HOST_ENV) $(MAKE) -C $(PC_ROMS_TOP)/tools/seabios
	python3 -I $(PC_ROMS_TOP)/scripts/mkoptrom.py $(PC_ROMS_XUB_SETTINGS) \
		$(PC_ROMS_CACHE)/roms/ide_xt_r638.bin $(@D)/ide_xt.rom
	python3 -I $(PC_ROMS_TOP)/scripts/mkoptrom.py $(PC_ROMS_XUB_SETTINGS) \
		$(PC_ROMS_CACHE)/roms/ide_at_r638.bin $(@D)/ide_at.rom
	python3 -I $(PC_ROMS_TOP)/scripts/mkfont.py $(PC_ROMS_CACHE)/fonts/int10_memory.cpp \
		int10_font_08 $(@D)/cga8x8.bin
	python3 -I $(PC_ROMS_TOP)/scripts/mkfont.py $(PC_ROMS_CACHE)/fonts/int10_memory.cpp \
		int10_font_14 $(@D)/mda8x14.bin 16
endef

define PC_ROMS_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0644 $(PC_ROMS_CACHE)/bios/GLABIOS_0.4.2_8X.ROM \
		$(TARGET_DIR)/usr/share/pc/glabios-xt.rom
	$(INSTALL) -D -m 0644 $(@D)/ide_xt.rom $(TARGET_DIR)/usr/share/pc/ide_xt.rom
	$(INSTALL) -D -m 0644 $(@D)/ide_at.rom $(TARGET_DIR)/usr/share/pc/ide_at.rom
	$(INSTALL) -D -m 0644 $(@D)/cga8x8.bin $(TARGET_DIR)/usr/share/pc/cga8x8.bin
	$(INSTALL) -D -m 0644 $(@D)/mda8x14.bin $(TARGET_DIR)/usr/share/pc/mda8x14.bin
	$(INSTALL) -D -m 0644 $(PC_ROMS_CACHE)/martypc/install/media/roms/VGA/BOCHS-VGABIOS.bin \
		$(TARGET_DIR)/usr/share/pc/vgabios-bochs.rom
	$(INSTALL) -D -m 0644 $(@D)/ibm5170.rom $(TARGET_DIR)/usr/share/pc/ibm5170.rom
	$(INSTALL) -D -m 0644 $(@D)/phoenix-a286.rom $(TARGET_DIR)/usr/share/pc/phoenix-a286.rom
	$(INSTALL) -D -m 0644 $(PC_ROMS_CACHE)/roms/ibm-ega.rom $(TARGET_DIR)/usr/share/pc/ibm-ega.rom
	$(INSTALL) -D -m 0644 $(PC_ROMS_CACHE)/roms/et4000-tseng-v801.rom \
		$(TARGET_DIR)/usr/share/pc/et4000-tseng-v801.rom
	$(INSTALL) -D -m 0644 $(PC_ROMS_CACHE)/roms/s3-trio64vp-phoenix.rom \
		$(TARGET_DIR)/usr/share/pc/s3-trio64vp-phoenix.rom
	$(INSTALL) -D -m 0644 $(PC_ROMS_TOP)/tools/seabios/out/bios.bin $(TARGET_DIR)/usr/share/pc/seabios.bin
endef

$(eval $(generic-package))
