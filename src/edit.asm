; EDIT.COM - a small full-screen text editor for CP/M 2.2, made for the
; Timex FDD3000 CP/M and its terminals (Terminal 3000 and the like: VT52
; codes, 24 rows, 64 or 80 columns). WordStar keys.
;
;     EDIT name.typ          edit (or create) a file, 64 columns
;     EDIT name.typ /80      the same on an 80 column terminal
;
; The whole file is held in memory in a gap buffer: the text before the
; cursor at BUF..GS-1, the text after it at GE..TEND-1. Lines end in LF
; inside; the file is read and written with CR LF and a ^Z at the end.
;
; The screen is drawn into NEW, then compared with OLD (what the terminal
; shows) and only the changed parts are sent. Scrolling by a few lines uses
; LF at the bottom row (and ESC I at the top, when set), so the terminal
; moves the lines itself. Drawing stops as soon as a key is waiting.
;
; The console is used through the BIOS directly (CONST, CONIN, CONOUT), so
; ^S, ^C and the rest reach the editor.
;
; Assemble with z80asm (Bas Wijnen); `make` builds build/EDIT.COM.

BDOS:   EQU 5
FCB1:   EQU 5Ch
TAIL:   EQU 80h
TAB:    EQU 09h
LF:     EQU 0Ah
CR:     EQU 0Dh
EOF:    EQU 1Ah
ESC:    EQU 1Bh
MAXR:   EQU 25
MAXC:   EQU 80
FMAX:   EQU 20                  ; longest search string
MSGCOL: EQU 38                  ; messages start here on the status line

        ORG 100h
        JP START

; ---- terminal settings (patch here for another terminal) ----
; strings: length byte, then up to 7 bytes
PROWS:  DB 24                   ; rows
PCOLS:  DB 64                   ; columns (/nn on the command line overrides)
PCLS:   DB 4,ESC,'H',ESC,'J',0,0,0      ; clear the screen, cursor home
PPOS:   DB 2,ESC,'Y',0,0,0,0,0          ; cursor address lead-in, then
PROFF:  DB 32                           ;   row + PROFF
PCOFF:  DB 32                           ;   column + PCOFF
PEOL:   DB 2,ESC,'K',0,0,0,0,0          ; clear to end of line (0: none)
PINV:   DB 2,ESC,'L',0,0,0,0,0          ; inverse video on (status line)
PNORM:  DB 2,ESC,'M',0,0,0,0,0          ; inverse video off
PRSCR:  DB 2,ESC,'I',0,0,0,0,0          ; on the top row: scroll down (0: none)

START:  LD SP,STACK
        LD HL,VARS              ; variables start at 0
        LD DE,VARS+1
        LD BC,VEND-VARS-1
        LD (HL),0
        LDIR
        LD HL,(1)               ; BIOS+3: the console entries follow
        LD DE,3
        ADD HL,DE
        LD (KCST+1),HL
        ADD HL,DE
        LD (KCIN+1),HL
        ADD HL,DE
        LD (KCOUT+1),HL
        CALL GEOM
        LD HL,(6)               ; text may go up to the BDOS
        LD L,0
        LD (TEND),HL
        LD (GE),HL
        LD HL,BUF
        LD (GS),HL
        LD HL,1
        LD (LINE),HL

; ---- the file name ----
        LD A,(FCB1+1)
        CP ' '
        JP Z,USAGE
        LD HL,FCB1+1
        LD B,11
CHKW:   LD A,(HL)
        CP '?'
        JP Z,USAGE
        INC HL
        DJNZ CHKW
        LD HL,FCB1
        LD DE,FCB
        LD BC,12
        LDIR
        LD A,(FCB)
        OR A
        JR NZ,DRV1
        LD C,25                 ; current drive
        CALL BDOS
        INC A
DRV1:   ADD A,'A'-1
        LD (DRVL),A
        CALL LOAD
        CALL REDRAW

; ---- main loop ----
MAIN:   CALL KEYRDY
        CALL Z,SHOW
        CALL GETKEY
        PUSH AF
        LD HL,0                 ; a message lasts until the next key
        LD (MSGP),HL
        LD A,(VERT)
        LD (VPREV),A
        XOR A
        LD (VERT),A
        POP AF
        CALL DOKEY
        JR MAIN

DOKEY:  CP 7Fh
        JP Z,DELB
        CP ' '
        JP NC,INSERT
        LD HL,CTAB
        ADD A,A
        LD E,A
        LD D,0
        ADD HL,DE
        LD A,(HL)
        INC HL
        LD H,(HL)
        LD L,A
        JP (HL)

CTAB:   DW NOP_,WORDL,NOP_,PGDN         ; ^@ ^A ^B ^C
        DW RIGHT,UP,WORDR,DELF          ; ^D ^E ^F ^G
        DW DELB,TABK,HELP,KPRE          ; ^H ^I ^J ^K
        DW FNEXT,NEWLN,SPLIT,NOP_       ; ^L ^M ^N ^O
        DW NOP_,QPRE,PGUP,LEFT          ; ^P ^Q ^R ^S
        DW DELWD,NOP_,NOP_,NOP_         ; ^T ^U ^V ^W
        DW DOWN,DELLN,NOP_,ESCK         ; ^X ^Y ^Z ESC
        DW NOP_,NOP_,NOP_,NOP_
NOP_:   RET

; ESC A-D: the terminal's arrow keys
ESCK:   CALL GETKEY
        CP 'A'
        JP Z,UP
        CP 'B'
        JP Z,DOWN
        CP 'C'
        JP Z,RIGHT
        CP 'D'
        JP Z,LEFT
        RET

KPRE:   LD HL,MKPRE
        CALL PREFIX
        CP 'S'
        JP Z,SAVE
        CP 'D'
        JR Z,SAVEX
        CP 'X'
        JR Z,SAVEX
        CP 'Q'
        JR Z,QUIT
        RET

QPRE:   LD HL,MQPRE
        CALL PREFIX
        CP 'S'
        JP Z,LBEG
        CP 'D'
        JP Z,LEND
        CP 'R'
        JP Z,FTOP
        CP 'C'
        JP Z,FEND
        CP 'F'
        JP Z,FIND
        CP 'Y'
        JP Z,DELEOL
        RET

