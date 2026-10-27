; CDTEST: the 486's ATAPI CD-ROM (secondary channel, 170h), talked to
; directly (no driver), polled (nIEN set). Lines to port E9h and the
; screen, NAME ok | NAME FAIL got want, then END n (failures):
;   SIGNATURE   cylinder registers after reset: EB14
;   IDENTIFY    IDENTIFY PACKET DEVICE word 0: 85C0
;   ATTENTION   the first TEST UNIT READY: CHECK CONDITION, sense key 6
;   READY       the second: good
;   INQUIRY     peripheral type (byte 0): 0005
;   CAPACITY    READ CAPACITY's block size, high word of the low half: 0800
;   PVD         READ(10) sector 16 bytes 1-2 ("CD"): 4443
;   RANGE       READ(10) past the end: sense key 5
;   COUNT       the bytes the drive gave for READ(10): 0800
        org 100h

BASE    equ 170h
CTRL    equ 376h

        mov dx, s_title
        call puts
        call newline

        ; Polled: interrupts off; a soft reset
        mov dx, CTRL
        mov al, 06h                     ; SRST, nIEN
        out dx, al
        call delay
        mov al, 02h
        out dx, al
        call delay
        mov dx, BASE + 6
        mov al, 0A0h
        out dx, al
        call wait_bsy
        mov dx, BASE + 5
        in al, dx
        mov ah, al
        dec dx
        in al, dx
        mov bx, 0EB14h
        mov dx, s_signature
        call check

        ; IDENTIFY PACKET DEVICE
        mov dx, BASE + 7
        mov al, 0A1h
        out dx, al
        call wait_bsy
        mov dx, BASE
        mov di, buf
        mov cx, 256
        cld
        rep insw
        mov ax, [buf]
        mov bx, 85C0h
        mov dx, s_identify
        call check

        ; TEST UNIT READY: the disc's unit attention first
        mov si, p_tur
        call packet
        mov si, p_sense
        call packet
        mov al, [buf + 2]
        and ax, 0Fh
        mov bx, 6
        mov dx, s_attention
        call check
        mov si, p_tur
        call packet
        mov ax, [err]
        mov bx, 0
        mov dx, s_ready
        call check

        mov si, p_inquiry
        call packet
        mov al, [buf]
        xor ah, ah
        mov bx, 5
        mov dx, s_inquiry
        call check

        mov si, p_capacity
        call packet
        mov ax, [buf + 6]               ; big endian 00000800h: bytes 6-7 = 08 00
        xchg al, ah
        mov bx, 0800h
        mov dx, s_capacity
        call check

        mov si, p_read16
        call packet
        mov ax, [buf + 1]
        xchg al, ah
        mov bx, 4344h                   ; 'C' 'D'
        mov dx, s_pvd
        call check
        mov ax, [got]
        mov bx, 0800h
        mov dx, s_count
        call check

        ; Past the end
        mov si, p_readfar
        call packet
        mov si, p_sense
        call packet
        mov al, [buf + 2]
        and ax, 0Fh
        mov bx, 5
        mov dx, s_range
        call check

        mov dx, s_end
        call puts
        mov ax, [fails]
        call hex
        call newline
        int 20h

; A packet command (12 bytes at SI): data in to buf (at most 2048 bytes a
; DRQ, any number of DRQs), [got] the bytes, [err] 1 on CHECK CONDITION
packet: mov word [got], 0
        mov word [err], 0
        mov di, buf
        mov dx, BASE + 1
        xor al, al
        out dx, al                      ; PIO
        mov dx, BASE + 4
        out dx, al                      ; byte count limit 0800h
        inc dx
        mov al, 08h
        out dx, al
        mov dx, BASE + 7
        mov al, 0A0h
        out dx, al
        call wait_bsy
        mov dx, BASE
        mov cx, 6
        cld
        rep outsw
.phase: call wait_bsy
        mov dx, BASE + 7
        in al, dx
        test al, 08h                    ; DRQ: data
        jz .status
        mov dx, BASE + 5
        in al, dx
        mov ah, al
        dec dx
        in al, dx
        add [got], ax
        mov cx, ax
        inc cx
        shr cx, 1
        mov dx, BASE
        rep insw
        jmp .phase
.status:
        test al, 01h
        jz .ok
        mov word [err], 1
.ok:    ret

wait_bsy:
        push ax
        push dx
        push cx
        mov dx, BASE + 7
        mov cx, 0
.w:     in al, dx
        test al, 80h
        jz .d
        loop .w
.d:     pop cx
        pop dx
        pop ax
        ret

delay:  push cx
        mov cx, 2000
.l:     loop .l
        pop cx
        ret

; DX the name, AX got, BX want
check:  push ax
        call puts
        pop ax
        cmp ax, bx
        jne .f
        mov dx, s_ok
        call puts
        call newline
        ret
.f:     inc word [fails]
        mov dx, s_fail
        call puts
        call hex
        mov ax, bx
        call hex
        call newline
        ret

putc:   out 0E9h, al
        push ax
        push bx
        mov ah, 0Eh
        mov bx, 7
        int 10h
        pop bx
        pop ax
        ret

puts:   push si
        push ax
        mov si, dx
.n:     lodsb
        or al, al
        jz .e
        call putc
        jmp .n
.e:     pop ax
        pop si
        ret

newline: push ax
        mov al, 13
        call putc
        mov al, 10
        call putc
        pop ax
        ret

hex:    push cx
        push ax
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
        pop ax
        pop cx
        ret

p_tur      db 00h, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
p_sense    db 03h, 0, 0, 0, 18, 0, 0, 0, 0, 0, 0, 0
p_inquiry  db 12h, 0, 0, 0, 36, 0, 0, 0, 0, 0, 0, 0
p_capacity db 25h, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
p_read16   db 28h, 0, 0, 0, 0, 16, 0, 0, 1, 0, 0, 0
p_readfar  db 28h, 0, 0, 0FFh, 0, 0, 0, 0, 1, 0, 0, 0

got     dw 0
err     dw 0
fails   dw 0
s_title db 'CDTEST', 0
s_signature db 'SIGNATURE ', 0
s_identify db 'IDENTIFY ', 0
s_attention db 'ATTENTION ', 0
s_ready db 'READY ', 0
s_inquiry db 'INQUIRY ', 0
s_capacity db 'CAPACITY ', 0
s_pvd   db 'PVD ', 0
s_count db 'COUNT ', 0
s_range db 'RANGE ', 0
s_ok    db 'ok', 0
s_fail  db 'FAIL ', 0
s_end   db 'END ', 0

buf:
