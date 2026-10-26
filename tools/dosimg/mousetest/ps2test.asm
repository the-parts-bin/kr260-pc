; PS2TEST: the PS/2 mouse (the 8042's aux port) as the BIOS and a program
; find it. Lines to the screen and port E9h:
;   EQUIP xxxx          INT 11h: bit 2 set when the BIOS found a pointing device
;   INIT ah cf          INT 15h C205h (3-byte packets): AH and the carry
;   RESET ah cf bx      C201h: and BH:BL (the device's ID, AAh)
;   TYPE ah cf bh       C204h: the device's ID (00h)
;   ENABLE ah cf        C207h (our handler), C200h BH=1
;   PACKETS n xx yy ss  the handler's calls in a second (about 25 from the
;                       testbench), the last X, Y and status
;   DIRECT xx xx st     the 8042 directly, the BIOS's handler off: D4h F2h,
;                       the answer (FA 00) and the status after it (bit 5:
;                       aux data)
;   END
        org 100h

        mov dx, s_equip
        call puts
        int 11h
        call hex
        call newline

        mov dx, s_init
        call puts
        mov ax, 0C205h
        mov bh, 3
        int 15h
        call ah_cf
        call newline

        mov dx, s_reset
        call puts
        mov ax, 0C201h
        int 15h
        push bx
        call ah_cf
        pop ax
        call hex
        call newline

        mov dx, s_type
        call puts
        mov ax, 0C204h
        int 15h
        push bx
        call ah_cf
        pop ax
        mov al, ah
        xor ah, ah
        call hex
        call newline

        mov dx, s_enable
        call puts
        mov ax, 0C207h
        push cs
        pop es
        mov bx, handler
        int 15h
        mov ax, 0C200h
        mov bh, 1
        int 15h
        call ah_cf
        call newline

        call ticks
        mov si, ax
.wait:  call ticks
        sub ax, si
        cmp ax, 18
        jb .wait
        mov ax, 0C200h          ; disable
        mov bh, 0
        int 15h

        mov dx, s_packets
        call puts
        mov ax, [count]
        call hex
        mov al, [px]
        xor ah, ah
        call hex
        mov al, [py]
        call hex
        mov al, [pst]
        call hex
        call newline

        ; Directly: the device's ID through D4h, interrupts off
        cli
        mov al, 0D4h
        call kbc_cmd
        mov al, 0F2h
        out 60h, al
        call kbc_read
        mov [r1], al
        call kbc_read
        mov [r2], al
        in al, 64h
        mov [r3], al
        sti
        mov dx, s_direct
        call puts
        mov al, [r1]
        xor ah, ah
        call hex
        mov al, [r2]
        call hex
        mov al, [r3]
        call hex
        call newline

        mov dx, s_end
        call puts
        call newline
        int 20h

; The BIOS's pointing device handler: status, X, Y, 0 on the stack (far)
handler:
        push bp
        mov bp, sp
        inc word [cs:count]
        mov al, [bp + 12]
        mov [cs:pst], al
        mov al, [bp + 10]
        mov [cs:px], al
        mov al, [bp + 8]
        mov [cs:py], al
        pop bp
        retf

kbc_cmd:
        push ax
.w:     in al, 64h
        test al, 2
        jnz .w
        pop ax
        out 64h, al
        ret

; A byte from the output buffer (or FFh after a while)
kbc_read:
        mov cx, 0
.w:     in al, 64h
        test al, 1
        jnz .got
        loop .w
        mov al, 0FFh
        ret
.got:   in al, 60h
        ret

ah_cf:  pushf
        mov al, ah
        xor ah, ah
        call hex
        popf
        mov ax, 0
        adc ax, 0
        jmp hex

ticks:  push es
        mov ax, 40h
        mov es, ax
        mov ax, [es:6Ch]
        pop es
        ret

putc:   push ax
        push dx
        out 0E9h, al
        mov dl, al
        mov ah, 2
        int 21h
        pop dx
        pop ax
        ret

puts:   push si
        mov si, dx
.next:  lodsb
        or al, al
        jz .end
        call putc
        jmp .next
.end:   pop si
        ret

newline: mov al, 13
        call putc
        mov al, 10
        jmp putc

hex:    push cx
        mov cx, 4
.digit: rol ax, 1
        rol ax, 1
        rol ax, 1
        rol ax, 1
        push ax
        and al, 0Fh
        add al, '0'
        cmp al, '9'
        jbe .out
        add al, 7
.out:   call putc
        pop ax
        loop .digit
        mov al, ' '
        call putc
        pop cx
        ret

count   dw 0
px      db 0
py      db 0
pst     db 0
r1      db 0
r2      db 0
r3      db 0
s_equip db 'EQUIP ', 0
s_init  db 'INIT ', 0
s_reset db 'RESET ', 0
s_type  db 'TYPE ', 0
s_enable db 'ENABLE ', 0
s_packets db 'PACKETS ', 0
s_direct db 'DIRECT ', 0
s_end   db 'END', 0
