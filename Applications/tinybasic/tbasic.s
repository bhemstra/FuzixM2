; TBASIC — Palo Alto Tiny BASIC for Fuzix (Z80)
;
; Copyright (c) 2026 bhemstra. MIT licence, see LICENCE.
;
; The language, the error messages and the structure of the interpreter
; follow Li-Chen Wang's Palo Alto Tiny BASIC (Dr. Dobb's Journal, May
; 1976; "@COPYLEFT ALL WRONGS RESERVED"). This file is the same program
; as NBASIC/CMD, the version for MyDOS/80: the same code, labels, tables
; and messages. Only the interface differs: NBASIC asks MyDOS/80 for every
; service with LD A,service / CALL svc, and here svc (at the end of the
; code, "The Fuzix interface") does the same with Fuzix system calls.
;
; Added to the 1976 language: SAVE, LOAD, BYE, END, POKE, PEEK, USR,
; THEN after IF (optional), <> next to #, and BREAK/pause during RUN and
; LIST. A path on the command line is loaded and run.
;
; On a terminal the keyboard is read a key at a time without echo
; (termios: no ICANON, ECHO or ISIG), as NBASIC edits its own lines;
; BREAK (Ctrl-C) is a key. Without a terminal (input from a pipe) lines
; are read as they come and the end of the input ends the program.
;
; Relocation: the program carries its own Fuzix header and relocates
; itself at the start, as crt0 does (ldz80 -R writes the relocations,
; relocz80 adds them); then it runs from main as NBASIC does.

; characters and sizes
CR              .equ 0DH
LF              .equ 0AH
BS              .equ 08H             ; PUTC: back one cell and blank it
TAB             .equ 09H

BUFLEN          .equ 72              ; characters in an input line
STKSIZE         .equ 1024            ; stack for expressions, FOR and GOSUB
STKMRG          .equ 80              ; SORRY when the stack comes this close

; the MyDOS/80 services NBASIC uses, as svc numbers here
NA_INFO         .equ 0
NA_EXIT         .equ 1
NA_MEMTOP       .equ 2
NA_PUTC         .equ 3
NA_GETPOS       .equ 4
NA_CURSOR       .equ 5
NA_KEY          .equ 6
NA_KEYPOLL      .equ 7
NA_ARGS         .equ 8
NA_FOPEN        .equ 9
NA_FREAD        .equ 10
NA_WRITE        .equ 11
NA_FCLOSE       .equ 12
NA_DISCARD      .equ 13
NA_CU_INSERT    .equ 0              ; CURSOR: no cursor shapes here

; the keys KEY and KEYPOLL give
NK_ENTER        .equ 0DH
NK_BREAK        .equ 03H
NK_LEFT         .equ 08H

; SAVE: open for writing (on Fuzix: O_WRONLY, O_CREAT, O_TRUNC, 0644)
NB_SAVE         .equ 1

; the file errors, as Fuzix errno values
NA_E_NOTREADY   .equ 6              ; ENXIO
NA_E_NOTFOUND   .equ 2              ; ENOENT
NA_E_NOTFILE    .equ 21             ; EISDIR
NA_E_NOTDIR     .equ 20             ; ENOTDIR
NA_E_BADPATH    .equ 37             ; ENAMETOOLONG
NA_E_IO         .equ 5              ; EIO
NA_E_TOOBIG     .equ 27             ; EFBIG
NA_E_FULL       .equ 28             ; ENOSPC
NA_E_NOPERM     .equ 13             ; EACCES
NA_E_RDONLY     .equ 30             ; EROFS

        .code

        .export __text

; =====================================================================
; The Fuzix header, then the start: relocate, set up the interface,
; and run main
; =====================================================================
__text:
        .word 80A8H                 ; Fuzix executable
        .byte 1                     ; 8080 family
        .byte 2                     ; Z80
        .byte 0                     ; relocatable
        .byte 0
        .word __data                ; code size
        .word __data_size
        .word __bss_size
        .byte 18                    ; entry point
        .byte 0
        .byte 0
        .byte 0
        .word fz_sig                ; signal handler

; Entry: DE is the (page aligned) load address. The relocation list
; sits at the start of the BSS: each byte is a distance to the next
; high byte to adjust, 255 skips 254 bytes, 0 ends it.
start:  ld c,d
        ld hl,0
        add hl,de
        ld ix,__bss
        add ix,de
rel1:   ld a,(ix+0)
        ld (ix+0),0
        inc ix
        or a
        jr z,rel3
        inc a
        jr z,rel2
        dec a
        ld e,a
        ld d,0
        add hl,de
        ld a,(hl)
        add a,c
        ld (hl),a
        jr rel1
rel2:   ld de,254
        add hl,de
        jr rel1
rel3:   ld (fz_sp),sp               ; argc, argv[] above it
        call fz_init
        jp main


; =====================================================================
; Start
; =====================================================================
main:   ld a,NA_INFO
        call svc
        ret c                       ; not MyDOS/80: do nothing
        ld hl,vbegin                ; clear all variables
        ld de,vbegin+1
        ld bc,vend-vbegin-1
        ld (hl),0
        ldir
        ld e,NA_CU_INSERT           ; KEY shows an underscore cursor
        ld a,NA_CURSOR
        call svc
        ld a,NA_MEMTOP
        call svc                    ; HL = last usable byte
        inc hl
        ld sp,hl                    ; our own stack at the very top
        ld (v_stktop),hl
        ld de,-STKSIZE
        add hl,de
        ld (v_stklmt),hl
        dec hl
        dec hl                      ; 2 bytes for @(0)
        ld (v_txtlim),hl
        ld a,r
        ld l,a
        ld h,0A5H
        ld (v_seed),hl
        ld hl,TXTBGN
        ld (v_txtunf),hl
        ld hl,t_ban
        call prmsg
        call f_size
        ld c,0
        call prtnum
        ld hl,t_free
        call prmsg
        ld hl,LBUF+1                ; a path on the command line?
        ld bc,BUFLEN
        ld a,NA_ARGS                ; (only fails on a bad buffer)
        call svc
        ld hl,LBUF+1                ; 00h -> CR
        ld b,BUFLEN
mn1:    ld a,(hl)
        or a
        jr z,mn2
        inc hl
        djnz mn1
mn2:    ld (hl),CR
        ld de,LBUF+1
        call skipbl
        cp CR
        jp z,rstart
        call doload                 ; LOAD it, then RUN it
        jp runall

; =====================================================================
; The main loop
; =====================================================================
rstart: ld sp,(v_stktop)
        call fabort                 ; a file left open by an error
        xor a
        ld (v_inpflg),a
        ld hl,0
        ld (v_currnt),hl
        ld (v_lopvar),hl
        ld (v_stkgos),hl
        call ncrlf
        ld hl,t_ok
        call prmsg
        call crlf
st3:    ld hl,LBUF
        ld a,'>'
        call getln                  ; DE = the text, CR at the end
        jr c,st3                    ; BREAK: a fresh line
        call skipbl
        cp CR
        jr z,st3                    ; empty line
        push de
        call tstnum                 ; a line number?
        ld a,b
        or a
        jr nz,st4
        pop de
        jp direct                   ; no: execute it now
st4:    pop af
        ld a,h
        or l
        jp z,qhow                   ; line 0
        call skipbl
        call insln                  ; insert, replace or delete
        jr st3

