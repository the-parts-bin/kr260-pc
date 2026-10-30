; KBRESET: the restart Windows does: the keyboard controller's reset pulse
; (OUT 64h, FEh: the CPU alone reset, the BIOS starting over). Prints a line
; and resets; the BIOS boots the floppy again and it prints the line again,
; so a log with the line twice (or more) is a working restart. Lines to
; port E9h:
;   KBRESET ss       ss: the CMOS shutdown byte (0Fh) found, cleared before
;                    the reset
        org 100h

        mov dx, s_line
        call puts
        ; the CMOS shutdown byte (0Fh) as found, then cleared: 0 is a cold
        ; start (POST); 5, 9, 0Ah make the BIOS resume at 40:67h instead
        mov al, 0Fh
        out 70h, al
        in al, 71h
        call hex8
        call newline
        mov al, 0Fh
        out 70h, al
        xor al, al
        out 71h, al
        ; the keyboard controller's input buffer empty, then the pulse
.w:     in al, 64h
        test al, 2
        jnz .w
        mov al, 0FEh
        out 64h, al
.stay:  hlt
        jmp .stay

; A byte to port E9h, then a pause (pc-run reads the port's FIFO about once
; a millisecond)
putc:   out 0E9h, al
        push cx
        mov cx, 4000
.p:     loop .p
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
        pop cx
        pop ax
        ret

s_line  db 'KBRESET ', 0
