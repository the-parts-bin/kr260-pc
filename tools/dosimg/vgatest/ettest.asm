; ETTEST: the ET4000's 1 MB through its segments, as SVGA programs reach it.
; Sets mode 2Eh (640x480, 256 colours: the linear byte system) through the
; Tseng BIOS, writes each of the 16 write segments (3CDh bits 0-3) with its
; own pattern at three offsets, then reads all of them back through the read
; segments (bits 4-7). Lines to port E9h (the screen is in graphics mode):
;   MODE xx             the mode the BIOS reports set (INT 10h AH=0Fh: 2E)
;   SEG s ok | SEG s FAIL off got want
;   END n               n failures
        org 100h

        mov ax, 002Eh
        int 10h
        mov ah, 0Fh
        int 10h
        push ax
        mov dx, s_mode
        call puts
        pop ax
        xor ah, ah
        call hex
        call newline

        ; The KEY, so 3CDh may be written
        mov dx, 3BFh
        mov al, 3
        out dx, al
        mov dx, 3D8h
        mov al, 0A0h
        out dx, al

        mov ax, 0A000h
        mov es, ax
        xor bx, bx              ; the segment
.wseg:  mov al, bl
        mov ah, bl
        shl ah, 4
        or al, ah
        mov dx, 3CDh
        out dx, al
        call pattern            ; AX = the segment's word
        mov [es:0000h], ax
        mov [es:7FFEh], ax
        not ax
        mov [es:0FFFEh], ax
        inc bx
        cmp bx, 16
        jb .wseg

        xor bx, bx
.rseg:  mov al, bl
        shl al, 4
        or al, 0Fh              ; (writes to the last segment: harmless)
        mov dx, 3CDh
        out dx, al
        call pattern
        mov di, 0000h
        cmp [es:di], ax
        jne .fail
        mov di, 7FFEh
        cmp [es:di], ax
        jne .fail
        not ax
        mov di, 0FFFEh
        cmp [es:di], ax
        jne .fail
        mov dx, s_seg
        call puts
        mov ax, bx
        call hex
        mov dx, s_ok
        call puts
        call newline
        jmp .next
.fail:  inc word [fails]
        push ax
        mov dx, s_seg
        call puts
        mov ax, bx
        call hex
        mov dx, s_fail
        call puts
        mov ax, di
        call hex
        mov ax, [es:di]
        call hex
        pop ax
        call hex
        call newline
.next:  inc bx
        cmp bx, 16
        jb .rseg

        xor al, al
        mov dx, 3CDh
        out dx, al
        mov ax, 0003h
        int 10h
        mov dx, s_end
        call puts
        mov ax, [fails]
        call hex
        call newline
        int 20h

; AX: segment BX's pattern
pattern:
        mov ax, bx
        mov ah, al
        xor ah, 5Ah
        or al, 30h
        ret

putc:   out 0E9h, al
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

fails   dw 0
s_mode  db 'MODE ', 0
s_seg   db 'SEG ', 0
s_ok    db 'ok', 0
s_fail  db 'FAIL ', 0
s_end   db 'END ', 0