direct: ld hl,tab1                  ; direct commands and statements
        jp exec

; =====================================================================
; Keyword tables: the keyword, its last character with bit 7 set, then
; the address.  A 00h entry gives the default address.  A '.' in the
; text ends a keyword early (P. = PRINT), as in 1976.
; =====================================================================
tab1:   .ascii "LIS"
        .byte 'T'+80H
        .word c_list
        .ascii "NE"
        .byte 'W'+80H
        .word c_new
        .ascii "RU"
        .byte 'N'+80H
        .word c_run
        .ascii "SAV"
        .byte 'E'+80H
        .word c_save
        .ascii "LOA"
        .byte 'D'+80H
        .word c_load
        .ascii "BY"
        .byte 'E'+80H
        .word c_bye
tab2:   .ascii "NEX"
        .byte 'T'+80H
        .word s_next
        .ascii "LE"
        .byte 'T'+80H
        .word s_let
        .byte 'I', 'F'+80H
        .word s_if
        .ascii "GOT"
        .byte 'O'+80H
        .word s_goto
        .ascii "GOSU"
        .byte 'B'+80H
        .word s_gosub
        .ascii "RETUR"
        .byte 'N'+80H
        .word s_return
        .ascii "RE"
        .byte 'M'+80H
        .word s_rem
        .ascii "FO"
        .byte 'R'+80H
        .word s_for
        .ascii "INPU"
        .byte 'T'+80H
        .word s_input
        .ascii "PRIN"
        .byte 'T'+80H
        .word s_print
        .ascii "STO"
        .byte 'P'+80H
        .word rstart
        .ascii "EN"
        .byte 'D'+80H
        .word rstart
        .ascii "POK"
        .byte 'E'+80H
        .word s_poke
        .byte 0
        .word s_deflt
tab3:   .ascii "RN"
        .byte 'D'+80H
        .word f_rnd
        .ascii "AB"
        .byte 'S'+80H
        .word f_abs
        .ascii "SIZ"
        .byte 'E'+80H
        .word f_size
        .ascii "PEE"
        .byte 'K'+80H
        .word f_peek
        .ascii "US"
        .byte 'R'+80H
        .word f_usr
        .byte 0
        .word xp40
tab4:   .byte 'T', 'O'+80H
        .word fr1
        .byte 0
        .word qwhat
tab5:   .ascii "STE"
        .byte 'P'+80H
        .word fr2
        .byte 0
        .word fr3
tab6:   .byte '>', '='+80H
        .word xp_ge
        .byte '#'+80H
        .word xp_ne
        .byte '>'+80H
        .word xp_gt
        .byte '='+80H
        .word xp_eq
        .byte '<', '='+80H
        .word xp_le
        .byte '<', '>'+80H
        .word xp_ne
        .byte '<'+80H
        .word xp_lt
        .byte 0
        .word xp17

; exec: HL = table, DE = text.  Jumps to the routine, DE after the word.
exec:   call skipbl
        push de
ex0:    ld a,(hl)
        or a
        jr z,exdef
ex1:    ld a,(de)
        inc de
        cp '.'
        jr z,ex3
        ld b,a
        ld a,(hl)
        and 7FH
        cp b
        jr nz,ex2
        ld a,(hl)
        inc hl
        rla
        jr nc,ex1
        jr ex4
ex3:    ld a,(hl)                   ; abbreviation: skip the rest
        inc hl
        rla
        jr nc,ex3
        jr ex4
ex2:    ld a,(hl)                   ; mismatch: skip to next entry
        inc hl
        rla
        jr nc,ex2
        inc hl
        inc hl
        pop de
        push de
        jr ex0
exdef:  pop de                      ; default: text as it was
        inc hl
        jr ex5
ex4:    pop af                      ; matched: drop the saved DE
ex5:    ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
        jp (hl)

; =====================================================================
; Direct commands
; =====================================================================
c_new:  call endchk
        ld hl,TXTBGN
        ld (v_txtunf),hl
        jp rstart

c_run:  call endchk
runall: ld de,TXTBGN
        jp runnx2

c_list: call tstnum                 ; LIST [from]
        call endchk
        call fndln
ls1:    jp c,rstart
        call prtln
        call chkbrk
        ld hl,0
        call fndlnp
        jr ls1

c_bye:  ld a,NA_EXIT
        call svc                    ; does not return

c_load: call doload
        jp rstart

c_save: call getpath
        ld hl,IBUF
        ld b,NB_SAVE
        ld a,NA_FOPEN
        call svc
        jp c,ferr
        ld (v_fhand),a
        ld a,1
        ld (v_fmode),a
        ld hl,FBUF
        ld (v_fpos),hl
        ld de,TXTBGN
sv1:    ld hl,(v_txtunf)
        or a
        sbc hl,de
        jr z,sv4
        ex de,hl                    ; HL = the line
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        push hl
        ex de,hl                    ; HL = its number
        call utoa
sv2:    ld a,(hl)
        call fputc
        inc hl
        djnz sv2
        ld a,' '
        call fputc
        pop de
sv3:    ld a,(de)
        inc de
        call fputc
        cp CR
        jr nz,sv3
        jr sv1
sv4:    call fflush
        ld a,(v_fhand)
        ld e,a
        ld a,NA_FCLOSE
        call svc                    ; commits the new file
        push af
        xor a
        ld (v_fhand),a
        pop af
        jp c,ferr
        jp rstart

; doload: LOAD path - NEW, then every line of the file as if typed.
doload: call getpath
        ld hl,IBUF
        ld b,0                      ; read
        ld a,NA_FOPEN
        call svc
        jp c,ferr
        ld (v_fhand),a
        xor a
        ld (v_fmode),a
        ld (v_lcnt),a
        ld hl,TXTBGN
        ld (v_txtunf),hl
        ld hl,0
        ld (v_lastn),hl
        ld hl,LBUF+1
        ld (v_lpos),hl
ld1:    ld a,(v_fhand)
        ld e,a
        ld hl,FBUF
        ld bc,256
        ld a,NA_FREAD
        call svc
        jp c,ferr
        ld a,b
        or c
        jr z,ld3
        ld hl,FBUF
ld2:    ld a,(hl)
        inc hl
        push hl
        push bc
        call ldbyte
        pop bc
        pop hl
        dec bc
        ld a,b
        or c
        jr nz,ld2
        jr ld1
ld3:    call ldline                 ; a last line without CR
        jp fabort                   ; close the file

ldbyte: cp CR
        jr z,ldline
        cp LF
        jr z,ldline
        cp TAB
        jr nz,lb1
        ld a,' '
lb1:    cp ' '
        ret c
        cp 7FH
        ret nc
        ld b,a
        ld a,(v_lcnt)
        cp BUFLEN
        jp nc,ldlong
        inc a
        ld (v_lcnt),a
        ld hl,(v_lpos)
        ld (hl),b
        inc hl
        ld (v_lpos),hl
        ret

