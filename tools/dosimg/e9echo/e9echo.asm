; E9ECHO TEXT: writes TEXT and a line end to port E9h, where the testbench
; (sim) and pc-run --debug (the board, pc-test) pick it up; for batch files
        org 100h

        mov si, 81h
        mov cl, [80h]
        xor ch, ch
.skip:  jcxz .eol                       ; the blank after the command name
        cmp byte [si], ' '
        jne .text
        inc si
        dec cx
        jmp .skip
.text:  lodsb
        out 0E9h, al
        loop .text
.eol:   mov al, 13
        out 0E9h, al
        mov al, 10
        out 0E9h, al
        int 20h
