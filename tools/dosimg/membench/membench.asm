; MEMBENCH: how much the CPU gets done in 4 BIOS ticks (220 ms), for
; comparing memory paths and machines (simulation or board). Lines to port
; E9h and the screen, the counts in hex, then END:
;   MOVS n      32 KB copied with REP MOVSD (4x the 486's cache: memory)
;   READ n      32 KB summed with LODSD (reads only)
;   ALU n       a register loop of 1000 iterations (the CPU alone)
;   XMOVE n     32 KB copied from 2 MB to 2.5 MB by the BIOS (INT 15h
;               AH=87h: extended memory, DDR on the 386 and 486)
        org 100h
        cpu 386

TICKS   equ 4

        mov dx, s_title
        call puts
        call newline
        ; Two 32 KB buffers in the segment after this one
        mov ax, cs
        add ax, 1000h
        mov [seg1], ax
        add ax, 800h
        mov [seg2], ax

        mov si, t_movs
        mov dx, s_movs
        call bench
        mov si, t_read
        mov dx, s_read
        call bench
        mov si, t_alu
        mov dx, s_alu
        call bench
        mov si, t_xmove
        mov dx, s_xmove
        call bench

        mov dx, s_end
        call puts
        call newline
        mov ax, 4C00h
        int 21h

; Runs the routine at SI as often as it can in TICKS ticks; prints DX and
; the count
bench:  push dx
        xor ebp, ebp
        push ds
        xor ax, ax
        mov ds, ax
        mov bx, [046Ch]
.s:     cmp bx, [046Ch]                 ; to a tick's edge
        je .s
        mov bx, [046Ch]
        add bx, TICKS
        pop ds
.l:     push bx
        push si
        call si
        pop si
        pop bx
        inc ebp
        push ds
        xor ax, ax
        mov ds, ax
        mov ax, [046Ch]
        pop ds
        cmp ax, bx
        jne .l
        pop dx
        call puts
        mov eax, ebp
        call hex32
        call newline
        ret

t_movs: push ds
        push es
        mov ax, [seg1]
        mov ds, ax
        mov ax, [cs:seg2]
        mov es, ax
        xor si, si
        xor di, di
        mov cx, 8192
        cld
        rep movsd
        pop es
        pop ds
        ret

t_read: push ds
        mov ax, [seg1]
        mov ds, ax
        xor si, si
        mov cx, 8192
        xor edx, edx
        cld
.r:     lodsd
        add edx, eax
        loop .r
        pop ds
        ret

t_alu:  mov cx, 1000
        mov eax, 12345678h
.a:     add eax, ecx
        rol eax, 3
        xor eax, 5A5A5A5Ah
        dec cx
        jnz .a
        ret

; INT 15h AH=87h: the BIOS's block move between the descriptors below
t_xmove:
        push es
        push ds
        pop es
        mov si, xgdt
        mov cx, 16384                   ; words
        mov ah, 87h
        int 15h
        pop es
        ret

hex32:  push eax
        shr eax, 16
        call hex
        pop eax
        call hex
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
        pop ax
        pop cx
        ret

seg1    dw 0
seg2    dw 0
s_title db 'MEMBENCH', 0
s_movs  db 'MOVS ', 0
s_read  db 'READ ', 0
s_alu   db 'ALU ', 0
s_xmove db 'XMOVE ', 0
; The block move's descriptors: dummy, GDT (the BIOS's), source at 2 MB,
; destination at 2.5 MB, the BIOS's code and stack
xgdt    dq 0, 0
        dw 0FFFFh, 0000h
        db 20h, 93h, 0, 0
        dw 0FFFFh, 0000h
        db 28h, 93h, 0, 0
        dq 0, 0
s_end   db 'END', 0
