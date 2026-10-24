; TWEAK: 360x480 unchained 256 colours (Abrash's mode, the 28 MHz clock):
; 256 colour bars and a border box. Tests: the 28.322 MHz dot clock, 480
; lines without scan doubling, a 90-byte line offset.
	cpu 8086
	org 100h

	mov ax, 13h
	int 10h
	call unchain
	mov dx, SEQ
	mov ax, 0100h
	out dx, ax
	mov dx, 3c2h
	mov al, 0e7h                    ; 28 MHz, negative syncs
	out dx, al
	mov dx, SEQ
	mov ax, 0300h
	out dx, ax
	mov si, crtc_t
	mov cx, 17
	call crtc_table
	call clear_planes

	xor si, si
	mov cx, 90
	xor dx, dx
.y:	xor bx, bx
.x:	mov ax, bx
	cmp dx, 240
	jae .lo
	shr ax, 1                       ; top: 180 bands of colours 0-179
	jmp .c
.lo:	mov ax, dx                      ; bottom: a colour per line
	sub ax, 240
.c:	cmp bx, 0
	je .w
	cmp bx, 359
	je .w
	cmp dx, 0
	je .w
	cmp dx, 479
	jne .p
.w:	mov al, 15
.p:	call put_px
	inc bx
	cmp bx, 360
	jb .x
	inc dx
	cmp dx, 480
	jb .y

.wait:	call key
	jnc .wait
	jmp quit

crtc_t	dw 6b00h, 5901h, 5a02h, 8e03h, 5e04h, 8a05h, 0d06h, 3e07h, 4009h
	dw 0ea10h, 0ac11h, 0df12h, 2d13h, 0014h, 0e715h, 0616h, 0e317h

%include "vga.inc"