; show HL (a message) and read the next key as a letter
PREFIX: LD (MSGP),HL
        CALL SHOW
        CALL GETKEY
        PUSH AF
        LD HL,0
        LD (MSGP),HL
        POP AF
        CP ' '
        JR NC,UPPER
        ADD A,40h
UPPER:  CP 'a'
        RET C
        CP 'z'+1
        RET NC
        SUB 20h
        RET

SAVEX:  CALL SAVE
        RET C
        JR EXIT

QUIT:   LD A,(MODIF)
        OR A
        JR Z,EXIT
        LD HL,MABAN
        CALL ASK
        RET NZ
EXIT:   CALL CLS
        JP 0

; show the question HL with the cursor after it; Z if the answer is Y
ASK:    LD (MSGP),HL
        LD A,1
        LD (PROMPT),A
        CALL SHOW
        CALL GETKEY
        PUSH AF
        CALL NOPROM
        POP AF
        CALL UPPER
        CP 'Y'
        RET

NOPROM: XOR A
        LD (PROMPT),A
        LD HL,0
        LD (MSGP),HL
        RET

USAGE:  LD DE,MUSAGE
        LD C,9
        CALL BDOS
        JP 0

; ---- screen size: PROWS, PCOLS, or /nn in the command tail ----
GEOM:   LD HL,TAIL
        LD B,(HL)
        INC B
GE1:    DEC B
        JR Z,GE3
        INC HL
        LD A,(HL)
        CP '/'
        JR NZ,GE1
        LD C,0
GE2:    INC HL
        LD A,(HL)
        SUB '0'
        CP 10
        JR NC,GE2E
        LD D,A
        LD A,C
        ADD A,A
        ADD A,A
        ADD A,C
        ADD A,A
        ADD A,D
        LD C,A
        DJNZ GE2
GE2E:   LD A,C
        CP 32
        JR C,GE3
        CP MAXC+1
        JR NC,GE3
        LD (PCOLS),A
GE3:    LD A,(PROWS)
        CP 4
        JR NC,GE4
        LD A,4
GE4:    CP MAXR+1
        JR C,GE5
        LD A,MAXR
GE5:    LD (ROWS),A
        DEC A
        LD (TROWS),A
        LD A,(PCOLS)
        CP 32
        JR NC,GE6
        LD A,32
GE6:    CP MAXC+1
        JR C,GE7
        LD A,MAXC
GE7:    LD (COLS),A
        DEC A                   ; the last column is never written: on the
        LD (W),A                ; Terminal 3000 it wraps (and scrolls)
        LD A,(ROWS)
        CALL MULC
        LD (RC),HL
        RET

; ---- console, through the BIOS ----
KCST:   JP 0
KCIN:   JP 0
KCOUT:  JP 0

KEYRDY: PUSH HL                 ; NZ if a key is waiting
        PUSH DE
        PUSH BC
        CALL KCST
        POP BC
        POP DE
        POP HL
        OR A
        RET

GETKEY: PUSH HL
        PUSH DE
        PUSH BC
        CALL KCIN
        POP BC
        POP DE
        POP HL
        AND 7Fh
        RET

OUTC:   PUSH HL                 ; A to the terminal, all registers kept
        PUSH DE
        PUSH BC
        PUSH AF
        LD C,A
        CALL KCOUT
        POP AF
        POP BC
        POP DE
        POP HL
        RET

OUTSTR: LD B,(HL)               ; HL: length, bytes
        LD A,B
        OR A
        RET Z
OS1:    INC HL
        LD A,(HL)
        CALL OUTC
        DJNZ OS1
        RET

CLS:    LD HL,PCLS
        JP OUTSTR

; move the terminal cursor to row B, column C (unless it is there)
GOTO:   LD HL,(TR)
        LD A,L
        CP B
        JR NZ,GO1
        LD A,H
        CP C
        RET Z
GO1:    LD L,B
        LD H,C
        LD (TR),HL
        PUSH BC
        LD HL,PPOS
        CALL OUTSTR
        POP BC
        LD A,(PROFF)
        ADD A,B
        CALL OUTC
        LD A,(PCOFF)
        ADD A,C
        JP OUTC

; clear the screen; OLD = blank
REDRAW: CALL CLS
        LD HL,0
        LD (TR),HL
        LD DE,OLD
        LD BC,(RC)
        LD A,' '
        JP FILL

FILL:   LD L,A                  ; BC bytes of A at DE
FL1:    LD A,B
        OR C
        RET Z
        LD A,L
        LD (DE),A
        INC DE
        DEC BC
        JR FL1

MULC:   LD HL,0                 ; HL = A * COLS
        OR A
        RET Z
        LD B,A
        LD A,(COLS)
        LD E,A
        LD D,0
MC1:    ADD HL,DE
        DJNZ MC1
        RET

; ---- positions in the text: 0 .. length, the cursor is at GS-BUF ----
CURPOS: LD HL,(GS)              ; HL = cursor
        PUSH DE
        LD DE,BUF
        OR A
        SBC HL,DE
        POP DE
        RET

TLENDE: PUSH HL                 ; DE = text length
        LD HL,(TEND)
        LD DE,(GE)
        OR A
        SBC HL,DE
        LD DE,(GS)
        ADD HL,DE
        LD DE,BUF
        OR A
        SBC HL,DE
        EX DE,HL
        POP HL
        RET

L2P:    PUSH DE                 ; HL = address of position HL
        LD DE,BUF
        ADD HL,DE
        LD DE,(GS)
        OR A
        SBC HL,DE
        JR C,L2PA
        LD DE,(GE)
L2PA:   ADD HL,DE
        POP DE
        RET

CHARAT: PUSH HL                 ; A = character at position HL
        CALL L2P
        LD A,(HL)
        POP HL
        RET

LSTART: LD A,H                  ; HL = start of the line holding HL
        OR L
        RET Z
        DEC HL
        CALL CHARAT
        CP LF
        JR NZ,LSTART
        INC HL
        RET

NEXTL:  CALL TLENDE             ; HL = start of the next line; C if none
NX1:    OR A
        SBC HL,DE
        ADD HL,DE
        SCF
        RET Z
        CALL CHARAT
        INC HL
        CP LF
        JR NZ,NX1
        OR A
        RET

LENDP:  CALL TLENDE             ; HL = end of the line (its LF, or the end)
LE1:    OR A
        SBC HL,DE
        ADD HL,DE
        RET Z
        CALL CHARAT
        CP LF
        RET Z
        INC HL
        JR LE1

