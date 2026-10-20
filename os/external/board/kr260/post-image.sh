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

support/scripts/genimage.sh -c "${BOARD_DIR}/genimage.cfg"
