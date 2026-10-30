; ETHICOL: High Color through the Tseng BIOS and the Sierra DAC. Sets
; 640x480 with 32K colours (INT 10h AX=10F0h, BL=2Eh), then draws three
; bands of ramps across the screen: red (rows 0-159), green (160-319), blue
; (320-479), each 32 steps of 20 pixels, and a white frame. 2 bytes a pixel,
; the low byte first (5:5:5: bits 14-10 red, 9-5 green, 4-0 blue), the
; 600 KB through the 64K write segments (3CDh). Lines to port E9h:
;   SET ax              AX after the mode set (0010h: done)
;   END
; then stays, for the picture.
        org 100h

        mov ax, 10F0h
        mov bl, 2Eh
        int 10h
        push ax
        mov dx, s_set
        call puts
        pop ax
        call hex
        call newline

        ; The KEY, for 3CDh
        mov dx, 3BFh
        mov al, 3
        out dx, al
        mov dx, 3D8h
        mov al, 0A0h
        out dx, al

        mov ax, 0A000h
        mov es, ax
        xor bp, bp                      ; the row
.row:   ; The row's address: bp * 1280 (in DX:AX)
        mov ax, 1280
        mul bp
        mov di, ax                      ; offset in the segment
        mov bl, dl                      ; the segment
        call setseg
        xor si, si                      ; the column
.px:    ; The colour: a step every 20 pixels, the band by the row
        mov ax, si
        mov cl, 20
        div cl                          ; AL the step, 0-31
        xor ah, ah
        cmp bp, 160
        jb .red
        cmp bp, 320
        jb .green
        jmp .put                        ; blue: bits 4-0
.red:   mov cl, 10
        shl ax, cl
        jmp .put
.green: mov cl, 5
        shl ax, cl
.put:   ; The frame: white
        cmp bp, 0
        je .white
        cmp bp, 479
        je .white
        cmp si, 0
        je .white
        cmp si, 639
        jne .store
.white: mov ax, 7FFFh
.store: stosw
        or di, di
        jnz .next
        inc bl                          ; into the next 64K
        call setseg
.next:  inc si
        cmp si, 640
        jb .px
        inc bp
        cmp bp, 480
        jb .row

        mov dx, s_end
        call puts
        call newline
.stay:  jmp .stay

; The write segment BL (3CDh bits 0-3; the read one alike)
setseg: push ax
        push dx
        mov al, bl
        and al, 0Fh
        mov ah, al
        shl ah, 4
        or al, ah
        mov dx, 3CDh
        out dx, al
        pop dx
        pop ax
        ret

; A byte to port E9h, then a pause (pc-run reads the port's FIFO about once
; a millisecond)
putc:   out 0E9h, al
        push cx
        mov cx, 4000
.w:     loop .w
        pop cx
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

s_set   db 'SET ', 0
s_end   db 'END', 0