COLOF:  PUSH HL                 ; HL = screen column of position HL
        CALL LSTART
        POP DE
        LD BC,0
CO1:    OR A
        SBC HL,DE
        ADD HL,DE
        JR Z,CO2
        CALL CHARAT
        INC HL
        CALL ADVCOL
        JR CO1
CO2:    LD H,B
        LD L,C
        RET

ADVCOL: CP TAB                  ; BC = column after character A
        JR Z,ADV1
        INC BC
        RET
ADV1:   LD A,C
        OR 7
        LD C,A
        INC BC
        RET

; HL = line start: HL = the last position on that line at a column <= WANT
GOCOL:  CALL TLENDE
        LD BC,0
GC1:    OR A
        SBC HL,DE
        ADD HL,DE
        RET Z
        CALL CHARAT
        CP LF
        RET Z
        PUSH BC
        CALL ADVCOL
        PUSH HL
        LD HL,(WANT)
        OR A
        SBC HL,BC
        POP HL
        JR C,GC2
        POP AF                  ; drop the old column
        INC HL
        JR GC1
GC2:    POP BC
        RET

; DE = number of LFs in BC bytes at HL
CNTLF:  LD DE,0
        LD A,B
        OR C
        RET Z
CL1:    LD A,LF
        CPIR
        RET NZ
        INC DE
        JP PE,CL1
        RET

; move the cursor (the gap) to position HL
MOVETO: EX DE,HL
        CALL CURPOS
        OR A
        SBC HL,DE               ; cursor - target
        RET Z
        JR C,MVR
        LD B,H                  ; left by BC
        LD C,L
        LD HL,(GS)
        OR A
        SBC HL,BC
        PUSH BC
        PUSH HL
        CALL CNTLF
        LD HL,(LINE)
        OR A
        SBC HL,DE
        LD (LINE),HL
        POP HL
        POP BC
        LD (GS),HL
        ADD HL,BC
        DEC HL
        LD DE,(GE)
        DEC DE
        LDDR
        INC DE
        LD (GE),DE
        RET
MVR:    XOR A                   ; right by BC = -HL
        SUB L
        LD C,A
        LD A,0
        SBC A,H
        LD B,A
        LD HL,(GE)
        PUSH BC
        PUSH HL
        CALL CNTLF
        LD HL,(LINE)
        ADD HL,DE
        LD (LINE),HL
        POP HL
        POP BC
        LD DE,(GS)
        LDIR
        LD (GS),DE
        LD (GE),HL
        RET

; carry if the cursor is before the top line of the screen (HL = cursor)
BEFTOP: CALL CURPOS
CMPTOP: PUSH DE
        LD DE,(TOPL)
        OR A
        SBC HL,DE
        POP DE
        RET

SETMOD: LD A,1
        LD (MODIF),A
        RET

; ---- editing ----
INSERT: LD C,A
        LD HL,(GS)
        LD DE,(GE)
        OR A
        SBC HL,DE
        ADD HL,DE
        JR NZ,IN1
        LD HL,MFULL
        LD (MSGP),HL
        RET
IN1:    LD (HL),C
        INC HL
        LD (GS),HL
        LD A,C
        CP LF
        JR NZ,IN2
        LD HL,(LINE)
        INC HL
        LD (LINE),HL
IN2:    CALL CURPOS             ; inserted before the top line: it moves
        DEC HL
        CALL CMPTOP
        JR NC,SETMOD
        LD HL,(TOPL)
        INC HL
        LD (TOPL),HL
        JR SETMOD

TABK:   LD A,TAB
        JR INSERT
NEWLN:  LD A,LF
        JR INSERT
SPLIT:  LD A,LF
        CALL INSERT
        JP LEFT

; delete the character after the cursor: A = it; C if at the end
DELF:   LD HL,(GE)
        LD DE,(TEND)
        OR A
        SBC HL,DE
        ADD HL,DE
        SCF
        RET Z
        LD A,(HL)
        INC HL
        LD (GE),HL
DTOP:   PUSH AF                 ; deleted before the top line: it moves
        CALL BEFTOP
        JR NC,DTOP1
        LD HL,(TOPL)
        DEC HL
        LD (TOPL),HL
DTOP1:  CALL SETMOD
        POP AF
        OR A
        RET

DELB:   LD HL,(GS)
        LD DE,BUF
        OR A
        SBC HL,DE
        ADD HL,DE
        RET Z
        DEC HL
        LD (GS),HL
        LD A,(HL)
        CP LF
        JR NZ,DTOP
        LD HL,(LINE)
        DEC HL
        LD (LINE),HL
        JR DTOP

DELLN:  CALL LBEG
DLN1:   CALL DELF
        RET C
        CP LF
        JR NZ,DLN1
        RET

DELEOL: CALL CURPOS
        CALL LENDP
        CALL CURPOS1
        JR DELN

DELWD:  CALL CURPOS
        CALL WORDRP
        CALL CURPOS1
DELN:   LD A,B                  ; delete BC characters
        OR C
        RET Z
        PUSH BC
        CALL DELF
        POP BC
        DEC BC
        JR DELN

CURPOS1: EX DE,HL               ; BC = HL - cursor
        CALL CURPOS
        EX DE,HL
        OR A
        SBC HL,DE
        LD B,H
        LD C,L
        RET

; ---- cursor movement ----
LEFT:   CALL CURPOS
        LD A,H
        OR L
        RET Z
        DEC HL
        JP MOVETO

RIGHT:  CALL CURPOS
        CALL TLENDE
        OR A
        SBC HL,DE
        ADD HL,DE
        RET Z
        INC HL
        JP MOVETO

LBEG:   CALL CURPOS
        CALL LSTART
        JP MOVETO

LEND:   CALL CURPOS
        CALL LENDP
        JP MOVETO

FTOP:   LD HL,0
        JP MOVETO

FEND:   CALL TLENDE
        EX DE,HL
        JP MOVETO

SETWANT: LD A,1                 ; up/down keep the column of the first one
        LD (VERT),A
        LD A,(VPREV)
        OR A
        RET NZ
        LD A,1
        LD (VPREV),A
        CALL CURPOS
        CALL COLOF
        LD (WANT),HL
        RET

UP:     CALL SETWANT            ; C if on the first line
        CALL CURPOS
        CALL LSTART
        LD A,H
        OR L
        SCF
        RET Z
        DEC HL
        CALL LSTART
