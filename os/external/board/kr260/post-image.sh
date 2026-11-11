#!/bin/sh
# Builds system.dtb (kernel KR260 tree + our overlays) and the SD card image.
set -e
BOARD_DIR="$(dirname "$0")"
BASE_DTB="${BINARIES_DIR}/zynqmp-smk-k26-revA-sck-kr-g-revB.dtb"

OVERLAYS=""
for dtso in "${BOARD_DIR}"/dts/*.dtso; do
	dtbo="${BINARIES_DIR}/$(basename "${dtso%.dtso}").dtbo"
	"${HOST_DIR}/bin/dtc" -@ -I dts -O dtb -o "${dtbo}" "${dtso}"
	OVERLAYS="${OVERLAYS} ${dtbo}"
done
"${HOST_DIR}/bin/fdtoverlay" -i "${BASE_DTB}" -o "${BINARIES_DIR}/system.dtb" ${OVERLAYS}

# Compressed kernel for scripts/jtagboot.py (JTAG downloads are slow)
gzip -9 -n -c "${BINARIES_DIR}/Image" > "${BINARIES_DIR}/Image.gz"

# The data partition holds the machines' bitstreams (staged by pl-firmware
# in ${BINARIES_DIR}/data), with room to spare; the first boot grows it to
# fill the card
mkdir -p "${BINARIES_DIR}/data"
# ...and the free FreeDOS disk images when tools/dosimg has built them (make
# disks), so that the first boot (the XT, hard disk freedos.img) finds DOS
REPO="$(cd "${BOARD_DIR}/../../../.." && pwd)"
for img in freedos.img freedos360.img; do
	if [ -f "${REPO}/tools/dosimg/out/${img}" ]; then
		mkdir -p "${BINARIES_DIR}/data/pc/images"
		cp "${REPO}/tools/dosimg/out/${img}" "${BINARIES_DIR}/data/pc/images/"
	fi
done
data_mb=$(( $(du -sm "${BINARIES_DIR}/data" | cut -f1) + 64 ))
sed -e "/image data.ext4/,/^}/s|^\(\t*\)use-mke2fs = true|&\n\1extraargs = \"-d ${BINARIES_DIR}/data\"|" \
    -e "/image data.ext4/,/^}/{/^\t*empty = true/d}" \
    -e "/image data.ext4/,/^}/s|^\(\t*\)size = 64M|\1size = ${data_mb}M|" \
    "${BOARD_DIR}/genimage.cfg" > "${BINARIES_DIR}/genimage.cfg"
support/scripts/genimage.sh -c "${BINARIES_DIR}/genimage.cfg"
