#!/usr/bin/env python3
# fb2png.py DUMP.gz PREFIX: grab.sh's four XRGB8888 frame buffers (8 MiB, stride
# 8192) to PREFIXn.png, up to their last non-black dot
import gzip, sys
import numpy as np
from PIL import Image
d = np.frombuffer(gzip.open(sys.argv[1]).read(), dtype=np.uint8)
for i in range(4):
    b = d[i * 8 << 20:(i + 1) * 8 << 20].reshape(1024, 2048, 4)
    nz = np.argwhere(b[:, :, :3].any(axis=2))
    if len(nz) == 0:
        print(i, 'empty'); continue
    (y0, x0), (y1, x1) = nz.min(0), nz.max(0)
    print(i, (int(x0), int(y0), int(x1), int(y1)))
    Image.fromarray(b[:y1 + 1, :x1 + 1, 2::-1].copy()).save(f'{sys.argv[2]}{i}.png')