ldline: ld hl,(v_lpos)
        ld (hl),CR
        ld hl,LBUF+1
        ld (v_lpos),hl
        ld a,(v_lcnt)
        or a
        ret z
        xor a
        ld (v_lcnt),a
        ld de,LBUF+1
        call upcase
        call skipbl
        cp CR
        ret z                       ; blank line
        push de
        call tstnum
        ld a,b
        or a
        jr z,ldnon
        pop af
        ld a,h
        or l
        jp z,qhow
        call skipbl
        push hl
        push de
        ld de,(v_lastn)
        or a
        sbc hl,de
        pop de
        pop hl
        jp z,insln
        jp c,insln                  ; out of order: the slow way
        ld (v_lastn),hl             ; in order: append at the end
        call mkline
        ld de,(v_txtunf)
        jp insat
ldnon:  pop de                      ; a line without a number
        ld hl,t_nonum
        jr ldshow
ldlong: ld hl,(v_lpos)
        ld (hl),CR
        ld hl,t_long
ldshow: call ncrlf
        call prmsg
        ld hl,LBUF+1
lsh1:   ld a,(hl)
        inc hl
        cp CR
        jr z,lsh2
        call outc
        jr lsh1
lsh2:   call crlf
        jp qwhat

; getpath: "path" or path -> IBUF (00h), .BAS added without extension
getpath:
        call skipbl
        ld hl,IBUF
        ld b,0
        ld c,'"'
        cp c
        jr z,gp1
        ld c,' '
        dec de
gp1:    inc de
gp2:    ld a,(de)
        cp CR
        jr z,gp4
        cp c
        jr z,gp3
        cp ';'
        jr nz,gp2a
        ld a,c
        cp ' '
        jr z,gp4                    ; unquoted: ; ends the name
        ld a,';'
gp2a:   ld (hl),a
        inc hl
        inc de
        inc b
        ld a,b
        cp BUFLEN-4
        jp nc,qwhat
        jr gp2
gp3:    inc de                      ; past the closing quote
gp4:    ld a,b
        or a
        jp z,qwhat
        push hl                     ; extension in the last name?
gp5:    dec hl
        ld a,(hl)
        cp '.'
        jr z,gp6
        cp '/'
        jr z,gp7
        djnz gp5
gp7:    pop hl
        ld (hl),'.'
        inc hl
        ld (hl),'B'
        inc hl
        ld (hl),'A'
        inc hl
        ld (hl),'S'
        inc hl
        jr gp8
gp6:    pop hl
gp8:    ld (hl),0
        ret

; =====================================================================
; Statements
; =====================================================================
s_rem:  call fndskp                 ; to the next line
        jp runnxl

s_if:   call expr
        ld a,h
        or l
        jr z,s_rem                  ; false: rest of the line skipped
        call skipbl                 ; optional THEN
        push de
        ld hl,t_then
        ld b,4
if1:    ld a,(de)
        cp (hl)
        jr nz,if3
        inc de
        inc hl
        djnz if1
        pop af
        call skipbl
        cp '0'
        jr c,runsml
        cp '9'+1
        jr c,s_goto                 ; THEN 100
        jr runsml
if3:    pop de
        jr runsml

s_goto: call expr
        push de
        call fndln
        jr nz,gt1
        pop af
        jr runtsl
gt1:    pop de
        jp qhow

; run the line at DE (or the next one after it)
runnxl: ld hl,(v_currnt)            ; direct mode: back to the prompt
        ld a,h
        or l
        jp z,rstart
runnx2: ld hl,0
        call fndlnp
        jp c,rstart                 ; end of the program
runtsl: ld (v_currnt),de
        inc de
        inc de
        call chkbrk
runsml: ld hl,tab2
        jp exec

; finish: end of a statement; ; continues the line, CR the program
finish: call fin
        jp qwhat
fin:    call skipbl
        cp ';'
        jr nz,fi1
        pop af
        inc de
        jr runsml
fi1:    cp CR
        ret nz
        pop af
        inc de
        jr runnxl

s_deflt:
        call skipbl
        cp CR
        jr z,finish                 ; empty statement
s_let:  call setval
        call skipbl
        cp ','
        jr nz,finish
        inc de
        jr s_let

s_poke: call expr
        push hl
        call skipbl
        cp ','
        jp nz,qwhat
        inc de
        call expr
        ld a,l
        pop hl
        ld (hl),a
        jr finish

s_print:
        ld a,6
        ld (v_prwid),a
        call skipbl
        cp ';'
        jr nz,pr2
        call crlf
        inc de
        jr runsml
pr2:    cp CR
        jr nz,pr0
        call crlf
        inc de
        jr runnxl
pr0:    call skipbl
        cp '#'
        jr nz,pr1
        inc de
        call expr
        ld a,l
        ld (v_prwid),a
        jr pr3
pr1:    call qtstg
        jr nc,pr3
        call expr
        ld a,(v_prwid)
        ld c,a
        call prtnum
pr3:    call skipbl
        cp ','
        jr nz,pr6
        inc de
        call fin                    ; trailing comma: no new line
        jr pr0
pr6:    call crlf
        jp finish

s_gosub:
        call pusha
        call expr
        push de
        call fndln
        jr nz,gs1
        ld hl,(v_currnt)
        push hl
        ld hl,(v_stkgos)
        push hl
        ld hl,0
        ld (v_lopvar),hl
        add hl,sp
        ld (v_stkgos),hl
        jp runtsl
gs1:    pop de
        jp qhow

s_return:
        ld hl,(v_stkgos)
        ld a,h
        or l
        jp z,qwhat                  ; RETURN without GOSUB
        ld sp,hl
        pop hl
        ld (v_stkgos),hl
        pop hl
        ld (v_currnt),hl
        pop de
        call popa
        jp finish

s_for:  call pusha
        call setval                 ; HL = the variable
        ld (v_lopvar),hl
        ld hl,tab4
        jp exec
fr1:    call expr                   ; TO
        ld (v_loplmt),hl
        ld hl,tab5
        jp exec
fr2:    call expr                   ; STEP
        jr fr4
fr3:    ld hl,1
fr4:    ld (v_lopinc),hl
        ld hl,(v_currnt)
        ld (v_lopln),hl
        ld (v_loppt),de
        ld bc,10                    ; an older loop on the same variable?
        ld de,(v_lopvar)
        ld hl,0
        add hl,sp
        jr fr6
fr5:    add hl,bc
fr6:    ld a,(hl)
        inc hl
        or (hl)
        jr z,fr8                    ; end of the saved loops
        ld a,(hl)
        dec hl
        cp d
        jr nz,fr5
        ld a,(hl)
        cp e
        jr nz,fr5
        ex de,hl                    ; DE = that frame: remove it
        ld hl,0
        add hl,sp
        ex de,hl                    ; HL = frame, DE = SP
        push hl
        or a
        sbc hl,de
        ld b,h
        ld c,l                      ; BC = bytes above it
        pop hl
        ld a,b
        or c
        jr z,fr7
        dec hl                      ; move them up by 10
        ld d,h
        ld e,l
        push bc
        ld bc,10
        ex de,hl
        add hl,bc
        ex de,hl
        pop bc
        lddr
fr7:    ld hl,10
        add hl,sp
        ld sp,hl
fr8:    ld de,(v_loppt)
        jp finish

s_next: call tstv
        jp c,qwhat
        ld (v_varnxt),hl
nx0:    push de
        ex de,hl
        ld hl,(v_lopvar)
        ld a,h
        or l
        jr z,nx1                    ; no FOR
        or a
        sbc hl,de
        jr z,nx3
        pop de                      ; an inner loop left by GOTO
        call popa
        ld hl,(v_varnxt)
        jr nx0
