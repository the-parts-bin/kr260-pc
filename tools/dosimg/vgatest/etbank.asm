; ETBANK: the ET4000's banks (3CDh) under writes, as Windows switches them
; between its pixel writes. Sets mode 2Eh (640x480, 256 colours: the 1 MB
; through 16 banks of 64K at A0000), then fills the whole 1 MB in a mixed
; order with a bank switch (OUT 3CDh) right before each write, then reads
; it all back and counts the bytes that are not what was written there: a
; write that went to the bank before the switch (the switch overtaking a
; posted write) lands 64K away.
;   1: bytes, a switch before each        2: words (MOV word), likewise
;   3: dwords, REP MOVSD runs of 64 between switches
;   4: dword reads of pass 3's contents (REP MOVSD to memory)
;   5: screen to screen, the read and write banks apart (as a blit)
; Lines to port E9h:
;   PASS n ok | PASS n FAIL count (first: bank offset got want)
;   END
        org 100h
        cpu 386

        mov ax, 002Eh
        int 10h
        ; The KEY, for 3CDh
        mov dx, 3BFh
        mov al, 3
        out dx, al
        mov dx, 3D8h
        mov al, 0A0h
        out dx, al
        mov ax, 0A000h
        mov es, ax

        mov byte [pass], 1
        call fill_bytes
        call verify
        mov byte [pass], 2
        call fill_words
        call verify
        mov byte [pass], 3
        call fill_dwords
        call verify
        ; 4: dword reads (REP MOVSD to memory) of pass 3's contents
        call read_dwords
        ; 5: screen to screen: each run copied by REP MOVSD from bank b
        ; (the read segment) to bank b+5 (the write one), then verified as
        ; bank b's pattern there
        mov byte [pass], 5
        call copy_runs
        call verify_copy

        mov ax, 3
        int 10h
        mov dx, s_end
        call puts
        call newline
        mov ax, 4C00h
        int 21h

; The value at bank b, offset o, for this pass
; (in: BL bank, DI offset; out: AL)
value:  mov ax, di
        xor al, ah
        add al, bl
        add al, [pass]
        mov ah, bl
        shl ah, 3
        xor al, ah
        ret

; Bank BL for writes and reads
bank:   push ax
        push dx
        mov al, bl
        and al, 0Fh
        mov ah, al
        shl ah, 4
        or al, ah
        mov dx, 3CDh
        out dx, al
        pop dx
        pop ax
        ret

; 1: each byte, the banks interleaved: for each offset all 16 banks
fill_bytes:
        xor di, di
.o:     xor bl, bl
.b:     call bank
        call value
        mov [es:di], al
        inc bl
        cmp bl, 16
        jb .b
        inc di
        jnz .o
        ret

; 2: words: for each even offset all 16 banks
fill_words:
        xor di, di
.o:     xor bl, bl
.b:     call bank
        call value
        mov cl, al
        inc di
        call value
        dec di
        mov ch, al
        mov [es:di], cx
        inc bl
        cmp bl, 16
        jb .b
        add di, 2
        jnz .o
        ret

; 3: runs of 64 dwords (REP MOVSD from a buffer), a bank switch between
; runs: for each 256-byte run all 16 banks
fill_dwords:
        xor si, si                      ; the run's offset
.o:     xor bl, bl
.b:     call bank
        mov di, si
        push si
        call run
        pop si
        inc bl
        cmp bl, 16
        jb .b
        add si, 256
        jnz .o
        ret

; Writes the run at DI (bank BL): its 256 bytes built in a buffer, then
; REP MOVSD
run:    push bx
        push di
        mov si, rbuf
        mov cx, 256
.r:     call value
        mov [si], al
        inc si
        inc di
        loop .r
        pop di
        mov si, rbuf
        mov cx, 64
        cld
        rep movsd
        pop bx
        ret

; Reads all 16 banks back
verify: mov word [bad], 0
        mov word [bad + 2], 0
        mov byte [first], 0
        xor bl, bl
.b:     call bank
        xor di, di
.o:     call value
        cmp [es:di], al
        je .ok
        add word [bad], 1
        adc word [bad + 2], 0
        cmp byte [first], 0
        jne .ok
        mov byte [first], 1
        mov [f_bank], bl
        mov [f_off], di
        mov [f_want], al
        mov ah, [es:di]
        mov [f_got], ah
