; V86TEST: the 386 features Windows' 386 enhanced mode is built on, one at a
; time: paging, virtual-8086 mode (16-bit addresses with the registers'
; upper halves dirty), the I/O permission bitmap, interrupts
; and faults from V86 mode and from ring 3, an LDT, single-step traps,
; the debug registers, no coprocessor (CR0.EM), BSF/BSR. Runs from plain
; DOS (no EMM386: the CPU must be in real mode), sets up its own GDT, IDT,
; TSS and page tables below 1 MB, and goes back to DOS after. One line a
; test, to port E9h and then the screen:
;   NAME ok
;   NAME FAIL n got want    check n of the test saw got, not want
;   NAME UNEXPECTED v e eip an exception the test did not expect (vector,
;                           error code, EIP)
; then END.
;
; Ring 0 runs 32-bit code with paging on (the first 4 MB mapped one to one,
; user, writable). Every exception and interrupt goes through one handler
; that logs it and then: IRQs (the PIC moved to 20h) are counted and ended;
; INT 30h (a DPL 3 gate) returns; a page fault makes the page present and
; writable and returns (the instruction runs again); #GP on HLT ends the
; test; any other #GP, #UD and #NM skip the instruction; #DB clears TF and
; returns; anything else ends the test as unexpected.
        org 100h
        bits 16

CODE32  equ 08h
KDATA   equ 10h                 ; base: this program's segment
FLAT    equ 18h
TSSSEL  equ 20h
CODE16  equ 28h
DATA16  equ 30h
LDTSEL  equ 38h
UCODE   equ 04h | 3             ; LDT: ring 3, 16-bit, this program
UDATA   equ 0Ch | 3

; The work area (4K aligned, after the program)
W_PD    equ 0000h
W_PT0   equ 1000h               ; 0-4 MB
W_PT1   equ 2000h               ; 4 MB: one page, the alias
W_TSS   equ 3000h               ; and its I/O bitmap
W_LDT   equ 5100h
W_IDT   equ 5800h
W_STK   equ 6800h               ; ring 0's stack top
W_ST0   equ 7000h               ; ESP0: from ring 3 and V86 mode
W_ALIAS equ 7000h               ; what 4 MB maps to
W_RO    equ 8000h               ; user, read-only
W_NP    equ 9000h               ; not present
W_ALT   equ 0A000h              ; the alias moved here
W_SIZE  equ 0B000h

TSS_IOMAP equ 68h
IOMAP_LEN equ 2000h             ; 64K ports, then the terminating byte

; The handler's frame (pushad, the segments, vector, error code, the CPU's)
F_DS    equ 32
F_ES    equ 36
F_FS    equ 40
F_GS    equ 44
F_VEC   equ 48
F_ERR   equ 52
F_EIP   equ 56
F_CS    equ 60
F_EFL   equ 64
F_VDS   equ 80                  ; V86 mode's DS, pushed by the CPU

; A log entry
L_VEC   equ 0
L_ERR   equ 4
L_EIP   equ 8
L_CS    equ 12
L_EFL   equ 16
L_CR2   equ 20
L_VDS   equ 24
L_SEG0  equ 28                  ; ring 0's DS|ES|FS|GS on entry
L_DR6   equ 32
L_SIZE  equ 64
LOG_MAX equ 16

EFL_VM  equ 20000h
EFL_IF  equ 200h
EFL_TF  equ 100h
IOPL3   equ 3000h

start:  mov sp, rstack_top
        smsw ax
        test al, 1
        jz .real
        mov dx, s_v86
        mov ah, 9
        int 21h
        int 20h
.real:  mov ax, cs
        mov [rcs], ax
        mov [rm_seg], ax
        movzx eax, ax
        shl eax, 4
        mov [csb], eax
        add eax, prog_end + 0FFFh
        and eax, ~0FFFh
        mov [wb], eax
        shr eax, 4
        mov es, ax
        mov eax, [wb]
        add eax, W_NP
        shr eax, 4
        mov [np_seg], ax
        mov eax, [wb]
        add eax, W_RO
        shr eax, 4
        mov [ro_seg], ax

        ; The work area: cleared, then the page tables
        cld
        xor di, di
        xor eax, eax
        mov cx, W_SIZE / 4
        rep stosd
        mov eax, [wb]
        add eax, W_PT0 | 7
        mov [es:W_PD], eax
        add eax, 1000h
        mov [es:W_PD + 4], eax
        mov di, W_PT0
        mov eax, 7
        mov cx, 1024
.pt:    stosd
        add eax, 1000h
        loop .pt
        mov eax, [wb]
        add eax, W_ALIAS | 7
        mov [es:W_PT1], eax
        mov ebx, [wb]
        add ebx, W_RO
        mov eax, ebx
        or al, 5                ; present, user, read-only
        shr ebx, 10
        mov [es:W_PT0 + bx], eax
        mov ebx, [wb]
        add ebx, W_NP
        mov eax, ebx
        or al, 6                ; not present
        shr ebx, 10
        mov [es:W_PT0 + bx], eax

        ; The TSS: ESP0, SS0, the I/O bitmap (ports 80h and 84h only)
        mov eax, [wb]
        add eax, W_ST0
        mov [es:W_TSS + 4], eax
        mov word [es:W_TSS + 8], FLAT
        mov word [es:W_TSS + 66h], TSS_IOMAP
        mov di, W_TSS + TSS_IOMAP
        mov al, 0FFh
        mov cx, IOMAP_LEN + 1
        rep stosb
        and byte [es:W_TSS + TSS_IOMAP + 10h], 0EEh

        ; The LDT
        mov di, W_LDT
        mov eax, [csb]
        mov ebx, 0FFFFh
        mov cx, 00FAh           ; ring 3 code, 16-bit
        call mkdesc
        mov di, W_LDT + 8
        mov eax, [csb]
        mov cx, 00F2h           ; ring 3 data
        call mkdesc

        ; The IDT: the stubs; INT 30h and 31h reachable from ring 3
        mov di, W_IDT
        mov ax, stubs
        xor cx, cx
