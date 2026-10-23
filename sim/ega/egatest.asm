; EGA test option ROM for the XT machine (sim/ega, docs/M3.md step 3), at
; C0000 where the BIOS looks for a video ROM (switches: EGA). It sets mode
; 10h (640x350, 16 colours) from register tables, draws sixteen colour bands
; with write mode 2, copies them down the screen with write mode 1 (MOVSB:
; each read loads the latches, each write stores them), and checks a colour
; compare (read mode 1). Port 80h: 0E1h at the start, then 0F0h if the
; compares gave FFh and 00h as they should, else 0EEh. Then it halts with
; the picture on the screen.
;
;   nasm -f bin -o egatest.bin egatest.asm; mkoptrom.py egatest.bin egatest.rom

	bits 16
	cpu 8086
	org 0

	db 0x55, 0xaa, 4		; 2K
	jmp init

misc_v	db 0xa7
seq_t	db 0x03, 0x01, 0x0f, 0x00, 0x06
crtc_t	db 0x5b, 0x4f, 0x53, 0x37, 0x52, 0x00, 0x6c, 0x1f, 0x00, 0x00, 0x00, 0x0f, 0x00
	db 0x00, 0x00, 0x00, 0x5e, 0x2b, 0x5d, 0x28, 0x0f, 0x5f, 0x0a, 0xe3, 0xff
gc_t	db 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x05, 0x0f, 0xff
ac_t	db 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x14, 0x07, 0x38, 0x39, 0x3a, 0x3b
	db 0x3c, 0x3d, 0x3e, 0x3f, 0x01, 0x00, 0x0f, 0x00

; Writes CX registers from CS:SI to the index/data pair at DX
out_regs:
	xor bl, bl
.next:	mov al, bl
	out dx, al
	inc dx
	cs lodsb
	out dx, al
	dec dx
	inc bl
	loop .next
	ret

gc_set:					; graphics controller register AH = AL
	push dx
	mov dx, 0x3ce
	xchg al, ah
	out dx, al
	inc dx
	xchg al, ah
	out dx, al
	pop dx
	ret

init:
	mov al, 0xe1
	out 0x80, al
	mov dx, 0x3c2
	mov al, [cs:misc_v]
	out dx, al
	mov dx, 0x3c4
	mov si, seq_t
	mov cx, 5
	call out_regs
	mov dx, 0x3d4
	mov si, crtc_t
	mov cx, 25
	call out_regs
	mov dx, 0x3ce
	mov si, gc_t
	mov cx, 9
	call out_regs
	mov dx, 0x3da			; the attribute flip-flop to address
	in al, dx
	mov dx, 0x3c0
	mov si, ac_t
	mov cx, 20
	xor bl, bl
.ac:	mov al, bl
	out dx, al
	cs lodsb
	out dx, al
	inc bl
	loop .ac
	mov al, 0x20			; the palette to the display
	out dx, al

	; Sixteen bands, five bytes (40 dots) each, 100 lines: write mode 2
	mov ax, 0xa000
	mov es, ax
	mov ax, 0x0502
	call gc_set
	xor di, di
	mov dx, 100
.row:	xor al, al
	mov cx, 16
.band:	stosb
	stosb
	stosb
	stosb
	stosb
	inc al
	loop .band
	dec dx
	jnz .row

	; Copy them to lines 100-199 and 200-299 through the latches
	mov ax, 0x0501
	call gc_set
	push ds
	mov ax, 0xa000
	mov ds, ax
	xor si, si
	mov di, 100 * 80
	mov cx, 200 * 80
	rep movsb
	pop ds

	; Colour compare against 12: band 12 matches (FFh), band 1 does not
	mov ax, 0x0508			; read mode 1, write mode 0
	call gc_set
	mov ax, 0x020c
	call gc_set
	mov ax, 0x070f
	call gc_set
	mov bl, [es:60]
	mov bh, [es:5]
	mov ax, 0x0500
	call gc_set
	mov al, 0xf0
	cmp bx, 0x00ff
	je .ok
	mov al, 0xee
.ok:	out 0x80, al

	cli
.halt:	hlt
	jmp .halt
