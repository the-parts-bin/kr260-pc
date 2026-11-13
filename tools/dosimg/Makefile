# Test disk images.
#   make freedos     out/freedos.img: 32 MiB, FreeDOS (8086 kernel, FreeCOM)
#   make freedos-floppy
#                    out/freedos360.img: the same on a 360K floppy
#   make mph         out/8088mph.img: 360K FreeDOS floppy that starts 8088 MPH
#                    (the kernel runs it as its shell: no COMMAND.COM needed)
#   make a5150       out/area5150.img: 720K FreeDOS floppy that starts Area 5150
#   make a5150dos    out/area5150-dos.img: the same on MS-DOS 6.22 (WINCD), more free memory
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

.PHONY: freedos freedos-floppy xtdev mph a5150 a5150dosvgatest mousetest sbtest v86test fputest cdtest nettest membench pnptest windisk win95disk win98disk gamesdisk clean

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

# The Sound Blaster test (sbtest/sbtest.asm), run from AUTOEXEC: on a 360K
# floppy (pc-test) and on a hard disk (the 386 does not boot floppies yet)
sbtest: $(OUT)/sbtest.img $(OUT)/sbtest-hd.img

$(OUT)/sbtest/SBTEST.COM: sbtest/sbtest.asm e9echo/e9echo.asm $(OUT)/fd/KERNEL.SYS
	rm -rf $(OUT)/sbtest && mkdir -p $(OUT)/sbtest
	nasm -f bin -o $@ $<
	nasm -f bin -o $(OUT)/sbtest/E9ECHO.COM e9echo/e9echo.asm
	printf 'SHELL=COMMAND.COM /P\r\n' > $(OUT)/sbtest/CONFIG.SYS
	printf 'E9ECHO BOOTED\r\nSBTEST\r\n' > $(OUT)/sbtest/AUTOEXEC.BAT

$(OUT)/sbtest.img: mkdosimg.py $(OUT)/fat12.bin $(OUT)/sbtest/SBTEST.COM
	python3 -I mkdosimg.py $@ --floppy 360 --boot $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS \
		$(OUT)/fd/COMMAND.COM $(addprefix $(OUT)/sbtest/,CONFIG.SYS AUTOEXEC.BAT SBTEST.COM E9ECHO.COM)

$(OUT)/sbtest-hd.img: mkdosimg.py $(OUT)/mbr.bin $(OUT)/fat16.bin $(OUT)/sbtest/SBTEST.COM
	python3 -I mkdosimg.py $@ --size 32 --mbr $(OUT)/mbr.bin --boot $(OUT)/fat16.bin $(OUT)/fd/KERNEL.SYS \
		$(OUT)/fd/COMMAND.COM $(addprefix $(OUT)/sbtest/,CONFIG.SYS AUTOEXEC.BAT SBTEST.COM E9ECHO.COM)

# The 386 protected-mode test (v86test/v86test.asm): paging, V86 mode, the
# I/O bitmap, ring 3, as Windows' 386 enhanced mode uses them; run from
# AUTOEXEC on a 360K floppy
v86test: $(OUT)/v86test.img

$(OUT)/v86test.img: v86test/v86test.asm e9echo/e9echo.asm mkdosimg.py $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS
	rm -rf $(OUT)/v86test && mkdir -p $(OUT)/v86test
	nasm -f bin -o $(OUT)/v86test/V86TEST.COM $<
	nasm -f bin -o $(OUT)/v86test/E9ECHO.COM e9echo/e9echo.asm
	printf 'SHELL=COMMAND.COM /P\r\n' > $(OUT)/v86test/CONFIG.SYS
	printf 'E9ECHO BOOTED\r\nV86TEST\r\n' > $(OUT)/v86test/AUTOEXEC.BAT
	python3 -I mkdosimg.py $@ --floppy 360 --boot $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS \
		$(OUT)/fd/COMMAND.COM $(addprefix $(OUT)/v86test/,CONFIG.SYS AUTOEXEC.BAT V86TEST.COM E9ECHO.COM)

# The x87 test (fputest/fputest.asm): the 486's coprocessor and IRQ13; run
# from AUTOEXEC on a 360K floppy
fputest: $(OUT)/fputest.img

$(OUT)/fputest.img: fputest/fputest.asm e9echo/e9echo.asm mkdosimg.py $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS
	rm -rf $(OUT)/fputest && mkdir -p $(OUT)/fputest
	nasm -f bin -o $(OUT)/fputest/FPUTEST.COM $<
	nasm -f bin -o $(OUT)/fputest/E9ECHO.COM e9echo/e9echo.asm
	printf 'SHELL=COMMAND.COM /P\r\n' > $(OUT)/fputest/CONFIG.SYS
	printf 'E9ECHO BOOTED\r\nFPUTEST\r\n' > $(OUT)/fputest/AUTOEXEC.BAT
	python3 -I mkdosimg.py $@ --floppy 360 --boot $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS \
		$(OUT)/fd/COMMAND.COM $(addprefix $(OUT)/fputest/,CONFIG.SYS AUTOEXEC.BAT FPUTEST.COM E9ECHO.COM)

# The CD-ROM test (cdtest/cdtest.asm): the 486's ATAPI drive, from AUTOEXEC
# on a 360K floppy, with a small ISO (mkiso.py) for its disc
cdtest: $(OUT)/cdtest.img $(OUT)/cdtest.iso

$(OUT)/cdtest.img: cdtest/cdtest.asm e9echo/e9echo.asm mkdosimg.py $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS
	rm -rf $(OUT)/cdtest && mkdir -p $(OUT)/cdtest
	nasm -f bin -o $(OUT)/cdtest/CDTEST.COM $<
	nasm -f bin -o $(OUT)/cdtest/E9ECHO.COM e9echo/e9echo.asm
	printf 'SHELL=COMMAND.COM /P\r\n' > $(OUT)/cdtest/CONFIG.SYS
	printf 'E9ECHO BOOTED\r\nCDTEST\r\n' > $(OUT)/cdtest/AUTOEXEC.BAT
	python3 -I mkdosimg.py $@ --floppy 360 --boot $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS \
		$(OUT)/fd/COMMAND.COM $(addprefix $(OUT)/cdtest/,CONFIG.SYS AUTOEXEC.BAT CDTEST.COM E9ECHO.COM)

$(OUT)/cdtest.iso: mkiso.py $(OUT)/cdtest.img
	python3 -I mkiso.py $@ --label CDTEST $(OUT)/cdtest/CDTEST.COM $(OUT)/cdtest/E9ECHO.COM

# The NE2000 test (nettest/nettest.asm), from AUTOEXEC on a 360K floppy;
# the machine's wire loops back (--net loopback)
nettest: $(OUT)/nettest.img

$(OUT)/nettest.img: nettest/nettest.asm e9echo/e9echo.asm mkdosimg.py $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS
	rm -rf $(OUT)/nettest && mkdir -p $(OUT)/nettest
	nasm -f bin -o $(OUT)/nettest/NETTEST.COM $<
	nasm -f bin -o $(OUT)/nettest/E9ECHO.COM e9echo/e9echo.asm
	printf 'SHELL=COMMAND.COM /P\r\n' > $(OUT)/nettest/CONFIG.SYS
	printf 'E9ECHO BOOTED\r\nNETTEST\r\n' > $(OUT)/nettest/AUTOEXEC.BAT
	python3 -I mkdosimg.py $@ --floppy 360 --boot $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS \
		$(OUT)/fd/COMMAND.COM $(addprefix $(OUT)/nettest/,CONFIG.SYS AUTOEXEC.BAT NETTEST.COM E9ECHO.COM)

# The memory benchmark (membench/membench.asm), from AUTOEXEC on a 360K
# floppy: counts in 4 ticks, to compare memory paths and machines
membench: $(OUT)/membench.img

$(OUT)/membench.img: membench/membench.asm e9echo/e9echo.asm mkdosimg.py $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS
	rm -rf $(OUT)/membench && mkdir -p $(OUT)/membench
	nasm -f bin -o $(OUT)/membench/MEMBENCH.COM $<
	nasm -f bin -o $(OUT)/membench/E9ECHO.COM e9echo/e9echo.asm
	printf 'SHELL=COMMAND.COM /P\r\n' > $(OUT)/membench/CONFIG.SYS
	printf 'E9ECHO BOOTED\r\nMEMBENCH\r\n' > $(OUT)/membench/AUTOEXEC.BAT
	python3 -I mkdosimg.py $@ --floppy 360 --boot $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS \
		$(OUT)/fd/COMMAND.COM $(addprefix $(OUT)/membench/,CONFIG.SYS AUTOEXEC.BAT MEMBENCH.COM E9ECHO.COM)

# The Plug and Play test (pnptest/pnptest.asm), from AUTOEXEC on a 360K
# floppy: the 486's cards (pc-run --pnp, or the testbench's --pnp)
pnptest: $(OUT)/pnptest.img

$(OUT)/pnptest.img: pnptest/pnptest.asm e9echo/e9echo.asm mkdosimg.py $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS
	rm -rf $(OUT)/pnptest && mkdir -p $(OUT)/pnptest
	nasm -f bin -o $(OUT)/pnptest/PNPTEST.COM $<
	nasm -f bin -o $(OUT)/pnptest/E9ECHO.COM e9echo/e9echo.asm
	printf 'SHELL=COMMAND.COM /P\r\n' > $(OUT)/pnptest/CONFIG.SYS
	printf 'E9ECHO BOOTED\r\nPNPTEST\r\n' > $(OUT)/pnptest/AUTOEXEC.BAT
	python3 -I mkdosimg.py $@ --floppy 360 --boot $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS \
		$(OUT)/fd/COMMAND.COM $(addprefix $(OUT)/pnptest/,CONFIG.SYS AUTOEXEC.BAT PNPTEST.COM E9ECHO.COM)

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

# MS-DOS 6.22 from the MSDN 16-bit OS CD (user-supplied, like the ROMs;
# WINCD is where it is mounted): the system files and C:\DOS from the
# upgrade floppies, HIMEM.SYS from Windows 3.11, CuteMouse, E9ECHO; staged
# in out/dos622 for the disks below
WINCD ?= /run/media/$(USER)/16-BIT

$(OUT)/dos622/IO.SYS: e9echo/e9echo.asm $(CACHE)/sources/ctmouse86.exe
	test -d $(WINCD)/msdos/usa || { echo "no MS-DOS CD at WINCD=$(WINCD)"; exit 1; }
	rm -rf $(OUT)/dos622 && mkdir -p $(OUT)/dos622/DOS
	# (the images leave out the unused sectors at the end: padded to 1.44M)
	cd $(OUT)/dos622/DOS && for i in 1 2 3; do \
		cp $(WINCD)/msdos/usa/msdos622/disks/144upg$$i.img ../d.img && chmod u+w ../d.img && \
		truncate -s 1474560 ../d.img && 7z x -y -bd ../d.img >/dev/null || exit 1; done; rm ../d.img
	head -c 512 $(WINCD)/msdos/usa/msdos622/disks/144upg1.img > $(OUT)/dos622/boot.bin
	cd $(OUT)/dos622 && mv DOS/IO.SYS DOS/MSDOS.SYS DOS/COMMAND.COM . && rm -f DOS/AUTOEXEC.BAT DOS/CONFIG.SYS
	cp $(WINCD)/win311/usa/himem.sys $(OUT)/dos622/DOS/HIMEM.SYS
	cp $(CACHE)/sources/ctmouse86.exe $(OUT)/dos622/DOS/CTMOUSE.EXE
	nasm -f bin -o $(OUT)/dos622/DOS/E9ECHO.COM e9echo/e9echo.asm
	chmod -R u+w $(OUT)/dos622

# Windows 3.11 and Windows for Workgroups 3.11 to install on MS-DOS 6.22:
# the setup sets in C:\WIN311 and C:\WFW311 (SETUP there)
WINDISK_MB ?= 256

windisk: $(OUT)/windisk.img

$(OUT)/windisk.img: mkdosimg.py $(OUT)/mbr.bin $(OUT)/dos622/IO.SYS
	rm -rf $(OUT)/windisk && mkdir -p $(OUT)/windisk
	cp -r $(OUT)/dos622/. $(OUT)/windisk/
	cp -r $(WINCD)/win311/usa $(OUT)/windisk/WIN311
	cp -r $(WINCD)/wfw311/usa $(OUT)/windisk/WFW311
	chmod -R u+w $(OUT)/windisk
	printf 'DEVICE=C:\\DOS\\HIMEM.SYS\r\nDOS=HIGH\r\nFILES=40\r\nBUFFERS=20\r\n' > $(OUT)/windisk/CONFIG.SYS
	printf '@ECHO OFF\r\nPROMPT $$P$$G\r\nPATH C:\\DOS\r\nECHO Windows 3.11: C:\\WIN311\\SETUP, for Workgroups: C:\\WFW311\\SETUP\r\n' > $(OUT)/windisk/AUTOEXEC.BAT
	python3 -I mkdosimg.py $@ --size $(WINDISK_MB) --mbr $(OUT)/mbr.bin --boot $(OUT)/windisk/boot.bin \
		$(addprefix $(OUT)/windisk/,IO.SYS MSDOS.SYS COMMAND.COM CONFIG.SYS AUTOEXEC.BAT DOS WIN311 WFW311)

