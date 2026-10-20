# Wrapper around Buildroot with the KR260 external tree.
#   make                 -> output/images/sdcard.img
#   make r5              -> rebuild the R5 firmware + rootfs/SD image
#   make menuconfig / linux-menuconfig / savedefconfig / <any buildroot target>

BR      := $(CURDIR)/buildroot
O       := $(CURDIR)/output
# Downloads live outside the buildroot submodule so it stays clean
export BR2_DL_DIR := $(CURDIR)/dl
BRMAKE  := $(MAKE) -C $(BR) BR2_EXTERNAL=$(CURDIR)/external O=$(O)

all: $(O)/.config
	$(BRMAKE)

$(O)/.config: external/configs/kr260_defconfig
	$(BRMAKE) kr260_defconfig

r5: $(O)/.config
	$(BRMAKE) r5-firmware-rebuild all

# Keep the catch-all below from trying to "remake" these through Buildroot
Makefile external/configs/kr260_defconfig: ;

%: $(O)/.config
	$(BRMAKE) $@

.PHONY: all r5
