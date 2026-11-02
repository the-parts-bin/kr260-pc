; S3MMIO: the S3 Trio64V+'s graphics engine through its new MMIO (CR53 bit
; 3, BAR 0 + 16 MB; the packed registers at 8100h-814Ah, the pixel transfer
; below 8000h), as Windows 95's S3 driver drives it, in the BIOS's VESA
; mode 101h (640x480, 256 colours). Unreal mode (FS: 4 GB) for the BAR.
;   1  the screen, colour 1 (blue): 8124h, 8100h, 8148h doublewords, a
;      40B3h command
;   2  a "clock": a 60 x 19 fill, colour 7, at (500, 400); then two glyphs
;      (an 8 x 9 "4") in colour 0 on 7 through the pixel transfer (53B3h:
;      16-bit bus, byte swap, mono by PIX_CNTL), the scissors around it
;   3  a 40F3h fill of 100 x 50, colour 15, at (20, 20)
; Lines to port E9h: SET ax (the mode set), BAR the BAR, STAT gp (GP_STAT
; after each step), END; then stays, for the picture.
        cpu 386
        org 100h

        mov ax, 4F02h
        mov bx, 101h
        int 10h
        push ax
        mov dx, s_set
        call puts
        pop ax
        call hex
        call newline

        ; The card's BAR 0 (bus 0, the device with vendor 5333h)
        xor ebx, ebx                    ; the device's config address
        mov bh, 0
.dev:   mov eax, ebx
        or eax, 80000000h
        mov dx, 0CF8h
        out dx, eax
        mov dx, 0CFCh
        in eax, dx
        cmp ax, 5333h
        je .found
        add bh, 8                       ; (the next device: bits 15-11)
        jnz .dev
        jmp .stay
.found: mov eax, ebx
        or eax, 80000010h
        mov dx, 0CF8h
        out dx, eax
        mov dx, 0CFCh
        in eax, dx
        and eax, 0FFFFFFF0h
        add eax, 1000000h               ; the new MMIO
        mov [mmio], eax
        mov dx, s_bar
        call puts
        mov eax, [mmio]
        ror eax, 16
        call hex
        ror eax, 16
        call hex
        call newline

        ; Unreal mode: FS with a 4 GB limit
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
        sti

        ; Unlock (CR38, CR39), the engine on (CR40 bit 0), the new MMIO
        ; (CR53 bit 3)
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

        mov esi, [mmio]
        call wait_idle
        ; The scissors (the packed: T and L, B and R), PIX_CNTL, the masks,
        ; the mixes (8134h: BKGD_MIX, then FRGD_MIX)
        mov dword [fs:esi + 8138h], 20001000h
        mov dword [fs:esi + 813Ch], ((4000h + 639) << 16) + 3000h + 479
        mov word [fs:esi + 8140h], 0A000h
        mov dword [fs:esi + 8128h], 0FFFFh
        mov dword [fs:esi + 812Ch], 0FFFFh
        mov dword [fs:esi + 8134h], 00270007h

        ; 1: the screen
        mov dword [fs:esi + 8124h], 0101h
        mov dword [fs:esi + 8100h], 0
        mov dword [fs:esi + 8148h], (639 << 16) + 479
        mov word [fs:esi + 8118h], 40B3h
        call stat

        ; 2: the clock
        mov dword [fs:esi + 8124h], 0007h
        mov dword [fs:esi + 8100h], (500 << 16) + 400
        mov dword [fs:esi + 8148h], (59 << 16) + 18
        mov word [fs:esi + 8118h], 40B3h
        mov dword [fs:esi + 8138h], ((2000h + 500) << 16) + 1000h + 400
        mov dword [fs:esi + 813Ch], ((4000h + 559) << 16) + 3000h + 418
        mov dword [fs:esi + 8124h], 0000h
        mov dword [fs:esi + 8120h], 0007h
        mov word [fs:esi + 8134h], 0007h
        mov word [fs:esi + 8140h], 0A080h
        mov cx, 505
        call glyph
        mov cx, 515
        call glyph
        mov dword [fs:esi + 8138h], 20001000h
        mov dword [fs:esi + 813Ch], ((4000h + 639) << 16) + 3000h + 479
        mov word [fs:esi + 8140h], 0A000h
        call stat

        ; 3: the 40F3h fill
        mov dword [fs:esi + 8124h], 0FFFFh
        mov dword [fs:esi + 8100h], (20 << 16) + 20
        mov dword [fs:esi + 8148h], (99 << 16) + 49
        mov word [fs:esi + 8118h], 40F3h
        call stat

        mov dx, s_end
        call puts
        call newline
.stay:  jmp .stay

; A "4" at (CX, 405): 8 x 9, a word a row (the low byte first)
glyph:  push si
        mov eax, ecx
        shl eax, 16
        mov ax, 405
        mov [fs:esi + 8100h], eax
        mov dword [fs:esi + 8148h], (7 << 16) + 8
        mov word [fs:esi + 8118h], 53B3h
        mov si, g4
        mov cx, 9
.r:     lodsb
        movzx ax, al
        push esi
        mov esi, [mmio]
        mov [fs:esi], ax
        pop esi
        loop .r
        pop si
        mov esi, [mmio]
        ret

; Until the engine is idle (GP_STAT bit 9 clear)
wait_idle:
        push ax
.w:     mov ax, [fs:esi + 9AE8h]
        test ah, 2
        jnz .w
        pop ax
        ret

; STAT and GP_STAT once idle
stat:   call wait_idle
        mov dx, s_stat
        call puts
        mov ax, [fs:esi + 9AE8h]
        call hex
        call newline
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

hex:    push cx
        push ax
        mov cx, 4
.d:     rol ax, 4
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

        align 8
gdt:    dq 0
        dw 0FFFFh, 0
        db 0, 92h, 0CFh, 0
gdtr:   dw 15
        dd 0
mmio:   dd 0
g4:     db 10h, 30h, 30h, 50h, 50h, 90h, 0F8h, 10h, 10h
s_set   db 'SET ', 0
s_bar   db 'BAR ', 0
s_stat  db 'STAT ', 0
s_end   db 'END', 0
