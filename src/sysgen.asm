; =====================================================================
; SYSGEN.COM - Timex-Modified DRI System Generator
; =====================================================================
;
; DRI SYSGEN Version 2.0, modified by TMX Portugal for FDD3000.
; Reads/writes CP/M system tracks (2 tracks, 32 sectors each).
; Sequential sector table (no interleave on system tracks).
;
; Identical in A1.1 and A1.2 (A1.3: see BIOS_WRITE): SYSGEN only talks to the CBIOS (SETTRK 0
; and 1), and the CBIOS decides where those tracks are -- cylinders 0
; and 1 (A1.1), or cylinder 0 side 0 and side 1 (A1.2), which is where
; the IPL and WBOOT read them.
;
; =====================================================================

	include "cpm_equs.inc"


	org 00100h


; =====================================================================
; SYSGEN.COM - Timex-Modified DRI System Generator
; =====================================================================
;
; Binary:  SYSGEN.COM (1024 bytes, both configurations)
; Origin:  0100h (CP/M TPA)
; Base:    DRI SYSGEN Version 2.0, modified for FDD3000
;
; Reads CP/M system tracks (CCP+BDOS+CBIOS) from a source disk and
; writes them to a destination disk. The Timex modifications are:
;   - NTRKS=2 (FDD3000 uses 2 system tracks, not DRI's variable)
;   - NSECTS=32 (32 logical sectors/track = 16 physical x 256B)
;   - XLATE table: 32 sequential entries (1-32, no interleave)
;     because system tracks are read by IPL/WBOOT sequentially
;   - JP target shifted from 0278h to 0281h (+9 bytes)
;
; Uses CBIOS BIOS calls (via JP table at page 0) for disk I/O:
;   SELDSK, SETTRK, SETSEC, SETDMA, READ, WRITE, HOME
;
; =====================================================================
	jp SYSGEN_MAIN		;0100

; BLOCK 'header_data' (start 0x0103 end 0x016d)
header_data_first:

; =====================================================================
; HEADER DATA (0103h-016Ch)
; =====================================================================
; Copyright string, disk parameters, and sector translation table.
; The sequential XLATE table (1,2,3,...,32) means SYSGEN writes
; system tracks in physical sector order -- no interleave applied.
; This matches the IPL's sequential read at boot time.
; ---------------------------------------------------------------------
	defm "COPYRIGHT (C) 1978, DIGITAL RESEARCH "	;0103
NTRKS:	; System tracks count (2)
	defb 002h	;0128
NSECTS:	; Logical sectors per track (32)
	defb 020h	;0129
XLATE:	; Sector translate table: 32 entries, sequential 1-32
	defb 001h, 002h, 003h, 004h, 005h, 006h, 007h, 008h	;012a
	defb 009h, 00Ah, 00Bh, 00Ch, 00Dh, 00Eh, 00Fh, 010h	;0132
	defb 011h, 012h, 013h, 014h, 015h, 016h, 017h, 018h	;013a
	defb 019h, 01Ah, 01Bh, 01Ch, 01Dh, 01Eh, 01Fh, 020h	;0142
	defb 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h	;014a
	defb 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h	;0152
	defb 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h	;015a
	defb 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h	;0162
XLATE_LOOKUP:	; Look up physical sector from XLATE table
	defb 06Fh, 026h	;016a
header_data_last:
	defb 000h	;016c
	add hl,hl		;016d
	add hl,hl		;016e
	add hl,hl		;016f
	add hl,hl		;0170
	add hl,hl		;0171
	add hl,hl		;0172
	add hl,hl		;0173
	ret			;0174
CONIN:	; Console input: BDOS func 1
	ld c,001h		; BDOS func 1: read one keypress
	call BDOS_VEC		;0177
	cp 061h			; lowercase "a" (61h) — is the char lowercase?
	ret c			;017c
	cp 07bh			; lowercase "z"+1 (7Bh) — above lowercase range?
	ret nc			;017f
	and 05fh		; force uppercase by clearing bit 5
	ret			;0182
CONOUT:	; Console output: BDOS func 2, char in E
	ld e,a			; move char to E for BDOS call convention
	ld c,002h		; BDOS func 2: console output
	call BDOS_VEC		;0186
	ret			;0189
CRLF:	; Print CR+LF
	ld a,00dh		; CR (0Dh) = carriage return
	call CONOUT		;018c
	ld a,00ah		; LF (0Ah) = line feed
	call CONOUT		;0191
	ret			;0194
PRINT_MSG:	; Print $-string at HL + CR/LF
	push hl			;0195
	call CRLF		;0196
	pop hl			;0199
PRINT_LOOP:	; PRINT_MSG inner loop: output chars until 00h terminator
	ld a,(hl)		;019a
	or a			; NUL terminator? -> done printing
	ret z			;019c
	push hl			;019d
	call CONOUT		;019e
	pop hl			;01a1
	inc hl			;01a2
	jp PRINT_LOOP		;01a3
BIOS_SELDSK:	; BIOS SELDSK: LD HL,(0001h)+18h, JP (HL)
	ld c,a			; C = drive number for BIOS SELDSK
	ld hl,(WBOOT_VEC+1)		; get WBOOT JP target -> HL = CBIOS base + 3
	ld de,00018h		; SELDSK is at WBOOT+24 (18h) in the BIOS JP table
	add hl,de		;01ad
	jp (hl)			;01ae
BIOS_SETTRK:	; BIOS SETTRK: LD HL,(0001h)+1Bh, JP (HL)
	ld hl,(WBOOT_VEC+1)		;01af
	ld de,0001bh		; SETTRK is at WBOOT+27 (1Bh)
	add hl,de		;01b5
	jp (hl)			;01b6
BIOS_SETSEC:	; BIOS SETSEC: LD HL,(0001h)+1Eh, JP (HL)
	ld hl,(WBOOT_VEC+1)		;01b7
	ld de,0001eh		; SETSEC is at WBOOT+30 (1Eh)
	add hl,de		;01bd
	jp (hl)			;01be
BIOS_SETDMA:	; BIOS SETDMA: LD HL,(0001h)+21h, JP (HL)
	ld hl,(WBOOT_VEC+1)		;01bf
	ld de,00021h		; SETDMA is at WBOOT+33 (21h)
	add hl,de		;01c5
	jp (hl)			;01c6
BIOS_READ:	; BIOS READ:   LD HL,(0001h)+24h, JP (HL)
	ld hl,(WBOOT_VEC+1)		;01c7
	ld de,00024h		; READ is at WBOOT+36 (24h)
	add hl,de		;01cd
	jp (hl)			;01ce
BIOS_WRITE:	; BIOS WRITE:  LD HL,(0001h)+27h, JP (HL)
	ld hl,(WBOOT_VEC+1)		;01cf
	ld de,00027h		; WRITE is at WBOOT+39 (27h)
	add hl,de		;01d5
	jp (hl)			;01d6
BIOS_SECTRAN:	; BIOS SECTRAN: LD HL,(0001h)+2Dh, JP (HL)
	ld hl,(WBOOT_VEC+1)		;01d7
	ld de,0002dh		; SECTRAN is at WBOOT+45 (2Dh)
	add hl,de		;01dd
	ld de,XLATE		; DE = XLATE table address for SECTRAN
	jp (hl)			;01e1
SG_BDOS_READ:	; BDOS func 14h: read sequential
	ld c,014h		;01e2
	jp BDOS_VEC		;01e4
SG_BDOS_OPEN:	; BDOS func 0Fh: open file
	ld c,00fh		;01e7
	jp BDOS_VEC		;01e9
INIT_READ:	; Init read: set load address 0900h, first-sector flag
	ld hl,00900h		; system image loads at 0900h in TPA
	ld (DMA_PTR),hl		;01ef
	ld a,0ffh		; FFh: will wrap to 0 on first INC = track 0
	ld (TRK_COUNTER),a		;01f4
NEXT_TRACK:	; Advance track counter, check if all NTRKS done
	ld hl,TRK_COUNTER		;01f7
	inc (hl)		; advance to next track (0,1,...)
	ld a,(NTRKS)		; NTRKS = 2: tracks 0 and 1 hold the system
	cp (hl)			; all system tracks processed?
	jp z,RET_STUB		;01ff
	ld c,(hl)		;0202
	call BIOS_SETTRK		;0203
	ld a,0ffh		; FFh: will wrap to 0 on first INC = sector 0
	ld (SEC_COUNTER),a		;0208
NEXT_SECTOR:	; Advance sector counter, check if all NSECTS done
	ld a,(NSECTS)		; NSECTS = 32 logical sectors per track
	ld hl,SEC_COUNTER		;020e
	inc (hl)		; advance to next sector
	cp (hl)			; all sectors on this track done?
	jp z,DO_WRITE_SETUP		;0213
	ld hl,SEC_COUNTER		;0216
	ld c,(hl)		;0219
	ld b,000h		; B=0: high byte of 16-bit sector number
	push bc			;021c
	call BIOS_SECTRAN		; translate logical sector via XLATE table
	ld c,l			;0220
	call BIOS_SETSEC		; tell BIOS which physical sector to access
	pop bc			;0224
	ld a,c			;0225
	sub b			;0226
	call XLATE_LOOKUP		;0227
	ex de,hl		;022a
	ld hl,(DMA_PTR)		; compute DMA address = base + (sector * 128)
	add hl,de		;022e
	ld b,h			;022f
	ld c,l			;0230
	call BIOS_SETDMA		; tell BIOS where to put/get the data
	xor a			; clear retry counter for this sector
	ld (RETRY_COUNTER),a		;0235
CHECK_IO_ERR:	; Check I/O error: if retries < 10 -> retry, else fail
	ld a,(RETRY_COUNTER)		;0238
	cp 00ah			; 10 retries exhausted? (NTENT = 10)
	jp c,RETRY_IO		;023d
	ld hl,STR_PERMERR		; print "PERMANENT ERROR, TYPE RETURN TO IGNORE"
	call PRINT_LOOP		;0243
	call CONIN		;0246
	cp 00dh			; ENTER pressed? (0Dh) -> ignore error, continue
	jp nz,SG_CLEANUP		; not ENTER -> give up, return to CP/M
	call CRLF		;024e
	jp NEXT_SECTOR		;0251
RETRY_IO:	; Increment retry counter, re-attempt read or write
	inc a			;0254
	ld (RETRY_COUNTER),a		;0255
	ld a,(DMA_PAGE)		; DMA_PAGE: 0 = reading from source, 1 = writing to dest
	or a			; zero means source disk -> read sector
	jp z,DO_READ		;025c
	if MIXED
	ld c,001h		; A1.3: "directory" write, so the CBIOS writes
				; each sector at once -- a sector left in its
				; buffer is dropped by the warm boot that ends
				; SYSGEN, and A1.3 needs the last one (FE00h)
	endif
	call BIOS_WRITE		; non-zero means dest disk -> write sector
	jp CHECK_READ_OK		;0262
DO_READ:	; Call BIOS READ, check return status
	call BIOS_READ		;0265
CHECK_READ_OK:	; Z=success -> next sector, NZ=error -> retry
	or a			; BIOS READ/WRITE returns 0 = success, NZ = error
	jp z,NEXT_SECTOR		;0269
	jp CHECK_IO_ERR		;026c
DO_WRITE_SETUP:	; Write path: translate sector, set DMA, call BIOS WRITE
	ld a,(NSECTS)		; compute total DMA offset: NSECTS * sector_size
	call XLATE_LOOKUP		;0272
	ex de,hl		;0275
	ld hl,(DMA_PTR)		;0276
	add hl,de		;0279
	ld (DMA_PTR),hl		; advance DMA pointer past this track's data
	jp NEXT_TRACK		;027d
RET_STUB:	; Bare RET (end of subroutine chain)
	ret			;0280
SYSGEN_MAIN:	; Entry: print banner, prompt for source drive

; =====================================================================
; MAIN CODE (0281h onwards)
; =====================================================================
; Prompts for source and destination drives, reads/writes system
; tracks using BIOS calls. Error handling with retry prompt.
; All BIOS calls go through the JP table installed at warm boot:
;   WBOOT+24 = SELDSK, +27 = SETTRK, +30 = SETSEC,
;   +33 = SETDMA, +36 = READ, +39 = WRITE
; ---------------------------------------------------------------------
	ld sp,STACK_AREA		; stack at end of TPA (local stack for SYSGEN)
	ld hl,strings1_first	; print "SYSGEN VER 2.0" banner
	call PRINT_LOOP		;0287
	ld a,(0005dh)		; check FCB at 5Dh: was a filename given on command line?
	cp 020h			; space (20h) = no filename -> prompt for source drive
	jp z,SG_PROMPT_SRC		;028f
	ld de,FCB		; DE = default FCB at 5Ch for BDOS open
	call SG_BDOS_OPEN		;0295
	inc a			; BDOS open returns FFh on failure, INC A makes it 0
	jp nz,SG_OPEN_CPM_SYS		;0299
	ld hl,STR_NO_SOURCE		; no CPM.SYS file -> print error
	call PRINT_MSG		;029f
	jp SG_CLEANUP		;02a2
SG_OPEN_CPM_SYS:	; Try to open CPM.SYS file as source (alternative path)
	xor a			;02a5
	ld (0007ch),a		; clear FCB current record (start reading from beginning)
	ld c,010h		; C = 16 sectors to read (16 x 128 = 2048 = one track)
SG_READ_FILE:	; Read CPM.SYS sectors into load area
	push bc			;02ab
	ld de,FCB		;02ac
	call SG_BDOS_READ		; read one 128-byte record from CPM.SYS
	pop bc			;02b2
	or a			; BDOS read returns 0 = success, NZ = EOF/error
	jp nz,SG_FILE_SHORT		;02b4
	dec c			; decrement sector count
	jp nz,SG_READ_FILE		;02b8
	ld hl,00900h		; 0900h = MODULE load address
SG_FILE_LOADED:	; File loaded, compute sector count
	push hl			;02be
	ld b,h			;02bf
	ld c,l			;02c0
	call BIOS_SETDMA		; set DMA to current load position
	ld de,FCB		;02c4
	call SG_BDOS_READ		; read next record from CPM.SYS
	pop hl			;02ca
	or a			; NZ = EOF reached -> file loaded, go to dest prompt
	jp nz,SG_PROMPT_DST		;02cc
	ld de,DMA_DEFAULT		; advance by 128 bytes (one CP/M record)
	add hl,de		;02d2
	jp SG_FILE_LOADED		;02d3
SG_FILE_SHORT:	; Source file incomplete: print error
	ld hl,STR_INCOMPLETE		;02d6
	call PRINT_MSG		;02d9
	jp SG_CLEANUP		;02dc
SG_PROMPT_SRC:	; Print "SOURCE DRIVE NAME" prompt
	ld hl,STR_SOURCE		;02df
	call PRINT_MSG		;02e2
	call CONIN		;02e5
	cp 00dh			; ENTER (0Dh) = skip source, go straight to dest prompt
	jp z,SG_PROMPT_DST		;02ea
	sub 041h		; subtract "A" (41h) to get drive number 0-3
	cp 004h			; must be < 4 (drives A-D only)
	jp c,SG_SRC_SELECTED		;02f1
	call SG_NO_SOURCE		;02f4
	jp SG_PROMPT_SRC		;02f7
SG_SRC_SELECTED:	; Source drive selected: store letter, build prompt string
	add a,041h		; convert drive 0-3 back to letter A-D for display
	ld (SRC_DRV_CHAR),a		; patch drive letter into "SOURCE ON X" prompt string
	sub 041h		; convert back to drive number for BIOS call
	call BIOS_SELDSK		;0301
	call CRLF		;0304
	ld hl,STR_SOURCE_ON		;0307
	call PRINT_LOOP		;030a
	call CONIN		;030d
	cp 00dh			;0310
	jp nz,SG_CLEANUP		;0312
	call CRLF		;0315
	xor a			;0318
	ld (DMA_PAGE),a		; DMA_PAGE = 0: read mode (source disk)
	call INIT_READ		; call INIT_READ -> read all system tracks
	ld hl,STR_COMPLETE		;031f
	call PRINT_LOOP		;0322
SG_PROMPT_DST:	; Print "DESTINATION DRIVE NAME" prompt
	ld hl,STR_DEST		;0325
	call PRINT_MSG		;0328
	call CONIN		;032b
	cp 00dh			; ENTER = done, return to CP/M
	jp z,SG_CLEANUP		;0330
	sub 041h		; subtract "A" to get drive number
	cp 004h			; validate range A-D (0-3)
	jp c,SG_DST_SELECTED		;0337
	call SG_NO_SOURCE		;033a
	jp SG_PROMPT_DST		;033d
SG_DST_SELECTED:	; Dest drive selected: store letter, build prompt string
	add a,041h		; convert drive 0-3 to letter for display
	ld (DST_DRV_CHAR),a		; patch into "DESTINATION ON X" prompt string
	sub 041h		;0345
	call BIOS_SELDSK		;0347
	ld hl,STR_DEST_ON		;034a
	call PRINT_MSG		;034d
	call CONIN		;0350
	cp 00dh			;0353
	jp nz,SG_CLEANUP		;0355
	call CRLF		;0358
	ld hl,DMA_PAGE		;035b
	ld (hl),001h		; DMA_PAGE = 1: write mode (destination disk)
	call INIT_READ		; call INIT_READ -> write all system tracks (despite the name!)
	ld hl,STR_COMPLETE		;0363
	call PRINT_LOOP		;0366
	jp SG_PROMPT_DST		;0369
SG_CLEANUP:	; Select drive A, print CR/LF, return to CP/M
	ld a,000h		; select drive A before returning to CP/M
	call BIOS_SELDSK		;036e
	call CRLF		;0371
	jp WBOOT_VEC		; warm boot: return to CCP
SG_NO_SOURCE:	; No source file found (can't read system tracks)
	ld hl,STR_INVALID		;0377
	call PRINT_MSG		;037a
	ret			;037d

; BLOCK 'strings1' (start 0x037e end 0x04b0)
strings1_first:

; =====================================================================
; STRING DATA ($-terminated messages)
; =====================================================================
	defm "SYSGEN VER 2.0"	;037e
	defb 000h	;038c  NUL
STR_SOURCE:	; "SOURCE DRIVE NAME (OR RETURN TO SKIP)"
	defm "SOURCE DRIVE NAME (OR RETURN TO SKIP)"	;038d
	defb 000h	;03b2  NUL
STR_SOURCE_ON:	; "SOURCE ON X, THEN TYPE RETURN"
	defm "SOURCE ON "	;03b3
SRC_DRV_CHAR:	; Source drive letter patched into "SOURCE ON X" string
	defb 000h	;03bd  NUL
	defm ", THEN TYPE RETURN"	;03be
	defb 000h	;03d0  NUL
STR_DEST:	; "DESTINATION DRIVE NAME (OR RETURN TO REBOOT)"
	defm "DESTINATION DRIVE NAME (OR RETURN TO REBOOT)"	;03d1
	defb 000h	;03fd  NUL
STR_DEST_ON:	; "DESTINATION ON X, THEN TYPE RETURN"
	defm "DESTINATION ON "	;03fe
DST_DRV_CHAR:	; Dest drive letter patched into "DESTINATION ON X" string
	defb 000h	;040d  NUL
	defm ", THEN TYPE RETURN"	;040e
	defb 000h	;0420  NUL
STR_PERMERR:	; "PERMANENT ERROR, TYPE RETURN TO IGNORE"
	defm "PERMANENT ERROR, TYPE RETURN TO IGNORE"	;0421
	defb 000h	;0447  NUL
STR_COMPLETE:	; "FUNCTION COMPLETE"
	defm "FUNCTION COMPLETE"	;0448
	defb 000h	;0459  NUL
STR_INVALID:	; "INVALID DRIVE NAME (USE A, B, C, OR D)"
	defm "INVALID DRIVE NAME (USE A, B, C, OR D)"	;045a
	defb 000h	;0480  NUL
STR_NO_SOURCE:	; "NO SOURCE FILE ON DISK"
	defm "NO SOURCE FILE ON DISK"	;0481
	defb 000h	;0497  NUL
STR_INCOMPLETE:	; "SOURCE FILE INCOMPLETE"
	defm "SOURCE FILE INCOMPLETE"	;0498
	defb 000h	;04ae  NUL
strings1_last:
	defb 000h	;04af
TRK_COUNTER:	; Current track counter (0 to NTRKS-1)
	nop			;04b0
SEC_COUNTER:	; Current sector counter (0 to NSECTS-1)
	nop			;04b1
DMA_PAGE:	; Current DMA page (high byte of load address)
	nop			;04b2
DMA_PTR:	; DMA pointer (2 bytes, current load address)
	nop			;04b3
	nop			;04b4
RETRY_COUNTER:	; I/O retry counter (0..10)
	nop			;04b5
	nop			;04b6
	nop			;04b7
	nop			;04b8
	nop			;04b9
	nop			;04ba
	nop			;04bb
	nop			;04bc
	nop			;04bd
	nop			;04be
	nop			;04bf
	nop			;04c0
	nop			;04c1
	nop			;04c2
	nop			;04c3
	nop			;04c4
	nop			;04c5
	nop			;04c6
	nop			;04c7
	nop			;04c8
	nop			;04c9
	nop			;04ca
	nop			;04cb
	nop			;04cc
	nop			;04cd
	nop			;04ce
	nop			;04cf
	nop			;04d0
	nop			;04d1
	nop			;04d2
	nop			;04d3
	nop			;04d4
	nop			;04d5
STACK_AREA:	; Local stack (top grows downward)

; --- Record padding from 04D6h to end of file ---
; (CP/M record filler, not meaningful code or data)

; =====================================================================
; Pad to 1024 bytes (8 records) with ^Z, as in the original file
; =====================================================================
SYSGEN_END:
	defs 0500h - SYSGEN_END, 01Ah
