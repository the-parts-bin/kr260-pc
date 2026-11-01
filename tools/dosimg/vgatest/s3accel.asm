; S3ACCEL: the S3 Trio64V+'s graphics engine through its I/O ports, in the
; BIOS's VESA mode 101h (640x480, 256 colours; the engine's width 640 by the
; BIOS's CR50). Each step waits for the engine (GP_STAT bit 9), then:
;   1  a rectangle fill of the screen, colour 1 (blue)
;   2  a 4 x 4 grid of 120 x 90 rectangles, colours 32-47, at (20, 20) on
;      steps of 150 x 110
;   3  a BitBLT of the grid's top left 300 x 220 to (330, 250)
;   4  CPU data, mono: a 64 x 32 checkerboard of 8-pixel squares, white
;      (15) on red (4), at (500, 20), through E2E8h (16-bit bus, a word a
;      row half)
;   5  a line (Bresenham) from (10, 470) to (630, 400), yellow (14)
; Lines to port E9h: SET ax (the mode set), STAT gp (GP_STAT after each
; step), END; then stays, for the picture.
        org 100h

        mov ax, 4F02h
        mov bx, 101h
        int 10h
        push ax
        mov dx, s_set
        call puts
        pop ax
        call hex
        call newline

        ; Unlock (CR38, CR39), the engine on (CR40 bit 0)
        mov dx, 3D4h
        mov ax, 4838h
        out dx, ax
        mov ax, 0A539h
        out dx, ax
        mov al, 40h
        out dx, al
        inc dx
        in al, dx
        or al, 1
        out dx, al

        ; The scissors: the screen; PIX_CNTL: always the foreground
        call wait_idle
        mov dx, 0BEE8h
        mov ax, 1000h                   ; top 0
        out dx, ax
        mov ax, 2000h                   ; left 0
        out dx, ax
        mov ax, 3000h + 479             ; bottom
        out dx, ax
        mov ax, 4000h + 639             ; right
        out dx, ax
        mov ax, 0A000h                  ; PIX_CNTL
        out dx, ax
        mov dx, 0AAE8h                  ; WRT_MASK
        mov ax, 0FFFFh
        out dx, ax
        mov dx, 0BAE8h                  ; FRGD_MIX: the colour, replace
        mov ax, 0027h
        out dx, ax

        ; 1: the screen
        mov ax, 1
        xor bx, bx
        xor cx, cx
        mov si, 639
        mov di, 479
        call rect
        call stat

        ; 2: the grid
        mov bp, 32                      ; the colour
        mov cx, 20                      ; y
.gy:    mov bx, 20                      ; x
.gx:    mov ax, bp
        push bx
        push cx
        mov si, 119
        mov di, 89
        call rect
        pop cx
        pop bx
        inc bp
        add bx, 150
        cmp bx, 620
        jb .gx
        add cx, 110
        cmp cx, 460
        jb .gy
        call stat

        ; 3: the BitBLT (FRGD_MIX: display memory, replace)
        call wait_idle
        mov dx, 0BAE8h
        mov ax, 0067h
        out dx, ax
        mov dx, 86E8h                   ; source (0, 0)
        xor ax, ax
        out dx, ax
        mov dx, 82E8h
        out dx, ax
        mov dx, 8EE8h                   ; destination (330, 250)
        mov ax, 330
        out dx, ax
        mov dx, 8AE8h
        mov ax, 250
        out dx, ax
        mov dx, 96E8h                   ; 300 x 220
        mov ax, 299
        out dx, ax
        mov dx, 0BEE8h
        mov ax, 219
        out dx, ax
        mov dx, 9AE8h                   ; BitBLT, +X +Y, draw
        mov ax, 0C0B1h
        out dx, ax
        call stat

        ; 4: CPU data, mono (PIX_CNTL: CPU data selects; the colours white
        ; on red)
        call wait_idle
        mov dx, 0BEE8h
        mov ax, 0A080h
        out dx, ax
        mov dx, 0A6E8h                  ; FRGD_COLOR
        mov ax, 15
        out dx, ax
        mov dx, 0A2E8h                  ; BKGD_COLOR
        mov ax, 4
        out dx, ax
        mov dx, 0BAE8h                  ; FRGD_MIX: the colour
        mov ax, 0027h
        out dx, ax
        mov dx, 0B6E8h                  ; BKGD_MIX: the colour
        mov ax, 0007h
        out dx, ax
        mov dx, 86E8h
        mov ax, 500
        out dx, ax
        mov dx, 82E8h
        mov ax, 20
        out dx, ax
        mov dx, 96E8h                   ; 64 x 32
        mov ax, 63
        out dx, ax
        mov dx, 0BEE8h
        mov ax, 31
        out dx, ax
        mov dx, 9AE8h                   ; rectangle, CPU data, 16-bit bus, draw
        mov ax, 43B1h
        out dx, ax
        mov dx, 0E2E8h
        xor cx, cx                      ; the row
