; AT bring-up test ROM (sim/at, docs/M4.md): a 64K BIOS image for F0000,
; started from the 286's reset vector. Port 80h shows the test running
; (01-0D), 55h when all passed, E<n> when test n failed; then HLT.
; 01-07 the CPU and memory, 08-0D the AT system board: interrupts from the
; 8254 through the 8259 pair, the RTC (CMOS checksum, periodic interrupt on
; the slave), the 8042, the refresh toggle, the A20 gate, and the CPU reset
; through the 8042 with the CMOS shutdown byte, as AT BIOSes leave
; protected mode.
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

%macro cmos_rd 1                        ; AL = CMOS register %1
	mov al, 80h | %1
	out 70h, al
	in al, 71h
%endmacro

%macro cmos_wr 2                        ; CMOS register %1 = %2
	mov al, 80h | %1
	out 70h, al
	mov al, %2
	out 71h, al
%endmacro

start:
	cli
	xor ax, ax
	mov ss, ax
	mov sp, 7000h
	; Back from a CPU reset with shutdown code 0Ah: on through 0040:0067
	cmos_rd 0fh
	cmp al, 0ah
	jne .cold
	cmos_wr 0fh, 0
	xor ax, ax
	mov ds, ax
	jmp far [467h]
.cold:	post 01h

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
	; Back to real mode the AT way: shutdown code 0Ah, the resume address
	; at 0040:0067, the 8042 resets the CPU
	mov ax, 10h
	mov es, ax
	mov word [es:467h], back
	mov word [es:469h], 0f000h
	cmos_wr 0fh, 0ah
.wk:	in al, 64h                      ; the 8042 free
	test al, 2
	jnz .wk
	mov al, 0feh
	out 64h, al
.wr:	hlt
	jmp .wr
.f7:	fail 7

back:	xor ax, ax
	mov ss, ax
	mov sp, 7000h
	mov ds, ax

	; 08: the 8259s (vectors 08h and 70h, the slave on IRQ2), the 8254 at
	; 1 kHz on IRQ0
	post 08h
	mov al, 11h
	out 20h, al
	mov al, 08h
	out 21h, al
	mov al, 04h
	out 21h, al
	mov al, 01h
	out 21h, al
	mov al, 11h
	out 0a0h, al
	mov al, 70h
	out 0a1h, al
	mov al, 02h
	out 0a1h, al
	mov al, 01h
	out 0a1h, al
	mov al, 0fah                    ; master: IRQ0, IRQ2
	out 21h, al
	mov al, 0ffh
	out 0a1h, al
	mov word [8 * 4], irq0
	mov word [8 * 4 + 2], cs
	mov word [70h * 4], irq8
	mov word [70h * 4 + 2], cs
	mov al, 36h                     ; counter 0, mode 3, 1193 (1 ms)
	out 43h, al
	mov al, 0a9h
	out 40h, al
	mov al, 04h
	out 40h, al
	mov word [500h], 0
	sti
	mov cx, 0
.w8:	cmp word [500h], 5
	jae .t9
	loop .w8
	fail 8

	; 09: the RTC: valid, the CMOS checksum, its periodic interrupt on IRQ8
.t9:	cli
	post 09h
	cmos_rd 0dh
	test al, 80h
	jz .f9
	xor bx, bx                      ; the sum of 10h-2Dh
	mov cl, 10h
.s9:	mov al, cl
	or al, 80h
	out 70h, al
	in al, 71h
	xor ah, ah
	add bx, ax
	inc cl
	cmp cl, 2eh
	jb .s9
	cmos_rd 2eh
	cmp al, bh
	jne .f9
	cmos_rd 2fh
	cmp al, bl
	jne .f9
	mov al, 0feh                    ; slave: IRQ8
	out 0a1h, al
	cmos_wr 0bh, 42h                ; periodic interrupt on, 24-hour
	mov word [502h], 0
	sti
	mov cx, 0
.w9:	cmp word [502h], 3
	jae .p9
	loop .w9
	jmp .f9
.p9:	cli
	cmos_wr 0bh, 02h
	jmp .t10
.f9:	fail 9

	; 0A: the 8042: self test, the command byte, a keyboard reset, its LEDs
.t10:	post 0ah
	mov al, 0aah
	out 64h, al
	call kbc_read
	cmp al, 55h
	jne .f10
	mov al, 20h
	out 64h, al
	call kbc_read
	cmp al, 45h
	jne .f10
	mov al, 0ffh
	out 60h, al
	call kbc_read
	cmp al, 0fah
	jne .f10
	call kbc_read
	cmp al, 0aah
	jne .f10
	mov al, 0edh                    ; the LEDs: Num Lock (the testbench
	out 60h, al                     ; checks them at the end)
	call kbc_read
	cmp al, 0fah
	jne .f10
	mov al, 02h
	out 60h, al
	call kbc_read
	cmp al, 0fah
	jne .f10
	jmp .t11
.f10:	fail 10

	; 0B: the refresh toggle (port 61h bit 4) moves; counter 1 at 15 us
.t11:	post 0bh
	mov al, 54h
	out 43h, al
	mov al, 18
	out 41h, al
	in al, 61h
	and al, 10h
	mov ah, al
	mov cx, 1000
.w11:	in al, 61h
	and al, 10h
	cmp al, ah
	jne .t12
	loop .w11
	fail 11

	; 0C: A20: off, FFFF:0010 is 0000:0000; on, it is not (it is on
	; after power-on and the CPU reset)
.t12:	post 0ch
	mov al, 0d1h
	out 64h, al
	mov al, 0ddh                    ; output port: A20 off, no reset
	out 60h, al
	mov ax, 0ffffh
	mov es, ax
	mov word [0], 1111h
	mov word [es:10h], 2222h
	cmp word [0], 2222h
	jne .f12
	mov al, 0d1h
	out 64h, al
	mov al, 0dfh                    ; output port: A20 on, no reset
	out 60h, al
	mov word [0], 3333h
	mov word [es:10h], 4444h
	cmp word [0], 3333h
	jne .f12
	mov al, 0d1h
	out 64h, al
	mov al, 0ddh                    ; A20 off again
	out 60h, al
	jmp .t13
.f12:	fail 12

	; 0D: back here through the CPU reset (test 07); done
.t13:	post 0dh
	post 55h
	cli
	hlt

; AL = the next byte from the 8042 (waits for it)
kbc_read:
	push cx
	mov cx, 0
.w:	in al, 64h
	test al, 1
	jnz .r
	loop .w
	pop cx
	mov al, 0ffh
	ret
.r:	in al, 60h
	pop cx
	ret

irq0:	push ax
	inc word [500h]
	mov al, 20h
	out 20h, al
	pop ax
	iret

irq8:	push ax
	inc word [502h]
	cmos_rd 0ch
	mov al, 20h
	out 0a0h, al
	out 20h, al
	pop ax
	iret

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
