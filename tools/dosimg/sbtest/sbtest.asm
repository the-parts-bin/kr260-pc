; SBTEST: the Sound Blaster at 220h, IRQ 5, DMA 1 as a program finds and
; uses it, for the simulation and the board. Lines of text go to the screen
; and to port E9h (the testbench prints them, pc-run logs them):
;   RESET xx            the DSP's answer to a reset (AA)
;   VER xxxx            its version (0302: a Pro)
;   OPL xx xx           the AdLib detection's two status reads at 228h (00 C0)
;   SINGLE n t          a single-cycle DMA block of 1 s (a 441 Hz tone at
;                       11 kHz): interrupts (1), BIOS ticks (18)
;   AUTO n t            auto-init blocks of 0.2 s, the fourth ended by DAh:
;                       interrupts (4), ticks (14)
;   AFTER n             interrupts in the half second after (0)
;   XREAD n t           a single-cycle block of 0.1 s played from 2 MB (DMA
;                       from extended memory, copied there with INT 15h
;                       AH=87h): interrupts (1), ticks (2)
;   XWRITE xx           the DSP's E2h byte (for A5h, the first after a reset:
;                       DD) written by DMA to 2 MB + 100h, read back
;   HDMA n t            (an SB16: version 4.xx) the buffer as 16-bit samples
;                       at 11025 Hz on DMA 5 (the second 8237), 0.5 s:
;                       interrupts (1), ticks (9)
;   END
        org 100h

RATE_TC equ 256 - 91            ; 10989 Hz
SINGLE  equ 10989               ; bytes: 1 s
BLOCK   equ 2198                ; auto-init blocks: 0.2 s

        mov dx, s_reset
        call puts
        mov dx, 226h            ; reset: 1, a few microseconds, 0
        mov al, 1
        out dx, al
        mov cx, 8
.rdel:  in al, dx
        loop .rdel
        xor al, al
        out dx, al
        mov cx, 1000
.rwait: mov dx, 22Eh
        in al, dx
        test al, 80h
        jnz .rgot
        loop .rwait
        mov dx, s_none
        call puts
        call newline
        jmp done
.rgot:  mov dx, 22Ah
        in al, dx
        xor ah, ah
        call hex
        call newline

        mov dx, s_ver
        call puts
        mov al, 0E1h
        call dsp_wr
        call dsp_rd
        mov ah, al
        call dsp_rd
        mov [ver], ax
        call hex
        call newline

        ; AdLib detection: timers reset, status; timer 1 run out, status
        mov dx, s_opl
        call puts
        mov ax, 0460h
        call opl_wr
        mov ax, 0480h
        call opl_wr
        mov dx, 228h
        in al, dx
        xor ah, ah
        call hex
        mov ax, 02FFh
        call opl_wr
        mov ax, 0421h
        call opl_wr
        mov cx, 200             ; > 80 us
        mov dx, 228h
.odel:  in al, dx
        loop .odel
        xor ah, ah
        call hex
        mov ax, 0460h
        call opl_wr
        mov ax, 0480h
        call opl_wr
        call newline

        ; The buffer: a 64K page of its own above the program, filled with
        ; a square wave (25 samples a period)
        mov ax, cs
        add ax, 1000h + 0FFFh   ; past the program's 64K, rounded up
        and ax, 0F000h
        mov [buf_seg], ax
        mov es, ax
        xor di, di
        mov cx, SINGLE
        xor bl, bl
.fill:  mov al, 0C0h
        cmp bl, 12
        jb .hi
        mov al, 40h
.hi:    stosb
        inc bl
        cmp bl, 25
        jb .next
        xor bl, bl
.next:  loop .fill

        ; IRQ 5 (INT 0Dh)
        cli
        xor ax, ax
        mov es, ax
        mov ax, [es:0Dh*4]
        mov [old_off], ax
        mov ax, [es:0Dh*4+2]
        mov [old_seg], ax
        mov word [es:0Dh*4], irq5
        mov [es:0Dh*4+2], cs
        in al, 21h
        and al, 0DFh
        out 21h, al
        sti

        mov al, 0D1h            ; speaker on
        call dsp_wr
        mov al, 40h
        call dsp_wr
        mov al, RATE_TC
        call dsp_wr

        ; Single-cycle: the whole buffer
        mov al, 49h             ; single, read, channel 1
        mov cx, SINGLE
        call dma_setup
        mov word [irqs], 0
        call ticks
        mov [t0], ax
        mov al, 14h
        call dsp_wr
        mov ax, SINGLE - 1
        call dsp_wr16
        mov bx, 1
        mov cx, 40
        call wait_irqs
        mov dx, s_single
        call result

        ; Auto-init: two blocks of DMA buffer, blocks of 0.2 s; DAh after
        ; the third interrupt, the fourth ends it
        mov al, 59h             ; single, auto-init, read, channel 1
        mov cx, 2 * BLOCK
        call dma_setup
        mov al, 48h
        call dsp_wr
        mov ax, BLOCK - 1
        call dsp_wr16
        mov word [irqs], 0
        call ticks
        mov [t0], ax
        mov al, 1Ch
        call dsp_wr
        mov bx, 3
        mov cx, 40
        call wait_irqs
        mov al, 0DAh
        call dsp_wr
        mov bx, 4
        mov cx, 20
        call wait_irqs
        mov dx, s_auto
        call result
        mov word [irqs], 0
        call ticks
        mov [t0], ax
