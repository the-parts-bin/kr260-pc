; S3SHOW: the S3's display past 1 MB (docs/M7.md). In VESA mode 101h, the screen
; at 0F8000h, so it crosses the first 1 MB 100 lines down, each dot the colour
; (x / 4 + y) & 255, written through the linear framebuffer, then the display
; start moved there. The hardware cursor at (300, 200), its image at 3 MB: all
; foreground. E9h: START, END, then stays, for the picture.
        cpu 586
        org 100h

SCREEN  equ 0F8000h

        mov ax, 4F02h
        mov bx, 101h
        int 10h

        xor ebx, ebx
.dev:   mov eax, ebx
        or eax, 80000000h
        mov dx, 0CF8h
        out dx, eax
        mov dx, 0CFCh
        in eax, dx
        cmp ax, 5333h
        je .found
        add bh, 8
        jnz .dev
        jmp .stay
.found: mov eax, ebx
        or eax, 80000010h
        mov dx, 0CF8h
        out dx, eax
        mov dx, 0CFCh
        in eax, dx
        and eax, 0FFFFFFF0h
        mov [lfb], eax

        cli
        xor eax, eax
        mov ax, cs
        shl eax, 4
        add eax, gdt
        mov [gdtr + 2], eax
        lgdt [gdtr]
        mov eax, cr0
        or al, 1
        mov cr0, eax
        jmp $ + 2
        mov bx, 8
        mov fs, bx
        and al, 0FEh
        mov cr0, eax
        jmp $ + 2
        xor ax, ax
        mov fs, ax

        ; Unlock, the engine on (CR40 bit 0), the new MMIO (CR53 bit 3)
        mov dx, 3D4h
        mov ax, 4838h
        out dx, ax
        mov ax, 0A539h
        out dx, ax
        mov al, 40h
        out dx, al
        inc dx
        in al, dx
        or al, 1
        out dx, al
        dec dx
        mov al, 53h
        out dx, al
        inc dx
        in al, dx
        or al, 8
        out dx, al


        mov dx, s_start
        call puts
        call newline

        ; CR58: linear on, 4 MB
        mov dx, 3D4h
        mov ax, 1358h
        out dx, ax

        ; The picture, four dots a write
        mov edi, [lfb]
        add edi, SCREEN
        xor bx, bx                      ; y
.y:     xor si, si                      ; x
.x:     mov ax, si
        shr ax, 2
        add ax, bx
        mov ah, al
        mov cx, ax
        shl eax, 16
        mov ax, cx
        mov [fs:edi], eax
        add edi, 4
        add si, 4
        cmp si, 640
        jb .x
        inc bx
        cmp bx, 480
        jb .y

        ; The cursor's image: AND 0, XOR FFFFh, all 1K
        mov edi, [lfb]
        add edi, 300000h
        mov cx, 256
.c:     mov dword [fs:edi], 0FFFF0000h
        add edi, 4
        loop .c

        ; The display start (dwords: 3E000h: CR69 3, CR0C E0h, CR0D 0)
        mov dx, 3D4h
        mov ax, 0369h
        out dx, ax
        mov ax, 0E00Ch
        out dx, ax
        mov ax, 000Dh
        out dx, ax

        ; The cursor: colour 15 (three writes of the stack, after CR45's read),
        ; 0 behind; image at 0C00h x 1K; at (300, 200); on
        mov al, 45h
        out dx, al
        inc dx
        in al, dx
        dec dx
        mov ax, 0F4Ah
        out dx, ax
        out dx, ax
        out dx, ax
        mov al, 45h
        out dx, al
        inc dx
        in al, dx
        dec dx
        mov ax, 004Bh
        out dx, ax
        out dx, ax
        out dx, ax
        mov ax, 0C4Ch
        out dx, ax
        mov ax, 004Dh
        out dx, ax
        mov ax, 004Eh
        out dx, ax
        mov ax, 004Fh
        out dx, ax
        mov ax, 0146h
        out dx, ax
        mov ax, 2C47h
        out dx, ax
        mov ax, 0048h
        out dx, ax
        mov ax, 0C849h
        out dx, ax
        mov ax, 0145h
        out dx, ax

        mov dx, s_end
        call puts
        call newline
.stay:  jmp .stay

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

hex32:  push cx
        push eax
        mov cx, 8
.d:     rol eax, 4
        push eax
        and al, 0Fh
        add al, '0'
        cmp al, '9'
        jbe .o
        add al, 7
.o:     call putc
        pop eax
        loop .d
        mov al, ' '
        call putc
        pop eax
        pop cx
        ret

        align 8
gdt:    dq 0
        dw 0FFFFh, 0
        db 0, 92h, 0CFh, 0
gdtr:   dw 15
        dd 0
lfb:    dd 0
s_start db 'START', 0
s_end   db 'END', 0
