#!/bin/sh
# On the host, for the session: serves DIR to the board on port 8765, takes its
# results into DIR/res on 8766. The board reaches 192.168.17.181 only: on
# another network nothing arrives. Stops with Ctrl-C.
R=$(cd "$(dirname "$0")/../../.." && pwd)
D=${1:-$R/core/out/session}
IP=192.168.17.181
ip -4 addr | grep -q "$IP" || { echo "this host is not at $IP"; exit 1; }
python3 "$R/tools/board/recv.py" "$D/res" "$IP" &
trap 'kill $!' EXIT
python3 -m http.server 8765 --bind "$IP" --directory "$D"