UPDN:   CALL GOCOL
        CALL MOVETO
        OR A
        RET

DOWN:   CALL SETWANT            ; C if on the last line
        CALL CURPOS
        CALL NEXTL
        RET C
        JR UPDN

PGDN:   LD A,(TROWS)
        DEC A
        LD B,A
        LD C,0
PD1:    PUSH BC
        CALL DOWN
        POP BC
        JR C,PD2
        INC C
        DJNZ PD1
PD2:    LD A,C                  ; the top line moves as many lines
        OR A
        RET Z
        LD B,C
        LD HL,(TOPL)
PD3:    CALL NEXTL
        DJNZ PD3
        LD (TOPL),HL
        LD B,0
        LD HL,(SCROLL)
        ADD HL,BC
        LD (SCROLL),HL
        RET

PGUP:   LD A,(TROWS)
        DEC A
        LD B,A
        LD C,0
PU1:    PUSH BC
        CALL UP
        POP BC
        JR C,PU2
        INC C
        DJNZ PU1
PU2:    LD A,C
        OR A
        RET Z
        LD B,C
        LD C,0
        LD HL,(TOPL)
PU3:    LD A,H
        OR L
        JR Z,PU4
        DEC HL
        CALL LSTART
        INC C
        DJNZ PU3
PU4:    LD (TOPL),HL
        LD B,0
        LD HL,(SCROLL)
        OR A
        SBC HL,BC
        LD (SCROLL),HL
        RET

; word: letters and digits
ISWORD: CP '0'                  ; NC if A is a word character
        RET C
        CP '9'+1
        CCF
        RET NC
        CP 'A'
        RET C
        CP 'Z'+1
        CCF
        RET NC
        CP 'a'
        RET C
        CP 'z'+1
        CCF
        RET

WORDR:  CALL CURPOS
        CALL WORDRP
        JP MOVETO

WORDRP: CALL TLENDE             ; HL = start of the next word after HL
        LD B,0
WD1:    OR A
        SBC HL,DE
        ADD HL,DE
        JR Z,WD9
        CALL CHARAT
        CALL ISWORD
        JR C,WD2
        INC HL
        LD B,1
        JR WD1
WD2:    OR A
        SBC HL,DE
        ADD HL,DE
        JR Z,WD9
        CALL CHARAT
        CP ' '
        JR Z,WD3
        CP TAB
        JR NZ,WD4
WD3:    INC HL
        LD B,1
        JR WD2
WD4:    LD A,B                  ; on punctuation or a line end: one step
        OR A
        RET NZ
        INC HL
WD9:    RET

WORDL:  CALL CURPOS
        LD B,0
WL1:    LD A,H                  ; back over spaces
        OR L
        JR Z,WL9
        DEC HL
        CALL CHARAT
        CP ' '
        JR Z,WL2
        CP TAB
        JR NZ,WL3
WL2:    LD B,1
        JR WL1
WL3:    INC HL
WL4:    LD A,H                  ; back over a word
        OR L
        JR Z,WL9
        DEC HL
        CALL CHARAT
        CALL ISWORD
        JR C,WL5
        LD B,1
        JR WL4
WL5:    INC HL
        LD A,B
        OR A
        JR NZ,WL9
        DEC HL                  ; on punctuation or a line start: one step
WL9:    JP MOVETO

; ---- find ----
FIND:   XOR A
        LD (TLN),A
FI1:    LD HL,MFIND             ; "Find: " and what is typed so far
        LD DE,MSGB
        LD BC,6
        LDIR
        LD HL,TBUF
        LD A,(TLN)
        LD C,A
        LD B,0
        OR A
        JR Z,FI2
        LDIR
FI2:    XOR A
        LD (DE),A
        LD HL,MSGB
        LD (MSGP),HL
        LD A,1
        LD (PROMPT),A
        CALL SHOW
        CALL GETKEY
        CP CR
        JR Z,FI5
        CP 15h                  ; ^U
        JP Z,NOPROM
        CP ESC
        JP Z,NOPROM
        CP 7Fh
        JR Z,FI3
        CP 8
        JR Z,FI3
        CP ' '
        JR C,FI1
        LD C,A
        LD A,(TLN)
        CP FMAX
        JR NC,FI1
        LD E,A
        LD D,0
        LD HL,TBUF
        ADD HL,DE
        LD (HL),C
        INC A
        LD (TLN),A
        JR FI1
FI3:    LD A,(TLN)
        OR A
        JR Z,FI1
        DEC A
        LD (TLN),A
        JR FI1
FI5:    CALL NOPROM
        LD A,(TLN)              ; RETURN alone: the last string again
        OR A
        JR Z,FNEXT
        LD (FLEN),A
        LD B,A
        LD HL,TBUF
        LD DE,FSTR
FI6:    LD A,(HL)
        CALL UPPER
        LD (DE),A
        INC HL
        INC DE
        DJNZ FI6

; from the cursor on; the cursor goes after the string found
FNEXT:  LD A,(FLEN)
        OR A
        RET Z
        CALL TLENDE
        LD L,A
        LD H,0
        EX DE,HL
        OR A
        SBC HL,DE
        JR C,FNF
        LD (FLAST),HL           ; last position it can start at
        CALL CURPOS
FN1:    PUSH HL
        EX DE,HL
        LD HL,(FLAST)
        OR A
        SBC HL,DE
        POP HL
        JR C,FNF
        CALL MATCH
        JR Z,FN2
        INC HL
        JR FN1
FN2:    LD A,(FLEN)
        LD E,A
        LD D,0
        ADD HL,DE
        JP MOVETO
FNF:    LD HL,MNOTF
        LD (MSGP),HL
        RET

MATCH:  PUSH HL                 ; Z if FSTR is at position HL
        LD DE,FSTR
        LD A,(FLEN)
        LD B,A
MA1:    CALL CHARAT
        CALL UPPER
        LD C,A
        LD A,(DE)
        CP C
        JR NZ,MA2
        INC HL
        INC DE
        DJNZ MA1
MA2:    POP HL
        RET

; ---- help ----
HELP:   CALL CLS
        LD HL,MHELP
HE1:    LD A,(HL)
        OR A
        JR Z,HE2
        CALL OUTC
        INC HL
        JR HE1
HE2:    CALL GETKEY
        JP REDRAW