.after: call ticks
        sub ax, [t0]
        cmp ax, 9
        jb .after
        mov dx, s_after
        call puts
        mov ax, [irqs]
        call hex
        call newline

        ; Extended memory: the tone's first 0.1 s copied to 2 MB, played
        ; from there
        mov ax, [buf_seg]
        mov dx, 0
        mov bx, XBUF >> 16
        mov si, 0
        mov cx, XLEN / 2
        call xmove
        mov al, 49h             ; single, read, channel 1
        mov cx, XLEN
        mov bl, XBUF >> 16
        xor di, di
        call dma_setup_x
        mov word [irqs], 0
        call ticks
        mov [t0], ax
        mov al, 14h
        call dsp_wr
        mov ax, XLEN - 1
        call dsp_wr16
        mov bx, 1
        mov cx, 20
        call wait_irqs
        mov dx, s_xread
        call result

        ; E2h: the DSP writes its byte by DMA to 2 MB + 100h
        mov al, 45h             ; single, write, channel 1
        mov cx, 1
        mov bl, XBUF >> 16
        mov di, 100h
        call dma_setup_x
        mov al, 0E2h
        call dsp_wr
        mov al, 0A5h
        call dsp_wr
        call ticks
        mov si, ax
.e2w:   call ticks
        sub ax, si
        cmp ax, 2
        jb .e2w
        mov ax, XBUF >> 16      ; 2 MB + 100h -> the buffer's start
        mov dx, 100h
        mov bx, [buf_seg]
        mov si, 0
        mov cx, 1
        call xmove_back
        mov dx, s_xwrite
        call puts
        mov es, [buf_seg]
        mov al, [es:0]
        xor ah, ah
        call hex
        call newline

        ; SB16: 16-bit samples on DMA 5
        cmp byte [ver + 1], 4
        jb .no16
        mov al, 5               ; mask channel 5
        out 0D4h, al
        xor al, al
        out 0D8h, al            ; flip-flop
        mov al, 49h             ; single, read, channel 5
        out 0D6h, al
        mov ax, [buf_seg]       ; word address: (linear / 2) mod 64K
        mov al, ah
        shr al, 4               ; the page: linear bits 23-16
        out 8Bh, al
        xor bx, bx
        test al, 1
        jz .even
        mov bx, 8000h
.even:  mov al, bl
        out 0C4h, al
        mov al, bh
        out 0C4h, al
        mov ax, HWORDS - 1
        out 0C6h, al
        mov al, ah
        out 0C6h, al
        mov al, 1               ; unmask channel 5
        out 0D4h, al
        mov al, 41h             ; 11025 Hz
        call dsp_wr
        mov al, 11025 >> 8
        call dsp_wr
        mov al, 11025 & 0FFh
        call dsp_wr
        mov word [irqs], 0
        call ticks
        mov [t0], ax
        mov al, 0B0h            ; 16-bit, single-cycle
        call dsp_wr
        mov al, 10h             ; signed, mono
        call dsp_wr
        mov ax, HWORDS - 1
        call dsp_wr16
        mov bx, 1
        mov cx, 30
        call wait_irqs
        mov dx, s_hdma
        call result
        mov al, 5
        out 0D4h, al
.no16:

        mov al, 0D3h            ; speaker off
        call dsp_wr
        mov al, 5               ; mask channel 1
        out 0Ah, al
        cli
        in al, 21h
        or al, 20h
        out 21h, al
        xor ax, ax
        mov es, ax
        mov ax, [old_off]
        mov [es:0Dh*4], ax
        mov ax, [old_seg]
        mov [es:0Dh*4+2], ax
        sti

done:   mov dx, s_end
        call puts
        call newline
        int 20h

irq5:   push ax
        push dx
        inc word [cs:irqs]
        mov dx, 22Eh            ; acknowledge (8-bit)
        in al, dx
        inc dx                  ; (SB16: 16-bit)
        in al, dx
        mov al, 20h
        out 20h, al
        pop dx
        pop ax
        iret

; Waits until [irqs] >= BX or CX ticks have passed
wait_irqs:
        call ticks
        mov si, ax
.w:     cmp [irqs], bx
        jae .ok
        call ticks
        sub ax, si
        cmp ax, cx
        jb .w