nx1:    pop de
        jp qwhat
nx3:    ex de,hl                    ; HL = the variable
        ld e,(hl)
        inc hl
        ld d,(hl)
        push hl
        ld hl,(v_lopinc)
        ld b,h
        ld c,l
        ex de,hl
        or a
        adc hl,bc                   ; value + step
        pop de
        jp pe,nx6                   ; overflow: the loop is over
        ex de,hl
        ld (hl),d
        dec hl
        ld (hl),e
        ld hl,(v_loplmt)
        ex de,hl                    ; HL = value, DE = limit
        bit 7,b
        jr z,nx4
        ex de,hl                    ; negative step
nx4:    call cmpsgn
        jr z,nx5
        jr c,nx5
nx6:    pop de                      ; done
        call popa
        jp finish
nx5:    pop af                      ; again
        call chkbrk
        ld hl,(v_lopln)
        ld (v_currnt),hl
        ld de,(v_loppt)
        jp finish

s_input:
ip1:    ld (v_inpde),de
        call qtstg
        jr c,ip2
        call tstv                   ; "PROMPT" A
        jr c,ip4
        jr ip3
ip2:    push de
        call tstv
        jp c,qwhat
        pop bc                      ; show the variable's name
        push hl
ipn:    ld a,c
        cp e
        jr nz,ipn1
        ld a,b
        cp d
        jr z,ipn2
ipn1:   ld a,(bc)
        inc bc
        cp ' '
        call nz,outc
        jr ipn
ipn2:   pop hl
ip3:    ld (v_inpvar),hl
        ld (v_inptxt),de
        ld hl,0
        add hl,sp
        ld (v_inpsp),hl
        ld a,1
        ld (v_inpflg),a             ; an error now asks again
        ld hl,IBUF
        ld a,':'
        call getln
        jp c,brkstop
        call expr
        xor a
        ld (v_inpflg),a
        ld b,h
        ld c,l
        ld hl,(v_inpvar)
        ld (hl),c
        inc hl
        ld (hl),b
        ld de,(v_inptxt)
ip4:    call skipbl
        cp ','
        jp nz,finish
        inc de
        jr ip1

; setval: var = expr; returns HL = the variable's address
setval: call tstv
        jp c,qwhat
        push hl
        call skipbl
        cp '='
        jp nz,qwhat
        inc de
        call expr
        ld b,h
        ld c,l
        pop hl
        ld (hl),c
        inc hl
        ld (hl),b
        dec hl
        ret

endchk: call skipbl
        cp CR
        ret z
        jp qwhat

; pusha/popa: save and restore the current FOR loop (10 bytes, or 2
; bytes of zero when no loop is active)
pusha:  call chkstk
        pop bc
        ld hl,(v_lopvar)
        ld a,h
        or l
        jr z,pu1
        ld hl,(v_loppt)
        push hl
        ld hl,(v_lopln)
        push hl
        ld hl,(v_loplmt)
        push hl
        ld hl,(v_lopinc)
        push hl
        ld hl,(v_lopvar)
pu1:    push hl
        push bc
        ret

popa:   pop bc
        pop hl
        ld (v_lopvar),hl
        ld a,h
        or l
        jr z,po1
        pop hl
        ld (v_lopinc),hl
        pop hl
        ld (v_loplmt),hl
        pop hl
        ld (v_lopln),hl
        pop hl
        ld (v_loppt),hl
po1:    push bc
        ret

; =====================================================================
; Expressions: DE = text, result in HL
; =====================================================================
expr:   call expr1
        push hl
        ld hl,tab6
        jp exec

xp17:   pop hl                      ; no relation
        ret
xp_ge:  call xpcmp
        ret c
        inc l
        ret
xp_ne:  call xpcmp
        ret z
        inc l
        ret
xp_gt:  call xpcmp
        ret z
        ret c
        inc l
        ret
xp_eq:  call xpcmp
        ret nz
        inc l
        ret
xp_le:  call xpcmp
        jr z,xl1
        ret nc
xl1:    inc l
        ret
xp_lt:  call xpcmp
        ret nc
        inc l
        ret

; xpcmp: stack = ret, left, ...: evaluates the right side, compares,
; returns the flags of left-right (signed) with HL = 0 and left dropped
xpcmp:  call expr1
        push de
        ex de,hl                    ; DE = right
        ld hl,4
        add hl,sp
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a                      ; HL = left
        call cmpsgn
        pop de
        pop bc
        pop hl
        ld hl,0
        push bc
        ret

expr1:  call skipbl
        cp '-'
        jr nz,xp20
        inc de
        ld hl,0
        jr xp26
xp20:   cp '+'
        jr nz,xp21
        inc de
xp21:   call expr2
xp22:   call skipbl
        cp '+'
        jr nz,xp25
        inc de
        push hl
        call expr2
        pop bc
        call addov
        jr xp22
xp25:   cp '-'
        ret nz
        inc de
xp26:   push hl
        call expr2
        call neghl
        pop bc
        call addov
        jr xp22

addov:  or a                        ; HL = HL + BC, HOW? on overflow
        adc hl,bc
        ret po
        jp qhow

expr2:  call expr3
xp31:   call skipbl
        cp '*'
        jr nz,xp34
        inc de
        push hl
        call expr3
        pop bc
        call mulsgn
        jr xp31
xp34:   cp '/'
        ret nz
        inc de
        push hl
        call expr3
        pop bc
        call divsgn
        jr xp31

expr3:  ld hl,tab3                  ; a function?
        jp exec
xp40:   call tstv                   ; a variable?
        jr c,xp41
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
        ret
xp41:   call tstnum                 ; a number?
        ld a,b
        or a
        ret nz
parn:   call skipbl                 ; (expr)
        cp '('
        jp nz,qwhat
        inc de
        call chkstk
        call expr
        call skipbl
        cp ')'
        jp nz,qwhat
        inc de
        ret

f_rnd:  call parn                   ; RND(n): 1..n
        ld a,h
        or a
        jp m,qhow
        or l
        jp z,qhow
        push de
        ex de,hl
        call random
        ld b,h
        ld c,l
        call udiv
        inc hl
        pop de
        ret

f_abs:  call parn
        bit 7,h
        ret z
        call neghl
        bit 7,h
        jp nz,qhow                  ; -32768
        ret

f_size: push de                     ; free bytes for text and @()
        ld hl,(v_txtunf)
        ex de,hl
        ld hl,(v_txtlim)
        or a
        sbc hl,de
        pop de
        ret

f_peek: call parn
        ld l,(hl)
        ld h,0
        ret

f_usr:  call parn                   ; USR(address): machine code,
        push de                     ; result in HL
        call jphl
        pop de
        ret
jphl:   jp (hl)

; tstv: a variable A-Z or @(n)? NC: HL = its address.  C: not one.
tstv:   call skipbl
        cp '@'
        jr nz,tv1
        inc de
        call parn
        add hl,hl
        jp c,qhow                   ; negative or too large
        push de
        ex de,hl                    ; DE = 2*n
        call f_size
        or a
        sbc hl,de
        jp c,tvsor
        ld hl,(v_txtlim)
        sbc hl,de                   ; carry is clear
        pop de
        ret
tvsor:  pop de
        jp qsorry
