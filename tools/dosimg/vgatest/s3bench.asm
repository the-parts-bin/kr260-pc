; S3BENCH: the S3 Trio64V+'s graphics engine timed (RDTSC: the CPU's clocks,
; the PCI board's P5 additions), through the new MMIO's packed registers as
; Windows 95's driver drives it, in the BIOS's VESA mode 101h (640x480, 256
; colours). Each line to port E9h: the test, its clocks (hex), its pixels
; (hex):
;   FILL  four 640 x 480 solid fills (40B3h, FRGD_MIX 27h)
;   TEXT  80 x 30 8 x 16 glyphs, mono CPU data (53B3h, a word a row), as
;         the driver's text: the CPU's loop included
;   BLIT  four 640 x 240 copies, the top half to the bottom (C0F3h,
;         FRGD_MIX 67h)
;   FILLH four fills of 640 x 240 at line 2000, 1.2 MB in: past the UltraRAM
;   BLITH four copies from there to line 2240, past 1 MB both (on 1 MB of
;         memory, these wrap, and time the first 1 MB's)
; Unreal mode (FS: 4 GB) for the BAR, interrupts off.
        cpu 586
        org 100h

        mov ax, 4F02h
        mov bx, 101h
        int 10h

        ; The card's BAR 0 (bus 0, the device with vendor 5333h)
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
        add eax, 1000000h               ; the new MMIO
        mov [mmio], eax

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
        ; (interrupts stay off: SeaBIOS's handlers go through protected
        ; mode, and FS comes back with a 64K limit)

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

        mov esi, [mmio]
        call wait_idle
        mov dword [fs:esi + 8138h], 20001000h
        mov dword [fs:esi + 813Ch], ((4000h + 639) << 16) + 3000h + 479
        mov word [fs:esi + 8140h], 0A000h
        mov dword [fs:esi + 8128h], 0FFFFh
        mov dword [fs:esi + 812Ch], 0FFFFh

        ; FILL
        mov dword [fs:esi + 8134h], 00270007h
        call t_start
        mov cx, 4
.fill:  mov ax, cx
        mov ah, al
        mov [fs:esi + 8124h], ax
        mov dword [fs:esi + 8100h], 0
        mov dword [fs:esi + 8148h], (639 << 16) + 479
        mov word [fs:esi + 8118h], 40B3h
        call wait_idle
        loop .fill
        mov dx, s_fill
        mov ebx, 4 * 640 * 480
        call t_end

        ; TEXT: colour 15 on 1, PIX_CNTL: the mono bits from the CPU
        mov dword [fs:esi + 8124h], 000Fh
        mov dword [fs:esi + 8120h], 0001h
        mov dword [fs:esi + 8134h], 00270007h
        mov word [fs:esi + 8140h], 0A080h
        mov dword [fs:esi + 8148h], (7 << 16) + 15
        call t_start
        xor di, di                      ; the row's Y
.trow:  xor bp, bp                      ; X
.tcol:  mov ax, bp
        shl eax, 16
        mov ax, di
        mov [fs:esi + 8100h], eax
        mov word [fs:esi + 8118h], 53B3h
        mov cx, 16
        mov ax, 55AAh
.tg:    mov [fs:esi], ax
        xor ax, 0FFFFh
        loop .tg
        add bp, 8
        cmp bp, 640
        jb .tcol
        add di, 16
        cmp di, 480
        jb .trow
        call wait_idle
        mov word [fs:esi + 8140h], 0A000h
        mov dx, s_text
        mov ebx, 640 * 480
        call t_end

        ; BLIT: the top half onto the bottom (the source at CUR, the
        ; destination at DESTX/DESTY)
        mov dword [fs:esi + 8134h], 00670007h
        call t_start
        mov cx, 4
.blit:  mov dword [fs:esi + 8100h], 0
        mov dword [fs:esi + 8108h], 240
        mov dword [fs:esi + 8148h], (639 << 16) + 239
        mov word [fs:esi + 8118h], 0C0F3h
        call wait_idle
        loop .blit
        mov dx, s_blit
        mov ebx, 4 * 640 * 240
        call t_end

        ; Past 1 MB: all 4096 lines
        mov dword [fs:esi + 813Ch], ((4000h + 639) << 16) + 3000h + 4095
        mov dword [fs:esi + 8134h], 00270007h
        call t_start
        mov cx, 4
.fillh: mov ax, cx
        mov ah, al
        mov [fs:esi + 8124h], ax
        mov dword [fs:esi + 8100h], 2000
        mov dword [fs:esi + 8148h], (639 << 16) + 239
        mov word [fs:esi + 8118h], 40B3h
        call wait_idle
        loop .fillh
        mov dx, s_fillh
        mov ebx, 4 * 640 * 240
        call t_end

        mov dword [fs:esi + 8134h], 00670007h
        call t_start
        mov cx, 4
.blith: mov dword [fs:esi + 8100h], 2000
        mov dword [fs:esi + 8108h], 2240
        mov dword [fs:esi + 8148h], (639 << 16) + 239
        mov word [fs:esi + 8118h], 0C0F3h
        call wait_idle
        loop .blith
        mov dx, s_blith
        mov ebx, 4 * 640 * 240
        call t_end

        mov dx, s_end
        call puts
        call newline
.stay:  jmp .stay

; Until the engine is idle (GP_STAT bit 9 clear)
wait_idle:
        push ax
.w:     mov ax, [fs:esi + 9AE8h]
        test ah, 2
        jnz .w
        pop ax
        ret

t_start:
        rdtsc
        mov [tsc], eax
        ret

; The line: DX the name, the clocks since t_start, EBX the pixels
t_end:  mov bp, dx                      ; (RDTSC sets EDX)
        rdtsc
        sub eax, [tsc]
        push eax
        mov dx, bp
        call puts
        pop eax
        call hex32
        mov eax, ebx
        call hex32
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
mmio:   dd 0
tsc:    dd 0
s_fill  db 'FILL ', 0
s_text  db 'TEXT ', 0
s_blit  db 'BLIT ', 0
s_fillh db 'FILLH ', 0
s_blith db 'BLITH ', 0
s_end   db 'END', 0