.ok:    ret

; Prints DX, then the interrupts and the ticks since t0
result: call puts
        call ticks
        sub ax, [t0]
        push ax
        mov ax, [irqs]
        call hex
        pop ax
        call hex
        call newline
        ret

ticks:  push es
        mov ax, 40h
        mov es, ax
        mov ax, [es:6Ch]
        pop es
        ret

; INT 15h AH=87h: CX words from linear AX:DX (AX the bits 23-16: page) to
; BX (page) : SI; xmove: from buf_seg:DX (AX the segment) to BX:SI
xmove:  push cx
        push ax
        mov cl, 4
        pop ax
        push ax
        shl ax, cl
        add dx, ax              ; (buf_seg is 64K aligned: its low bits 0)
        pop ax
        mov cl, 12
        shr ax, cl
        pop cx
xmove_back:
        push es
        mov [gdt_src + 2], dx
        mov [gdt_src + 4], al
        mov [gdt_dst + 2], si
        mov [gdt_dst + 4], bl
        cmp bx, XBUF >> 16
        je .go
        ; (to conventional memory: BX was a segment)
        mov ax, bx
        push cx
        mov cl, 4
        shl ax, cl
        mov [gdt_dst + 2], ax
        mov ax, bx
        mov cl, 12
        shr ax, cl
        mov [gdt_dst + 4], al
        pop cx
.go:    push ds
        pop es
        mov si, gdt
        mov ah, 87h
        int 15h
        pop es
        ret

; Channel 1: mode AL, CX bytes from page BL, address DI
dma_setup_x:
        push ax
        mov al, 5
        out 0Ah, al
        xor al, al
        out 0Ch, al
        pop ax
        out 0Bh, al
        mov ax, di
        out 02h, al
        mov al, ah
        out 02h, al
        mov al, bl
        out 83h, al
        mov ax, cx
        dec ax
        out 03h, al
        mov al, ah
        out 03h, al
        mov al, 1
        out 0Ah, al
        ret

; Channel 1: mode AL, CX bytes from buf_seg:0 (64K aligned: address 0)
dma_setup:
        push ax
        mov al, 5
        out 0Ah, al             ; mask
        xor al, al
        out 0Ch, al             ; flip-flop
        pop ax
        out 0Bh, al
        xor al, al
        out 02h, al
        out 02h, al
        mov ax, [buf_seg]
        mov al, ah
        shr al, 1
        shr al, 1
        shr al, 1
        shr al, 1
        out 83h, al             ; page
        mov ax, cx
        dec ax
        out 03h, al
        mov al, ah
        out 03h, al
        mov al, 1
        out 0Ah, al             ; unmask
        ret

dsp_wr: push dx
        push ax
        mov dx, 22Ch
.w:     in al, dx
        test al, 80h
        jnz .w
        pop ax
        out dx, al
        pop dx
        ret

dsp_wr16:
        call dsp_wr
        mov al, ah
        jmp dsp_wr

dsp_rd: push dx
        mov dx, 22Eh
.w:     in al, dx
        test al, 80h
        jz .w
        mov dx, 22Ah
        in al, dx
        pop dx
        ret

; OPL register AH = AL, at 228h
opl_wr: push cx
        push dx
        mov dx, 228h
        xchg al, ah
        out dx, al
        mov cx, 6
.d1:    in al, dx
        loop .d1
        inc dx
        mov al, ah
        out dx, al
        dec dx
        mov cx, 35
.d2:    in al, dx
        loop .d2
        pop dx
        pop cx
        ret

putc:   push ax
        push dx
        out 0E9h, al
        mov dl, al
        mov ah, 2
        int 21h
        pop dx
        pop ax
        ret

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

XBUF    equ 200000h         ; 2 MB: past the UltraRAM's extended memory
XLEN    equ 1098            ; 0.1 s at 11 kHz
HWORDS  equ SINGLE / 2      ; SB16: the buffer as words, 0.5 s at 11025 Hz

; INT 15h AH=87h's descriptors: two empty, source, destination, two empty
        align 8
gdt:    times 16 db 0
gdt_src dw 0FFFFh, 0
        db 0, 93h
        dw 0
gdt_dst dw 0FFFFh, 0
        db 0, 93h
        dw 0
        times 16 db 0

irqs    dw 0
t0      dw 0
buf_seg dw 0
old_off dw 0
old_seg dw 0
ver     dw 0
s_reset db 'RESET ', 0
s_none  db 'NONE', 0
s_ver   db 'VER ', 0
s_opl   db 'OPL ', 0
s_single db 'SINGLE ', 0
s_auto  db 'AUTO ', 0
s_after db 'AFTER ', 0
s_xread db 'XREAD ', 0
s_xwrite db 'XWRITE ', 0
s_hdma  db 'HDMA ', 0
s_end   db 'END', 0
