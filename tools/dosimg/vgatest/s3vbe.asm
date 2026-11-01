; S3VBE: the S3 Trio64V+'s VESA modes through its BIOS. Reads the VBE
; information (4F00h) and mode 101h's and 111h's (4F01h), then for each:
; sets it (4F02h) and draws through the BIOS's window function (4F05h):
;   101h  640x480, 256 colours: 16 x 16 blocks of the 256 colours (40 x 30
;         pixels each), a white frame
;   111h  640x480, 64K colours (5:6:5): three bands of ramps (red, green,
;         blue; 32 steps of 20 pixels), a white frame
; waiting about two seconds after each (the timer tick); in 111h then the
; hardware cursor at (300, 200), its image in the last 1K of the 1 MB: the
; top 32 lines stripes of 8 dots, green (foreground) and blue (background),
; the bottom 32 16-dot groups inverted and clear in turn. Lines to port E9h:
;   VBE sig ver mem      the signature's first word ('VE' = 4556h), the
;                        version, the memory in 64K units
;   MODE m attr gran win bpl     each mode's information
;   SET m ax             AX after the mode set (004Fh: done)
;   END
; then stays in 111h, for the picture.
        org 100h

        mov ax, 4F00h
        mov di, info
        int 10h
        mov dx, s_vbe
        call puts
        mov ax, [info]
        call hex
        mov ax, [info + 4]
        call hex
        mov ax, [info + 18]
        call hex
        call newline

        mov cx, 101h
        call minfo
        mov cx, 111h
        call minfo

        ; 101h: the colour blocks
        mov bx, 101h
        call setmode
        xor bp, bp                      ; the row
.r8:    mov ax, 640
        mul bp                          ; DX:AX the row's offset
        call window
        xor si, si                      ; the column
.p8:    mov ax, bp                      ; the colour: row / 30 * 16 + column / 40
        mov cl, 30
        div cl
        mov cl, 4
        shl al, cl
        mov bl, al
        mov ax, si
        mov cl, 40
        div cl
        add al, bl
        call frame
        jnc .s8
        mov al, 15
.s8:    stosb
        or di, di
        jnz .n8
        inc word [win]
        call setwin
.n8:    inc si
        cmp si, 640
        jb .p8
        inc bp
        cmp bp, 480
        jb .r8
        call pause

        ; 111h: the ramps
        mov bx, 111h
        call setmode
        xor bp, bp
.r16:   mov ax, 1280
        mul bp
        call window
        xor si, si
.p16:   mov ax, si                      ; the step, 0-31
        mov cl, 20
        div cl
        xor ah, ah
        cmp bp, 160
        jb .red
        cmp bp, 320
        jb .green
        jmp .put                        ; blue: bits 4-0
.red:   mov cl, 11                      ; bits 15-11
        shl ax, cl
        jmp .put
.green: mov cl, 6                       ; bits 10-5 (the top 5 of 6)
        shl ax, cl
.put:   call frame
        jnc .s16
        mov ax, 0FFFFh
.s16:   stosw
        or di, di
        jnz .n16
        inc word [win]
        call setwin
.n16:   inc si
        cmp si, 640
        jb .p16
        inc bp
        cmp bp, 480
        jb .r16

        ; The cursor's image: 64 lines of 4 x (AND word, XOR word), the
        ; high bytes first, at F:FC00 (CR4C/CR4D = 03FFh)
        mov word [win], 0Fh
        call setwin
        mov di, 0FC00h
        xor bp, bp
.cl:    mov cx, 4
.cg:    cmp bp, 32
        jae .low
        xor ax, ax                      ; AND 0000h, XOR FF00h: stripes
        stosw
        mov ax, 00FFh
        stosw
        jmp .cn
.low:   mov ax, 0FFFFh                  ; AND FFFFh, XOR FFFFh or 0000h
        stosw
        test cl, 1
        jz .inv
        xor ax, ax
.inv:   stosw
.cn:    loop .cg
        inc bp
        cmp bp, 64
        jb .cl

        mov dx, 3D4h
        mov si, cursor
        mov cx, (cursor_end - cursor) / 2
.cr:    lodsw
        out dx, ax
        loop .cr
        mov al, 45h                     ; (a read resets the colour stacks)
        out dx, al
        inc dx
        in al, dx
        dec dx
        mov ax, 0E04Ah                  ; foreground 07E0h (green), low byte first
        out dx, ax
        mov ax, 0074Ah
        out dx, ax
        mov ax, 1F4Bh                   ; background 001Fh (blue)
        out dx, ax
        mov ax, 004Bh
        out dx, ax
        mov ax, 0145h                   ; on
        out dx, ax

        mov dx, s_end
        call puts
        call newline
.stay:  jmp .stay

; Mode CX's information
minfo:  push cx
        mov ax, 4F01h
        mov di, mode
        int 10h
        mov dx, s_mode
        call puts
        pop ax
        call hex
        mov ax, [mode]                  ; attributes
        call hex
        mov ax, [mode + 4]              ; granularity (KB)
        call hex
        mov ax, [mode + 8]              ; window A's segment
        call hex
        mov ax, [mode + 16]             ; bytes per line
        call hex
        call newline
        ret

; Sets mode BX, ES:DI to its window
setmode:
        push bx
        mov ax, 4F02h
        int 10h
        push ax
        mov dx, s_set
        call puts
        pop ax
        pop bx
        push ax
        mov ax, bx
        call hex
        pop ax
        call hex
        call newline
        mov ax, 0A000h
        mov es, ax
        ret

; The window for offset DX:AX (64K granularity): ES:DI there
window: mov di, ax
        mov [win], dx
setwin: push ax
        push bx
        push dx
        mov ax, 4F05h
        xor bx, bx
        mov dx, [win]
        int 10h
        pop dx
        pop bx
        pop ax
        ret

; CF: (SI, BP) is on the frame
frame:  cmp bp, 0
        je .on
        cmp bp, 479
        je .on
        cmp si, 0
        je .on
        cmp si, 639
        je .on
        clc
        ret
.on:    stc
        ret

; About two seconds: 36 timer ticks
pause:  push es
        xor ax, ax
        mov es, ax
        mov cx, 36
.t:     mov ax, [es:46Ch]
.w:     cmp ax, [es:46Ch]
        je .w
        loop .t
        pop es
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

; The cursor's registers: unlocked (CR38, CR39), at (300, 200), its first
; column and line 0, its image at 3FFh x 1K
cursor  dw 4838h, 0A539h, 0146h, 2C47h, 0048h, 0C849h, 004Eh, 004Fh, 034Ch, 0FF4Dh
cursor_end:
s_vbe   db 'VBE ', 0
s_mode  db 'MODE ', 0
s_set   db 'SET ', 0
s_end   db 'END', 0
win     dw 0
info    times 512 db 0
mode    times 256 db 0
