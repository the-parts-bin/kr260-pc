# Bare-metal firmware for the two Cortex-R5F cores (split mode, TCM only).
#   make            -> out/r5_0.elf, out/r5_1.elf
#   make install DESTDIR=<rootfs>   -> <rootfs>/lib/firmware/

CROSS   ?= arm-none-eabi-
CC      := $(CROSS)gcc
SIZE    := $(CROSS)size

ARCH    := -mcpu=cortex-r5 -marm -mfloat-abi=hard -mfpu=vfpv3-d16
CFLAGS  := $(ARCH) -O2 -g -std=gnu11 -Wall -Wextra -ffreestanding \
           -ffunction-sections -fdata-sections -fno-asynchronous-unwind-tables \
           -Icommon
LDFLAGS := $(ARCH) -nostdlib -nostartfiles -T common/linker.ld -Wl,--gc-sections

COMMON  := $(wildcard common/*.c common/*.S)
CORES   := 0 1

all: $(foreach c,$(CORES),out/r5_$(c).elf)

out/%.o: %.c $(wildcard common/*.h)
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) -c -o $@ $<

out/%.o: %.S
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) -c -o $@ $<

define core_rule
out/r5_$(1).elf: $(patsubst %,out/%.o,$(basename $(COMMON) $(wildcard core$(1)/*.c))) common/linker.ld
	$$(CC) $$(LDFLAGS) -Wl,-Map,out/r5_$(1).map -o $$@ $$(filter %.o,$$^) -lgcc
	$$(SIZE) $$@
endef
$(foreach c,$(CORES),$(eval $(call core_rule,$(c))))

install: all
	install -d $(DESTDIR)/lib/firmware
	install -m 0644 $(foreach c,$(CORES),out/r5_$(c).elf) $(DESTDIR)/lib/firmware/

clean:
	rm -rf out

.PHONY: all install clean