.cr:    mov ax, 0FF00h                  ; (the high byte first: 8 on, 8 off)
        test cl, 8
        jz .c1
        not ax
.c1:    out dx, ax                      ; four words a row of 64
        out dx, ax
        out dx, ax
        out dx, ax
        inc cx
        cmp cx, 32
        jb .cr
        call stat

        ; 5: the line: 620 along X, 70 up; the axial step 2 x 70, the
        ; diagonal step 2 x (70 - 620), the error 2 x 70 - 620 (- 1 for +X)
        call wait_idle
        mov dx, 0BEE8h
        mov ax, 0A000h
        out dx, ax
        mov dx, 0A6E8h
        mov ax, 14
        out dx, ax
        mov dx, 86E8h
        mov ax, 10
        out dx, ax
        mov dx, 82E8h
        mov ax, 470
        out dx, ax
        mov dx, 8AE8h                   ; axial step
        mov ax, 140
        out dx, ax
        mov dx, 8EE8h                   ; diagonal step
        mov ax, -1100
        out dx, ax
        mov dx, 92E8h                   ; error term
        mov ax, -481
        out dx, ax
        mov dx, 96E8h                   ; 620 + 1 pixels
        mov ax, 620
        out dx, ax
        mov dx, 9AE8h                   ; line, +X -Y, X major, draw
        mov ax, 2031h
        out dx, ax
        call stat

        mov dx, s_end
        call puts
        call newline
.stay:  jmp .stay

; A rectangle: colour AX, at (BX, CX), width SI + 1, height DI + 1
rect:   push ax
        call wait_idle
        pop ax
        mov dx, 0A6E8h                  ; FRGD_COLOR
        out dx, ax
        mov dx, 86E8h                   ; CUR_X
        mov ax, bx
        out dx, ax
        mov dx, 82E8h                   ; CUR_Y
        mov ax, cx
        out dx, ax
        mov dx, 96E8h                   ; MAJ_AXIS_PCNT
        mov ax, si
        out dx, ax
        mov dx, 0BEE8h                  ; MIN_AXIS_PCNT
        mov ax, di
        out dx, ax
        mov dx, 9AE8h                   ; rectangle fill, +X +Y, draw
        mov ax, 40B1h
        out dx, ax
        ret

; Until the engine is idle (GP_STAT bit 9 clear)
wait_idle:
        push ax
        push dx
        mov dx, 9AE8h
.w:     in ax, dx
        test ah, 2
        jnz .w
        pop dx
        pop ax
        ret

; STAT and GP_STAT once idle
stat:   call wait_idle
        mov dx, s_stat
        call puts
        mov dx, 9AE8h
        in ax, dx
        call hex
        call newline
        ret

; A byte to port E9h, then a pause (pc-run reads the port's FIFO about once
; a millisecond)
putc:   out 0E9h, al
        push cx
        mov cx, 4000
.w:     loop .w
        pop cx
        ret

puts:   push si
        mov si, dx
.n:     lodsb
        or al, al
        jz .e
        call putc
        jmp .n
.e:     pop si
        ret

newline: mov al, 13
        call putc
        mov al, 10
        jmp putc

hex:    push cx
        mov cx, 4
.d:     rol ax, 1
        rol ax, 1
        rol ax, 1
        rol ax, 1
        push ax
        and al, 0Fh
        add al, '0'
        cmp al, '9'
        jbe .o
        add al, 7
.o:     call putc
        pop ax
        loop .d
        mov al, ' '
        call putc
        pop cx
        ret

s_set   db 'SET ', 0
s_stat  db 'STAT ', 0
s_end   db 'END', 0
