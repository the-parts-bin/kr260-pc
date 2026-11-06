#!/bin/sh
# On the host, before the session: everything the board fetches, in DIR
# (default core/out/session), with its MANIFEST. Bitstreams from core/out,
# floppies from tools/dosimg/out. Fails if one is missing.
set -eu
R=$(cd "$(dirname "$0")/../../.." && pwd)
D=${1:-$R/core/out/session}
mkdir -p "$D"
BINS="pci-voodoo-85-4m pci-voodoo-100-4m pci-voodoo-85-1m"
IMGS="vt-s3hi vt-s3show vt-s3bench vt-s3vbe vt-vdtest membench"
for b in $BINS; do
	cp "$R/core/out/$b.bin" "$D/"
done
for i in $IMGS; do
	cp "$R/tools/dosimg/out/$i.img" "$D/"
done
cp "$R/tools/board/session/bs.sh" "$D/"
mk() {                          # mk ID BITSTREAM NAME
	cat > "$D/$1.conf" <<CONF
PC_NAME="$3"
PC_BITSTREAM=/data/pc/bitstreams/$2.bin
PC_ROMS="/data/pc/roms/seabios.bin@e0000 /data/pc/roms/s3-trio64vp-phoenix.rom@c0000"
PC_CMOS=yes
PC_MACHINE_OPTS="--pnp --mouse ps2"
PC_MEMORY=65536
PC_NET=tap0@br0
CONF
}
mk s85 pci-voodoo-85-4m "PCI 85.9 MHz, S3 4 MB, Voodoo, counters"
mk s100 pci-voodoo-100-4m "PCI 100.2 MHz, S3 4 MB, Voodoo, counters"
mk c85 pci-voodoo-85-1m "PCI 85.9 MHz, S3 1 MB, Voodoo, counters"
cd "$D"
{
	for b in $BINS; do md5sum "$b.bin"; done
	for i in $IMGS; do md5sum "$i.img"; done
	md5sum bs.sh s85.conf s100.conf c85.conf
} | sed 's/  / /' > MANIFEST
cat MANIFEST