.idt:   mov [es:di], ax
        mov word [es:di + 2], CODE32
        mov word [es:di + 4], 8E00h
        cmp cl, 30h
        je .dpl3
        cmp cl, 31h
        jne .idtn
.dpl3:  mov byte [es:di + 5], 0EEh
.idtn:  add ax, 16
        add di, 8
        inc cx
        cmp cx, 256
        jb .idt

        ; The GDT
        push es
        push cs
        pop es
        mov di, gdt + CODE32
        mov eax, [csb]
        mov ebx, 0FFFFh
        mov cx, 409Ah
        call mkdesc
        mov di, gdt + KDATA
        mov eax, [csb]
        mov ebx, 0FFFFFh
        mov cx, 0C092h
        call mkdesc
        mov di, gdt + FLAT
        xor eax, eax
        mov cx, 0C092h
        call mkdesc
        mov di, gdt + TSSSEL
        mov eax, [wb]
        add eax, W_TSS
        mov ebx, TSS_IOMAP + IOMAP_LEN
        mov cx, 0089h
        call mkdesc
        mov di, gdt + CODE16
        mov eax, [csb]
        mov ebx, 0FFFFh
        mov cx, 009Ah
        call mkdesc
        mov di, gdt + DATA16
        mov eax, [csb]
        mov cx, 0092h
        call mkdesc
        mov di, gdt + LDTSEL
        mov eax, [wb]
        add eax, W_LDT
        mov ebx, 15
        mov cx, 0082h
        call mkdesc
        pop es
        mov eax, [csb]
        add eax, gdt
        mov [gdtr + 2], eax
        mov eax, [wb]
        add eax, W_IDT
        mov [idtr + 2], eax

        ; The PIC to 20h/28h, IRQ 0 only; the PIT at 1 kHz
        cli
        in al, 21h
        mov [pic1m], al
        in al, 0A1h
        mov [pic2m], al
        mov al, 11h
        out 20h, al
        out 0A0h, al
        mov al, 20h
        out 21h, al
        mov al, 28h
        out 0A1h, al
        mov al, 4
        out 21h, al
        mov al, 2
        out 0A1h, al
        mov al, 1
        out 21h, al
        out 0A1h, al
        mov al, 0FEh
        out 21h, al
        mov al, 0FFh
        out 0A1h, al
        mov al, 36h
        out 43h, al
        mov ax, 1193
        out 40h, al
        mov al, ah
        out 40h, al

        mov [rm_sp], sp
        lgdt [gdtr]
        lidt [idtr]
        mov eax, cr0
        or al, 1
        mov cr0, eax
        jmp dword CODE32:pm32

; ES:DI the descriptor; EAX base, EBX limit (20 bits), CL access, CH flags
; (G, D in the high nibble). Keeps the registers.
mkdesc: push eax
        push ebx
        mov [es:di], bx
        mov [es:di + 2], ax
        shr eax, 16
        mov [es:di + 4], al
        mov [es:di + 5], cl
        shr ebx, 16
        and bl, 0Fh
        or bl, ch
        mov [es:di + 6], bl
        mov [es:di + 7], ah
        pop ebx
        pop eax
        ret

; Back from protected mode: real-mode segment limits, then real mode
rm16:   mov ax, DATA16
        mov ds, ax
        mov es, ax
        mov fs, ax
        mov gs, ax
        mov ss, ax
        mov eax, cr0
        and al, 0FEh
        mov cr0, eax
        db 0EAh                 ; jmp far rm_back
        dw rm_back
rm_seg: dw 0
rm_back:
        mov ax, cs
        mov ds, ax
        mov es, ax
        mov fs, ax
        mov gs, ax
        mov ss, ax
        mov sp, [rm_sp]
        lidt [ridtr]
        mov al, 11h
        out 20h, al
        out 0A0h, al
        mov al, 08h
        out 21h, al
        mov al, 70h
        out 0A1h, al
        mov al, 4
        out 21h, al
        mov al, 2
        out 0A1h, al
        mov al, 1
        out 21h, al
        out 0A1h, al
        mov al, [pic1m]
        out 21h, al
        mov al, [pic2m]
        out 0A1h, al
        mov al, 36h
        out 43h, al
        xor al, al
        out 40h, al
        out 40h, al
        sti
        mov ah, 40h
        mov bx, 1
        mov cx, [outlen]
        mov dx, outbuf
        int 21h
        int 20h

; ---- V86 mode snippets (each ends in HLT)

; Segments, the stack, memory through the page tables
v_basic:
        mov word [cs:vr1], 1234h
        mov bx, cs
        inc bx
        mov ds, bx
        mov ax, [magic - 10h]
        mov [cs:vr2], ax
        mov [cs:vr3], sp
        push word 5A5Ah
        pop cx
        mov [cs:vr4], cx
v_basic_hlt:
        hlt