; ---- the screen ----
SHOW:   CALL ENSURE
        CALL RENDER
        CALL STATUS
        JP DIFF

; choose the top line so that the cursor is on the screen
ENSURE: LD HL,(TOPL)            ; edits may have left it inside a line
        CALL LSTART
        LD (TOPL),HL
        CALL BEFTOP
        JR NC,EN2
        XOR A                   ; above the top: its line becomes the top
        SUB L
        LD C,A
        LD A,0
        SBC A,H
        LD B,A                  ; BC = top - cursor
        LD HL,(GE)
        CALL CNTLF              ; lines between them
        LD A,D
        OR A
        JR NZ,CENTER
        LD A,(TROWS)
        LD B,A
        LD A,E
        CP B
        JR NC,CENTER
        LD HL,(SCROLL)
        OR A
        SBC HL,DE
        LD (SCROLL),HL
        CALL CURPOS
        CALL LSTART
        LD (TOPL),HL
        RET
EN2:    LD B,H                  ; below: count the lines from the top
        LD C,L
        LD HL,(TOPL)
        LD DE,BUF
        ADD HL,DE
        CALL CNTLF
        LD A,(TROWS)
        LD L,A
        LD H,0
        EX DE,HL
        OR A
        SBC HL,DE
        RET C                   ; on the screen
        INC HL                  ; lines to scroll
        LD A,H
        OR A
        JR NZ,CENTER
        LD A,(TROWS)
        LD B,A
        LD A,L
        CP B
        JR NC,CENTER
        LD B,H
        LD C,L
        LD HL,(SCROLL)
        ADD HL,BC
        LD (SCROLL),HL
        LD B,C
        LD HL,(TOPL)
EN3:    CALL NEXTL
        DJNZ EN3
        LD (TOPL),HL
        RET

CENTER: CALL CURPOS             ; far away: the cursor's line in the middle
        CALL LSTART
        LD A,(TROWS)
        SRL A
        LD B,A
CE1:    LD A,H
        OR L
        JR Z,CE2
        DEC HL
        CALL LSTART
        DJNZ CE1
CE2:    LD (TOPL),HL
        LD HL,1000
        LD (SCROLL),HL
        RET

; draw the text into NEW, rows 1..ROWS-1
RENDER: LD HL,NEW
        LD DE,NEW+1
        LD BC,(RC)
        DEC BC
        LD (HL),' '
        LDIR
        CALL CURPOS             ; horizontal offset: keep the cursor inside
        CALL COLOF
        LD (CURCOL),HL
        LD DE,(HOFF)
        OR A
        SBC HL,DE
        JR C,RE1
        LD A,H
        OR A
        JR NZ,RE1
        LD A,(W)
        LD B,A
        LD A,L
        CP B
        JR C,RE2
RE1:    LD HL,(CURCOL)
        LD A,(W)
        SRL A
        LD E,A
        LD D,0
        OR A
        SBC HL,DE
        JR NC,RE1A
        LD HL,0
RE1A:   LD A,L
        AND 0F8h
        LD L,A
        LD (HOFF),HL
RE2:    LD HL,(GS)              ; the text before the gap ends at GS
        LD (SEGEND),HL
        XOR A
        LD (CFND),A
        LD (CROW),A
        LD (CCOL),A
        LD A,1
        LD (RROW),A
        LD A,(COLS)
        LD E,A
        LD D,0
        LD HL,NEW
        ADD HL,DE
        LD (RBASE),HL
        LD HL,(TOPL)            ; at or before the cursor
        LD DE,BUF
        ADD HL,DE
; a row: HL = text, DE = where its next character goes
RROWL:  LD DE,(RBASE)
        LD A,(HOFF)
        LD C,A
        LD A,(HOFF+1)
        OR C
        JR Z,RVIS
        LD BC,(HOFF)            ; columns left of the screen: skip them
RSK:    LD A,B
        OR C
        JR Z,RVIS
        LD A,(SEGEND)
        CP L
        CALL Z,RSEG
        LD A,(HL)
        INC HL
        CP LF
        JR Z,RNL
        CP TAB
        JR Z,RSKT
        DEC BC
        JR RSK
RSKT:   DEC BC                  ; (HOFF is a multiple of 8)
        LD A,C
        AND 7
        JR NZ,RSKT
        JR RSK
RVIS:   LD A,(W)                ; B = columns left on the screen
        LD B,A
RV1:    LD A,(SEGEND)
        CP L
        CALL Z,RSEG
        LD A,(HL)
        INC HL
        CP ' '
        JR C,RVC
        CP 7Fh
        JR NC,RVQ
RV2:    LD (DE),A
        INC DE
        DJNZ RV1
        JR RDRAIN
RVQ:    LD A,'?'
        JR RV2
RVC:    CP LF
        JR Z,RNL
        CP TAB
        JR NZ,RVQ
RVT:    LD A,' '
        LD (DE),A
        INC DE
        DEC B
        JR Z,RDRAIN
        LD A,(W)
        SUB B
        AND 7
        JR NZ,RVT
        JR RV1
RDRAIN: LD A,(SEGEND)           ; the rest of a long line
        CP L
        CALL Z,RSEG
        LD A,(HL)
        INC HL
        CP LF
        JR NZ,RDRAIN
RNL:    LD A,(RROW)
        INC A
        LD (RROW),A
        LD B,A
        LD A,(ROWS)
        CP B
        RET Z
        PUSH HL
        LD HL,(RBASE)
        LD A,(COLS)
        LD E,A
        LD D,0
        ADD HL,DE
        LD (RBASE),HL
        POP HL
        JP RROWL       ; (too far for a JR)

; at the end of a part of the text (the low byte of HL matched): at GS
; the cursor is here and the text goes on at GE; at TEND it ends
RSEG:   LD A,(SEGEND+1)
        CP H
        RET NZ
        LD A,(CFND)
        OR A
        JR NZ,RSEG9
        INC A
        LD (CFND),A
        LD A,(RROW)
        LD (CROW),A
        LD A,(RBASE)            ; column on the screen = DE - RBASE
        CPL
        INC A
        ADD A,E
        LD (CCOL),A
        LD HL,(TEND)
        LD (SEGEND),HL
        LD HL,(GE)
        LD A,(SEGEND)
        CP L
        JR Z,RSEG
        RET
RSEG9:  POP AF                  ; the end of the text: the drawing is done
        RET

