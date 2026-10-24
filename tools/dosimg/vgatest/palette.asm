; PALETTE: mode 13h, 256 colours in bands over the top 150 rows, colour 0
; below. Each frame the DAC's entries 1-255 rotate (colour cycling), and
; colour 0 changes every few scan lines over the bottom part as the beam
; goes down (raster bars). Tests: the DAC's write sequencing, 256-colour
; output, the status register's display enable and retrace bits.
	cpu 8086
	org 100h

	mov ax, 13h
	int 10h
	; The picture: colour x*4/5 + 1 (1-255) in the top 150 rows
	mov ax, 0a000h
	mov es, ax
	xor di, di
	xor dx, dx
.y:	xor bx, bx
.x:	mov ax, bx
	shl ax, 1
	shl ax, 1
	mov cl, 5
	div cl
	inc al
	cmp dx, 150
	jb .p
	xor al, al
.p:	stosb
	inc bx
	cmp bx, 320
	jb .x
	inc dx
	cmp dx, 200
	jb .y
	; The palette table: a smooth ramp of hues
	mov di, pal
	push ds
	pop es
	xor bx, bx
.t:	mov al, bl
	and al, 63
	stosb                           ; red
	mov al, bl
	shl al, 1
	and al, 63
	stosb                           ; green
	mov al, 63
	sub al, bl
	and al, 63
	stosb                           ; blue
	inc bx
	cmp bx, 256
	jb .t

	xor bp, bp                      ; rotation
.frame:	call wait_vr
	; Entries 1-255 from the table, rotated
	mov dx, DACW
	mov al, 1
	out dx, al
	inc dx
	mov bx, bp
	mov cx, 255
.e:	inc bx
	and bx, 255
	mov si, bx
	add si, bx
	add si, bx
	add si, pal
	lodsb
	out dx, al
	lodsb
	out dx, al
	lodsb
	out dx, al
	loop .e
	inc bp
	; Raster bars: from line 300 (row 150), colour 0 per line pair
	mov dx, STATUS
	mov cx, 300
.skip:	in al, dx                       ; a line: display enable off, then on
	test al, 1
	jz .skip
.skip2:	in al, dx
	test al, 1
	jnz .skip2
	loop .skip
	mov bx, bp
	mov cx, 50
.bar:	mov dx, DACW
	xor al, al
	out dx, al
	inc dx
	mov al, bl
	and al, 63
	out dx, al
	xor al, al
	out dx, al
	mov al, 63
	sub al, bl
	and al, 63
	out dx, al
	add bl, 3
	mov dx, STATUS
.w1:	in al, dx
	test al, 1
	jz .w1
.w2:	in al, dx
	test al, 1
	jnz .w2
.w3:	in al, dx
	test al, 1
	jz .w3
.w4:	in al, dx
	test al, 1
	jnz .w4
	loop .bar
	mov dx, DACW                    ; colour 0 black again
	xor al, al
	out dx, al
	inc dx
	out dx, al
	out dx, al
	out dx, al
	call key
	jnc .frame
	jmp quit

%include "vga.inc"

pal	equ $
