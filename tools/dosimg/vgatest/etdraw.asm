; ETDRAW: the ET4000's 640x480 256-colour mode (2Eh) on screen. Sets the
; mode through the Tseng BIOS and draws, through the segments (3CDh), a
; colour ramp (x / 4) in the top half, 16 bars of 40 pixels in the bottom
; half and a one-pixel white frame (colour 15) at the edges; then waits
; about a second for the frames and returns to text mode. Lines to port
; E9h: MODE xx, DRAWN, END.
        org 100h

        mov ax, 002Eh
        int 10h
        mov ah, 0Fh
        int 10h
        push ax
        mov dx, s_mode
        call puts
        pop ax
        xor ah, ah
        call hex
        call newline

        ; The KEY, so 3CDh may be written
        mov dx, 3BFh
        mov al, 3
        out dx, al
        mov dx, 3D8h
        mov al, 0A0h
        out dx, al

        mov ax, 0A000h
        mov es, ax
        xor di, di              ; offset in the segment
        xor bx, bx              ; the segment
        call setseg
        xor si, si              ; y
.row:   xor cx, cx              ; x
.pix:   call colour
        stosb
        or di, di
        jnz .next
        inc bx                  ; past the segment's end: the next one
        call setseg
.next:  inc cx
        cmp cx, 640
        jb .pix
        inc si
        cmp si, 480
        jb .row

        mov dx, s_drawn
        call puts
        call newline

        ; About a second (18 ticks)
        xor ah, ah
        int 1Ah
        mov bx, dx
.wait:  xor ah, ah
        int 1Ah
        sub dx, bx
        cmp dx, 18
        jb .wait

        xor al, al
        mov dx, 3CDh
        out dx, al
        mov ax, 0003h
        int 10h
        mov dx, s_end
        call puts
        call newline
        int 20h

; Read and write segment BX
setseg: push ax
        push dx
        mov al, bl
        mov ah, bl
        shl ah, 4
        or al, ah
        mov dx, 3CDh
        out dx, al
        pop dx
        pop ax
        ret

; AL: the colour at x = CX, y = SI
colour: cmp cx, 0
        je .white
        cmp cx, 639
        je .white
        cmp si, 0
        je .white
        cmp si, 479
        je .white
        cmp si, 240
        jae .bars
        mov ax, cx
        shr ax, 2
        ret
.bars:  push dx
        mov ax, cx
        xor dx, dx
        push cx
        mov cx, 40
        div cx
        pop cx
        pop dx
        ret
.white: mov al, 15
        ret

putc:   out 0E9h, al
        ret

puts:   push si
        mov si, dx
.n:     lodsb
        or al, al
        jz .e
        call putc
        jmp .n
.e:     pop si
        ret

newline: mov al, 13
        call putc
        mov al, 10
        jmp putc

hex:    push cx
        mov cx, 4
.d:     rol ax, 1
        rol ax, 1
        rol ax, 1
        rol ax, 1
        push ax
        and al, 0Fh
        add al, '0'
        cmp al, '9'
        jbe .o
        add al, 7
.o:     call putc
        pop ax
        loop .d
        mov al, ' '
        call putc
        pop cx
        ret

s_mode  db 'MODE ', 0
s_drawn db 'DRAWN', 0
s_end   db 'END', 0
