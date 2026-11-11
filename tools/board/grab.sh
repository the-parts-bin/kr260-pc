# On the board: grab.sh NAME: the four frame buffers (32 MiB at the UIO buffer)
# to the host's recv.py as NAME.gz
dd if=/dev/mem bs=1M skip=$((0x6fe00000 >> 20)) count=32 2>/dev/null | gzip -1 > /tmp/fb.gz
base64 /tmp/fb.gz > /tmp/fb.b64
# (HOST: the host running recv.py)
wget -q -O - --post-file=/tmp/fb.b64 http://${HOST:-192.168.17.181}:8766/$1.gz
