; Helpers for the VGA test programs (nasm, 8086, .COM): each sets its mode,
; runs until a key, and leaves in text mode 3.

SEQ     equ 3c4h
CRTC    equ 3d4h
GC      equ 3ceh
ATTR    equ 3c0h
STATUS  equ 3dah
DACW    equ 3c8h
DACD    equ 3c9h

; Waits for the start of the vertical retrace
wait_vr:
	push ax
	push dx
	mov dx, STATUS
.out:	in al, dx
	test al, 8
	jnz .out
.in:	in al, dx
	test al, 8
	jz .in
	pop dx
	pop ax
	ret

; CF set (and the key read) when a key was pressed
key:
	mov ah, 1
	int 16h
	jz .none
	mov ah, 0
	int 16h
	stc
	ret
.none:	clc
	ret

; Back to text mode, to DOS
quit:
	mov ax, 3
	int 10h
	mov ax, 4c00h
	int 21h

; CRTC registers from a table of words (index in the low byte), CX of them;
; unprotects 0-7 first
crtc_table:
	mov dx, CRTC
	mov al, 11h
	out dx, al
	inc dx
	in al, dx
	and al, 7fh
	out dx, al
	dec dx
.next:	lodsw
	out dx, ax
	loop .next
	ret

; Unchained 256 colours (mode X style) from mode 13h: chain 4 off, CRTC
; byte mode
unchain:
	mov dx, SEQ
	mov ax, 0604h
	out dx, ax
	ret

; Clears all four planes of video memory (map mask 0Fh)
clear_planes:
	mov dx, SEQ
	mov ax, 0f02h
	out dx, ax
	mov ax, 0a000h
	mov es, ax
	xor di, di
	xor ax, ax
	mov cx, 8000h
	rep stosw
	ret

; Pixel (BX = x, DX = y, AL = colour) in an unchained mode, CX bytes per
; line, at page offset SI
put_px:
	push ax
	push bx
	push cx
	push dx
	push di
	push ax
	mov ax, dx
	mul cx
	mov di, bx
	shr di, 1
	shr di, 1
	add di, ax
	add di, si
	mov cl, bl
	and cl, 3
	mov ah, 1
	shl ah, cl
	mov al, 2
	mov dx, SEQ
	out dx, ax
	pop ax
	mov [es:di], al
	pop di
	pop dx
	pop cx
	pop bx
	pop ax
	ret