tv1:    sub 'A'
        ret c
        cp 26
        ccf
        ret c
        inc de
        add a,a
        ld hl,vars
        add a,l
        ld l,a
        adc a,h
        sub l
        ld h,a
        or a
        ret

; tstnum: a decimal number at DE? HL = value, B = digits (0: none)
tstnum: ld hl,0
        ld b,h
        call skipbl
tn1:    cp '0'
        ret c
        cp '9'+1
        ret nc
        push de
        ld de,3277
        or a
        sbc hl,de
        add hl,de
        pop de
        jp nc,qhow                  ; more than 32767
        push bc
        ld b,h
        ld c,l
        add hl,hl
        add hl,hl
        add hl,bc
        add hl,hl
        ld a,(de)
        sub '0'
        ld c,a
        ld b,0
        add hl,bc
        pop bc
        bit 7,h
        jp nz,qhow
        inc b
        inc de
        ld a,(de)
        jr tn1

; =====================================================================
; Arithmetic
; =====================================================================
neghl:  xor a
        sub l
        ld l,a
        sbc a,a
        sub h
        ld h,a
        ret

abshl:  bit 7,h
        ret z
        jr neghl

; cmpsgn: signed compare HL with DE: C if HL<DE, Z if equal
cmpsgn: ld a,h
        xor d
        jp p,cs1
        ex de,hl
cs1:    ld a,h
        cp d
        ret nz
        ld a,l
        cp e
        ret

; mulsgn: HL = BC * HL, HOW? on overflow
mulsgn: push de
        ld a,b
        xor h
        push af
        call abshl
        push hl
        ld h,b
        ld l,c
        call abshl
        ld b,h
        ld c,l
        pop de                      ; DE = |HL|, BC = |BC|
        ld hl,0
        ld a,16
ml1:    add hl,hl
        jr c,mlov
        sla c
        rl b
        jr nc,ml2
        add hl,de
        jr c,mlov
ml2:    dec a
        jr nz,ml1
        bit 7,h
        jr nz,mlov
        pop af
        call m,neghl
        pop de
        ret
mlov:   pop af
        pop de
        jp qhow

; divsgn: HL = BC / HL (towards zero), HOW? on division by zero
divsgn: ld a,h
        or l
        jp z,qhow
        push de
        ld a,b
        xor h
        push af
        call abshl
        push hl
        ld h,b
        ld l,c
        call abshl
        ld b,h
        ld c,l
        pop de
        call udiv
        ld h,b
        ld l,c
        pop af
        call m,neghl
        pop de
        ret

; udiv: BC / DE -> BC quotient, HL remainder (operands below 8001h)
udiv:   ld hl,0
        ld a,16
ud1:    sla c
        rl b
        adc hl,hl
        sbc hl,de
        jr nc,ud2
        add hl,de
        jr ud3
ud2:    inc c
ud3:    dec a
        jr nz,ud1
        ret

; div10: HL = HL / 10, A = remainder
div10:  push bc
        ld b,16
        xor a
d10a:   add hl,hl
        rla
        cp 10
        jr c,d10b
        sub 10
        inc l
d10b:   djnz d10a
        pop bc
        ret

; random: HL = 0..7FFFh (xorshift)
random: ld hl,(v_seed)
        ld a,h
        or l
        jr nz,rn1
        inc hl
rn1:    ld a,h
        rra
        ld a,l
        rra
        xor h
        ld h,a
        ld a,l
        rra
        ld a,h
        rra
        xor l
        ld l,a
        xor h
        ld h,a
        ld (v_seed),hl
        res 7,h
        ret

; =====================================================================
; Program text: each line is its number (2 bytes), the text, CR
; =====================================================================
; fndln: DE = first line with number >= HL.  C: none (end of text).
; NC and Z: exactly HL.  NC and NZ: a higher number.
fndln:  ld de,TXTBGN
fndlnp: push hl
        ld hl,(v_txtunf)
        or a
        sbc hl,de
        pop hl
        jr z,fl2
        jr c,fl2
        ld a,(de)
        sub l
        ld b,a
        inc de
        ld a,(de)
        sbc a,h
        dec de
        jr c,fl1
        or b
        ret
fl1:    call fndnxt
        jr fndlnp
fl2:    ld a,1
        or a
        scf
        ret

fndnxt: inc de                      ; past the number
        inc de
fndskp: ld a,(de)                   ; past the next CR
        inc de
        cp CR
        jr nz,fndskp
        ret

; insln: HL = number, DE = its text (2 free bytes before DE); stores,
; replaces or (text empty) deletes the line
insln:  call mkline
        call fndln
        jr c,insat
        jr nz,insat
        push de                     ; delete the old line
        call fndnxt
        ld hl,(v_txtunf)
        or a
        sbc hl,de
        ld b,h
        ld c,l
        ex de,hl
        pop de
        push de
        ld a,b
        or c
        jr z,il1
        ldir
il1:    ld (v_txtunf),de
        pop de
insat:  ld hl,(v_newlen)            ; insert the new line at DE
        ld a,l
        cp 3
        ret z                       ; number only: nothing to insert
        push de
        ld de,(v_txtunf)
        add hl,de
        jp c,qsorry
        ld (v_tmp),hl
        ex de,hl
        ld hl,(v_txtlim)
        or a
        sbc hl,de
        jp c,qsorry
        pop de
        ld hl,(v_txtunf)
        or a
        sbc hl,de
        ld b,h
        ld c,l
        push de
        ld a,b
        or c
        jr z,ia1
        ld hl,(v_txtunf)
        dec hl
        ld de,(v_tmp)
        dec de
        lddr
ia1:    ld hl,(v_tmp)
        ld (v_txtunf),hl
        pop de
        ld hl,(v_newln)
        ld bc,(v_newlen)
        ldir
        ret

mkline: dec de                      ; number in front of the text
        ld a,h
        ld (de),a
        dec de
        ld a,l
        ld (de),a
        ld (v_newln),de
        push hl
        ld h,d
        ld l,e
        inc hl
        inc hl
        ld a,CR
        ld bc,0
        cpir
        or a
        sbc hl,de
        ld (v_newlen),hl
        pop hl
        ret

; prtln: list the line at DE; DE moves to the next line
prtln:  ld a,(de)
        ld l,a
        inc de
        ld a,(de)
        ld h,a
        inc de
        ld c,4
        call prtnum
        ld a,' '
        call outc
pl1:    ld a,(de)
        inc de
        cp CR
        jp z,crlf
        call outc
        jr pl1

; =====================================================================
; Errors
; =====================================================================
qwhat:  ld hl,t_what
        jr errmsg
qhow:   ld hl,t_how
        jr errmsg
qsorry: ld hl,t_sorry
errmsg: push hl
        call ncrlf
        pop hl
        call prmsg
        call crlf
        ld a,(v_inpflg)
        or a
        jr z,er1
        xor a                       ; INPUT: ask again
        ld (v_inpflg),a
        ld sp,(v_inpsp)
        ld de,(v_inpde)
        jp ip1
er1:    ld hl,(v_currnt)
        ld a,h
        or l
        jp z,rstart
        push de                     ; show the line, ? where it stopped
        ex de,hl
        ld a,(de)
        ld l,a
        inc de
        ld a,(de)
        ld h,a
        inc de
        ld c,4
        call prtnum
        ld a,' '
        call outc
        pop bc
