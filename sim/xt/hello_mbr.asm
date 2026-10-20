; Test boot sector for the XT simulation: prints a line through the BIOS
; and halts. Built into a small disk image by sim/Makefile.
	cpu	8086
	org	7c00h

start:	cli
	xor	ax, ax
	mov	ds, ax
	mov	ss, ax
	mov	sp, 7c00h
	sti
	mov	si, msg
.next:	lodsb
	or	al, al
	jz	.done
	mov	ah, 0eh
	mov	bx, 0007h
	int	10h
	jmp	.next
.done:	hlt
	jmp	.done

msg:	db	13, 10, "Booted from the XT-IDE disk (KR260 PC)", 13, 10, 0

	times	510 - ($ - $$) db 0
	dw	0aa55h
