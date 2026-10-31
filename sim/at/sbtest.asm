; The Sound Blaster 16 as DOOM's sound library (DMX) drives it, on the AT
; machine built with SB16 (make at-sb): a 64K BIOS image for F0000. Port
; 80h shows the step (01-06), 55h when all passed, E<n> when step n failed;
; then HLT. The sequence is DMX's under QEMU: the DSP reset, a word read of
; the mixer ports, the version, the interrupt test (F2h, IRQ 5), the 8237's
; channel 1 in demand mode with auto-init, 8-bit stereo auto-init output
; (41h, C6h) at 11025 Hz, and each interrupt taken through the mixer's
; interrupt status (82h), the DSP's acknowledge (22Eh) and the channel's
; count read back. Then the SB Pro's high speed stereo output as Juice
; drives it (06), its position only from the 8237's count.
;
;   nasm -f bin -o sbtest.bin sbtest.asm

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

%macro dsp_wr 1
	mov al, %1
	call dsp_write
%endmacro

IRQS	equ 500h                        ; interrupts taken
MIX82	equ 502h                        ; the last one's mixer 82h
IRQ8S	equ 504h                        ; those with bit 0 (8-bit) set
COUNT	equ 506h                        ; the last count read
MOVES	equ 508h                        ; the count read differing from before

start:
	cli
	xor ax, ax
	mov ss, ax
	mov sp, 7000h
	mov ds, ax
	post 01h

	; The 8259s (vectors 08h and 70h), only IRQ5 open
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
	mov al, 0dfh
	out 21h, al
	mov al, 0ffh
	out 0a1h, al
	mov word [0dh * 4], irq5
	mov word [0dh * 4 + 2], cs
	mov word [IRQS], 0
	mov word [IRQ8S], 0
	mov word [MOVES], 0
	mov word [COUNT], 0ffffh

	; 01: the DSP's reset, AAh
	call dsp_reset
	cmp al, 0aah
	jne .f1
	mov dx, 224h                    ; (DMX reads a word here)
	in ax, dx
	jmp .t2
.f1:	fail 1

	; 02: the version, 4.05
.t2:	post 02h
	dsp_wr 0e1h
	call dsp_read
	cmp al, 4
	jne .f2
	call dsp_read
	cmp al, 5
	jne .f2
	jmp .t3
.f2:	fail 2

	; 03: F2h raises IRQ 5
.t3:	post 03h
	sti
	dsp_wr 0f2h
	mov cx, 0
.w3:	cmp word [IRQS], 1
	jae .t4
	loop .w3
.f3:	fail 3

	; 04: auto-init output: channel 1 (demand, auto-init, read) on 1000h,
	; 4K; 11025 Hz, 8-bit stereo unsigned, 256 samples a block
.t4:	post 04h
	mov word [IRQS], 0
	mov word [IRQ8S], 0
	mov al, 05h
	out 0ah, al
	mov al, 0
	out 83h, al
	out 0ch, al
	out 02h, al
	mov al, 10h
	out 02h, al
	mov al, 0ffh
	out 03h, al
	mov al, 0fh
	out 03h, al
	mov al, 19h
	out 0bh, al
	mov al, 01h
	out 0ah, al
	dsp_wr 41h
	dsp_wr 2bh
	dsp_wr 11h
	dsp_wr 0c6h
	dsp_wr 20h
	dsp_wr 0ffh
	dsp_wr 00h
	; 6 blocks (12 ms each)
	mov bx, 40
.w4o:	mov cx, 0
.w4:	cmp word [IRQS], 6
	jae .t5
	loop .w4
	dec bx
	jnz .w4o
	fail 4

	; 05: each interrupt an 8-bit one, the count moving
.t5:	post 05h
	cli
	cmp word [IRQ8S], 6
	jb .f5
	cmp word [MOVES], 5
	jb .f5
	jmp .t6
.f5:	fail 5

	; 06: the SB Pro's way, as Juice drives it: stereo (mixer 0Eh), high
	; speed auto-init (48h, 90h; time constant EAh, 45 kHz) on channel 1
	; in single mode, no interrupts: the count polled in byte pairs (the
	; flip-flop cleared once). It must come down and wrap (auto-init)
.t6:	post 06h
	call dsp_reset
	cmp al, 0aah
	jne .f6
	mov dx, 224h
	mov al, 0eh
	out dx, al
	inc dx
	mov al, 0
	out dx, al
	dsp_wr 40h
	dsp_wr 0eah
	mov dx, 224h
	mov al, 0eh
	out dx, al
	inc dx
	mov al, 2
	out dx, al
	dsp_wr 0d1h
	mov al, 05h
	out 0ah, al
	out 0ch, al
	mov al, 0
	out 83h, al
	mov al, 59h
	out 0bh, al
	mov al, 0
	out 02h, al
	mov al, 20h
	out 02h, al
	mov al, 0ffh                    ; 1K
	out 03h, al
	mov al, 03h
	out 03h, al
	mov al, 01h
	out 0ah, al
	dsp_wr 48h
	dsp_wr 0ffh
	dsp_wr 03h
	dsp_wr 90h
	; Poll: the count read as Juice does; 3 wraps (a count above the last)
	mov word [IRQS], 0              ; (the wraps)
	mov word [MOVES], 0
	mov word [COUNT], 03ffh
	mov bx, 40
.w6o:	mov cx, 0
.w6:	in al, 03h
	mov ah, al
	in al, 03h
	xchg al, ah
	cmp ax, 03ffh
	ja .f6                          ; (out of range: the bytes swapped)
	cmp ax, [COUNT]
	je .n6
	jb .d6
	inc word [IRQS]
	cmp word [IRQS], 3
	jae .p6
.d6:	inc word [MOVES]
	mov [COUNT], ax
.n6:	loop .w6
	dec bx
	jnz .w6o
.f6:	fail 6
.p6:	post 55h
	cli
	hlt

dsp_reset:
	mov dx, 226h
	mov al, 1
	out dx, al
	mov cx, 100
.w:	loop .w
	mov al, 0
	out dx, al
	; (falls into dsp_read)
dsp_read:
	push cx
	mov dx, 22eh
	mov cx, 0
.w:	in al, dx
	test al, 80h
	jnz .r
	loop .w
	pop cx
	mov al, 0ffh
	ret
.r:	mov dx, 22ah
	in al, dx
	pop cx
	ret

dsp_write:
	push cx
	mov ah, al
	mov dx, 22ch
	mov cx, 0
.w:	in al, dx
	test al, 80h
	jz .r
	loop .w
.r:	mov al, ah
	out dx, al
	pop cx
	ret

irq5:	push ax
	push dx
	mov dx, 224h
	mov al, 82h
	out dx, al
	inc dx
	in al, dx
	mov [MIX82], al
	test al, 1
	jz .n8
	inc word [IRQ8S]
.n8:	mov dx, 22eh
	in al, dx
	out 0ch, al
	in al, 03h
	mov ah, al
	in al, 03h
	xchg al, ah
	cmp ax, [COUNT]
	je .same
	inc word [MOVES]
.same:	mov [COUNT], ax
	inc word [IRQS]
	mov al, 20h
	out 20h, al
	pop dx
	pop ax
	iret

	times 0fff0h - ($ - $$) db 0ffh
	jmp 0f000h:start                ; the reset vector
	times 10000h - ($ - $$) db 0ffh