er2:    ld a,e
        cp c
        jr nz,er3
        ld a,d
        cp b
        jr nz,er3
        ld a,'?'
        call outc
er3:    ld a,(de)
        cp CR
        jr z,er4
        call outc
        inc de
        jr er2
er4:    call crlf
        jp rstart

; ferr: A = native error code from a file service
ferr:   push af
        call fabort
        call ncrlf
        ld hl,t_ferr
        call prmsg
        pop af
        push af
        call prhex
        ld a,'H'
        call outc
        pop bc
        ld hl,t_errs
fe1:    ld a,(hl)
        or a
        jr z,fe4
        inc hl
        cp b
        jr z,fe3
fe2:    ld a,(hl)
        inc hl
        or a
        jr nz,fe2
        jr fe1
fe3:    push hl
        ld hl,t_colon
        call prmsg
        pop hl
        call prmsg
fe4:    call crlf
        jp rstart

; fabort: close a read handle, discard a write handle
fabort: ld a,(v_fhand)
        or a
        ret z
        ld e,a
        ld a,(v_fmode)
        or a
        ld a,NA_FCLOSE
        jr z,fa1
        ld a,NA_DISCARD
fa1:    call svc
        xor a
        ld (v_fhand),a
        ret

fputc:  push af                     ; buffered write of A
        push bc
        push de
        push hl
        ld hl,(v_fpos)
        ld (hl),a
        inc hl
        ld (v_fpos),hl
        ld de,FBUF+256
        or a
        sbc hl,de
        call z,fflush
        pop hl
        pop de
        pop bc
        pop af
        ret

fflush: ld hl,(v_fpos)
        ld de,FBUF
        or a
        sbc hl,de
        ret z
        ld b,h
        ld c,l
        ld hl,FBUF
        ld (v_fpos),hl
        ld a,(v_fhand)
        ld e,a
        ld a,NA_WRITE
        call svc
        jp c,ferr
        ret

; =====================================================================
; Console
; =====================================================================
outc:   push de                     ; A to the screen, all kept
        push af
        ld e,a
        ld a,NA_PUTC
        call svc
        pop af
        pop de
        ret

crlf:   ld a,CR
        jr outc

ncrlf:  push bc                     ; a new line unless at its start
        ld a,NA_GETPOS
        call svc                    ; C = the cursor's column
        ld a,c
        pop bc
        or a
        ret z
        jr crlf

prmsg:  ld a,(hl)                   ; HL = text, 00h at the end
        or a
        ret z
        call outc
        inc hl
        jr prmsg

prhex:  push af
        rrca
        rrca
        rrca
        rrca
        call prnib
        pop af
prnib:  and 0FH
        add a,'0'
        cp '9'+1
        jr c,outc
        add a,7
        jr outc

; utoa: HL (signed) -> text; HL = first character, B = length
utoa:   push de
        ld b,0
        ld c,0
        bit 7,h
        jr z,ua1
        call neghl
        ld c,'-'
ua1:    ld de,numbuf+7
ua2:    call div10
        add a,'0'
        dec de
        ld (de),a
        inc b
        ld a,h
        or l
        jr nz,ua2
        ld a,c
        or a
        jr z,ua3
        dec de
        ld (de),a
        inc b
ua3:    ex de,hl
        pop de
        ret

; prtnum: HL right-aligned in C columns
prtnum: push de
        push hl
        push bc
        ld e,c
        call utoa
        ld a,e
        sub b
        jr c,pn2
        jr z,pn2
pn1:    push af
        ld a,' '
        call outc
        pop af
        dec a
        jr nz,pn1
pn2:    ld a,(hl)
        call outc
        inc hl
        djnz pn2
        pop bc
        pop hl
        pop de
        ret

; qtstg: a quoted string at DE? NC: printed.  C: none.
qtstg:  call skipbl
        cp '"'
        jr z,qt1
        cp 27H
        jr z,qt1
        scf
        ret
qt1:    ld b,a
        inc de
qt2:    ld a,(de)
        cp CR
        ret z                       ; unclosed: up to the end of line
        inc de
        cp b
        ret z
        call outc
        jr qt2

skipbl: ld a,(de)
        cp ' '
        ret nz
        inc de
        jr skipbl

; getln: HL = buffer, A = prompt.  DE = text (CR at the end), C on BREAK
getln:  ld (hl),a
        call outc
        inc hl
        push hl
        ld c,0
gl1:    ld a,NA_KEY
        call svc
        cp NK_ENTER
        jr z,gl3
        cp NK_BREAK
        jr z,gl4
        cp NK_LEFT
        jr z,gl2
        cp ' '
        jr c,gl1
        cp 7FH
        jr nc,gl1
        ld b,a
        ld a,c
        cp BUFLEN
        jr nc,gl1
        ld a,b
        ld (hl),a
        inc hl
        inc c
        call outc
        jr gl1
gl2:    ld a,c
        or a
        jr z,gl1
        dec hl
        dec c
        ld a,BS
        call outc
        jr gl1
gl3:    ld (hl),CR
        call crlf
        ld a,r                      ; stir the random seed
        ld hl,v_seed
        xor (hl)
        ld (hl),a
        pop de
        call upcase
        or a
        ret
gl4:    pop de
        call crlf
        scf
        ret

; upcase: letters outside quotes to capitals, DE..CR
upcase: push de
        ld c,0
uc1:    ld a,(de)
        cp CR
        jr z,uc6
        ld b,a
        ld a,c
        or a
        jr nz,uc4
        ld a,b
        cp '"'
        jr z,uc3
        cp 27H
        jr z,uc3
        cp 'a'
        jr c,uc5
        cp 'z'+1
        jr nc,uc5
        sub 20H
        ld (de),a
        jr uc5
uc3:    ld c,a
        jr uc5
uc4:    ld a,b
        cp c
        jr nz,uc5
        ld c,0
uc5:    inc de
        jr uc1
uc6:    pop de
        ret

; chkbrk: BREAK stops the program; another key pauses until the next.
; Every 8th call asks MyDOS/80.

chkbrk: ld a,(v_brkc)
        inc a
        ld (v_brkc),a
        and 07H
        ret nz
        ld a,NA_KEYPOLL
        call svc
        or a
        ret z
        cp NK_BREAK
        jr z,brkstop
        ld a,NA_KEY
        call svc
        cp NK_BREAK
        ret nz
brkstop:
        call ncrlf
        ld hl,t_break
        call prmsg
        ld hl,(v_currnt)
        ld a,h
        or l
        jp z,rstart
        push hl
        ld hl,t_in
        call prmsg
        pop hl
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
        ld c,0
        call prtnum
        jp rstart

; chkstk: SORRY when the stack is nearly full
chkstk: push hl
        push de
        ld hl,(v_stklmt)
        ld de,STKMRG
        add hl,de
        ex de,hl
        ld hl,0
        add hl,sp
        or a
        sbc hl,de
        pop de
        pop hl
        ret nc
        jp qsorry


; =====================================================================
; The Fuzix interface: svc does what the MyDOS/80 services do for NBASIC,
; with Fuzix system calls.  A = the service, the arguments in the
; registers NBASIC passes them in; the results as MyDOS/80 gives them
; (A, BC, HL; carry on error with A = the error).  The other registers
; are kept.
; =====================================================================
svc:    push hl
        ld hl,svctab
        add a,a
        add a,l
        ld l,a
        adc a,h
        sub l
        ld h,a
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
        ex (sp),hl                  ; HL back, the service on the stack
        ret

