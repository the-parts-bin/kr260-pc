; CGA composite test boot sector for the XT simulation (--composite):
; 640x200 with the colour burst on (mode register 1Ah, white foreground),
; rows 0-99: 16 bands, band n filled with the 4-dot pattern n (the 16
; artifact colours); rows 100-199: 320x200-style 2-bit pixel pairs
; 0..3 repeated as bytes (more artifact colours). Then halt.
	cpu	8086
	org	7c00h

start:	cli
	xor	ax, ax
	mov	ss, ax
	mov	sp, 7c00h
	sti
	mov	ax, 0006h		; BIOS 640x200 (burst off), then turn it on
	int	10h
	mov	dx, 3d8h
	mov	al, 1ah
	out	dx, al
	inc	dx
	mov	al, 0fh
	out	dx, al

	mov	ax, 0b800h
	mov	es, ax
	xor	bp, bp			; row
.row:	mov	ax, bp
	shr	ax, 1			; line within the bank
	mov	cx, 80
	mul	cx
	mov	di, ax
	test	bp, 1
	jz	.even
	add	di, 2000h
.even:	cmp	bp, 100
	jae	.lower
	; 16 bands of 5 bytes: band n = pattern n in both nibbles
	xor	bx, bx
.band:	mov	al, bl
	mov	ah, bl
	mov	cl, 4
	shl	ah, cl
	or	al, ah
	mov	cx, 5
	rep	stosb
	inc	bx
	cmp	bx, 16
	jb	.band
	jmp	.next
.lower:	; 16 bands of 5 bytes: byte n * 11h... as 2-bit pairs pattern
	xor	bx, bx
.band2:	mov	al, bl
	mov	ah, 55h
	mul	ah
	xor	al, bl
	mov	cx, 5
	rep	stosb
	inc	bx
	cmp	bx, 16
	jb	.band2
.next:	inc	bp
	cmp	bp, 200
	jb	.row
	cli
	hlt

	times	510 - ($ - $$) db 0
	dw	0aa55h