; the status line, row 0 of NEW
STATUS: LD HL,STATB
        LD DE,STATB+1
        LD BC,127
        LD (HL),' '
        LDIR
        LD DE,STATB+1
        LD A,(DRVL)
        LD (DE),A
        INC DE
        LD A,':'
        LD (DE),A
        INC DE
        LD HL,FCB+1
        LD B,8
        CALL CPNAME
        LD A,(FCB+9)
        AND 7Fh
        CP ' '
        JR Z,ST1
        LD A,'.'
        LD (DE),A
        INC DE
        LD HL,FCB+9
        LD B,3
        CALL CPNAME
ST1:    LD A,(MODIF)
        OR A
        JR Z,ST2
        LD A,'*'
        LD (DE),A
ST2:    LD DE,STATB+17
        LD HL,MLINE
        CALL PUTSZ
        LD HL,(LINE)
        CALL PUTDEC
        LD DE,STATB+29
        LD HL,MCOL
        CALL PUTSZ
        LD HL,(CURCOL)
        INC HL
        CALL PUTDEC
        LD DE,STATB+MSGCOL
        LD HL,(MSGP)
        LD A,H
        OR L
        CALL NZ,PUTSZ
        XOR A
        LD (PCUR),A
        LD A,(PROMPT)
        OR A
        JR Z,ST3
        LD A,E                  ; the cursor after the question
        SUB STATB & 0FFh
        LD B,A
        LD A,(W)
        DEC A
        CP B
        JR C,ST2A
        LD A,B
ST2A:   LD (PCUR),A
ST3:    LD HL,STATB
        LD DE,NEW
        LD A,(W)
        LD C,A
        LD B,0
        LDIR
        RET

CPNAME: LD A,(HL)               ; B characters of a name, without spaces
        INC HL
        AND 7Fh
        CP ' '
        JR Z,CP1
        LD (DE),A
        INC DE
CP1:    DJNZ CPNAME
        RET

PUTSZ:  LD A,(HL)               ; HL: text ending in 0, to DE
        OR A
        RET Z
        LD (DE),A
        INC HL
        INC DE
        JR PUTSZ

PUTDEC: XOR A                   ; HL in decimal to DE
        LD (PDS),A
        LD (PDV),HL
        LD HL,PDTAB
PD10:   LD C,(HL)
        INC HL
        LD B,(HL)
        INC HL
        LD A,B
        OR C
        JR Z,PD14
        PUSH HL
        LD HL,(PDV)
        LD A,'0'-1
PD11:   INC A
        OR A
        SBC HL,BC
        JR NC,PD11
        ADD HL,BC
        LD (PDV),HL
        POP HL
        CP '0'
        JR NZ,PD13
        LD B,A
        LD A,(PDS)
        OR A
        LD A,B
        JR Z,PD10
PD13:   LD (DE),A
        INC DE
        LD A,1
        LD (PDS),A
        JR PD10
PD14:   LD A,(PDV)
        ADD A,'0'
        LD (DE),A
        INC DE
        RET
PDTAB:  DW 10000,1000,100,10,0

; send NEW to the terminal where it differs from OLD
DIFF:   LD HL,(SCROLL)
        LD A,H
        OR L
        JP Z,DF9
        BIT 7,H
        JR NZ,DFDN
        LD A,H                  ; up by a few lines: LF on the bottom row
        OR A
        JP NZ,DF9
        LD A,(TROWS)
        LD B,A
        LD A,L
        CP B
        JP NC,DF9
        LD (DFK),A
        LD A,(ROWS)
        DEC A
        LD B,A
        LD C,0
        CALL GOTO
        LD A,(DFK)
        LD B,A
DFU1:   LD A,LF
        CALL OUTC
        DJNZ DFU1
        LD A,(DFK)              ; OLD moves up too
        CALL MULC
        LD B,H
        LD C,L
        PUSH BC
        LD HL,(RC)
        OR A
        SBC HL,BC
        PUSH HL
        LD HL,OLD
        ADD HL,BC
        LD DE,OLD
        POP BC
        LDIR
        POP BC
        LD A,' '
        CALL FILL
        JR DFINV0
DFDN:   LD A,(PRSCR)            ; down: ESC I on the top row
        OR A
        JR Z,DF9
        XOR A
        SUB L
        LD L,A
        LD A,0
        SBC A,H
        JR NZ,DF9
        LD A,(TROWS)
        LD B,A
        LD A,L
        CP B
        JR NC,DF9
        LD (DFK),A
        LD BC,0
        CALL GOTO
        LD A,(DFK)
        LD B,A
DFD1:   PUSH BC
        LD HL,PRSCR
        CALL OUTSTR
        POP BC
        DJNZ DFD1
        LD A,(DFK)              ; OLD moves down too
        CALL MULC
        LD B,H
        LD C,L
        PUSH BC
        LD HL,(RC)
        OR A
        SBC HL,BC
        LD B,H
        LD C,L                  ; BC = bytes kept
        LD HL,OLD-1
        ADD HL,BC
        PUSH HL
        LD HL,(RC)
        LD DE,OLD-1
        ADD HL,DE
        EX DE,HL
        POP HL
        LDDR
        POP BC
        LD DE,OLD
        LD A,' '
        CALL FILL
        LD A,(DFK)              ; the old status line is on row k now
        CALL MULC
        LD DE,OLD
        ADD HL,DE
        EX DE,HL
        CALL DFINV
DFINV0: LD DE,OLD
        CALL DFINV
DF9:    LD HL,0
        LD (SCROLL),HL
        XOR A
DFR:    LD (DFROW),A
        CALL KEYRDY
        RET NZ
        LD A,(DFROW)
        CALL DROW
        LD A,(DFROW)
        INC A
        LD B,A
        LD A,(ROWS)
        CP B
        LD A,B
        JR NZ,DFR
        LD A,(PCUR)
        OR A
        JR Z,DFC
        LD C,A
        LD B,0
        JP GOTO
DFC:    LD A,(CROW)
        LD B,A
        LD A,(CCOL)
        LD C,A
        JP GOTO

DFINV:  LD A,(COLS)             ; a row of OLD at DE: unknown, rewrite it
        LD C,A
        LD B,0
        LD A,0FFh
        JP FILL