svctab: .word fz_info
        .word fz_exit
        .word fz_memtop
        .word fz_putc
        .word fz_getpos
        .word fz_cursor
        .word fz_key
        .word fz_keypoll
        .word fz_args
        .word fz_fopen
        .word fz_fread
        .word fz_write
        .word fz_fclose
        .word fz_discard

; sys: Fuzix system call A, the arguments on the stack as for a C call.
; Calling the start of the program enters the kernel.  HL = the result,
; carry on error with HL = errno.  BC is kept.
sys:    call __text
        ret

; INFO: this is Fuzix, carry clear
fz_info:
        or a
        ret

; CURSOR: the terminal keeps its own cursor
fz_cursor:
        or a
        ret

; EXIT: the output out, the terminal as it was, _exit(0)
fz_exit:
        call fz_flush
        call fz_ttyrest
        ld hl,0
        push hl
        xor a                       ; _exit
        call sys

; MEMTOP: HL = the last byte below the arguments; brk() up to the stack
fz_memtop:
        push bc
        push de
        ld hl,(fz_sp)
        ld de,-STKSIZE
        add hl,de
        push hl
        ld a,30                     ; brk
        call sys
        pop hl
        pop de
        pop bc
        ld hl,(fz_sp)
        dec hl
        or a
        ret

; PUTC: E to the screen. CR is a new line, BS goes back one cell and
; blanks it.  The column is kept for GETPOS.  Buffered.
fz_putc:
        push bc
        push de
        push hl
        ld a,e
        cp CR
        jr z,zfp1
        cp LF
        jr nz,zfp2
zfp1:    xor a
        ld (fz_col),a
        ld a,LF
        call fz_out
        call fz_flush
        jr zfp9
zfp2:    cp BS
        jr nz,zfp3
        ld a,(fz_col)
        or a
        jr z,zfp9
        dec a
        ld (fz_col),a
        ld a,BS
        call fz_out
        ld a,' '
        call fz_out
        ld a,BS
        call fz_out
        jr zfp9
zfp3:    call fz_out
        ld hl,fz_col
        inc (hl)
zfp9:    pop hl
        pop de
        pop bc
        or a
        ret

; GETPOS: C = the cursor's column
fz_getpos:
        ld a,(fz_col)
        ld c,a
        or a
        ret

; fz_out: A into the output buffer, written out when it is full
fz_out: ld hl,fz_onum
        ld e,(hl)
        inc (hl)
        ld d,0
        ld hl,fz_obuf
        add hl,de
        ld (hl),a
        ld a,e
        cp 63
        ret c
fz_flush:                           ; write(1, obuf, n)
        push bc
        push de
        push hl
        ld a,(fz_onum)
        or a
        jr z,zff1
        ld l,a
        ld h,0
        push hl
        ld hl,fz_obuf
        push hl
        ld hl,1
        push hl
        ld a,8                      ; write
        call sys
        pop hl
        pop hl
        pop hl
        xor a
        ld (fz_onum),a
zff1:    pop hl
        pop de
        pop bc
        ret

; KEY: wait for a key.  The end of the input ends the program.
fz_key: call fz_flush
        ld a,(fz_brk)
        or a
        jr nz,zfzbrk
        ld a,1                      ; VMIN 1: wait for it
        call fz_vmin
        call fz_getc
        jr c,zfk1
        jp z,fz_exit                ; end of the input
        jr fz_xlat
zfk1:    ld a,(fz_brk)               ; interrupted by SIGINT?
        or a
        jr nz,zfzbrk
        jp fz_exit

; KEYPOLL: A = a key if one is waiting, 0 if none
fz_keypoll:
        call fz_flush
        ld a,(fz_brk)
        or a
        jr nz,zfzbrk
        ld a,(fz_tty)
        or a
        ret z                       ; not a terminal: never a key
        xor a                       ; VMIN 0: do not wait
        call fz_vmin
        call fz_getc
        jr c,zfkp0
        jr nz,fz_xlat
zfkp0:   xor a
        ret

zfzbrk:  xor a
        ld (fz_brk),a
        ld a,NK_BREAK
        ret

; fz_xlat: the keys NBASIC knows from what the terminal sends
fz_xlat:
        cp LF
        jr z,zfx1
        cp CR
        jr z,zfx1
        cp 08H                      ; backspace,
        jr z,zfx2
        cp 7FH                      ; delete
        jr z,zfx2
        cp 0C4H                     ; and left arrow (KEY_LEFT)
        jr z,zfx2
        cp 03H                      ; Ctrl-C, BREAK
        jr z,zfx3
        or a
        ret
zfx1:    ld a,NK_ENTER
        ret
zfx2:    ld a,NK_LEFT
        ret
zfx3:    ld a,NK_BREAK
        ret

; fz_getc: read(0, kbuf, 1): A = the byte; Z: nothing; C: error
fz_getc:
        push bc
        push de
        push hl
        ld hl,1
        push hl
        ld hl,fz_kbuf
        push hl
        ld hl,0
        push hl
        ld a,7                      ; read
        call sys
        pop de
        pop de
        pop de
        jr c,zfg1
        ld a,h
        or l
        ld a,(fz_kbuf)
zfg1:    pop hl
        pop de
        pop bc
        ret

; fz_vmin: VMIN = A on the terminal (0 or 1), only when it changes
fz_vmin:
        push hl
        ld hl,fz_tty
        bit 0,(hl)
        jr z,zfv1
        ld hl,fz_mode
        cp (hl)
        jr z,zfv1
        ld (hl),a
        ld (fz_tios+8),a            ; c_cc[VMIN]
        push bc
        push de
        ld hl,fz_tios
        push hl
        ld hl,2                     ; TCSETS
        push hl
        ld hl,0
        push hl
        ld a,29                     ; ioctl(0, TCSETS, tios)
        call sys
        pop hl
        pop hl
        pop hl
        pop de
        pop bc
zfv1:    pop hl
        ret

; fz_init: SIGINT noted (without a terminal), the terminal a key at a
; time without echo
fz_init:
        ld hl,fz_sig
        push hl
        ld hl,2                     ; SIGINT
        push hl
        ld a,35                     ; signal
        call sys
        pop hl
        pop hl
        ld hl,fz_tsave
        push hl
        ld hl,1                     ; TCGETS
        push hl
        ld hl,0
        push hl
        ld a,29                     ; ioctl(0, TCGETS, tsave)
        call sys
        pop hl
        pop hl
        pop hl
        ret c                       ; not a terminal
        ld a,1
        ld (fz_tty),a
        ld hl,fz_tsave
        ld de,fz_tios
        ld bc,20
        ldir
        ld a,(fz_tios+6)            ; c_lflag: no ECHO, ICANON, ISIG
        and 0FFH-51H
        ld (fz_tios+6),a
        xor a
        ld (fz_tios+9),a            ; c_cc[VTIME] 0
        dec a
        ld (fz_mode),a              ; not set yet
        ret

; fz_ttyrest: the terminal as it was
fz_ttyrest:
        ld a,(fz_tty)
        or a
        ret z
        ld hl,fz_tsave
        push hl
        ld hl,2                     ; TCSETS
        push hl
        ld hl,0
        push hl
        ld a,29                     ; ioctl(0, TCSETS, tsave)
        call sys
        pop hl
        pop hl
        pop hl
        ret

