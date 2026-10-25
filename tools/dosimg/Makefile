# Test disk images.
#   make freedos     out/freedos.img: 32 MiB, FreeDOS (8086 kernel, FreeCOM)
#   make freedos-floppy
#                    out/freedos360.img: the same on a 360K floppy
#   make mph         out/8088mph.img: 360K FreeDOS floppy that starts 8088 MPH
#                    (the kernel runs it as its shell: no COMMAND.COM needed)
#   make a5150       out/area5150.img: 720K FreeDOS floppy that starts Area 5150
#                    (its files do not fit on 360K)
#   make vgatest     out/vgatest/*.COM: VGA test programs (vgatest/*.asm, nasm),
#                    and out/vt-NAME.img: a 360K FreeDOS floppy that runs one
#                    of them as its shell (for the simulation)
#   make xtdev       out/xtdev.img: 32 MiB XT development disk: FreeDOS,
#                    Turbo C++ 1.01, Turbo C 2.01, test programs (see
#                    stage-xtdev.sh)

ROOT  := ../..
CACHE ?= $(or $(PC_CACHE),$(abspath $(ROOT)/cache))
FD    := $(CACHE)/freedos
OUT   := out

.PHONY: freedos freedos-floppy xtdev mph a5150 vgatest mousetest clean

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

XTDEV_SOURCES := tcpp101.zip tc201.zip debug.zip ctmouse.zip ctmouse86.exe xtidecfg_r638.com TOPBV38G.ZIP \
	area5150.zip 8088MPH.ZIP imd120.zip

xtdev: $(OUT)/xtdev.img

$(addprefix $(CACHE)/sources/,$(XTDEV_SOURCES)):
	$(ROOT)/scripts/fetch.sh sources/$(notdir $@)

# (DOS names: mkdosimg.py makes them upper case)
VGATEST := $(patsubst vgatest/%.asm,$(OUT)/vgatest/%.com,$(wildcard vgatest/*.asm))

$(OUT)/vgatest/%.com: vgatest/%.asm vgatest/vga.inc
	mkdir -p $(OUT)/vgatest
	cd vgatest && nasm -f bin -o $(abspath $@) $*.asm

vgatest: $(VGATEST) $(patsubst $(OUT)/vgatest/%.com,$(OUT)/vt-%.img,$(VGATEST))

$(OUT)/vt-%.img: $(OUT)/vgatest/%.com mkdosimg.py $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS
	rm -rf $(OUT)/vt-$* && mkdir -p $(OUT)/vt-$*
	printf 'SHELL=\\%s.COM\r\n' $$(echo $* | tr a-z A-Z) > $(OUT)/vt-$*/CONFIG.SYS
	python3 -I mkdosimg.py $@ --floppy 360 --boot $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS \
		$(OUT)/vt-$*/CONFIG.SYS $<

# A 360K FreeDOS floppy for the simulation: CuteMouse (its 8086 build) on
# COM1, then
# MOUSEPOS (mousetest/mousepos.asm) reports what the driver sees
mousetest: $(OUT)/mousetest.img

$(OUT)/mousetest.img: mousetest/mousepos.asm e9echo/e9echo.asm mkdosimg.py $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS \
		$(CACHE)/sources/ctmouse86.exe
	rm -rf $(OUT)/mousetest && mkdir -p $(OUT)/mousetest
	nasm -f bin -o $(OUT)/mousetest/MOUSEPOS.COM $<
	nasm -f bin -o $(OUT)/mousetest/E9ECHO.COM e9echo/e9echo.asm
	cp $(CACHE)/sources/ctmouse86.exe $(OUT)/mousetest/CTMOUSE.EXE
	printf 'SHELL=COMMAND.COM /P\r\n' > $(OUT)/mousetest/CONFIG.SYS
	printf 'E9ECHO BOOTED\r\nCTMOUSE /S1\r\nMOUSEPOS\r\n' > $(OUT)/mousetest/AUTOEXEC.BAT
	python3 -I mkdosimg.py $@ --floppy 360 --boot $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS \
		$(OUT)/fd/COMMAND.COM $(OUT)/mousetest/CONFIG.SYS $(OUT)/mousetest/AUTOEXEC.BAT \
		$(OUT)/mousetest/CTMOUSE.EXE $(OUT)/mousetest/MOUSEPOS.COM $(OUT)/mousetest/E9ECHO.COM

$(OUT)/xtdev.img: mkdosimg.py stage-xtdev.sh $(OUT)/mbr.bin $(OUT)/fat16.bin $(OUT)/fd/KERNEL.SYS \
		$(addprefix $(CACHE)/sources/,$(XTDEV_SOURCES)) $(VGATEST) e9echo/e9echo.asm \
		mousetest/mousepos.asm
	./stage-xtdev.sh $(CACHE) $(OUT)/fd $(OUT)/xtdev
	mkdir -p $(OUT)/xtdev/TEST/VGA
	cp $(VGATEST) $(OUT)/xtdev/TEST/VGA/
	nasm -f bin -o $(OUT)/xtdev/DOS/E9ECHO.COM e9echo/e9echo.asm
	nasm -f bin -o $(OUT)/xtdev/TEST/MOUSEPOS.COM mousetest/mousepos.asm
	python3 -I mkdosimg.py $@ --size 32 --mbr $(OUT)/mbr.bin --boot $(OUT)/fat16.bin \
		$(addprefix $(OUT)/xtdev/,KERNEL.SYS COMMAND.COM CONFIG.SYS AUTOEXEC.BAT README.TXT \
		DOS TC TC2 TEST)

mph: $(OUT)/8088mph.img

$(OUT)/8088mph.img: mkdosimg.py $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS $(CACHE)/sources/8088MPH.ZIP
	rm -rf $(OUT)/mph && mkdir -p $(OUT)/mph
	unzip -qjo $(CACHE)/sources/8088MPH.ZIP '8088MPH/8088MPH.*' -x '*.NFO' -d $(OUT)/mph
	printf 'SHELL=\\8088MPH.EXE\r\n' > $(OUT)/mph/CONFIG.SYS
	python3 -I mkdosimg.py $@ --floppy 360 --boot $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS \
		$(OUT)/mph/CONFIG.SYS $(OUT)/mph/8088MPH.*

a5150: $(OUT)/area5150.img

$(OUT)/area5150.img: mkdosimg.py $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS $(CACHE)/sources/area5150.zip
	rm -rf $(OUT)/a5150 && mkdir -p $(OUT)/a5150
	unzip -qjo $(CACHE)/sources/area5150.zip -x '*.nfo' -d $(OUT)/a5150
	printf 'SHELL=\\AREA5150.COM\r\n' > $(OUT)/a5150/CONFIG.SYS
	python3 -I mkdosimg.py $@ --floppy 720 --boot $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS \
		$(OUT)/a5150/CONFIG.SYS $$(ls $(OUT)/a5150/* | grep -v CONFIG.SYS)

clean:
	rm -rf $(OUT)

$(OUT)/freedos360.img: mkdosimg.py $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS
	python3 -I mkdosimg.py $@ --floppy 360 --boot $(OUT)/fat12.bin \
		$(OUT)/fd/KERNEL.SYS $(OUT)/fd/COMMAND.COM $(OUT)/fd/CONFIG.SYS $(OUT)/fd/AUTOEXEC.BAT