; 16-bit addresses with the registers' upper halves dirty (VMM leaves them
; so for DOS): only the low 16 bits count
v_addr16:
        mov ax, cs
        mov ds, ax
        mov es, ax
        mov esi, 80040000h + a16_src
        mov ebx, 80040000h
        mov al, [si]
        mov ah, [bx+si+1]
        mov [cs:vr1], ax                ; 'K' 'R'
        lodsb
        lodsw
        mov [cs:vr2], ax                ; 'R' 'N'
        mov esi, 80040000h + a16_src
        mov edi, 80040000h + a16_dst
        mov ecx, 80000004h
        rep movsb
        mov edi, 80040000h + a16_src
        mov al, '.'
        mov ecx, 80000010h
        repne scasb
        mov [cs:vr3], di                ; past the '.'
        mov esi, 80040000h + a16_src
        mov edi, 80040000h + a16_dst
        mov ecx, 80000004h
        repe cmpsb
        mov al, [a16_dst + 3]
        mov ah, cl
        mov [cs:vr4], ax                ; 'L', 0
        mov ebx, esp
        or esp, 80010000h
        push word 1234h
        pop dx
        mov esp, ebx
        hlt

; INT n at IOPL 3: through the IDT; a DPL 0 gate: #GP(n*8+2)
v_int:  int 30h
v_int_1:
        mov word [cs:vr1], 1
v_int_2:
        int 33h
        mov word [cs:vr2], 2
        hlt

; IOPL 0: the IOPL-sensitive instructions fault
v_iopl: cli
v_iopl_1:
        sti
v_iopl_2:
        pushf
v_iopl_3:
        popf
v_iopl_4:
        int 30h
v_iopl_5:
        iret
        mov word [cs:vr1], 1
        hlt

; I/O: the bitmap decides, IOPL does not
v_io:   xor ax, ax
        out 80h, al
v_io_1: in al, 61h
        mov dx, 80h
        out dx, al
        inc dx
v_io_2: out dx, al
        dec dx
v_io_3: out dx, ax
        mov dx, 84h
        out dx, al
        mov dx, 3C8h                    ; trapped: the DAC's index stays
        mov al, 5Ah
v_io_4: out dx, al
        mov word [cs:vr1], 1
        hlt

; Page faults: not present, then a write to a read-only page
v_pf:   mov ax, [cs:np_seg]
        mov ds, ax
v_pf_1: mov byte [0], 5Ah
        mov ax, [cs:ro_seg]
        mov ds, ax
        mov al, [0]
        mov [cs:vr1], al
v_pf_2: mov byte [1], 0A5h
        hlt

; Interrupts (the timer) in V86 mode
v_irq:  mov ecx, 20000000        ; (a timeout: 3 ticks take 3 ms)
.w:     cmp dword [cs:irqs], 3
        jae .d
        dec ecx
        jnz .w
.d:     hlt