; fz_sig: SIGINT (only without a terminal): the next key is BREAK
fz_sig: push af
        ld a,1
        ld (fz_brk),a
        pop af
        ret

; ARGS: HL = buffer, BC = its size: argv[1] with a 00h after it, or
; just 00h
fz_args:
        push de
        push hl
        ld (hl),0
        ld hl,(fz_sp)
        ld a,(hl)                   ; argc
        cp 2
        jr c,zfa3
        inc hl
        inc hl
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a                      ; argv
        inc hl
        inc hl
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a                      ; argv[1]
        pop de
        push de
        dec bc                      ; room for the 00h
zfa1:    ld a,b
        or c
        jr z,zfa2
        ld a,(hl)
        ld (de),a
        or a
        jr z,zfa3
        inc hl
        inc de
        dec bc
        jr zfa1
zfa2:    xor a
        ld (de),a
zfa3:    pop hl
        pop de
        or a
        ret

; FOPEN: HL = path (00h at the end), B = 0 to read, NB_SAVE to write.
; A = the handle (the file descriptor).
fz_fopen:
        push bc
        push de
        push hl
        ld a,b
        or a
        ld de,0                     ; O_RDONLY
        jr z,zfo1
        ld de,0501H                 ; O_WRONLY | O_CREAT | O_TRUNC
zfo1:    ld bc,01A4H                 ; 0644
        push bc
        push de
        push hl
        ld a,1                      ; open
        call sys
        pop de
        pop de
        pop de
        ld a,l
        pop hl
        pop de
        pop bc
        ret

; FREAD: E = handle, HL = buffer, BC = size; BC = the bytes read
fz_fread:
        push de
        push hl
        push bc
        push hl
        ld d,0
        push de
        ld a,7                      ; read
        call sys
        pop de
        pop de
        pop de
        ld b,h
        ld c,l
        ld a,l
        pop hl
        pop de
        ret

; WRITE: E = handle, HL = buffer, BC = size; all of it or DISK FULL
fz_write:
        push de
        push hl
        push bc
        push bc
        push hl
        ld d,0
        push de
        ld a,8                      ; write
        call sys
        pop de
        pop de
        pop de
        pop bc
        jr c,zfw1
        or a
        sbc hl,bc
        jr z,zfw1
        ld a,NA_E_FULL
        scf
        jr zfw2
zfw1:    ld a,l
zfw2:    pop hl
        pop de
        ret

; FCLOSE, and DISCARD (MyDOS/80 drops a file being written; here what
; was written stays): E = handle
fz_discard:
fz_fclose:
        push bc
        push de
        push hl
        ld d,0
        push de
        ld a,2                      ; close
        call sys
        pop de
        ld a,l
        pop hl
        pop de
        pop bc
        ret

; =====================================================================
; Texts (no addresses after this point: they keep relocation gaps short)
; =====================================================================
t_ban:  .ascii "TBASIC: PALO ALTO TINY BASIC FOR FUZIX"
        .byte CR
        .ascii "AFTER LI-CHEN WANG, 1976"
        .byte CR, 0
t_free: .ascii " BYTES FREE"
        .byte CR, 0
t_ok:   .ascii "OK"
        .byte 0
t_what: .ascii "WHAT?"
        .byte 0
t_how:  .ascii "HOW?"
        .byte 0
t_sorry:
        .ascii "SORRY"
        .byte 0
t_break:
        .ascii "BREAK"
        .byte 0
t_in:   .ascii " IN "
        .byte 0
t_then: .ascii "THEN"
t_ferr: .ascii "FILE ERROR "
        .byte 0
t_colon:
        .ascii ": "
        .byte 0
t_nonum:
        .ascii "NO LINE NUMBER: "
        .byte 0
t_long: .ascii "LINE TOO LONG: "
        .byte 0
; the errors OPEN, READ, WRITE, CLOSE can give here (another: its code)
t_errs: .byte NA_E_NOTREADY
        .ascii "NOT READY"
        .byte 0
        .byte NA_E_NOTFOUND
        .ascii "NOT FOUND"
        .byte 0
        .byte NA_E_NOTFILE
        .ascii "NOT A FILE"
        .byte 0
        .byte NA_E_NOTDIR
        .ascii "NOT A DIRECTORY"
        .byte 0
        .byte NA_E_BADPATH
        .ascii "BAD PATH"
        .byte 0
        .byte NA_E_IO
        .ascii "I/O ERROR"
        .byte 0
        .byte NA_E_TOOBIG
        .ascii "TOO LARGE"
        .byte 0
        .byte NA_E_FULL
        .ascii "DISK FULL"
        .byte 0
        .byte NA_E_NOPERM
        .ascii "NO PERMISSION"
        .byte 0
        .byte NA_E_RDONLY
        .ascii "READ ONLY"
        .byte 0
        .byte 0

        .bss

; the Fuzix interface (set up at the start, before main clears its
; variables)
fz_sp:  .ds 2                        ; the stack at the start: argc, argv
fz_col: .ds 1                        ; the cursor's column
fz_onum:
        .ds 1                        ; bytes in fz_obuf
fz_brk: .ds 1                        ; SIGINT came: the next key is BREAK
fz_tty: .ds 1                        ; 1: input is a terminal
fz_mode:
        .ds 1                        ; VMIN now on the terminal
fz_kbuf:
        .ds 1
fz_tsave:
        .ds 20                       ; the terminal as it was
fz_tios:
        .ds 20                       ; and as TBASIC wants it
fz_obuf:
        .ds 64

; =====================================================================
; The variables, cleared at the start, the buffers and the program text
; (in the BSS; the program text runs on above it, up to the stack)
; =====================================================================
vbegin:
v_txtunf:
        .ds 2                        ; end of the program text
v_txtlim:
        .ds 2                        ; text may grow up to here
v_stklmt:
        .ds 2
v_stktop:
        .ds 2
v_currnt:
        .ds 2                        ; the line being run, 0 = direct
v_stkgos:
        .ds 2                        ; GOSUB frame
v_lopvar:
        .ds 2                        ; the current FOR loop ...
v_lopinc:
        .ds 2
v_loplmt:
        .ds 2
v_lopln:
        .ds 2
v_loppt:
        .ds 2
v_varnxt:
        .ds 2
v_seed: .ds 2
v_inpsp:
        .ds 2                        ; INPUT: where to ask again
v_inpde:
        .ds 2
v_inptxt:
        .ds 2
v_inpvar:
        .ds 2
v_newln:
        .ds 2
v_newlen:
        .ds 2
v_tmp:  .ds 2
v_lastn:
        .ds 2
v_fpos: .ds 2
v_lpos: .ds 2
v_inpflg:
        .ds 1
v_prwid:
        .ds 1
v_fhand:
        .ds 1
v_fmode:
        .ds 1
v_lcnt: .ds 1
v_brkc: .ds 1
numbuf: .ds 8
vars:   .ds 2*26                     ; A-Z
vend:
LBUF:   .ds BUFLEN+2                 ; prompt + BUFLEN + CR
IBUF:   .ds BUFLEN+2                 ; INPUT line, and paths
FBUF:   .ds 256                      ; the file buffer
TXTBGN:                             ; the program text
