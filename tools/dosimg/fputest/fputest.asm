; FPUTEST: the 486's x87 as DOS programs find and use it, and the AT's
; coprocessor error path. One line a check to port E9h and the screen:
;   NAME ok | NAME FAIL got want
; then END n (n failures).
;   PRESENT     FNINIT, FNSTSW to a 5A5Ah marker: 0000
;   CW          FNSTCW after FNINIT: 037F
;   ET          CR0.ET (MSW bit 4): 0010
;   EQUIP       the BIOS equipment word's coprocessor bit (INT 11h bit 1)
;   ADD MUL DIV SQRT    1.5 + 2.25, 3 x 7.5, 1 / 8, sqrt 2 (double
;               precision, the low and high words of the result's top dword)
;   INT         FILD 12345, FIMUL 3, FISTP: 37035 (90ABh)
;   COMPARE     FCOM 2 with 3, FNSTSW AX: C0 set (0100h of AH 41h mask)
;   IRQ13       1 / 0 with the zero-divide exception unmasked, then FWAIT:
;               one IRQ13 (INT 75h, hooked here: port F0h, EOI, FNCLEX),
;               and the program goes on
        org 100h

        mov dx, s_title
        call puts
        call newline

        ; PRESENT
        mov word [w], 5A5Ah
        fninit
        fnstsw [w]
        mov ax, [w]
        mov bx, 0
        mov dx, s_present
        call check

        ; CW
        fnstcw [w]
        mov ax, [w]
        mov bx, 037Fh
        mov dx, s_cw
        call check

        ; ET
        smsw ax
        and ax, 10h
        mov bx, 10h
        mov dx, s_et
        call check

        ; EQUIP
        int 11h
        and ax, 2
        mov bx, 2
        mov dx, s_equip
        call check

        ; ADD: 3.75 = 400E000000000000h
        fld qword [d1_5]
        fadd qword [d2_25]
        fstp qword [r]
        mov ax, [r + 6]
        mov bx, 400Eh
        mov dx, s_add
        call check

        ; MUL: 22.5 = 4036800000000000h
        fld qword [d3]
        fmul qword [d7_5]
        fstp qword [r]
        mov ax, [r + 6]
        mov bx, 4036h
        mov dx, s_mul
        call check
        mov ax, [r + 4]
        mov bx, 8000h
        call check

        ; DIV: 0.125 = 3FC0000000000000h
        fld1
        fdiv qword [d8]
        fstp qword [r]
        mov ax, [r + 6]
        mov bx, 3FC0h
        mov dx, s_div
        call check

        ; SQRT: 1.4142135623730951 = 3FF6A09E667F3BCDh
        fld qword [d2]
        fsqrt
        fstp qword [r]
        mov ax, [r + 6]
        mov bx, 3FF6h
        mov dx, s_sqrt
        call check
        mov ax, [r + 4]
        mov bx, 0A09Eh
        call check
        mov ax, [r]
        mov bx, 3BCDh
        call check

        ; INT
        fild word [i12345]
        fimul word [i3]
        fistp dword [r]
        mov ax, [r]
        mov bx, 90ABh
        mov dx, s_int
        call check

        ; COMPARE: 2 < 3: C0 = 1, C3 = 0
        fld qword [d2]
        fcomp qword [d3]
        fnstsw ax
        mov al, ah
        and ax, 41h
        mov bx, 01h
        mov dx, s_compare
        call check

        ; IRQ13: INT 75h hooked, IRQ13 unmasked (and the cascade)
        cli
        xor ax, ax
        mov es, ax
        mov ax, [es:75h * 4]
        mov [old75], ax
        mov ax, [es:75h * 4 + 2]
        mov [old75 + 2], ax
        mov word [es:75h * 4], irq13
        mov [es:75h * 4 + 2], cs
        in al, 0A1h
        mov [mask2], al
        and al, 0DFh
        out 0A1h, al
        in al, 21h
        mov [mask1], al
        and al, 0FBh
        out 21h, al
        sti
        mov word [irqs], 0
        fninit
        fstcw [w]
        and word [w], 0FFFBh            ; ZM: zero divide unmasked
        fldcw [w]
        fld1
        fldz
        fdivp st1, st0                  ; 1 / 0: the error, pending
        fwait                           ; FERR#: IRQ13
        mov cx, 0
.spin:  loop .spin                      ; (time for the interrupt)
        mov ax, [irqs]
        mov bx, 1
        mov dx, s_irq13
        call check
        cli
        mov al, [mask2]
        out 0A1h, al
        mov al, [mask1]
        out 21h, al
        xor ax, ax
        mov es, ax
        mov ax, [old75]
        mov [es:75h * 4], ax
        mov ax, [old75 + 2]
        mov [es:75h * 4 + 2], ax
        sti
        fninit

        mov dx, s_end
        call puts
        mov ax, [fails]
        call hex
        call newline
        int 20h

irq13:  push ax
        inc word [cs:irqs]
        xor al, al
        out 0F0h, al                    ; the AT's coprocessor latch
        mov al, 20h
        out 0A0h, al
        out 20h, al
        fnclex
        pop ax
        iret

; DX the name (0: a further check of the last), AX got, BX want
check:  push ax
        or dx, dx
        jz .nm
        call puts
.nm:    pop ax
        cmp ax, bx
        jne .f
        push dx
        mov dx, s_ok
        call puts
        pop dx
        call newline
        ret
.f:     inc word [fails]
        push dx
        mov dx, s_fail
        call puts
        pop dx
        call hex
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
        mov al, ' '
        call putc
        pop ax
        pop cx
        ret

        align 8
d1_5    dq 1.5
d2_25   dq 2.25
d3      dq 3.0
d7_5    dq 7.5
d8      dq 8.0
d2      dq 2.0
r       dq 0
i12345  dw 12345
i3      dw 3
w       dw 0
irqs    dw 0
fails   dw 0
old75   dd 0
mask1   db 0
mask2   db 0
s_title db 'FPUTEST', 0
s_present db 'PRESENT ', 0
s_cw    db 'CW ', 0
s_et    db 'ET ', 0
s_equip db 'EQUIP ', 0
s_add   db 'ADD ', 0
s_mul   db 'MUL ', 0
s_div   db 'DIV ', 0
s_sqrt  db 'SQRT ', 0
s_int   db 'INT ', 0
s_compare db 'COMPARE ', 0
s_irq13 db 'IRQ13 ', 0
s_ok    db 'ok', 0
s_fail  db 'FAIL ', 0
s_end   db 'END ', 0
