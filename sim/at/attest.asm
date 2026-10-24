; AT bring-up test ROM (sim/at, docs/M4.md): a 64K BIOS image for F0000,
; started from the 286's reset vector. Port 80h shows the test running
; (01-07), 55h when all passed, E<n> when test n failed; then HLT.
;
;   nasm -f bin -o attest.bin attest.asm

	bits 16
	cpu 286
	org 0

	times 0e000h db 0ffh

%macro post 1
	mov al, %1
	out 80h, al
%endmacro

%macro fail 1
	mov al, 0e0h + %1
	out 80h, al
	cli
	hlt
%endmacro

start:
	post 01h
	cli
	xor ax, ax
	mov ss, ax
	mov sp, 7000h

	; 02: RAM, segment 1000h: a word pattern written and read back
	post 02h
	mov ax, 1000h
	mov es, ax
	mov ds, ax
	xor di, di
	mov cx, 8000h
	mov ax, 0a55ah
.w2:	stosw
	add ax, 1357h
	loop .w2
	xor si, si
	mov cx, 8000h
	mov bx, 0a55ah
.r2:	lodsw
	cmp ax, bx
	jne .f2
	add bx, 1357h
	loop .r2
	jmp .t3
.f2:	fail 2

	; 03: odd-address words, byte lanes
.t3:	post 03h
	mov word [1001h], 1234h
	cmp word [1001h], 1234h
	jne .f3
	mov byte [2000h], 11h
	mov byte [2001h], 22h
	cmp word [2000h], 2211h
	jne .f3
	cmp byte [1002h], 12h
	jne .f3
	jmp .t4
.f3:	fail 3

	; 04: the top of 640K
.t4:	post 04h
	mov ax, 9000h
	mov es, ax
	mov word [es:0fffeh], 0beefh
	mov word [es:0], 0cafeh
	cmp word [es:0fffeh], 0beefh
	jne .f4
	cmp word [es:0], 0cafeh
	jne .f4
	jmp .t5
.f4:	fail 4

	; 05: stack, call, a software interrupt through the vector table
.t5:	post 05h
	xor ax, ax
	mov ds, ax
	mov word [60h * 4], int60
	mov word [60h * 4 + 2], cs
	mov bx, 0
	call sub5
	cmp bx, 1
	jne .f5
	int 60h
	cmp bx, 3
	jne .f5
	push 1234h
	pop ax
	cmp ax, 1234h
	jne .f5
	jmp .t6
.f5:	fail 5

	; 06: 286 instructions
.t6:	post 06h
	mov ax, 1
	mov cx, 2
	mov dx, 3
	pusha
	xor ax, ax
	xor cx, cx
	xor dx, dx
	popa
	cmp ax, 1
	jne .f6
	cmp dx, 3
	jne .f6
	enter 8, 0
	mov word [bp - 2], 7777h
	cmp word [bp - 2], 7777h
	jne .f6
	leave
	imul ax, cx, 300                ; 2 * 300
	cmp ax, 600
	jne .f6
	jmp .t7
.f6:	fail 6

	; 07: protected mode: a GDT, PE, a far jump, a data segment
.t7:	post 07h
	mov ax, cs
	mov ds, ax
	lgdt [gdtr]
	smsw ax
	or ax, 1
	lmsw ax
	jmp 08h:.pm
.pm:	mov ax, 10h
	mov ds, ax
	mov word [3000h], 5a5ah
	cmp word [3000h], 5a5ah
	jne .f7
	post 55h
	cli
	hlt
.f7:	fail 7

sub5:
	inc bx
	ret

int60:
	add bx, 2
	iret

	align 8
gdt:	dq 0
	dw 0ffffh, 0000h                ; 08: code, base F0000, limit FFFF
	db 0fh, 9ah, 0, 0
	dw 0ffffh, 0000h                ; 10: data, base 0, limit FFFF
	db 00h, 92h, 0, 0
gdtr:	dw 3 * 8 - 1
	dw gdt, 0fh                     ; base F0000 + gdt

	times 0fff0h - ($ - $$) db 0ffh
	jmp 0f000h:start                ; the reset vector
	times 10000h - ($ - $$) db 0ffh