.ok:    inc di
        jnz .o
        inc bl
        cmp bl, 16
        jb .b
        ; the line
        mov dx, s_pass
        call puts
        mov al, [pass]
        call hex8
        cmp word [bad], 0
        jne .f
        cmp word [bad + 2], 0
        jne .f
        mov dx, s_ok
        call puts
        jmp .n
.f:     mov dx, s_fail
        call puts
        mov ax, [bad + 2]
        call hex
        mov ax, [bad]
        call hex
        mov al, [f_bank]
        call hex8
        mov ax, [f_off]
        call hex
        mov al, [f_got]
        call hex8
        mov al, [f_want]
        call hex8
.n:     call newline
        ret

; 4: every run of every bank read by REP MOVSD into rbuf, checked
read_dwords:
        mov byte [pass], 3              ; (the contents are pass 3's)
        mov word [bad], 0
        mov word [bad + 2], 0
        mov byte [first], 0
        xor bl, bl
.b:     call bank
        xor si, si
.o:     push si
        push ds
        push es
        mov ax, ds
        mov es, ax                      ; to rbuf
        mov ax, 0A000h
        mov ds, ax                      ; from the bank
        mov di, rbuf
        mov cx, 64
        cld
        rep movsd
        pop es
        pop ds
        pop si
        ; compare
        mov di, si
        mov cx, 256
        push si
        mov si, rbuf
.c:     call value
        cmp [si], al
        je .k
        call note_bad
.k:     inc si
        inc di
        loop .c
        pop si
        add si, 256
        jnz .o
        inc bl
        cmp bl, 16
        jb .b
        mov byte [pass], 4
        jmp report

; a bad byte: [si] got, AL want, BL bank, DI offset
note_bad:
        add word [bad], 1
        adc word [bad + 2], 0
        cmp byte [first], 0
        jne .r
        mov byte [first], 1
        mov [f_bank], bl
        mov [f_off], di
        mov [f_want], al
        mov ah, [si]
        mov [f_got], ah
.r:     ret

; 5: copies: read segment b, write segment b+5, each run of 256 bytes
copy_runs:
        xor bl, bl
.b:     mov al, bl
        and al, 0Fh
        mov ah, bl
        add ah, 5
        and ah, 0Fh                     ; write bank
        shl al, 4                       ; read bank in bits 4-7
        or al, ah
        mov dx, 3CDh
        out dx, al
        push ds
        mov ax, 0A000h
        mov ds, ax
        xor si, si
.o:     mov di, si
        mov cx, 64
        cld
        rep movsd                       ; si, di advance by 256
        or si, si
        jnz .o
        pop ds
        inc bl
        cmp bl, 16
        jb .b
        ret

; bank (b+5)'s contents must be bank b's pass-3 pattern
verify_copy:
        mov byte [pass], 3
        mov word [bad], 0
        mov word [bad + 2], 0
        mov byte [first], 0
        xor bl, bl
.b:     mov bh, bl
        add bh, 5
        and bh, 0Fh
        push bx
        mov bl, bh
        call bank
        pop bx
        xor di, di
.o:     call value                      ; bank b's value
        cmp [es:di], al
        je .ok
        mov si, di
        push ds
        push es
        pop ds
        mov ah, [si]
        pop ds
        mov [tmpb], ah
        mov si, tmpb
        call note_bad
.ok:    inc di
        jnz .o
        inc bl
        cmp bl, 16
        jb .b
        mov byte [pass], 5
        jmp report

; the result line of [pass]
report:
        mov dx, s_pass
        call puts
        mov al, [pass]
        call hex8
        cmp word [bad], 0
        jne .f
        cmp word [bad + 2], 0
        jne .f
        mov dx, s_ok
        call puts
        jmp .n
.f:     mov dx, s_fail
        call puts
        mov ax, [bad + 2]
        call hex
        mov ax, [bad]
        call hex
        mov al, [f_bank]
        call hex8
        mov ax, [f_off]
        call hex
        mov al, [f_got]
        call hex8
        mov al, [f_want]
        call hex8
.n:     call newline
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
        pop cx
        ret

hex8:   push ax
        push cx
        mov ah, al
        mov cx, 2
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
        pop cx
        pop ax
        ret

pass    db 0
first   db 0
f_bank  db 0
f_got   db 0
f_want  db 0
f_off   dw 0
bad     dd 0
s_pass  db 'PASS ', 0
s_ok    db 'ok', 0
s_fail  db 'FAIL ', 0
s_end   db 'END', 0
tmpb    db 0
rbuf    times 256 db 0
