################################################################################
#
# pc-roms
#
################################################################################

PC_ROMS_VERSION = local
PC_ROMS_SITE = $(BR2_EXTERNAL_KR260_PATH)/../../scripts
PC_ROMS_SITE_METHOD = local
PC_ROMS_LICENSE = GPL-3.0 (GLaBIOS), GPL-2.0 (XTIDE Universal BIOS), GPL-2.0-or-later (font), \
	LGPL-2.1-or-later (Bochs VGABIOS, from MartyPC's tree)

PC_ROMS_TOP = $(BR2_EXTERNAL_KR260_PATH)/../..
PC_ROMS_CACHE = $(or $(PC_CACHE),$(PC_ROMS_TOP)/cache)
# XTIDE Universal BIOS settings (ROMVARS, as XTIDECFG would set them):
# boot drive 00h (A:) first, as an XT without the card; it goes on to the
# hard disk when there is no floppy
PC_ROMS_XUB_SETTINGS = --set 49=00

define PC_ROMS_BUILD_CMDS
	$(PC_ROMS_TOP)/scripts/fetch.sh bios/GLABIOS_0.4.2_8X.ROM roms/ide_xt_r638.bin roms/ide_at_r638.bin \
		fonts/int10_memory.cpp martypc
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
endef

$(eval $(generic-package))
