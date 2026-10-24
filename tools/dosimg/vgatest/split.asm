; SPLIT: 640x480 16 colours with a split screen: the top 360 lines scroll
; back and forth (start address and pel panning, lines 768 pixels wide),
; the bottom 120 lines stay put (line compare restarts them at address 0,
; the attribute controller's pel panning compatibility bit leaves them
; unpanned). Tests: line compare (with its overflow bits), pel panning,
; the offset register, write mode 2.
	cpu 8086
	org 100h

TOP	equ 3000h                       ; the top picture's address
LINE	equ 96                          ; bytes per line (offset 48)

	mov ax, 12h
	int 10h
	mov si, crtc_s
	mov cx, 2
	call crtc_table
	; line compare 360 = 168h: 18h = 68h, overflow bit 4 = 1 (as in mode
	; 12h), 9h bit 6 = 0
	mov dx, CRTC
	mov al, 9
	out dx, al
	inc dx
	in al, dx
	and al, 0bfh
	out dx, al
	; pel panning compatibility: the lines after the split unpanned
	mov dx, STATUS
	in al, dx
	mov dx, ATTR
	mov al, 30h
	out dx, al
	mov al, 21h
	out dx, al

	mov ax, 0a000h
	mov es, ax
	mov dx, GC
	mov ax, 0205h                   ; write mode 2
	out dx, ax
	; Top: diagonal bands, a white column every 10 bytes
	mov di, TOP
	xor bx, bx                      ; line
.ty:	xor cx, cx                      ; byte
.tx:	mov al, cl
	mov ah, bl
	shr ah, 1
	shr ah, 1
	shr ah, 1
	add al, ah
	and al, 15
	push ax
	mov ax, cx
	mov dl, 10
	div dl
	or ah, ah                       ; a multiple of 10?
	pop ax
	jnz .tp
	mov al, 15
.tp:	stosb
	inc cx
	cmp cx, LINE
	jb .tx
	inc bx
	cmp bx, 360
	jb .ty
	; Bottom (address 0): bands of 16 lines, a ruler every 8 bytes
	xor di, di
	xor bx, bx
.by:	xor cx, cx
.bx:	mov al, bl
	shr al, 1
	shr al, 1
	shr al, 1
	shr al, 1
	inc al
	test cl, 7
	jnz .bp
	mov al, 15
.bp:	stosb
	inc cx
	cmp cx, LINE
	jb .bx
	inc bx
	cmp bx, 120
	jb .by
	mov dx, GC
	mov ax, 0005h
	out dx, ax

	; Scroll 0..128 pixels and back until a key
	xor bx, bx                      ; position
	mov bp, 1                       ; direction
.frame:	; The start address during display (latched at the next retrace),
	; the pel panning once the retrace has begun (Abrash's order)
	mov dx, STATUS
.disp:	in al, dx
	test al, 8
	jnz .disp
	mov ax, bx
	mov cl, 3
	shr ax, cl
	add ax, TOP
	mov cx, ax
	mov dx, CRTC
	mov al, 0ch
	mov ah, ch
	out dx, ax
	mov al, 0dh
	mov ah, cl
	out dx, ax
	call wait_vr
	mov dx, STATUS
	in al, dx
	mov dx, ATTR
	mov al, 33h                     ; pel panning (bit 5: display on)
	out dx, al
	mov al, bl
	and al, 7
	out dx, al
	add bx, bp
	cmp bx, 128
	jb .same
	neg bp
	add bx, bp
	add bx, bp
.same:	call key
	jnc .frame
	jmp quit

crtc_s	dw 3013h, 6818h                 ; offset 48 words, line compare low 68h

%include "vga.inc"