; ARPL: invalid in V86 mode (#UD; Windows' V86 breakpoints)
v_arpl: arpl ax, ax
        mov word [cs:vr1], 1
        hlt

; A coprocessor instruction with CR0.EM set: #NM
v_em:   fninit
        mov word [cs:vr1], 1
        hlt

; Entered with TF set: a trap after the first instruction
v_tf:   mov word [cs:vr1], 1
v_tf_1: mov word [cs:vr2], 2
        hlt

; ---- Ring 3, 16-bit protected mode, code and data in the LDT
; (t_r3irq: the timer's interrupt comes before the first instruction)
r3i:    mov ax, UDATA
        mov ds, ax
        hlt                             ; #GP: the end
r3:     mov ax, UDATA
        mov ds, ax
        mov word [vr1], 3333h
        int 30h
r3_1:   mov [vr2], sp
r3_2:   cli
        mov ax, KDATA
r3_3:   mov ds, ax
        mov ax, cs
        mov [vr3], ax
        hlt

        bits 32

; ---- Protected mode, ring 0
pm32:   mov ax, KDATA
        mov ds, ax
        mov es, ax
        mov fs, ax
        mov gs, ax
        mov ax, FLAT
        mov ss, ax
        mov esp, [wb]
        add esp, W_STK
        mov ax, TSSSEL
        ltr ax
        mov ax, LDTSEL
        lldt ax
        mov eax, [wb]
        mov cr3, eax
        mov eax, cr0
        or eax, 80000000h
        mov cr0, eax
        jmp .pg
.pg:    call t_page
        call t_basic
        call t_addr16
        call t_int
        call t_iopl
        call t_io0
        call t_io3
        call t_pf
        call t_irq
        call t_r3
        call t_arpl
        call t_em
        call t_tf
        call t_dr
        call t_fpu
        call t_bsf
        call t_seg
        call t_xchg
        call t_r3irq
        call t_iretgp
        mov esi, s_end
        call puts
        call newline
        mov eax, cr0
        and eax, 7FFFFFFFh
        mov cr0, eax
        xor eax, eax
        mov cr3, eax
        jmp CODE16:rm16

%macro EXPECT 2
        mov eax, %1
        mov edx, %2
        call expect
%endmacro

; The log's entry %1, field %2
%define LOG(i, f) dword [log + (i) * L_SIZE + (f)]

; Paging: an alias at 4 MB, moved (CR3 reload), written through; accessed
; and dirty bits; ring 0 writes a read-only user page (no WP on the 386)
t_page: mov esi, s_page
        call begin
        mov ax, FLAT
        mov fs, ax
        mov ebx, [wb]
        mov dword [fs:ebx + W_ALIAS], 11111111h
        mov dword [fs:ebx + W_ALT], 22222222h
        EXPECT [fs:400000h], 11111111h
        lea eax, [ebx + W_ALT + 7]
        mov [fs:ebx + W_PT1], eax
        mov eax, cr3
        mov cr3, eax
        EXPECT [fs:400000h], 22222222h
        mov dword [fs:400004h], 33333333h
        EXPECT [fs:ebx + W_ALT + 4], 33333333h
        mov eax, [fs:ebx + W_PT1]
        and eax, 60h
        mov edx, 60h
        call expect
        mov eax, [fs:ebx + W_PD + 4]
        and eax, 20h
        mov edx, 20h
        call expect
        mov dword [fs:ebx + W_RO], 44444444h
        EXPECT [fs:ebx + W_RO], 44444444h
        mov ax, KDATA
        mov fs, ax
        EXPECT [nlog], 0
        jmp verdict

t_basic:
        mov esi, s_basic
        call begin
        mov eax, v_basic
        mov edx, IOPL3
        call enter_v86
        EXPECT [vr1], 1234h
        movzx edx, word [magic]
        EXPECT [vr2], edx
        EXPECT [vr3], v86_stack_top
        EXPECT [vr4], 5A5Ah
        EXPECT [nlog], 1
        EXPECT LOG(0, L_VEC), 0Dh
        EXPECT LOG(0, L_ERR), 0
        EXPECT LOG(0, L_EIP), v_basic_hlt
        movzx edx, word [rcs]
        EXPECT LOG(0, L_CS), edx
        mov eax, LOG(0, L_EFL)
        and eax, EFL_VM | IOPL3
        mov edx, EFL_VM | IOPL3
        call expect
        movzx edx, word [rcs]
        inc edx
        EXPECT LOG(0, L_VDS), edx
        EXPECT LOG(0, L_SEG0), 0
        jmp verdict

t_addr16:
        mov esi, s_addr16
        call begin
        mov eax, v_addr16
        mov edx, IOPL3
        call enter_v86
        EXPECT [vr1], 524Bh             ; 'K' 'R'
        EXPECT [vr2], 4E52h             ; 'R' 'N'
        EXPECT [vr3], a16_src + 8
        EXPECT [vr4], 004Ch             ; 'L', CX 0
        EXPECT [nlog], 1                ; (the HLT)
        EXPECT LOG(0, L_VEC), 0Dh
        jmp verdict

t_int:  mov esi, s_int
        call begin
        mov eax, v_int
        mov edx, IOPL3
        call enter_v86
        EXPECT [vr1], 1
        EXPECT [vr2], 2
        EXPECT [nlog], 3
        EXPECT LOG(0, L_VEC), 30h
        EXPECT LOG(0, L_EIP), v_int_1
        mov eax, LOG(0, L_EFL)
        and eax, EFL_VM
        mov edx, EFL_VM
        call expect
        EXPECT LOG(0, L_SEG0), 0
        EXPECT LOG(1, L_VEC), 0Dh
        EXPECT LOG(1, L_ERR), 33h * 8 + 2
        EXPECT LOG(1, L_EIP), v_int_2
        jmp verdict

t_iopl: mov esi, s_iopl
        call begin
        mov eax, v_iopl
        xor edx, edx
        call enter_v86
        EXPECT [vr1], 1
        EXPECT [nlog], 7
        mov ebx, log
        mov edi, iopl_eips
        mov ecx, 6
.e:     EXPECT [ebx + L_VEC], 0Dh
        EXPECT [ebx + L_ERR], 0
        EXPECT [ebx + L_EIP], [edi]
        add ebx, L_SIZE
        add edi, 4
        loop .e
        jmp verdict

; I/O at IOPL 0 and 3: the same
t_io0:  mov esi, s_io0
        xor edx, edx
        jmp t_io
t_io3:  mov esi, s_io3
        mov edx, IOPL3
t_io:   call begin
        push edx
        mov dx, 3C8h
        xor al, al
        out dx, al
        pop edx
        mov eax, v_io
        call enter_v86
        EXPECT [vr1], 1
        EXPECT [nlog], 5
        EXPECT LOG(0, L_VEC), 0Dh
        EXPECT LOG(0, L_EIP), v_io_1
        EXPECT LOG(1, L_VEC), 0Dh
        EXPECT LOG(1, L_EIP), v_io_2
        EXPECT LOG(2, L_VEC), 0Dh
        EXPECT LOG(2, L_EIP), v_io_3
        EXPECT LOG(2, L_ERR), 0
        EXPECT LOG(3, L_EIP), v_io_4
        ; a trapped OUT never reaches the bus (Windows' VGA driver: each
        ; palette byte went out twice, the trap's and the VDD's)
        mov dx, 3C8h
        in al, dx
        movzx eax, al
        xor edx, edx
        call expect
        jmp verdict

t_pf:   mov esi, s_pf
        call begin
        mov eax, v_pf
        mov edx, IOPL3
        call enter_v86
        EXPECT [nlog], 3
        EXPECT LOG(0, L_VEC), 0Eh
        EXPECT LOG(0, L_ERR), 6
        EXPECT LOG(0, L_EIP), v_pf_1
        mov edx, [wb]
        add edx, W_NP
        EXPECT LOG(0, L_CR2), edx
        EXPECT LOG(1, L_VEC), 0Eh
        EXPECT LOG(1, L_ERR), 7
        EXPECT LOG(1, L_EIP), v_pf_2
        mov edx, [wb]
        add edx, W_RO + 1
        EXPECT LOG(1, L_CR2), edx
        EXPECT [vr1], 44h
        mov ebx, [wb]
        sub ebx, [csb]
        movzx eax, byte [ebx + W_NP]
        mov edx, 5Ah
        call expect
        movzx eax, byte [ebx + W_RO + 1]
        mov edx, 0A5h
        call expect
        jmp verdict

t_irq:  mov esi, s_irq
        call begin
        mov eax, v_irq
        mov edx, IOPL3 | EFL_IF
        call enter_v86
        mov eax, [irqs]
        cmp eax, 3
        setae al
        movzx eax, al
        mov edx, 1
        call expect
        mov eax, [irq_efl]
        and eax, EFL_VM
        mov edx, EFL_VM
        call expect
        EXPECT [nlog], 1
        jmp verdict

t_r3:   mov esi, s_r3
        call begin
        call .go
        EXPECT [vr1], 3333h
        EXPECT [vr2], r3_stack_top
        EXPECT [vr3], UCODE
        EXPECT [nlog], 4
        EXPECT LOG(0, L_VEC), 30h
        EXPECT LOG(0, L_EIP), r3_1
        EXPECT LOG(0, L_CS), UCODE
        EXPECT LOG(0, L_EFL), 2
        EXPECT LOG(1, L_VEC), 0Dh
        EXPECT LOG(1, L_ERR), 0
        EXPECT LOG(1, L_EIP), r3_2
        EXPECT LOG(2, L_VEC), 0Dh
        EXPECT LOG(2, L_ERR), KDATA
        EXPECT LOG(2, L_EIP), r3_3
        jmp verdict
.go:    mov [kesp], esp
        push dword UDATA
        push dword r3_stack_top
        push dword 2
        push dword UCODE
        push dword r3
        iretd

t_arpl: mov esi, s_arpl
        call begin
        mov eax, v_arpl
        mov edx, IOPL3
        call enter_v86
        EXPECT [vr1], 1
        EXPECT [nlog], 2
        EXPECT LOG(0, L_VEC), 6
        EXPECT LOG(0, L_EIP), v_arpl
        jmp verdict

t_em:   mov esi, s_em
        call begin
        mov eax, cr0
        or al, 4
        mov cr0, eax
        mov eax, v_em
        mov edx, IOPL3
        call enter_v86
        mov eax, cr0
        and al, ~4
        mov cr0, eax
        EXPECT [vr1], 1
        EXPECT [nlog], 2
        EXPECT LOG(0, L_VEC), 7
        EXPECT LOG(0, L_EIP), v_em
        jmp verdict

t_tf:   mov esi, s_tf
        call begin
        mov eax, v_tf
        mov edx, IOPL3 | EFL_TF
        call enter_v86
        EXPECT [vr1], 1
        EXPECT [vr2], 2
        EXPECT [nlog], 2
        EXPECT LOG(0, L_VEC), 1
        EXPECT LOG(0, L_EIP), v_tf_1
        mov eax, LOG(0, L_DR6)
        and eax, 4000h                  ; BS
        mov edx, 4000h
        call expect
        jmp verdict

; The debug registers: DR0-3 hold what is written; DR7 0 (nothing armed)
t_dr:   mov esi, s_dr
        call begin
        mov eax, 11111110h
        mov dr0, eax
        mov eax, 22222220h
        mov dr1, eax
        mov eax, 33333330h
        mov dr2, eax
        mov eax, 44444440h
        mov dr3, eax
        xor eax, eax
        mov dr7, eax
        mov dr6, eax
        mov eax, dr0
        mov edx, 11111110h
        call expect
        mov eax, dr1
        mov edx, 22222220h
        call expect
        mov eax, dr2
        mov edx, 33333330h
        call expect
        mov eax, dr3
        mov edx, 44444440h
        call expect
        mov eax, dr7
        and eax, 0FFFF00FFh             ; the enables, R/W and LEN
        xor edx, edx
        call expect
        EXPECT [nlog], 0
        jmp verdict

; No coprocessor: FNINIT, FNSTSW leave a status that is not 0 (how
; programs find there is none); FNSTCW stores nothing anywhere (Windows
; 3.1's VMCPD probe: z386 once wrote the address of the instruction before
; it, here a guard word); FNSTSW AX gives FFFFh (the open bus). On a
; machine with one (QEMU) this fails.
t_fpu:  mov esi, s_fpu
        call begin
        mov word [fpu_sw], 5A5Ah
        fninit
        fnstsw [fpu_sw]
        movzx eax, byte [fpu_sw]
        or eax, eax
        setnz al
        mov edx, 1
        call expect
        mov word [fpu_cw], 5A5Ah
        mov word [fpu_guard], 0C3C3h
        fnstcw [fpu_cw]
        movzx eax, word [fpu_cw]
        cmp eax, 5A5Ah
        setne al
        movzx eax, al
        xor edx, edx
        call expect
        movzx eax, word [fpu_guard]
        mov edx, 0C3C3h
        call expect
        xor eax, eax
        fnstsw ax
        and eax, 0FFFFh
        mov edx, 0FFFFh
        call expect
        EXPECT [nlog], 0
        jmp verdict

; BSF with bit 0 set: 0, whatever the last BSF left (z386 answered with
; it: Windows' VMM indexed a table with it); BSR likewise
; A segment load that faults right after other segment loads: #GP reports
; its own EIP (z386 reported the previous load's: Windows' VMM, restoring a
; VM's DS, ES, FS, GS, cleared the wrong saved selector and retried for
; ever with interrupts off). Register forms, then memory forms (VMM's).
t_seg:  mov esi, s_seg
        call begin
        mov ax, KDATA
        mov bx, 0FFF8h                  ; past the GDT
        mov ds, ax
        mov es, ax
v_seg_1:
        mov fs, bx                      ; #GP, skipped
        mov [seg_sel], ax
        mov word [seg_bad], 0FFF8h
        mov eax, seg_sel
        mov ecx, seg_bad
        mov ds, [eax]
        mov es, [eax]
v_seg_2:
        mov fs, [ecx]                   ; #GP, skipped
        mov ax, KDATA
        mov fs, ax
        EXPECT [nlog], 2
        EXPECT LOG(0, L_VEC), 0Dh
        EXPECT LOG(0, L_EIP), v_seg_1
        EXPECT LOG(1, L_VEC), 0Dh
        EXPECT LOG(1, L_EIP), v_seg_2
        jmp verdict

; XCHG ESP, [mem] (Windows' VMM swaps its stack with a VM's saved client
; pointer this way, out and back): ESP and the memory trade values
t_xchg: mov esi, s_xchg
        call begin
        mov eax, esp
        mov [xchg_old], eax
        sub eax, 40h                    ; another place on this stack
        mov [xchg_mem], eax
        xchg esp, [xchg_mem]
        mov [xchg_got], esp
        xchg esp, [xchg_mem]            ; and back
        mov eax, [xchg_got]
        mov edx, [xchg_old]
        sub edx, 40h
        call expect                     ; ESP took the memory's value
        mov eax, [xchg_mem]
        mov edx, [xchg_old]
        sub edx, 40h
        call expect                     ; the memory has it again
        mov eax, esp
        mov edx, [xchg_old]
        call expect                     ; and ESP its own
        ; The other order (XCHG [mem], ESP)
        mov eax, esp
        sub eax, 80h
        mov [xchg_mem], eax
        xchg [xchg_mem], esp
        mov [xchg_got], esp
        xchg [xchg_mem], esp
        mov eax, [xchg_got]
        mov edx, [xchg_old]
        sub edx, 80h
        call expect
        mov eax, esp
        mov edx, [xchg_old]
        call expect
        jmp verdict

; An interrupt taken right after an IRET to 16-bit ring-3 code (pending
; while ring 0 had interrupts off): the frame through the 32-bit gate is 5
; doublewords on the ring-0 stack (z386 pushed one of them as a word, so
; Windows' VMM found its stack two bytes off and froze)
t_r3irq:
        mov esi, s_r3irq
        call begin
        mov dword [irq_eip], 0
        mov dword [irq_esp], 0
        cli
        in al, 21h                      ; the timer only
        mov [irq_mask], al
        mov al, 0FEh
        out 21h, al
        mov ecx, 10000000
.w:     mov al, 0Ah                     ; its request pending (IRR)
        out 20h, al
        in al, 20h
        test al, 1
        jnz .p
        dec ecx
        jnz .w
.p:     mov dword [irq_arm], 1
        call .go
        mov al, [irq_mask]
        out 21h, al
        EXPECT [irq_eip], r3i
        EXPECT [irq_cs], UCODE
        movzx eax, word [irq_esp]       ; SP (ESP's upper half on a 16-bit
        mov edx, r3_stack_top           ; stack keeps ring 0's, as on Intel's)
        call expect
        EXPECT [irq_ss], UDATA
        jmp verdict
.go:    mov [kesp], esp
        push dword UDATA
        push dword r3_stack_top
        push dword 202h                 ; IF
        push dword UCODE
        push dword r3i
        iretd

; An IRETD to ring 3 that faults (#GP: its CS past the GDT) leaves ESP as
; it was before it, so the fault's frame goes where the IRET's was (z386
; left ESP 10 bytes up: Windows' VMM, whose return to a VM's client faults
; on purpose when a selector is bad, found its stack two bytes off)
t_iretgp:
        mov esi, s_iretgp
        call begin
        mov [iret_esp], esp
        push dword UDATA                ; SS
        push dword r3_stack_top         ; ESP
        push dword 2                    ; EFLAGS
        push dword 0FFF8h | 3           ; CS: past the GDT
        push dword r3i                  ; EIP
        iretd                           ; #GP, skipped
        add esp, 20
        mov eax, esp
        mov edx, [iret_esp]
        call expect
        ; A good CS and a bad SS (checked later: more of the frame read)
        push dword 0FFF8h | 3           ; SS: past the GDT
        push dword r3_stack_top
        push dword 2
        push dword UCODE
        push dword r3i
        iretd                           ; #GP, skipped
        add esp, 20
        mov eax, esp
        mov edx, [iret_esp]
        call expect
        push dword UDATA & ~3           ; SS: RPL 0 for CPL 3
        push dword r3_stack_top
        push dword 2
        push dword UCODE
        push dword r3i
        iretd                           ; #GP, skipped
        add esp, 20
        mov eax, esp
        mov edx, [iret_esp]
        call expect
        EXPECT [nlog], 3
        EXPECT LOG(0, L_VEC), 0Dh
        EXPECT LOG(0, L_ERR), 0FFF8h
        EXPECT LOG(1, L_VEC), 0Dh
        EXPECT LOG(1, L_ERR), 0FFF8h
        EXPECT LOG(2, L_VEC), 0Dh
        EXPECT LOG(2, L_ERR), UDATA & ~3
        jmp verdict

t_bsf:  mov esi, s_bsf
        call begin
        mov ebx, 20h
        bsf ebx, ebx                    ; leaves 5 behind
        mov ecx, 4347h
        mov edi, 80010C14h
        bsf edi, ecx
        mov eax, edi
        xor edx, edx
        call expect
        mov ebx, 20h
        bsf ebx, ebx
        mov ecx, 4347h
        bsr edi, ecx
        mov eax, edi
        mov edx, 14
        call expect
        EXPECT [nlog], 0
        jmp verdict

; Into V86 mode at EAX with the EFLAGS bits in EDX; back when it ends
enter_v86:
        mov [kesp], esp
        movzx ecx, word [rcs]
        push dword 0            ; GS
        push dword 0            ; FS
        push ecx                ; DS
        push ecx                ; ES
        push ecx                ; SS
        push dword v86_stack_top
        or edx, EFL_VM | 2
        push edx
        push ecx                ; CS
        push eax                ; EIP
        iretd

; ESI the test's name
begin:  call puts
        xor eax, eax
        mov [ck], eax
        mov [bad], eax
        mov [nlog], eax
        mov [irqs], eax
        mov [vr1], eax
        mov [vr2], eax
        mov [vr3], eax
        mov [vr4], eax
        mov dword [unexp], -1
        ret

; EAX what a check saw, EDX what it should have
expect: inc dword [ck]
        cmp eax, edx
        je .r
        cmp dword [bad], 0
        jne .r
        mov [bad_got], eax
        mov [bad_want], edx
        mov eax, [ck]
        mov [bad], eax
.r:     ret

verdict:
        cmp dword [unexp], -1
        je .x
        mov esi, s_unexp
        call puts
        mov eax, [unexp]
        call hex
        mov eax, [unexp_err]
        call hex
        mov eax, [unexp_eip]
        call hex
        jmp newline
.x:     cmp dword [bad], 0
        jne .f
        mov esi, s_ok
        call puts
        jmp newline
.f:     mov esi, s_fail
        call puts
        mov eax, [bad]
        call hex
        mov eax, [bad_got]
        call hex
        mov eax, [bad_want]
        call hex
newline:
        mov al, 13
        call putc
        mov al, 10
        jmp putc

; (paced: the board's host polls port E9h's 16-byte FIFO every millisecond)
putc:   out 0E9h, al
        push eax
        push ecx
        mov ecx, 100                    ; ISA cycles: about 100 us
.pace:  in al, 80h
        loop .pace
        pop ecx
        pop eax
        push ebx
        mov ebx, [outlen]
        cmp ebx, OUTBUF_LEN
        jae .r
        mov [outbuf + ebx], al
        inc dword [outlen]
.r:     pop ebx
        ret

puts:   lodsb
        or al, al
        jz .r
        call putc
        jmp puts
.r:     ret

hex:    push ecx
        mov ecx, 8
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
        pop ecx
        ret

; ---- The exception and interrupt handler
        align 16
stubs:
%assign n 0
%rep 256
%if n <> 8 && (n < 10 || n > 14) && n <> 17
        push dword 0
%endif
        push dword n
        jmp handler
        align 16, nop
%assign n n + 1
%endrep

handler: push gs
        push fs
        push es
        push ds
        pushad
        mov ax, KDATA
        mov ds, ax
        mov es, ax
        mov ebp, esp
        mov eax, [ebp + F_VEC]
        cmp eax, 20h
        jb .exc
        cmp eax, 30h
        jae .exc
        inc dword [irqs]                ; an IRQ
        mov ecx, [ebp + F_EFL]
        mov [irq_efl], ecx
        cmp dword [irq_arm], 0          ; (t_r3irq: its frame)
        je .na
        mov dword [irq_arm], 0
        mov ecx, [ebp + F_EIP]
        mov [irq_eip], ecx
        mov ecx, [ebp + F_CS]
        mov [irq_cs], ecx
        mov ecx, [ebp + F_EFL + 4]      ; ring 3's ESP and SS
        mov [irq_esp], ecx
        mov ecx, [ebp + F_EFL + 8]
        mov [irq_ss], ecx
.na:
        cmp eax, 28h
        mov al, 20h
        jb .m
        out 0A0h, al
.m:     out 20h, al
        jmp .ret

.exc:   mov ebx, [nlog]
        cmp ebx, LOG_MAX
        jae .full
        inc dword [nlog]
        shl ebx, 6
        add ebx, log
        mov [ebx + L_VEC], eax
        mov eax, [ebp + F_ERR]
        mov [ebx + L_ERR], eax
        mov eax, [ebp + F_EIP]
        mov [ebx + L_EIP], eax
        movzx eax, word [ebp + F_CS]
        mov [ebx + L_CS], eax
        mov eax, [ebp + F_EFL]
        mov [ebx + L_EFL], eax
        mov eax, cr2
        mov [ebx + L_CR2], eax
        movzx eax, word [ebp + F_VDS]
        mov [ebx + L_VDS], eax
        mov ax, [ebp + F_DS]
        or ax, [ebp + F_ES]
        or ax, [ebp + F_FS]
        or ax, [ebp + F_GS]
        movzx eax, ax
        mov [ebx + L_SEG0], eax
        mov eax, dr6
        mov [ebx + L_DR6], eax
.full:  ; the instruction's first byte (all the code segments here start
        ; at this program)
        mov ebx, [ebp + F_EIP]
        test dword [ebp + F_EFL], EFL_VM
        jz .pm
        movzx eax, word [ebp + F_CS]
        shl eax, 4
        add ebx, eax
        sub ebx, [csb]
.pm:    movzx eax, byte [ebx]
        mov ecx, [ebp + F_VEC]
        cmp ecx, 30h
        je .ret
        cmp ecx, 0Eh
        je .pf
        cmp ecx, 1
        je .db
        cmp ecx, 6
        je .skip
        cmp ecx, 7
        je .skip
        cmp ecx, 0Dh
        jne .unexp
        cmp al, 0F4h                    ; HLT: the end
        je .exit
.skip:  mov ecx, 1                      ; skip it
        cmp al, 0CDh                    ; INT n
        je .two
        cmp al, 8Eh                     ; MOV Sreg, r16
        je .two
        cmp al, 63h                     ; ARPL r16, r16
        je .two
        mov ah, al
        and ah, 0F8h
        cmp ah, 0D8h                    ; ESC, a register form
        je .two
        mov ah, al
        and ah, 0FCh
        cmp ah, 0E4h                    ; IN/OUT imm8
        jne .one
.two:   mov ecx, 2
.one:   add [ebp + F_EIP], ecx
        jmp .ret
.db:    and dword [ebp + F_EFL], ~EFL_TF
        xor eax, eax
        mov dr6, eax
        jmp .ret
.pf:    mov eax, cr2                    ; present, writable
        shr eax, 12
        mov ebx, [wb]
        sub ebx, [csb]
        or dword [ebx + W_PT0 + eax * 4], 7
        mov eax, cr3
        mov cr3, eax
        jmp .ret
.unexp: mov [unexp], ecx
        mov eax, [ebp + F_ERR]
        mov [unexp_err], eax
        mov eax, [ebp + F_EIP]
        mov [unexp_eip], eax
.exit:  mov esp, [kesp]
        mov ax, KDATA
        mov ds, ax
        mov es, ax
        mov fs, ax
        mov gs, ax
        ret
.ret:   popad
        pop ds
        pop es
        pop fs
        pop gs
        add esp, 8
        iretd

; ---- Data
        align 8
gdt:    times 8 * 8 db 0
gdtr:   dw 8 * 8 - 1
        dd 0
idtr:   dw 256 * 8 - 1
        dd 0
ridtr:  dw 3FFh
        dd 0
iopl_eips:
        dd v_iopl, v_iopl_1, v_iopl_2, v_iopl_3, v_iopl_4, v_iopl_5
magic:  dw 0C3A5h

s_v86   db 'V86TEST: the CPU is in V86 mode (EMM386?)', 13, 10, '$'
s_page  db 'PAGING ', 0
s_basic db 'V86 ', 0
s_int   db 'V86 INT ', 0
s_iopl  db 'V86 IOPL0 ', 0
s_io0   db 'V86 IO IOPL0 ', 0
s_io3   db 'V86 IO IOPL3 ', 0
s_pf    db 'V86 PF ', 0
s_irq   db 'V86 IRQ ', 0
s_r3    db 'RING3 LDT ', 0
s_arpl  db 'V86 ARPL ', 0
s_em    db 'V86 EM ', 0
s_tf    db 'V86 TF ', 0
s_dr    db 'DEBUG REGS ', 0
s_fpu   db 'NO FPU ', 0
s_bsf   db 'BSF BSR ', 0
s_seg   db 'SEG FAULT EIP ', 0
s_xchg  db 'XCHG ESP ', 0
s_r3irq db 'RING3 IRQ FRAME ', 0
s_iretgp db 'IRET FAULT ESP ', 0
iret_esp dd 0
irq_arm dd 0
irq_eip dd 0
irq_cs  dd 0
irq_esp dd 0
irq_ss  dd 0
irq_mask db 0
xchg_old dd 0
xchg_mem dd 0
xchg_got dd 0
seg_sel dw 0
seg_bad dw 0
s_addr16 db 'V86 ADDR16 ', 0
a16_src db 'KRNL386.EXE', 0
a16_dst times 16 db 0
s_ok    db 'ok', 0
s_fail  db 'FAIL ', 0
s_unexp db 'UNEXPECTED ', 0
s_end   db 'END', 0

        align 4
bss:
        absolute bss
csb     resd 1
wb      resd 1
rcs     resw 1
rm_sp   resw 1
np_seg  resw 1
ro_seg  resw 1
pic1m   resb 1
pic2m   resb 1
fpu_sw  resw 1
fpu_cw  resw 1
fpu_guard resw 1
        alignb 4
kesp    resd 1
nlog    resd 1
irqs    resd 1
irq_efl resd 1
ck      resd 1
bad     resd 1
bad_got resd 1
bad_want resd 1
unexp   resd 1
unexp_err resd 1
unexp_eip resd 1
vr1     resd 1
vr2     resd 1
vr3     resd 1
vr4     resd 1
outlen  resd 1
log     resb LOG_MAX * L_SIZE
OUTBUF_LEN equ 1024
outbuf  resb OUTBUF_LEN
        alignb 16
        resb 512
v86_stack_top:
        resb 512
r3_stack_top:
        resb 512
rstack_top:
prog_end:
