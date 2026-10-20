#!/bin/sh
# Writes extlinux.conf for U-Boot's distro boot: kernel, device tree and the
# initramfs root filesystem all come from the SD card's boot partition.
set -e
mkdir -p "${BINARIES_DIR}"
cat > "${BINARIES_DIR}/extlinux.conf" <<__EOF
label linux
  kernel /Image
  devicetree /system.dtb
  initrd /rootfs.cpio.gz
  append console=ttyPS1,115200
__EOF
