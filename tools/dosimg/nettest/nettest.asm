; NETTEST: the AT's NE2000 (340h, IRQ3) on a looped-back wire (pc-run or
; the testbench with --net loopback), talked to directly in word mode.
; Lines to port E9h and the screen, NAME ok | NAME FAIL got want, then
; END n (failures):
;   RESET       ISR after a read of the reset port: 0080
;   PROM        the address PROM's bytes 14 and 15 ('WW', an NE2000; read
;               doubled, words 14 and 15): 5757 5757
;   RDC         ISR after the PROM's remote read: 0040
;   TRANSMIT    ISR after a frame to our own address: 0002
;   RECEIVE     ISR once it is back: 0001
;   CURR        the ring's current page after it: 0048
;   HEADER      its ring header: status 01, next page 48h: 4801
;   LENGTH      and length (64 + the header's 4): 0044
;   DATA        the frame's bytes mismatched: 0000
;   BROADCAST   ISR after a frame to FF..FF comes back: 0001
;   FILTER      ISR after a frame to another address: 0000
;   IRQ         IRQ3's handler ran for a received frame: 0001
        org 100h

BASE    equ 340h
DATA    equ BASE + 10h
RESET   equ BASE + 1Fh
CR      equ BASE + 0
ISR     equ BASE + 7
LEN     equ 64

        mov dx, s_title
        call puts
        call newline

        ; Reset: a read of the reset port, written back
        mov dx, RESET
        in al, dx
        out dx, al
        call delay
        mov dx, ISR
        in al, dx
        and ax, 80h
        mov bx, 80h
        mov dx, s_reset
        call check

        ; Stopped, page 0: word mode, the ring 46h-80h, transmit buffer 40h
        mov si, init
.i:     lodsw
        cmp ax, 0FFFFh
        je .id
        mov dx, BASE
        add dl, al
        mov al, ah
        out dx, al
        jmp .i
.id:

        ; The PROM: 32 bytes from 0000h
        mov ax, 0
        mov cx, 32
        call rd_start
        mov di, prom
        mov cx, 16
        mov dx, DATA
        cld
        rep insw
        mov ax, [prom + 28]
        mov bx, 5757h
        mov dx, s_prom
        call check
        mov ax, [prom + 30]
        mov bx, 5757h
        mov dx, s_prom
        call check
        mov dx, ISR
        in al, dx
        and ax, 40h
        mov bx, 40h
        mov dx, s_rdc
        call check
        mov al, 40h
        out dx, al

        ; Our address (the PROM's even bytes) into PAR, CURR 47h; started
        mov dx, CR
        mov al, 61h
        out dx, al
        mov si, prom
        mov di, mac
        mov cx, 6
        mov dx, BASE + 1
.p:     lodsw
        out dx, al
        mov [di], al
        inc di
        inc dx
        loop .p
        mov al, 47h                     ; CURR
        out dx, al
        mov dx, CR
        mov al, 22h
        out dx, al

        ; A frame to ourselves
        mov si, mac
        call send
        mov dx, ISR
        mov ah, 02h
        call wait_isr
        mov bx, 02h
        mov dx, s_transmit
        call check
        mov dx, ISR
        mov ah, 01h
        call wait_isr
        mov bx, 01h
        mov dx, s_receive
        call check
        mov dx, CR
        mov al, 62h
        out dx, al
        mov dx, BASE + 7
        in al, dx
        xor ah, ah
        mov bx, 48h
        push ax
        mov dx, CR
        mov al, 22h
        out dx, al
        pop ax
        mov dx, s_curr
        call check

        ; The ring header and the frame at 4700h
        mov ax, 4700h
        mov cx, LEN + 4
        call rd_start
        mov dx, DATA
        in ax, dx
        mov bx, 4801h
        mov dx, s_header
        call check
        mov dx, DATA
        in ax, dx
        mov bx, LEN + 4
        mov dx, s_length
        call check
        mov di, buf
        mov cx, LEN / 2
        mov dx, DATA
        rep insw
        mov si, buf
        mov di, frame
        mov cx, LEN
        xor ax, ax
.c:     cmpsb
        je .cn
        inc ax
.cn:    loop .c
        mov bx, 0
        mov dx, s_data
        call check
        mov dx, BASE + 3                ; BNRY: the frame is taken
        mov al, 48h
        out dx, al
        mov dx, ISR
        mov al, 0FFh
        out dx, al

        ; Broadcast
        mov si, bcast
        call send
        mov dx, ISR
        mov ah, 01h
        call wait_isr
        mov bx, 01h
        mov dx, s_broadcast
        call check
        mov dx, BASE + 3
        mov al, 49h
        out dx, al
        mov dx, ISR
        mov al, 0FFh
        out dx, al

        ; Someone else's: sent, not received
        mov si, other
        call send
        mov dx, ISR
        mov ah, 02h
        call wait_isr
        mov dx, ISR
        mov ah, 01h
        call wait_isr
        mov bx, 0
        mov dx, s_filter
        call check
        mov dx, ISR
        mov al, 0FFh
        out dx, al

        ; IRQ3 (INT 0Bh) for a received frame
        cli
        push es
        xor ax, ax
        mov es, ax
        mov ax, [es:0Bh * 4]
        mov [old_irq], ax
        mov ax, [es:0Bh * 4 + 2]
        mov [old_irq + 2], ax
        mov word [es:0Bh * 4], irq3
        mov [es:0Bh * 4 + 2], cs
        pop es
        in al, 21h
        mov [old_mask], al
        and al, 0F7h
        out 21h, al
        sti
        mov dx, BASE + 0Fh              ; IMR: PRX
        mov al, 01h
        out dx, al
        mov si, mac
        call send
        mov cx, 0
.w:     cmp word [irqs], 0
        jne .wd
        call delay
        loop .w
.wd:    cli
        mov dx, BASE + 0Fh
        mov al, 0
        out dx, al
        mov al, [old_mask]
        out 21h, al
        push es
        xor ax, ax
        mov es, ax
        mov ax, [old_irq]
        mov [es:0Bh * 4], ax
        mov ax, [old_irq + 2]
        mov [es:0Bh * 4 + 2], ax
        pop es
        sti
        mov ax, [irqs]
        mov bx, 1
        mov dx, s_irq
        call check

        mov dx, s_end
        call puts
        mov ax, [fails]
        call hex
        call newline
        mov ax, 4C00h
        int 21h

irq3:   push ax
        push dx
        inc word [cs:irqs]
        mov dx, ISR
        mov al, 0FFh
        out dx, al
        mov al, 20h
        out 20h, al
        pop dx
        pop ax
        iret

; A remote read of CX bytes from AX
rd_start:
        push ax
        mov dx, BASE + 0Ah
        mov al, cl
        out dx, al
        inc dx
        mov al, ch
        out dx, al
        pop ax
        mov dx, BASE + 8
        out dx, al
        inc dx
        mov al, ah
        out dx, al
        mov dx, CR
        in al, dx
        and al, 0C0h
        or al, 0Ah
        out dx, al
        ret

; Sends a LEN-byte frame to the address at SI (from us, a pattern after)
send:   mov di, frame
        push si
        mov cx, 6
        rep movsb
        mov si, mac
        mov cx, 6
        rep movsb
        pop si
        mov cx, LEN - 12
        mov al, 1
.f:     stosb
        add al, 3
        loop .f
        ; Remote write into 4000h
        mov dx, BASE + 0Ah
        mov al, LEN
        out dx, al
        inc dx
        mov al, 0
        out dx, al
        mov dx, BASE + 8
        out dx, al
        inc dx
        mov al, 40h
        out dx, al
        mov dx, CR
        mov al, 12h
        out dx, al
        mov si, frame
        mov cx, LEN / 2
        mov dx, DATA
        rep outsw
        mov dx, ISR
        mov ah, 40h
        call wait_isr
        mov dx, ISR
        mov al, 40h
        out dx, al
        ; Transmit
        mov dx, BASE + 4
        mov al, 40h
        out dx, al
        inc dx
        mov al, LEN
        out dx, al
        inc dx
        mov al, 0
        out dx, al
        mov dx, CR
        mov al, 26h
        out dx, al
        ret

; Waits for ISR bits AH (DX = ISR); AX = those set
wait_isr:
        push cx
        mov cx, 2000
.l:     in al, dx
        and al, ah
        jnz .d
        call delay
        loop .l
.d:     xor ah, ah
        pop cx
        ret

delay:  push cx
        push ax
        mov cx, 100
.l:     in al, 80h
        loop .l
        pop ax
        pop cx
        ret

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

; Register, value pairs (page 0, stopped)
init    db 00h, 21h                     ; CR: stop, no DMA
        db 0Eh, 49h                     ; DCR: word mode
        db 0Ah, 00h, 0Bh, 00h           ; RBCR
        db 0Ch, 04h                     ; RCR: broadcasts
        db 0Dh, 00h                     ; TCR
        db 01h, 46h, 02h, 80h           ; PSTART, PSTOP
        db 03h, 46h, 04h, 40h           ; BNRY, TPSR
        db 07h, 0FFh, 0Fh, 00h          ; ISR, IMR
        dw 0FFFFh

bcast   db 0FFh, 0FFh, 0FFh, 0FFh, 0FFh, 0FFh
other   db 02h, 00h, 00h, 00h, 00h, 99h

irqs    dw 0
fails   dw 0
old_irq dd 0
old_mask db 0
s_title db 'NETTEST', 0
s_reset db 'RESET ', 0
s_prom  db 'PROM ', 0
s_rdc   db 'RDC ', 0
s_transmit db 'TRANSMIT ', 0
s_receive db 'RECEIVE ', 0
s_curr  db 'CURR ', 0
s_header db 'HEADER ', 0
s_length db 'LENGTH ', 0
s_data  db 'DATA ', 0
s_broadcast db 'BROADCAST ', 0
s_filter db 'FILTER ', 0
s_irq   db 'IRQ ', 0
s_ok    db 'ok', 0
s_fail  db 'FAIL ', 0
s_end   db 'END ', 0

mac     times 6 db 0
prom    times 32 db 0
frame   times LEN db 0
buf     times LEN db 0
