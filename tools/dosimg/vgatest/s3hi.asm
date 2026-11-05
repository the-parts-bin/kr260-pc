; S3HI: the S3's memory past 1 MB (docs/M7.md, in DDR). In VESA mode 101h
; (pitch 640), a line to port E9h for each test, its errors in hex (0: good):
;   VBE    the BIOS's memory, in 64K units (40h: 4 MB), not an error count
;   LFB    dwords and a byte across the 4 MB through the linear framebuffer,
;          each with its own value, so an alias shows
;   BANK   the A0000 window at bank 30h, read back there and linearly
;   OVER   bank 40h, past the memory: reads FFh
;   FILL   the engine, a rectangle at (100, 2000), 1.2 MB in
;   HI2LO  a BitBLT from there to (300, 100)
;   LO2HI  from (300, 100) to (400, 3000)
;   HI2HI  from (400, 3000) to (10, 3900)
;   XOR    a fill XORing onto that one: its reads past 1 MB
; Unreal mode (FS: 4 GB) for the BAR, interrupts off.
        cpu 586
        org 100h

W       equ 64
H       equ 8

        mov ax, 4F00h
        mov di, vbe
        int 10h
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
        add eax, 1000000h
        mov [mmio], eax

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

        mov dx, s_vbe
        call puts
        movzx eax, word [vbe + 18]
        call report

        ; LFB
        call lfb_on
        mov dword [err], 0
        mov edi, [lfb]
        mov si, offs
.lw:    lodsd
        cmp eax, -1
        je .lwe
        mov ebx, eax
        xor eax, 5A5A5A5Ah
        mov [fs:edi + ebx], eax
        jmp .lw
.lwe:   mov byte [fs:edi + 100001h], 77h
        mov si, offs
.lr:    lodsd
        cmp eax, -1
        je .lre
        mov ebx, eax
        xor eax, 5A5A5A5Ah
        cmp ebx, 100000h
        jne .ln
        mov ah, 77h
.ln:    cmp [fs:edi + ebx], eax
        je .lr
        inc dword [err]
        jmp .lr
.lre:   mov dx, s_lfb
        call result

        ; BANK: the window at 3 MB
        call lfb_off
        mov dword [err], 0
        mov ax, 306Ah
        call crtc
        mov dword [fs:dword 0A0010h], 12345678h
        mov byte [fs:dword 0A0011h], 0ABh
        cmp dword [fs:dword 0A0010h], 1234AB78h
        je .b1
        inc dword [err]
.b1:    mov ax, 006Ah
        call crtc
        cmp dword [fs:dword 0A0010h], 1234AB78h
        jne .b2
        inc dword [err]                 ; (bank 0 must not have it)
.b2:    call lfb_on
        mov edi, [lfb]
        cmp dword [fs:edi + 300010h], 1234AB78h
        je .b3
        inc dword [err]
.b3:    mov dx, s_bank
        call result

        ; OVER
        call lfb_off
        mov dword [err], 0
        mov ax, 406Ah
        call crtc
        cmp byte [fs:dword 0A0000h], 0FFh
        je .o1
        inc dword [err]
.o1:    mov ax, 006Ah
        call crtc
        call lfb_on
        mov dx, s_over
        call result

        ; The engine: all 4096 lines
        mov esi, [mmio]
        call wait_idle
        mov dword [fs:esi + 8138h], 20001000h
        mov dword [fs:esi + 813Ch], ((4000h + 639) << 16) + 3000h + 4095
        mov word [fs:esi + 8140h], 0A000h
        mov dword [fs:esi + 8128h], 0FFFFh
        mov dword [fs:esi + 812Ch], 0FFFFh

        ; FILL
        mov dword [fs:esi + 8134h], 00270007h
        mov dword [fs:esi + 8124h], 0AAh
        mov dword [fs:esi + 8100h], (100 << 16) + 2000
        call rect
        mov ecx, 2000 * 640 + 100
        mov al, 0AAh
        mov dx, s_fill
        call check

        ; The copies
        mov dword [fs:esi + 8134h], 00670007h
        mov dword [fs:esi + 8100h], (100 << 16) + 2000
        mov dword [fs:esi + 8108h], (300 << 16) + 100
        call blit
        mov ecx, 100 * 640 + 300
        mov al, 0AAh
        mov dx, s_h2l
        call check

        mov dword [fs:esi + 8100h], (300 << 16) + 100
        mov dword [fs:esi + 8108h], (400 << 16) + 3000
        call blit
        mov ecx, 3000 * 640 + 400
        mov al, 0AAh
        mov dx, s_l2h
        call check

        mov dword [fs:esi + 8100h], (400 << 16) + 3000
        mov dword [fs:esi + 8108h], (10 << 16) + 3900
        call blit
        mov ecx, 3900 * 640 + 10
        mov al, 0AAh
        mov dx, s_h2h
        call check

        ; XOR: FFh onto AAh
        mov dword [fs:esi + 8134h], 00250007h
        mov dword [fs:esi + 8124h], 0FFh
        mov dword [fs:esi + 8100h], (10 << 16) + 3900
        call rect
        mov ecx, 3900 * 640 + 10
        mov al, 55h
        mov dx, s_xor
        call check

        mov dx, s_end
        call puts
        call newline
.stay:  jmp .stay

rect:   mov dword [fs:esi + 8148h], ((W - 1) << 16) + H - 1
        mov word [fs:esi + 8118h], 40B3h
        jmp wait_idle

blit:   mov dword [fs:esi + 8148h], ((W - 1) << 16) + H - 1
        mov word [fs:esi + 8118h], 0C0F3h
        jmp wait_idle

; ECX the rectangle's offset, AL its colour, DX the line's name: every byte of
; it, and the byte after each row not (it was 0 or another colour)
check:  mov dword [err], 0
        mov edi, [lfb]
        add edi, ecx
        mov bx, H
.y:     push edi
        mov cx, W
.x:     cmp [fs:edi], al
        je .g
        inc dword [err]
.g:     inc edi
        loop .x
        cmp [fs:edi], al
        jne .n
        inc dword [err]
.n:     pop edi
        add edi, 640
        dec bx
        jnz .y
result: call puts
        mov eax, [err]
report: call hex32
        jmp newline

; AL the index, AH the value
crtc:   mov dx, 3D4h
        out dx, ax
        ret

; CR58: linear on, 4 MB; off
lfb_on: mov ax, 1358h
        jmp crtc
lfb_off:
        mov ax, 0058h
        jmp crtc

; Until the engine is idle (GP_STAT bit 9 clear)
wait_idle:
        push ax
.w:     mov ax, [fs:esi + 9AE8h]
        test ah, 2
        jnz .w
        pop ax
        ret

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
mmio:   dd 0
err:    dd 0
offs:   dd 0, 0FFFFCh, 100000h, 200000h, 2FFFF0h, 300004h, 3FFFFCh, -1
s_vbe   db 'VBE ', 0
s_lfb   db 'LFB ', 0
s_bank  db 'BANK ', 0
s_over  db 'OVER ', 0
s_fill  db 'FILL ', 0
s_h2l   db 'HI2LO ', 0
s_l2h   db 'LO2HI ', 0
s_h2h   db 'HI2HI ', 0
s_xor   db 'XOR ', 0
s_end   db 'END', 0
vbe:    times 512 db 0