; row A: send what changed
DROW:   LD (DRR),A
        CALL MULC
        PUSH HL
        LD DE,NEW
        ADD HL,DE
        LD (NP),HL
        POP HL
        LD DE,OLD
        ADD HL,DE
        LD (OP),HL
        LD HL,(NP)              ; first difference
        LD DE,(OP)
        LD A,(W)
        LD B,A
        LD C,0
DR1:    LD A,(DE)
        CP (HL)
        JR NZ,DR2
        INC HL
        INC DE
        INC C
        DJNZ DR1
        RET
DR2:    LD A,C
        LD (DRI),A
        LD A,(W)                ; last difference
        LD C,A
        LD B,0
        LD HL,(NP)
        ADD HL,BC
        EX DE,HL
        LD HL,(OP)
        ADD HL,BC
DR3:    DEC HL
        DEC DE
        DEC C
        LD A,(DE)
        CP (HL)
        JR Z,DR3
        LD A,C
        LD (DRJ),A
        LD HL,(NP)
        CALL TRIM
        LD (DRLN),A
        LD HL,(OP)
        CALL TRIM
        LD (DRLO),A
        XOR A
        LD (DREOL),A
        LD A,(PEOL)             ; clear to end of line, when it saves
        OR A
        JR Z,DR5
        LD A,(DRR)
        OR A
        JR NZ,DR4
        LD A,(PINV)             ; (not on an inverse status line)
        OR A
        JR NZ,DR5
DR4:    LD A,(DRLN)
        LD B,A
        LD A,(DRLO)
        CP B
        JR C,DR5
        JR Z,DR5
        LD A,(DRJ)
        CP B
        JR C,DR5
        LD A,B
        LD (DREND),A
        LD A,1
        LD (DREOL),A
        JR DR6
DR5:    LD A,(DRJ)
        INC A
        LD (DREND),A
DR6:    LD A,(DRI)              ; columns i .. end-1
        LD C,A
        LD A,(DREND)
        SUB C
        JR Z,DR8
        JR C,DR8
        LD B,A
        PUSH BC
        LD A,(DRR)
        LD B,A
        CALL GOTO
        LD A,(DRR)
        OR A
        LD HL,PINV
        CALL Z,OUTSTR
        POP BC
        LD A,(TC)
        ADD A,B
        LD (TC),A
        LD HL,(NP)
        LD E,C
        LD D,0
        ADD HL,DE
DR7:    LD A,(HL)
        CALL OUTC
        INC HL
        DJNZ DR7
        LD A,(DRR)
        OR A
        LD HL,PNORM
        CALL Z,OUTSTR
DR8:    LD A,(DREOL)
        OR A
        JR Z,DR9
        LD A,(DRI)
        LD C,A
        LD A,(DREND)
        CP C
        JR Z,DR8G
        JR NC,DR8A
DR8G:   LD A,(DRR)              ; nothing written: go to the first change
        LD B,A
        CALL GOTO
DR8A:   LD HL,PEOL
        CALL OUTSTR
DR9:    LD HL,(NP)
        LD DE,(OP)
        LD A,(COLS)
        LD C,A
        LD B,0
        LDIR
        RET

TRIM:   LD A,(W)                ; A = length of row HL without end spaces
        LD C,A
        LD B,0
        ADD HL,BC
TR1:    LD A,C
        OR A
        RET Z
        DEC HL
        LD A,(HL)
        CP ' '
        LD A,C
        RET NZ
        DEC C
        JR TR1

; ---- files ----
LOAD:   LD DE,FCB
        LD C,15
        CALL BDOS
        INC A
        JR NZ,LO1
        LD HL,MNEW
        LD (MSGP),HL
        RET
LO1:    LD DE,WBUF
        LD C,26
        CALL BDOS
LO2:    LD DE,FCB
        LD C,20
        CALL BDOS
        OR A
        JR NZ,LO9
        LD HL,WBUF
        LD B,128
LO3:    LD A,(HL)
        INC HL
        CP EOF
        JR Z,LO9
        CP CR
        JR Z,LO4
        PUSH HL
        LD HL,(GS)
        LD DE,(GE)
        OR A
        SBC HL,DE
        ADD HL,DE
        JR Z,LOBIG
        LD (HL),A
        INC HL
        LD (GS),HL
        POP HL
LO4:    DJNZ LO3
        JR LO2
LO9:    LD HL,(GS)              ; count the lines, cursor to the start
        LD DE,BUF
        OR A
        SBC HL,DE
        LD B,H
        LD C,L
        EX DE,HL
        CALL CNTLF
        INC DE
        LD (LINE),DE
        LD HL,0
        JP MOVETO
LOBIG:  LD DE,MBIG
        LD C,9
        CALL BDOS
        JP 0

; write NAME.$$$, then NAME.TYP becomes NAME.BAK and NAME.$$$ NAME.TYP
SAVE:   LD DE,TFCB
        LD HL,TDOL
        CALL MKFCB
        LD DE,TFCB
        LD C,19
        CALL BDOS
        LD DE,TFCB
        LD C,22
        CALL BDOS
        INC A
        JR NZ,SV1
        LD HL,MDIR
        LD (MSGP),HL
        SCF
        RET
SV1:    LD DE,WBUF
        LD C,26
        CALL BDOS
        XOR A
        LD (WCNT),A
        LD HL,BUF
        LD DE,(GS)
        CALL WRANGE
        JR C,SVFULL
        LD HL,(GE)
        LD DE,(TEND)
        CALL WRANGE
        JR C,SVFULL
SV2:    LD A,(WCNT)             ; ^Z to the end of the last record
        OR A
        JR Z,SV3
        LD A,EOF
        CALL WBYTE
        JR C,SVFULL
        JR SV2
SV3:    LD DE,TFCB
        LD C,16
        CALL BDOS
        INC A
        JR Z,SVFULL
        LD DE,BFCB
        LD HL,TBAK
        CALL MKFCB
        LD DE,BFCB
        LD C,19
        CALL BDOS
        LD HL,FCB               ; NAME.TYP -> NAME.BAK
        LD DE,BFCB
        CALL RENAME
        LD HL,TFCB              ; NAME.$$$ -> NAME.TYP
        LD DE,FCB
        CALL RENAME
        XOR A
        LD (MODIF),A
        LD HL,MSAVED
        LD (MSGP),HL
        OR A
        RET
SVFULL: LD DE,TFCB
        LD C,16
        CALL BDOS
        LD DE,TFCB
        LD C,19
        CALL BDOS
        LD HL,MDFULL
        LD (MSGP),HL
        SCF
        RET

