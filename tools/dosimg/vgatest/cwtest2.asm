; CWTEST2: FLDCW and FNSTCW at each offset in a dword, in conventional memory
; and in extended memory (DDR, behind the L2). POD's FLDCW [ESP] after PUSH AX,
; its stack in DDR, read 0 on the board: a word in a dword's upper half. Lines to
; port E9h: T place offset wrote got, then END. Unreal mode (FS: 4 GB), A20 on.
; Kept as a regression test: it ruled out the memory path. The cause was z486's
; (scripts/patches/z486/0013): on an L1 miss, a CALL's early redirect cancelled
; the older microcode read of MOV AX,[mem], so AX stayed 0 for the FLDCW.
        cpu 586
        org 100h

DDR     equ 500000h             ; 5 MB

        cli
        in al, 92h
        or al, 2
        out 92h, al
        xor eax, eax
        mov ax, cs
        shl eax, 4
        mov [lin], eax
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

        fninit
        ; conventional memory, then DDR, then DDR again now it is cached
        mov ebp, [lin]
        add ebp, buf
        mov byte [place], 'C'
        call round
        mov ebp, DDR
        mov byte [place], 'D'
        call round
        mov ebp, DDR + 1000h
        mov byte [place], 'E'
        call round2
        mov dx, s_end
        call puts
        call newline
.stay:  jmp .stay

; EBP: a line's address. Each offset, the word written just before
round:  xor ecx, ecx
.n:     mov dword [fs:ebp], 0
        mov dword [fs:ebp + 4], 0
        mov dword [fs:ebp + 8], 0
        mov word [fs:ebp + ecx], 123Fh
        fldcw [fs:ebp + ecx]
        call check
        inc ecx
        cmp ecx, 8
        jb .n
        ret

; The same, the line not read or written by the CPU's integer side since a
; WBINVD: a miss for the x87's read
round2: xor ecx, ecx
.n:     mov dword [fs:ebp], 0
        mov dword [fs:ebp + 4], 0
        mov dword [fs:ebp + 8], 0
        mov word [fs:ebp + ecx], 123Fh
        wbinvd
        fldcw [fs:ebp + ecx]
        call check
        inc ecx
        cmp ecx, 8
        jb .n
        ret

check:  mov word [got], 0
        fnstcw [got]
        mov dx, s_t
        call puts
        mov al, [place]
        call putc
        mov al, ' '
        call putc
        mov eax, ecx
        call hex32
        movzx eax, word [got]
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
lin:    dd 0
got     dw 0
place   db 0
s_t     db 'T ', 0
s_end   db 'END', 0
        align 16
buf:    times 32 db 0
