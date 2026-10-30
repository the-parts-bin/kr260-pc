# SeaBIOS for the PCI machine (docs/M7.md): cache/seabios (scripts/fetch.sh,
# with scripts/patches/seabios) built with ./config into out/bios.bin (128K:
# E0000-FFFFF, and at the top of 4 GB).
#
#   make            out/bios.bin
#   make clean

ROOT  := ../..
CACHE ?= $(or $(PC_CACHE),$(abspath $(ROOT)/cache))
SRC   := $(CACHE)/seabios
OUT   := $(abspath out)

.PHONY: all clean
all: $(OUT)/bios.bin

$(SRC)/Makefile:
	$(ROOT)/scripts/fetch.sh seabios

# The config: SeaBIOS's defaults with ./config on top (olddefconfig)
$(OUT)/.config: config $(SRC)/Makefile
	mkdir -p $(OUT)
	cp config $@
	$(MAKE) -C $(SRC) OUT=$(OUT)/ KCONFIG_CONFIG=$@ olddefconfig

$(OUT)/bios.bin: $(OUT)/.config $(wildcard $(ROOT)/scripts/patches/seabios/*.patch)
	$(MAKE) -C $(SRC) OUT=$(OUT)/ KCONFIG_CONFIG=$(OUT)/.config

clean:
	rm -rf $(OUT)
