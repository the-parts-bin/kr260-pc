# Test disk images.
#   make freedos     out/freedos.img: 32 MiB, FreeDOS (8086 kernel, FreeCOM)
#   make freedos-floppy
#                    out/freedos360.img: the same on a 360K floppy

ROOT  := ../..
CACHE ?= $(or $(PC_CACHE),$(abspath $(ROOT)/cache))
FD    := $(CACHE)/freedos
OUT   := out

.PHONY: freedos freedos-floppy clean

freedos: $(OUT)/freedos.img

freedos-floppy: $(OUT)/freedos360.img

$(FD)/ke2046_86f16.zip $(FD)/command086.zip:
	$(ROOT)/scripts/fetch.sh freedos/$(notdir $@)

$(CACHE)/fdkernel/boot/boot.asm:
	$(ROOT)/scripts/fetch.sh fdkernel

$(OUT)/mbr.bin: mbr.asm
	mkdir -p $(OUT)
	nasm -f bin -o $@ $<

$(OUT)/fat16.bin $(OUT)/fat12.bin: $(OUT)/fat%.bin: $(CACHE)/fdkernel/boot/boot.asm
	mkdir -p $(OUT)
	cd $(CACHE)/fdkernel/boot && nasm -dISFAT$* -f bin -o $(abspath $@) boot.asm

$(OUT)/fd/KERNEL.SYS: $(FD)/ke2046_86f16.zip $(FD)/command086.zip
	rm -rf $(OUT)/fd && mkdir -p $(OUT)/fd
	cd $(OUT)/fd && unzip -qj $(FD)/ke2046_86f16.zip bin/kernel.sys && mv kernel.sys KERNEL.SYS
	cd $(OUT)/fd && unzip -qj $(FD)/command086.zip BIN/COMMAND.COM
	printf 'FILES=20\r\nBUFFERS=20\r\nSHELL=COMMAND.COM /P /E:512\r\n' > $(OUT)/fd/CONFIG.SYS
	printf '@ECHO OFF\r\nPROMPT $$P$$G\r\nECHO FreeDOS on the KR260 PC\r\nVER\r\n' > $(OUT)/fd/AUTOEXEC.BAT

$(OUT)/freedos.img: mkdosimg.py $(OUT)/mbr.bin $(OUT)/fat16.bin $(OUT)/fd/KERNEL.SYS
	python3 -I mkdosimg.py $@ --size 32 --mbr $(OUT)/mbr.bin --boot $(OUT)/fat16.bin \
		$(OUT)/fd/KERNEL.SYS $(OUT)/fd/COMMAND.COM $(OUT)/fd/CONFIG.SYS $(OUT)/fd/AUTOEXEC.BAT

clean:
	rm -rf $(OUT)

$(OUT)/freedos360.img: mkdosimg.py $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS
	python3 -I mkdosimg.py $@ --floppy 360 --boot $(OUT)/fat12.bin \
		$(OUT)/fd/KERNEL.SYS $(OUT)/fd/COMMAND.COM $(OUT)/fd/CONFIG.SYS $(OUT)/fd/AUTOEXEC.BAT
