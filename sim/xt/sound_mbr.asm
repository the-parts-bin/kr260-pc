; Sound test boot sector for the XT simulation: AdLib detection (timer 1
; flags), a 1 kHz speaker tone for about 0.3 s, then an OPL2 note, then halt.
	cpu	8086
	org	7c00h

start:	cli
	xor	ax, ax
	mov	ds, ax
	mov	ss, ax
	mov	sp, 7c00h
	sti

	; AdLib detection: reset timers, read status, start timer 1, wait,
	; read status: expect 00 then C0
	mov	ax, 0460h
	call	opl
	mov	ax, 0480h
	call	opl
	mov	dx, 388h
	in	al, dx
	mov	bl, al
	mov	ax, 02ffh
	call	opl
	mov	ax, 0421h
	call	opl
	mov	cx, 200			; > 80 us
.w:	in	al, dx
	loop	.w
	in	al, dx
	mov	bh, al
	mov	ax, 0460h
	call	opl
	mov	ax, 0480h
	call	opl
	and	bx, 0e0e0h
	cmp	bx, 0c000h
	mov	si, found
	je	.print
	mov	si, none
.print:	call	puts

	; Speaker: PIT channel 2 square wave at 1 kHz, gate + speaker on
	mov	al, 0b6h
	out	43h, al
	mov	ax, 1193
	out	42h, al
	mov	al, ah
	out	42h, al
	in	al, 61h
	or	al, 3
	out	61h, al
	mov	cx, 6			; ~0.3 s
.ticks:	push	cx
	mov	ah, 0
	int	1ah
	mov	bx, dx
.t:	int	1ah
	cmp	dx, bx
	je	.t
	pop	cx
	loop	.ticks
	in	al, 61h
	and	al, 0fch
	out	61h, al

	; OPL2: a sine note on channel 0
	mov	si, notes
.n:	lodsw
	or	ax, ax
	jz	.done
	call	opl
	jmp	.n
.done:	mov	si, played
	call	puts
.hlt:	hlt
	jmp	.hlt

; Writes AL to OPL register AH, with the delays the chip needs
opl:	push	ax
	push	cx
	push	dx
	mov	dx, 388h
	xchg	al, ah
	out	dx, al
	mov	cx, 6
.d1:	in	al, dx
	loop	.d1
	inc	dx
	mov	al, ah
	out	dx, al
	dec	dx
	mov	cx, 35
.d2:	in	al, dx
	loop	.d2
	pop	dx
	pop	cx
	pop	ax
	ret

puts:	lodsb
	or	al, al
	jz	.r
	mov	ah, 0eh
	mov	bx, 0007h
	int	10h
	jmp	puts
.r:	ret

notes:	dw	2001h, 4010h, 60f0h, 8077h, 0a098h, 2301h, 4300h, 63f0h, 8377h, 0b031h, 0
found:	db	13, 10, "AdLib found", 13, 10, 0
none:	db	13, 10, "No AdLib", 13, 10, 0
played:	db	"Tone and note played", 13, 10, 0

	times	510 - ($ - $$) db 0
	dw	0aa55h