# Windows 95 OSR2 to install on MS-DOS 6.22, from the MSDN CD (user-supplied;
# W95CD is where it is mounted): its setup files in C:\WIN95 (SETUP there;
# the CD's readme has the MSDN test product key). 500 MB: under the 1024
# cylinders MS-DOS reaches through the BIOS; OSR2 wants a disk with no
# Windows on it.
W95CD ?= /run/media/$(USER)/USCD1
# (the setup folder on the CD: the MSDN disc's; a retail CD's is WIN95)
W95SETUP ?= $(W95CD)/osr2/setup
WIN95DISK_MB ?= 500

win95disk: $(OUT)/win95disk.img

$(OUT)/win95disk.img: mkdosimg.py $(OUT)/mbr.bin $(OUT)/dos622/IO.SYS
	test -d $(W95SETUP) || { echo "no Windows 95 setup files at W95SETUP=$(W95SETUP) (W95CD=$(W95CD))"; exit 1; }
	if [ -d $(OUT)/win95disk ]; then chmod -R u+w $(OUT)/win95disk; fi
	rm -rf $(OUT)/win95disk && mkdir -p $(OUT)/win95disk
	cp -r $(OUT)/dos622/. $(OUT)/win95disk/
	cp -r $(W95SETUP) $(OUT)/win95disk/WIN95
	chmod -R u+w $(OUT)/win95disk
	if [ -f $(W95CD)/osr2/readme.txt ]; then cp $(W95CD)/osr2/readme.txt $(OUT)/win95disk/WIN95/MSDNREAD.TXT; \
		chmod u+w $(OUT)/win95disk/WIN95/MSDNREAD.TXT; fi
	printf 'DEVICE=C:\\DOS\\HIMEM.SYS\r\nDOS=HIGH\r\nFILES=40\r\nBUFFERS=20\r\n' > $(OUT)/win95disk/CONFIG.SYS
	printf '@ECHO OFF\r\nPROMPT $$P$$G\r\nPATH C:\\DOS\r\nC:\\WIN95\\SMARTDRV.EXE\r\nECHO Windows 95 OSR2: C:\\WIN95\\SETUP (product key: C:\\WIN95\\MSDNREAD.TXT)\r\n' > $(OUT)/win95disk/AUTOEXEC.BAT
	python3 -I mkdosimg.py $@ --size $(WIN95DISK_MB) --mbr $(OUT)/mbr.bin --boot $(OUT)/win95disk/boot.bin \
		$(addprefix $(OUT)/win95disk/,IO.SYS MSDOS.SYS COMMAND.COM CONFIG.SYS AUTOEXEC.BAT DOS WIN95)

# Windows 98 SE to install, from the MSDN CD (user-supplied; W98CD is where it
# is mounted): FAT32, so its own DOS and boot sectors rather than MS-DOS 6.22's
# (mkfat32.py; all from the CD, not committed): SETUP in C:\WIN98. Its product
# key is not on the disk. 128 heads as SeaBIOS translates 2 GB (patch 0005).
W98CD ?= /run/media/$(USER)/WIN98
# (the setup folder on the CD: the MSDN disc's; a retail CD's is WIN98)
W98SETUP ?= $(W98CD)/win98_se/setup/win98
WIN98DISK_MB ?= 2048
WIN98DISK_HEADS ?= 128

win98disk: $(OUT)/win98disk.img

$(OUT)/win98disk.img: mkfat32.py mkdosimg.py $(OUT)/mbr.bin
	@test -d $(W98SETUP) || { echo "no Windows 98 setup files at W98SETUP=$(W98SETUP) (W98CD=$(W98CD))"; exit 1; }
	if [ -d $(OUT)/win98disk ]; then chmod -R u+w $(OUT)/win98disk; fi
	rm -rf $(OUT)/win98disk && mkdir -p $(OUT)/win98disk/DOS
	cp -r $(W98SETUP) $(OUT)/win98disk/WIN98
	chmod -R u+w $(OUT)/win98disk
	cabextract -q -d $(OUT)/win98disk/DOS -F winboot.sys -F command.com -F sys.com -F format.com \
		-F fdisk.exe -F himem.sys -F ifshlp.sys $(W98SETUP)/base4.cab
	mv $(OUT)/win98disk/DOS/winboot.sys $(OUT)/win98disk/IO.SYS
	cp $(OUT)/win98disk/DOS/command.com $(OUT)/win98disk/COMMAND.COM
	mv $(OUT)/win98disk/DOS/ifshlp.sys $(OUT)/win98disk/IFSHLP.SYS
	(printf '[Paths]\r\nWinDir=C:\\DOS\r\nWinBootDir=C:\\\r\nHostWinBootDrv=C\r\n[Options]\r\nBootGUI=0\r\nLogo=0\r\nNetwork=0\r\n'; \
	 for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18; do printf ';xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\r\n'; done) > $(OUT)/win98disk/MSDOS.SYS
	printf 'SHELL=C:\\COMMAND.COM C:\\ /P\r\nDEVICE=C:\\DOS\\HIMEM.SYS\r\nDOS=HIGH\r\nFILES=40\r\nBUFFERS=20\r\n' > $(OUT)/win98disk/CONFIG.SYS
	printf '@ECHO OFF\r\nPROMPT $$P$$G\r\nPATH C:\\DOS\r\nC:\\WIN98\\SMARTDRV.EXE\r\nECHO Windows 98 SE: C:\\WIN98\\SETUP\r\n' > $(OUT)/win98disk/AUTOEXEC.BAT
	python3 mkfat32.py $@ --size $(WIN98DISK_MB) --heads $(WIN98DISK_HEADS) --mbr $(OUT)/mbr.bin \
		--format $(OUT)/win98disk/DOS/format.com \
		$(addprefix $(OUT)/win98disk/,IO.SYS MSDOS.SYS COMMAND.COM IFSHLP.SYS CONFIG.SYS AUTOEXEC.BAT DOS WIN98)

