; PNPTEST: the 486's ISA Plug and Play cards (rtl/io/isapnp.sv; the
; machine started with pc-run --pnp or the testbench's --pnp), found as an
; enumerator finds them: the initiation key, isolation, card select
; numbers. Lines to port E9h and the screen, then END n (failures):
;   CARD n XXXnnnn  each card isolated (its EISA ID; checksum checked)
;   CARDS 0002      how many
;   SB RESET 00AA   the Sound Blaster's DSP answers while active
;   SB OFF 00FF     with register 30h cleared its ports read FFh
;   SB ON 00AA      and come back when it is set again
        org 100h
        cpu 386

ADDR    equ 279h
WDATA   equ 0A79h
RDP     equ 20Bh

        mov dx, s_title
        call puts
        call newline

        ; The initiation key (after two 0s to reset the LFSR)
        mov dx, ADDR
        xor al, al
        out dx, al
        out dx, al
        mov al, 6Ah
        mov cx, 32
.k:     out dx, al
        mov ah, al
        shr ah, 1
        xor ah, al
        and ah, 1
        shl ah, 7
        shr al, 1
        or al, ah
        loop .k

        mov bl, 02h                     ; reset the CSNs
        mov bh, 04h
        call wreg
        mov bl, 03h                     ; Wake[0]
        mov bh, 0
        call wreg
        mov bl, 00h                     ; READ_DATA at 20Bh
        mov bh, RDP >> 2
        call wreg

        ; Isolate until no card answers
        mov byte [csn], 0
.iso:   mov bl, 03h
        mov bh, 0
        call wreg
        call isolate
        jc .done
        inc byte [csn]
        mov bl, 06h
        mov bh, [csn]
        call wreg
        mov dx, s_card
        call puts
        mov al, [csn]
        add al, '0'
        call putc
        mov al, ' '
        call putc
        call print_id
        call newline
        cmp byte [csn], 8
        jb .iso
.done:  movzx ax, byte [csn]
        mov bx, 2
        mov dx, s_cards
        call check

        ; The Sound Blaster (the card whose ID is CTL...), active
        call sb_reset
        mov bx, 0AAh
        mov dx, s_sbreset
        call check
        ; Deactivate it: Wake[its CSN], logical device 0, 30h = 0
        call wake_sb
        mov bl, 30h
        mov bh, 0
        call wreg
        mov dx, 22Eh
        in al, dx
        xor ah, ah
        mov bx, 0FFh
        mov dx, s_sboff
        call check
        mov bl, 30h
        mov bh, 1
        call wreg
        call sb_reset
        mov bx, 0AAh
        mov dx, s_sbon
        call check

        mov bl, 02h                     ; back to Wait for Key
        mov bh, 02h
        call wreg
        mov dx, s_end
        call puts
        mov ax, [fails]
        call hex
        call newline
        mov ax, 4C00h
        int 21h

; Register BL := BH
wreg:   mov dx, ADDR
        mov al, bl
        out dx, al
        mov dx, WDATA
        mov al, bh
        out dx, al
        ret

; AL := register BL
rreg:   mov dx, ADDR
        mov al, bl
        out dx, al
        mov dx, RDP
        in al, dx
        ret

; One isolation into id[]: carry if no card answered or the checksum fails
isolate:
        mov di, id
        mov cx, 9
        xor al, al
        rep stosb
        mov dx, ADDR
        mov al, 01h
        out dx, al
        mov dx, RDP
        xor si, si                      ; bit number
        xor bp, bp                      ; any 1 seen
.b:     in al, dx
        mov ah, al
        in al, dx
        cmp ah, 55h
        jne .z
        cmp al, 0AAh
        jne .z
        mov bx, si
        shr bx, 3
        mov cx, si
        and cl, 7
        mov al, 1
        shl al, cl
        or [id + bx], al
        inc bp
.z:     inc si
        cmp si, 72
        jb .b
        or bp, bp
        jz .no
        ; The checksum (the spec's LFSR over the first 64 bits)
        mov ah, 6Ah
        xor si, si
.c:     mov bx, si
        shr bx, 3
        mov cx, si
        and cl, 7
        mov al, [id + bx]
        shr al, cl
        and al, 1                       ; the bit
        mov bl, ah
        shr bl, 1
        xor bl, ah
        and bl, 1
        xor bl, al
        shl bl, 7
        shr ah, 1
        or ah, bl
        inc si
        cmp si, 64
        jb .c
        cmp ah, [id + 8]
        jne .no
        ; The Sound Blaster's CSN, for later
        mov al, [id]
        cmp al, 0Eh                     ; "CTL": C=3 -> 0 00011 ..., byte 0E
        jne .ok
        mov al, [csn]
        inc al
        mov [sb_csn], al
.ok:    clc
        ret
.no:    stc
        ret

; The EISA ID in id[0..3]: three letters (5 bits each) and four hex digits
print_id:
        mov ax, [id]
        xchg al, ah
        mov bx, ax
        mov cl, 10
        shr ax, cl
        and al, 1Fh
        add al, '@'
        call putc
        mov ax, bx
        shr ax, 5
        and al, 1Fh
        add al, '@'
        call putc
        mov ax, bx
        and al, 1Fh
        add al, '@'
        call putc
        mov ax, [id + 2]
        xchg al, ah
        call hex
        ret

wake_sb:
        mov bl, 03h
        mov bh, [sb_csn]
        call wreg
        mov bl, 07h
        mov bh, 0
        call wreg
        ret

; AX := the DSP's answer to a reset (FFFFh: none)
sb_reset:
        mov dx, 226h
        mov al, 1
        out dx, al
        in al, dx
        in al, dx
        xor al, al
        out dx, al
        mov cx, 1000
.w:     mov dx, 22Eh
        in al, dx
        test al, 80h
        jnz .r
        loop .w
        mov ax, 0FFFFh
        ret
.r:     mov dx, 22Ah
        in al, dx
        xor ah, ah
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
        mov al, ' '
        call putc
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
        pop ax
        pop cx
        ret

fails   dw 0
csn     db 0
sb_csn  db 0
id      times 9 db 0
s_title db 'PNPTEST', 0
s_card  db 'CARD ', 0
s_cards db 'CARDS ', 0
s_sbreset db 'SB RESET ', 0
s_sboff db 'SB OFF ', 0
s_sbon  db 'SB ON ', 0
s_ok    db 'ok', 0
s_fail  db 'FAIL ', 0
s_end   db 'END ', 0
