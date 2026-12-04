# Specifications

Datasheets, manuals and schematics used as references. The files are
third-party and not redistributable, so only this list is in the
repository; keep your own copies here.

| File | What | Used for |
|---|---|---|
| `mc6845.pdf` | Motorola MC6845 CRT Controller datasheet (23 pages, scan with a text layer) | the 6845 in `rtl/video/cga` (`cgax.sv`, `crtc6845.sv`) and the MDA |
| `Color_Graphics_Adapter_-_Manual.pdf` | IBM Color/Graphics Monitor Adapter, Technical Reference section (42 pages, logic diagrams on pages 32-37, scans) | `cgax.sv`: the status port (sheet 2, U36's LS244: bit 0 the 6845's DE through an LS04, bit 3 VSYNC through U21), U21's LS174 on HCLK (sheet 5), the 6845's CLK = -CCLK (sheet 1) |
| `cl-gd543x-4x.pdf` | Cirrus Logic CL-GD543X/'4X (5430/5434/5436/5440) Preliminary Data Book v6.0, January 1996 (95 pages, scans, no text layer): pins, functional blocks, video modes, register list (pp. 3-46 to 3-49), timing; register bit definitions are in the separate Technical Reference Manual | sizing a possible CL-GD5434 in place of the S3 Trio64 |
