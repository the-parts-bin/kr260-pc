; ETREGS: what the Tseng BIOS programs for its modes. Asks the BIOS for its
; DAC type (INT 10h AX=10F1h), then sets each mode (INT 10h AH=0, or the
; High Color modes with AX=10F0h) and dumps the registers: MISC, TS 0-7,
; CRTC 0-18h, 30h-37h, 3Fh, GDC 0-8, ATC 0-14h and 16h, the DAC's pel mask
; and what a fifth read of 3C6h gives after four (a Sierra HiColor DAC's
; command register). Lines to port E9h (the screen is in graphics modes):
;   DAC ax bx           10F1h's answer
;   MODE mm ax          the mode and AX after the call
;   MISC m TS .. CRTC .. EXT .. GDC .. ATC .. DAC mask cmd
;   END
        org 100h

        mov ax, 10F1h
        int 10h
        push bx
        push ax
        mov dx, s_dac
        call puts
        pop ax
        call hex
        pop ax
        call hex
        call newline

        mov si, modes
.next:  lodsw                   ; AL the mode, AH 1: High Color (10F0h)
        or ax, ax
        jz .done
        push si
        push ax
        mov dx, s_mode
        call puts
        pop ax
        push ax
        call hex8
        pop ax
        cmp ah, 1
        je .hi
        xor ah, ah
        int 10h
        jmp .set
.hi:    mov bl, al
        mov ax, 10F0h
        int 10h
.set:   call hex
        call newline
        call dump
        pop si
        jmp .next

.done:  mov ax, 3
        int 10h
        mov dx, s_end
        call puts
        call newline
        mov ax, 4C00h
        int 21h

; The registers, with the KEY set (and left set)
dump:   mov dx, 3BFh
        mov al, 3
        out dx, al
        mov dx, 3D8h
        mov al, 0A0h
        out dx, al

        mov dx, s_misc
        call puts
        mov dx, 3CCh
        in al, dx
        call hex8
        mov dx, s_ts
        call puts
        mov cx, 8
        xor bl, bl
.ts:    mov dx, 3C4h
        mov al, bl
        out dx, al
        inc dx
        in al, dx
        call hex8
        inc bl
        loop .ts
        call newline

        mov dx, s_crtc
        call puts
        mov bl, 0
        mov cx, 19h
        call crtc_run
        call newline
        mov dx, s_ext
        call puts
        mov bl, 30h
        mov cx, 8
        call crtc_run
        mov bl, 3Fh
        mov cx, 1
        call crtc_run
        call newline

        mov dx, s_gdc
        call puts
        mov cx, 9
        xor bl, bl
.gdc:   mov dx, 3CEh
        mov al, bl
        out dx, al
        inc dx
        in al, dx
        call hex8
        inc bl
        loop .gdc
        call newline

        mov dx, s_atc
        call puts
        mov cx, 15h
        xor bl, bl
.atc:   call atc_rd
        call hex8
        inc bl
        loop .atc
        mov bl, 16h
        call atc_rd
        call hex8
        call newline

        mov dx, s_dacr
        call puts
        mov dx, 3C6h
        in al, dx
        call hex8
        mov dx, 3C8h            ; the read sequence's state reset
        in al, dx
        mov dx, 3C6h
        in al, dx
        in al, dx
        in al, dx
        in al, dx
        in al, dx               ; the fifth: the command register on a Sierra
        call hex8
        mov dx, 3C8h
        in al, dx
        call newline
        ret

; CX CRTC registers from index BL
crtc_run:
.c:     mov dx, 3D4h
        mov al, bl
        out dx, al
        inc dx
        in al, dx
        call hex8
        inc bl
        loop .c
        ret

; ATC register BL into AL (the display left on: index bit 5)
atc_rd: mov dx, 3DAh
        in al, dx
        mov dx, 3C0h
        mov al, bl
        or al, 20h
        out dx, al
        inc dx
        in al, dx
        push ax
        mov dx, 3DAh
        in al, dx
        pop ax
        ret

; A byte to port E9h, then a pause: pc-run reads the port's FIFO about
; once a millisecond (a burst overruns it)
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

hex8:   push ax
        push cx
        mov ah, al
        mov cx, 2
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
        pop ax
        ret

; Modes: AL the mode, AH 1 for High Color through 10F0h
modes   dw 0013h, 0012h, 002Eh, 0030h, 0038h, 0029h, 0037h
        dw 012Eh, 0130h
        dw 0

s_dac   db 'DAC ', 0
s_mode  db 'MODE ', 0
s_misc  db 'MISC ', 0
s_ts    db 'TS ', 0
s_crtc  db 'CRTC ', 0
s_ext   db 'EXT ', 0
s_gdc   db 'GDC ', 0
s_atc   db 'ATC ', 0
s_dacr  db 'DAC ', 0
s_end   db 'END', 0
