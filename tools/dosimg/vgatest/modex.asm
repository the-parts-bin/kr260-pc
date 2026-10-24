; MODEX: 320x240 unchained 256 colours (Abrash's mode X) with two pages:
; colour bars and a diagonal on page 0, a checkerboard on page 1, a block of
; page 0 copied through the latches (write mode 1); the pages flip every
; second. Tests: chain 4 off, the 480-line timing with scan doubling,
; byte mode, start address, latch copies.
	cpu 8086
	org 100h

	mov ax, 13h
	int 10h
	call unchain
	; 60 Hz, 480 lines (the 25 MHz clock, negative syncs)
	mov dx, SEQ
	mov ax, 0100h
	out dx, ax
	mov dx, 3c2h
	mov al, 0e3h
	out dx, al
	mov dx, SEQ
	mov ax, 0300h
	out dx, ax
	mov si, crtc_x
	mov cx, 10
	call crtc_table
	call clear_planes

	; Page 0: bars of 256 colours (a row of 64 per band), a diagonal
	xor si, si
	mov cx, 80
	xor dx, dx
.p0y:	xor bx, bx
.p0x:	mov al, bl
	add al, dl
	cmp dx, 120
	jb .bar
	mov al, bl
	shr al, 1
	add al, 64
.bar:	cmp bx, dx
	jne .put
	mov al, 15
.put:	call put_px
	inc bx
	cmp bx, 320
	jb .p0x
	inc dx
	cmp dx, 240
	jb .p0y

	; Page 1 (offset 19200): a checkerboard of 16-pixel squares
	mov si, 19200
	xor dx, dx
.p1y:	xor bx, bx
.p1x:	mov al, bl
	xor al, dl
	and al, 16
	jz .dark
	mov al, 40
	jmp .p1
.dark:	mov al, 1
.p1:	call put_px
	inc bx
	cmp bx, 320
	jb .p1x
	inc dx
	cmp dx, 240
	jb .p1y

	; Latch copy: 16 bytes (64 pixels) x 64 lines from page 0 (0,0) to
	; page 0 (240,160), all planes at once
	mov dx, SEQ
	mov ax, 0f02h
	out dx, ax
	mov dx, GC
	mov ax, 4105h                   ; write mode 1 (and 256-colour shift)
	out dx, ax
	push ds
	mov ax, 0a000h
	mov ds, ax
	xor si, si
	mov di, 160 * 80 + 60
	mov bx, 64
.cl:	mov cx, 16
	push si
	push di
	rep movsb
	pop di
	pop si
	add si, 80
	add di, 80
	dec bx
	jnz .cl
	pop ds
	mov dx, GC
	mov ax, 4005h                   ; write mode 0
	out dx, ax

	; Flip every 60 frames until a key
	xor bx, bx
.flip:	mov cx, 60
.frame:	call wait_vr
	call key
	jc .done
	loop .frame
	xor bx, 19200
	mov dx, CRTC
	mov al, 0ch
	mov ah, bh
	out dx, ax
	mov al, 0dh
	mov ah, bl
	out dx, ax
	jmp .flip
.done:	jmp quit

crtc_x	dw 0d06h, 3e07h, 4109h, 0ea10h, 0ac11h, 0df12h, 0014h, 0e715h, 0616h, 0e317h

%include "vga.inc"