RENAME: PUSH DE                 ; file HL gets the name of file DE
        LD DE,RFCB
        CALL RN1
        POP HL
        CALL RN1
        LD DE,RFCB
        LD C,23
        JP BDOS
RN1:    LD BC,12                ; drive, name, type, then 4 zeros
        LDIR
        XOR A
        LD B,4
RN2:    LD (DE),A
        INC DE
        DJNZ RN2
        RET

MKFCB:  PUSH HL                 ; DE = FCB of the file, type HL
        LD HL,FCB
        LD BC,9
        LDIR
        POP HL
        LD BC,3
        LDIR
        LD B,24
        XOR A
MF1:    LD (DE),A
        INC DE
        DJNZ MF1
        RET

WRANGE: OR A                    ; text HL..DE-1 to the file; C on error
        SBC HL,DE
        ADD HL,DE
        RET Z
        LD A,(HL)
        INC HL
        PUSH HL
        PUSH DE
        CP LF
        JR NZ,WR2
        LD A,CR
        CALL WBYTE
        JR C,WR3
        LD A,LF
WR2:    CALL WBYTE
WR3:    POP DE
        POP HL
        RET C
        JR WRANGE

WBYTE:  LD C,A                  ; A to the record; written when full
        LD A,(WCNT)
        LD E,A
        LD D,0
        LD HL,WBUF
        ADD HL,DE
        LD (HL),C
        INC A
        LD (WCNT),A
        CP 128
        JR Z,WB1
        OR A
        RET
WB1:    XOR A
        LD (WCNT),A
        LD DE,TFCB
        LD C,21
        CALL BDOS
        OR A
        RET Z
        SCF
        RET

; ---- texts ----
TDOL:   DB '$$$'
TBAK:   DB 'BAK'
MUSAGE: DB 'EDIT 1.0 - full screen text editor',CR,LF
        DB 'Usage: EDIT name.typ [/80]',CR,LF,'$'
MBIG:   DB 'File too big for memory',CR,LF,'$'
MKPRE:  DB '^K',0
MQPRE:  DB '^Q',0
MLINE:  DB 'Line ',0
MCOL:   DB 'Col ',0
MNEW:   DB 'New file',0
MSAVED: DB 'Saved',0
MNOTF:  DB 'Not found',0
MFULL:  DB 'Memory full',0
MDFULL: DB 'Disk full: not saved',0
MDIR:   DB 'Directory full: not saved',0
MABAN:  DB 'Abandon changes (Y/N)? ',0
MFIND:  DB 'Find: '
MHELP:  DB 'EDIT 1.0   (^ = CTRL)',CR,LF,CR,LF
        DB 'Cursor  ^E up   ^X down   ^S left   ^D right   (or arrows)',CR,LF
        DB '        ^A word left      ^F word right',CR,LF
        DB '        ^R page up        ^C page down',CR,LF
        DB '        ^QS line start    ^QD line end',CR,LF
        DB '        ^QR file start    ^QC file end',CR,LF
        DB 'Delete  DEL left   ^G right   ^T word   ^Y line',CR,LF
        DB '        ^QY to the end of the line',CR,LF
        DB 'Insert  RETURN new line   ^N split line   TAB',CR,LF
        DB 'Find    ^QF find          ^L find again',CR,LF
        DB 'File    ^KS save          ^KX save and exit',CR,LF
        DB '        ^KQ quit',CR,LF,CR,LF
        DB 'Press a key',0

; ---- memory ----
; Work areas: not in the .COM file, so only addresses (each label
; is the one before it plus that one's size), up to BUF.
BSSBASE:
NEW:    EQU BSSBASE   ; the screen as it should be
OLD:    EQU NEW + MAXR*MAXC   ; the screen as the terminal shows it
STATB:  EQU OLD + MAXR*MAXC
WBUF:   EQU STATB + 128
FCB:    EQU WBUF + 128
TFCB:   EQU FCB + 36
BFCB:   EQU TFCB + 36
RFCB:   EQU BFCB + 36
MSGB:   EQU RFCB + 36
TBUF:   EQU MSGB + 32
FSTR:   EQU TBUF + FMAX
VARS:   EQU FSTR + FMAX
ROWS:   EQU VARS
TROWS:  EQU ROWS + 1   ; text rows = ROWS-1
COLS:   EQU TROWS + 1
W:      EQU COLS + 1   ; columns used = COLS-1
RC:     EQU W + 1   ; ROWS*COLS
GS:     EQU RC + 2
GE:     EQU GS + 2
TEND:   EQU GE + 2
TOPL:   EQU TEND + 2   ; position of the top text line
LINE:   EQU TOPL + 2   ; line of the cursor
HOFF:   EQU LINE + 2   ; first column shown
WANT:   EQU HOFF + 2
CURCOL: EQU WANT + 2
SCROLL: EQU CURCOL + 2   ; lines the text moved up since the last draw
MSGP:   EQU SCROLL + 2
MODIF:  EQU MSGP + 2
VERT:   EQU MODIF + 1
VPREV:  EQU VERT + 1
PROMPT: EQU VPREV + 1
PCUR:   EQU PROMPT + 1
DRVL:   EQU PCUR + 1
TR:     EQU DRVL + 1   ; terminal cursor row,
TC:     EQU TR + 1   ;   column (TR=FFh: unknown)
CROW:   EQU TC + 1
CCOL:   EQU CROW + 1
CFND:   EQU CCOL + 1
RROW:   EQU CFND + 1
RBASE:  EQU RROW + 1
SEGEND: EQU RBASE + 2
DFK:    EQU SEGEND + 2
DFROW:  EQU DFK + 1
DRR:    EQU DFROW + 1
DRI:    EQU DRR + 1
DRJ:    EQU DRI + 1
DRLN:   EQU DRJ + 1
DRLO:   EQU DRLN + 1
DREND:  EQU DRLO + 1
DREOL:  EQU DREND + 1
NP:     EQU DREOL + 1
OP:     EQU NP + 2
PDS:    EQU OP + 2
PDV:    EQU PDS + 1
TLN:    EQU PDV + 2
FLEN:   EQU TLN + 1
FLAST:  EQU FLEN + 1
WCNT:   EQU FLAST + 2
VEND:   EQU WCNT + 1
                        ; (256 bytes of stack)
STACK:  EQU VEND + 256
BUF:    EQU STACK

