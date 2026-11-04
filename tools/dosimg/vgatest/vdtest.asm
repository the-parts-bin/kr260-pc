; VDTEST: the Voodoo Graphics on the PCI board, by its registers (no Glide).
; Finds 121A:0001, sets initEnable, 640 x 480 in 16 bits, then in the front
; buffer:
;   1  a fast fill, blue
;   2  a triangle, green fading down (fixed-point, A top, B right, C left)
;   3  the same, sign bit set, red, moved right (one of the two signs draws)
;   4  a 64 x 32 checkerboard through the linear framebuffer, at (20, 20)
; Lines to port E9h: BAR the BAR, CMD the PCI command, then ST status after
; each step, END; then stays, for the picture. Unreal mode (FS: 4 GB) for the
; BAR, interrupts off (SeaBIOS's handlers reset FS's limit).
        cpu 386
        org 100h

        ; The card (bus 0, the device with vendor 121Ah)
        xor ebx, ebx
.dev:   mov eax, ebx
        or eax, 80000000h
        mov dx, 0CF8h
        out dx, eax
        mov dx, 0CFCh
        in eax, dx
        cmp eax, 0001121Ah
        je .found
        add bh, 8
        jnz .dev
        mov dx, s_none
        call puts
        call newline
        jmp .stay
.found: mov [dev], ebx
        mov eax, ebx
        or eax, 80000010h
        mov dx, 0CF8h
        out dx, eax
        mov dx, 0CFCh
        in eax, dx
        and eax, 0FFFFFFF0h
        mov [bar], eax
        mov dx, s_bar
        call puts
        mov eax, [bar]
        call hex32
        call newline

        ; Memory on; initEnable: the init registers' writes
        mov eax, [dev]
        or eax, 80000004h
        mov dx, 0CF8h
        out dx, eax
        mov dx, 0CFCh
        in eax, dx
        or al, 6
        out dx, eax
        push eax
        mov dx, s_cmd
        call puts
        pop eax
        call hex32
        call newline
        mov eax, [dev]
        or eax, 80000040h
        mov dx, 0CF8h
        out dx, eax
        mov dx, 0CFCh
        mov eax, 1
        out dx, eax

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

        mov esi, [bar]
        call status

        ; Video: 640 x 480, 10 tiles (1280 bytes a line), buffers 150 x 4K
        ; apart, the pass-through off
        mov dword [fs:esi + 20Ch], (480 << 16) + 639
        mov dword [fs:esi + 214h], 0A0h
        mov dword [fs:esi + 218h], 150 << 11
        mov dword [fs:esi + 210h], 1

        ; The clip, RGB writes and the clip on, the front buffer
        mov dword [fs:esi + 118h], 640
        mov dword [fs:esi + 11Ch], 480
        mov dword [fs:esi + 110h], 201h
        mov dword [fs:esi + 104h], 0

        ; 1: the fast fill
        mov dword [fs:esi + 148h], 000000FFh
        mov dword [fs:esi + 124h], 0
        call wait_idle
        call status

        ; 2: the triangle, 12.4 vertices, 12.12 colours
        mov ecx, 0
        mov edx, 0
        mov ebx, 255 << 12
        mov edi, 0
        call triangle
        call wait_idle
        call status

        ; 3: the other sign, red
        mov ecx, 150 << 4
        mov edx, 80000000h
        mov ebx, 0
        mov edi, 255 << 12
        call triangle
        call wait_idle
        call status

        ; 4: the linear framebuffer (lfbMode 0: 565, the front buffer), a
        ; line 2048 bytes apart
        mov dword [fs:esi + 114h], 0
        mov ebx, 20 * 2048 + 40
        mov cx, 32
.ly:    push cx
        push ebx
        mov cx, 32
.lx:    mov dword [fs:esi + 400000h + ebx], 0FFFF0000h
        add ebx, 4
        loop .lx
        pop ebx
        pop cx
        add ebx, 2048
        loop .ly
        call wait_idle
        call status

        mov dx, s_end
        call puts
        call newline
.stay:  jmp .stay

; A triangle, ECX added to the vertices' X (12.4), EDX triangleCMD's sign, EBX
; the green, EDI the red at the top; fading to nothing at the bottom
triangle:
        mov eax, 320 << 4
        add eax, ecx
        mov [fs:esi + 08h], eax         ; vertexAx
        mov dword [fs:esi + 0Ch], 60 << 4
        mov eax, 500 << 4
        add eax, ecx
        mov [fs:esi + 10h], eax         ; vertexBx
        mov dword [fs:esi + 14h], 400 << 4
        mov eax, 140 << 4
        add eax, ecx
        mov [fs:esi + 18h], eax         ; vertexCx
        mov dword [fs:esi + 1Ch], 400 << 4
        mov [fs:esi + 20h], edi         ; startR
        mov [fs:esi + 24h], ebx         ; startG
        mov dword [fs:esi + 28h], 0     ; startB
        mov dword [fs:esi + 40h], 0     ; dRdX
        mov dword [fs:esi + 44h], 0     ; dGdX
        mov dword [fs:esi + 48h], 0     ; dBdX
        mov dword [fs:esi + 60h], 0     ; dRdY
        mov eax, -3072
        or ebx, ebx
        jnz .g
        xor eax, eax
.g:     mov [fs:esi + 64h], eax         ; dGdY
        mov dword [fs:esi + 68h], 0     ; dBdY
        mov [fs:esi + 80h], edx         ; triangleCMD
        ret

; Until the card is idle (status bit 7 clear)
wait_idle:
        mov ecx, 2000000
.w:     test byte [fs:esi], 80h
        jz .e
        dec ecx
        jnz .w
.e:     ret

status: mov dx, s_st
        call puts
        mov eax, [fs:esi]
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
dev:    dd 0
bar:    dd 0
s_none  db 'NO CARD', 0
s_bar   db 'BAR ', 0
s_cmd   db 'CMD ', 0
s_st    db 'ST ', 0
s_end   db 'END', 0
