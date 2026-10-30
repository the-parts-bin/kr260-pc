; KBRESET: the restart Windows does: the keyboard controller's reset pulse
; (OUT 64h, FEh: the CPU alone reset, the BIOS starting over). Prints a line
; and resets; the BIOS boots the floppy again and it prints the line again,
; so a log with the line twice (or more) is a working restart. Lines to
; port E9h:
;   KBRESET
        org 100h

        mov dx, s_line
        call puts
        call newline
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

s_line  db 'KBRESET', 0
