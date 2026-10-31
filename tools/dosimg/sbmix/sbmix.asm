; SBMIX: the Sound Blaster's mixer volumes from the command line.
;
;   SBMIX [M=n] [V=n] [F=n] [C=n] [L=n]
;
; master, voice (the DAC), FM, CD, line: 0 (off) to 15 (the most), both
; sides. Without arguments it shows them. Through the Pro's mixer registers
; (22h, 04h, 26h, 28h, 2Eh), which an SB16 takes too (its 5-bit levels: the
; value's 4 bits on top). The card's port from BLASTER (A220 if none).
        org 100h

        call blaster
        mov si, 81h
        xor bl, bl                      ; settings made
.next:  lodsb
        cmp al, ' '
        je .next
        cmp al, 9
        je .next
        cmp al, 13
        je .done
        and al, 0DFh                    ; upper case
        mov di, names
        mov cx, NCTL
.find:  cmp al, [di]
        je .found
        add di, 2
        loop .find
        jmp usage
.found: lodsb
        cmp al, '='
        jne usage
        call number
        jc usage
        mov ah, al                      ; both sides: n * 11h
        shl ah, 4
        or al, ah
        mov ah, al
        mov al, [di + 1]
        call mix_wr
        inc bl
        jmp .next
.done:  test bl, bl
        jnz exit

        ; Show them
        mov di, names
        mov cx, NCTL
.show:  mov al, [di]
        call putc
        mov al, '='
        call putc
        mov al, [di + 1]
        call mix_rd
        mov ah, al                      ; left, and right if it differs
        shr al, 4
        call dec2
        mov al, ah
        and al, 0Fh
        shr ah, 4
        cmp al, ah
        je .same
        mov al, '/'
        call putc
        mov al, ah
        and al, 0Fh
        call dec2
.same:  mov al, ' '
        call putc
        add di, 2
        loop .show
        mov dx, s_crlf
        mov ah, 9
        int 21h
exit:   mov ax, 4C00h
        int 21h

usage:  mov dx, s_usage
        mov ah, 9
        int 21h
        mov ax, 4C01h
        int 21h

; The base port from BLASTER's A in the environment, to [base]
blaster:
        push ds
        mov ds, [2Ch]
        xor si, si
.var:   cmp byte [si], 0
        je .none
        mov di, s_blaster
        mov cx, 8
.cmp:   lodsb
        cmp al, [cs:di]
        jne .skip
        inc di
        loop .cmp
.arg:   lodsb                           ; past "BLASTER=": the A
        test al, al
        jz .none
        and al, 0DFh
        cmp al, 'A'
        jne .arg
        xor dx, dx
.hex:   lodsb
        sub al, '0'
        cmp al, 9
        ja .got
        shl dx, 4
        or dl, al
        jmp .hex
.got:   pop ds
        test dx, dx
        jz .ret
        mov [base], dx
.ret:   ret
.skip:  dec si                          ; to the end of this one
.end:   lodsb
        test al, al
        jnz .end
        jmp .var
.none:  pop ds
        ret

; A decimal number 0-15 at si to al; carry if none or too big
number: xor ax, ax
        mov dl, 0
.dig:   mov dh, [si]
        sub dh, '0'
        cmp dh, 9
        ja .end
        inc si
        inc dl
        mov ah, 10
        mul ah
        add al, dh
        cmp al, 15
        ja .bad
        jmp .dig
.end:   test dl, dl
        jz .bad
        clc
        ret
.bad:   stc
        ret

; The mixer: register al, value ah (mix_wr); register al to al (mix_rd)
mix_wr: push dx
        mov dx, [base]
        add dx, 4
        out dx, al
        inc dx
        mov al, ah
        out dx, al
        pop dx
        ret

mix_rd: push dx
        mov dx, [base]
        add dx, 4
        out dx, al
        inc dx
        in al, dx
        pop dx
        ret

putc:   push ax
        push dx
        mov dl, al
        mov ah, 2
        int 21h
        pop dx
        pop ax
        ret

; al (0-15) in decimal
dec2:   cmp al, 10
        jb .one
        push ax
        mov al, '1'
        call putc
        pop ax
        sub al, 10
.one:   add al, '0'
        jmp putc

base    dw 220h
; The controls: the letter, the mixer register
NCTL    equ 5
names   db 'M', 22h, 'V', 04h, 'F', 26h, 'C', 28h, 'L', 2Eh
s_blaster db 'BLASTER='
s_crlf  db 13, 10, '$'
s_usage db 'SBMIX [M=n] [V=n] [F=n] [C=n] [L=n]', 13, 10
        db '  the Sound Blaster mixer: master, voice, FM, CD, line, 0-15', 13, 10
        db '  (without arguments: the levels now)', 13, 10, '$'
