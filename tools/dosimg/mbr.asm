; Master boot record for the disk images made by mkdosimg.py: moves itself
; to 0000:0600, loads the boot sector of the active partition (CHS from the
; partition table, INT 13h AH=02h) to 0000:7C00 and jumps there with DL =
; boot drive and DS:SI pointing at the partition entry, as DOS boot sectors
; expect. 8086 code.
	cpu	8086
	org	0600h

start:	cli
	xor	ax, ax
	mov	ss, ax
	mov	sp, 7c00h
	mov	ds, ax
	mov	es, ax
	sti
	cld
	mov	si, 7c00h		; relocate to 0000:0600
	mov	di, 0600h
	mov	cx, 256
	rep	movsw
	jmp	0:reloc

reloc:	mov	si, ptable
	mov	cx, 4
.find:	test	byte [si], 80h		; active?
	jnz	.found
	add	si, 16
	loop	.find
	mov	si, no_active
	jmp	fail

.found:	mov	di, 5			; tries
.read:	mov	dh, [si + 1]		; head
	mov	cx, [si + 2]		; cylinder/sector
	mov	bx, 7c00h
	mov	ax, 0201h		; read one sector
	push	di
	int	13h
	pop	di
	jnc	.loaded
	xor	ax, ax			; reset and retry
	int	13h
	dec	di
	jnz	.read
	mov	si, read_err
	jmp	fail

.loaded:
	cmp	word [7dfeh], 0aa55h
	jne	.no_os
	mov	bp, si			; (some loaders take the entry in BP)
	jmp	0:7c00h
.no_os:	mov	si, no_os

fail:	lodsb
	or	al, al
	jz	.hang
	mov	ah, 0eh
	mov	bx, 0007h
	int	10h
	jmp	fail
.hang:	hlt
	jmp	.hang

no_active:	db	"No active partition", 0
read_err:	db	"Read error", 0
no_os:		db	"No operating system", 0

	times	446 - ($ - $$) db 0
ptable:	times	64 db 0			; filled in by mkdosimg.py
	dw	0aa55h