# The games disk: MS-DOS 6.22 with HIMEM.SYS only (stage-games.sh), DOOM and
# Descent shareware and demos (fetched), and if present the user's installed
# DOS games (DOSGAMES: a directory of game directories) and System Shock from
# Steam (SS1). Needs DOSBox on the host (Descent's DOS/4GW binding). 500 MB.
DOSGAMES ?= $(HOME)/dos
SS1 ?= $(HOME)/.steam/steam/steamapps/common/SS1
GAMESDISK_MB ?= 500
GAMES_SOURCES := doom19s.zip desc14sw.zip udvd2.zip juice11.zip 2nd_real.zip unreal11.zip \
	cd2-trn.zip heartq.zip emf_vrs2.zip nooonstf.zip

gamesdisk: $(OUT)/gamesdisk.img

$(addprefix $(CACHE)/sources/,$(GAMES_SOURCES)):
	$(ROOT)/scripts/fetch.sh sources/$(notdir $@)

$(OUT)/gamesdisk.img: mkdosimg.py stage-games.sh sbmix/sbmix.asm $(OUT)/mbr.bin $(OUT)/dos622/IO.SYS \
		$(addprefix $(CACHE)/sources/,$(GAMES_SOURCES))
	./stage-games.sh $(CACHE) $(OUT)/dos622 $(DOSGAMES) $(SS1) $(OUT)/games
	python3 -I mkdosimg.py $@ --size $(GAMESDISK_MB) --mbr $(OUT)/mbr.bin --boot $(OUT)/games/boot.bin \
		$(addprefix $(OUT)/games/,IO.SYS MSDOS.SYS COMMAND.COM CONFIG.SYS AUTOEXEC.BAT GAMES.TXT DOS GAMES DEMOS)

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

# Area 5150 on MS-DOS 6.22 (your MSDN disc, WINCD, as windisk): it needs
# nearly all of 640K, and FreeDOS's kernel leaves too little on an 8088 (a
# memory allocation error after the temple scene)
a5150dos: $(OUT)/area5150-dos.img

$(OUT)/area5150-dos.img: mkdosimg.py $(OUT)/dos622/IO.SYS $(CACHE)/sources/area5150.zip
	rm -rf $(OUT)/a5150dos && mkdir -p $(OUT)/a5150dos
	unzip -qjo $(CACHE)/sources/area5150.zip -x '*.nfo' -d $(OUT)/a5150dos
	printf 'FILES=8\r\nBUFFERS=4\r\nLASTDRIVE=B\r\nSHELL=A:\\AREA5150.COM\r\n' > $(OUT)/a5150dos/CONFIG.SYS
	python3 -I mkdosimg.py $@ --floppy 720 --boot $(OUT)/dos622/boot.bin \
		$(OUT)/dos622/IO.SYS $(OUT)/dos622/MSDOS.SYS $(OUT)/a5150dos/CONFIG.SYS \
		$$(ls $(OUT)/a5150dos/* | grep -v CONFIG.SYS)

clean:
	rm -rf $(OUT)

$(OUT)/freedos360.img: mkdosimg.py $(OUT)/fat12.bin $(OUT)/fd/KERNEL.SYS
	python3 -I mkdosimg.py $@ --floppy 360 --boot $(OUT)/fat12.bin \
		$(OUT)/fd/KERNEL.SYS $(OUT)/fd/COMMAND.COM $(OUT)/fd/CONFIG.SYS $(OUT)/fd/AUTOEXEC.BAT
