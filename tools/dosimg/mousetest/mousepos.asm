; MOUSEPOS: the mouse driver's view of the mouse (INT 33h), for the
; simulation (make -C sim xt-mouse) and the board: resets the driver, then
; for three seconds reports each new position and button state. Lines of
; text go to the screen and to port E9h (the testbench prints them, pc-run
; logs them):
;   RESET AX BX         AX = FFFF: a driver, BX buttons
;   POS X Y B           position and buttons, when they change
;   END
        org 100h

        mov dx, s_reset
        call puts
        xor ax, ax
        int 33h
        push ax
        call hex
        mov ax, bx
        call hex
        call newline
        pop ax
        cmp ax, 0FFFFh
        jne .done
        mov ax, 4               ; position 100, 50
        mov cx, 100
        mov dx, 50
        int 33h

        mov ax, 40h
        mov es, ax
        mov si, [es:6Ch]
.poll:
        mov ax, 3
        int 33h
        cmp cx, [last_x]
        jne .changed
        cmp dx, [last_y]
        jne .changed
        cmp bx, [last_b]
        je .wait
.changed:
        mov [last_x], cx
        mov [last_y], dx
        mov [last_b], bx
        mov dx, s_pos
        call puts
        mov ax, [last_x]
        call hex
        mov ax, [last_y]
        call hex
        mov ax, [last_b]
        call hex
        call newline
.wait:
        mov ax, [es:6Ch]
        sub ax, si
        cmp ax, 55              ; 3 seconds
        jb .poll
.done:
        mov dx, s_end
        call puts
        call newline
        int 20h

; A character to the screen and port E9h
putc:   push ax
        push dx
        out 0E9h, al
        mov dl, al
        mov ah, 2
        int 21h
        pop dx
        pop ax
        ret

; The 0-terminated string at DX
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

; AX in hex and a space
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

last_x  dw 0FFFFh
last_y  dw 0FFFFh
last_b  dw 0FFFFh
s_reset db 'RESET ', 0
s_pos   db 'POS ', 0
s_end   db 'END', 0
