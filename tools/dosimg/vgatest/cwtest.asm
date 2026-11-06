; CWTEST: Glide's FPU precision routine on the real machine. POD crashed with
; the control word 0040h after it (docs/BOARD-SESSION.md), which the z486
; testbench does not reproduce: its memory is simpler than the board's.
; FNCLEX, FSTCW [ESP], the word read straight back, masked, FLDCW, with x87 work
; in flight in some rounds, on a stack in conventional memory. Lines to port
; E9h: BAD round expected got (the first few), RESULT rounds errors, END.
        cpu 586
        org 100h

ROUNDS  equ 2000000

        fninit
        mov word [cw], 127Fh
        fldcw [cw]
        xor esi, esi            ; errors
        mov edi, ROUNDS
.again: test edi, 1
        jz .plain
        fld1
        fldpi
        fdivp st1, st0
        fstp st0
.plain: test edi, 2
        jz .call
        fldpi
        fsqrt
        fstp dword [scratch]
.call:  mov eax, 0DEAD0340h
        call single
        mov word [got], 0
        fnstcw [got]
        cmp word [got], 107Fh
        je .ok1
        mov ebx, 107Fh
        call report
.ok1:   mov eax, 0DEAD0040h
        push eax
        fnclex
        fstcw [esp]
        mov eax, [esp]
        and eax, 0FCFFh
        or eax, 2FFh
        mov [esp], eax
        fldcw [esp]
        pop eax
        mov word [got], 0
        fnstcw [got]
        cmp word [got], 127Fh
        je .ok2
        mov ebx, 127Fh
        call report
        mov word [cw], 127Fh
        fldcw [cw]
.ok2:   dec edi
        jnz .again
        mov dx, s_res
        call puts
        mov eax, ROUNDS
        call hex32
        mov eax, esi
        call hex32
        call newline
        mov dx, s_end
        call puts
        call newline
.stay:  jmp .stay

single: push eax
        fnclex
        fstcw [esp]
        mov eax, [esp]
        and eax, 0FCFFh
        mov [esp], eax
        fldcw [esp]
        pop eax
        ret

report: inc esi
        cmp esi, 8
        ja .r
        mov dx, s_bad
        call puts
        mov eax, edi
        call hex32
        mov eax, ebx
        call hex32
        movzx eax, word [got]
        call hex32
        call newline
.r:     ret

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

        align 4
scratch dd 0
cw      dw 0
got     dw 0
s_bad   db 'BAD ', 0
s_res   db 'RESULT ', 0
s_end   db 'END', 0
