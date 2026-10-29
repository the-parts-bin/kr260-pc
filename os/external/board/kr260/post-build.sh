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

# The image's version for the menu (kr260-ui): the repository's commit
# (-dirty: with changes not committed) and the build time
repo="${BR2_EXTERNAL_KR260_PATH}/../.."
printf '%s %s\n' "$(git -C "$repo" describe --always --dirty 2>/dev/null || echo unknown)" \
	"$(date '+%Y-%m-%d %H:%M')" > "${TARGET_DIR}/etc/pc-version"
