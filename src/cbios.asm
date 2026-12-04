; =====================================================================
; cbios.asm -- CBIOS for Timex FDD3000 CP/M 2.2
; =====================================================================
;
; A1.1  TMX Portugal, 29 October 1985, updated 3 June 1986 ("Versao
;       para densidade dupla"): 40 cylinders, single sided, 1 KB blocks.
; A1.2  80DS: 80 cylinders, double sided, 4 KB blocks.  Same code, plus
;       a cylinder/side fold in front of every seek (see FOLD).
; A1.3  A1.2 plus 40-track A1.1 disks in any drive (MIXED): the format
;       of each disk is found when the drive is logged in (DETECT).
;
; Built from the original source (ref/CBIOS.MAC) and an annotated
; disassembly of the A1.1 system tracks.  The A1.1 configuration
; reassembles to the original 2304 bytes exactly (`make verify`), so
; every byte that differs in A1.2 comes from an `if NSIDES == 2` or
; `if REV >= 12` block below.
;
; The FDD3000 runs CP/M on its own Z80A.  The console is the TC2068,
; reached through a 4-bit handshake on port 2Fh (TXBYTE / RXBYTE);
; the FD1770 interrupts through RST 38h (IM 1); a write-only latch at
; E0h (HRD) selects drive, side, density and the IN USE line.
;
; Disk I/O is deblocked: the BDOS works in 128-byte records, the disk
; in 256-byte sectors.  READ / WRITE keep one physical sector in BLBUFF
; (drive / track / sector in BLDRIV / BLPIST / BLSECT, dirty flag
; BLALT) and write it back lazily -- except directory writes, which are
; flushed at once.
;
; Memory map (A1.1; A1.2 shifts everything after the code up a little):
;   F600h  jump table, sign-on, code
;   FC31h  messages, SECTBO, DPB, DPHs, SIOTAB
;   FCD6h  variables, BLBUFF (256), BIOS stack (32)
;   FE11h  DIRBUF, ALL0-3, CHK0-3, ERRORD   (RAM only, not on disk)
; The IPL loads F600h-FDFFh; the system tracks hold F600h-FEFFh.
;
; =====================================================================

	include	"cpm_equs.inc"

	org	CBIOS_BASE

; =====================================================================
; BIOS JUMP TABLE -- the 17 CP/M 2.2 entry points
; =====================================================================
	jp	BOOT
WBOOT_JP:
	jp	WBOOT
	jp	CONST
	jp	CONIN
	jp	CONOUT
	jp	LIST
	jp	PUNCH
	jp	READER
	jp	HOME
	jp	SELDSK
	jp	SETTRK
	jp	SETSEC
	jp	SETDMA
	jp	READ
	jp	WRITE
	jp	LISTST
	jp	SECTRAN

; =====================================================================
; SIGN-ON -- VT52: ESC H (home), ESC J (clear to end of screen)
; =====================================================================
; A1.3 keeps it in the sector buffer instead (see BLBUFF): it is
; printed once, before the first disk access.
	if MIXED == 0
SIGNON:
	defb	ESC, "H", ESC, "J"
	defm	"CP/M Version 2.2"
	defb	CR, LF
	defm	"Copyright by DIGITAL RESEARCH, Inc."
	defb	CR, LF, LF
	if REV >= 12
	defm	"Cbios Version A1.2 80DS (80 tracks, 2 sides)"
	defb	CR, LF
	defm	"based on Cbios A1.1 Copyright by TMX PORTUGAL"
	defb	CR, LF, LF
	else
	defm	"Cbios Version A1.1 Copyright by TMX PORTUGAL"
	defb	CR, LF, LF
	defm	"3, June 1986"
	defb	CR, LF, LF
	endif
	defm	"$"
	endif

; =====================================================================
; BOOT -- cold start, entered by the IPL with the system in memory
; =====================================================================
BOOT:
	if MIXED
	ld	sp,CCP_BASE		; not in BLBUFF, which holds SIGNON
	endif
	xor	a
	ld	(IOBYTE),a		; IOBYTE is not implemented
	ld	(CDISK),a		; drive A:, user 0
	ld	(UNIT),a
	call	INIT			; FDC, latch, drive table
	call	INITRS			; both WD2123 channels from SIOTAB
	ld	hl,SIGNON
	call	PMSG
	jp	GOCPM

; =====================================================================
; WBOOT -- warm start: reload the CCP (and the first 2 KB of the BDOS)
; =====================================================================
; Reads system sectors 1-15 of track 0 and sector 0 of track 1 to
; E000h-EFFFh with the simple polled RDLOOP, interrupts off.
; ---------------------------------------------------------------------
WBOOT:
	ld	sp,STACK
	di
	call	INIT			; also selects side 0
	if MIXED
	ld	c,0			; drive A: may hold a disk of the
	call	DETECT			; other format by now
	jr	c,WBOOT			; no disk: try again
	endif
	xor	a
	call	LIGHT			; drive 0, LED on
	ld	hl,CCP_BASE
	ld	c,FDCDAT		; INI port for RDLOOP
	ld	b,000h			; 256 bytes per sector
	ld	d,001h			; sector 1 (sector 0 is the IPL)
WBLOP:
	ld	a,d
	call	RDLOOP
	jr	nz,WBOOT		; any error: start again
	ld	a,NSECTORS
	inc	d
	cp	d
	jr	nz,WBLOP
	if MIXED
	ld	a,(DRVDS)		; drive A: 80DS?
	rra
	ld	a,1
	call	c,FOLD			; yes: cylinder 0, side 1
	call	nc,STEPIN		; no: cylinder 1 (FOLD keeps carry)
	else
	if NSIDES == 2
	ld	a,1			; CP/M track 1 = cylinder 0, side 1:
	call	FOLD			; flip SIDE1#, the head stays put
	else
	call	STEPIN			; CP/M track 1 = cylinder 1
	endif
	endif
	xor	a
	call	RDLOOP			; sector 0 of track 1
	call	LIGHTOF

; =====================================================================
; GOCPM -- page zero vectors, reset the deblocking buffer, enter CCP
; =====================================================================
GOCPM:
	ld	a,0C3h			; JP
	ld	(WBOOT_VEC),a
	ld	hl,WBOOT_JP
	ld	(WBOOT_VEC+1),hl	; 0000h: JP WBOOT
	ld	(BDOS_VEC),a
	ld	hl,BDOS_BASE
	ld	(BDOS_VEC+1),hl		; 0005h: JP BDOS
	xor	a
	ld	(BLREAD),a		; buffer empty ...
	ld	(BLALT),a		; ... and clean
	ld	bc,DMA_DEFAULT
	call	SETDMA
	ld	a,(CDISK)
	ld	c,a			; CCP wants the current drive in C
	jp	CCP_BASE

; =====================================================================
; CONSOLE -- through the nibble link to the TC2068
; =====================================================================
CONST:					; A = FFh if a character is waiting
	in	a,(COM_PORT)
	and	PROTO_MASK		; strip DRQ (bit 7) and bit 5
	cp	PROTO_RDY		; 04h: host has a character
	jr	z,CONSON
	xor	a
	ret
CONSON:
	ld	a,0FFh
	ret

CONIN:					; A = character
	ld	(SVSTK),sp
	ld	sp,STACK
	call	RXBYTE
	ld	c,a
	ld	sp,(SVSTK)
	ret

CONOUT:					; C = character
	ld	(SVSTK),sp
	ld	sp,STACK
	ld	a,c
	call	TXBYTE
	ld	sp,(SVSTK)
	ret

; =====================================================================
; LIST / LISTST (WD2123 channel A), READER / PUNCH (channel B)
; =====================================================================
LIST:
	ld	(SVSTK),sp
	ld	sp,STACK
	call	PRINTER
	ld	sp,(SVSTK)
	ret
LISTST:
	ld	(SVSTK),sp
	ld	sp,STACK
	call	PRINSTS
	ld	sp,(SVSTK)
	ret
READER:
	ld	(SVSTK),sp
	ld	sp,STACK
	call	RDR
	ld	sp,(SVSTK)
	ret
PUNCH:
	ld	(SVSTK),sp
	ld	sp,STACK
	call	PUN
	ld	sp,(SVSTK)
	ret

; =====================================================================
; SECTRAN -- logical record BC -> physical sector, via the table at DE
; =====================================================================
; Two 128-byte records share one 256-byte sector: bit 0 of the record
; selects the half (HIGH1), record/2 indexes the skew table.  The BDOS
; passes SECTBO; SYSGEN passes its own sequential table.
; ---------------------------------------------------------------------
SECTRAN:
	ld	a,c
	and	001h			; (also clears carry for the RRA)
	ld	(HIGH1),a
	ld	a,c
	rra				; record / 2
	ld	c,a
	ex	de,hl
	add	hl,bc
	ld	l,(hl)			; 1-based sector number
	ld	h,000h
	ret

SETTRK:					; C = CP/M track (0..NTRK-1)
	ld	a,c
	ld	(TRACK),a
	ret

SETSEC:					; C = sector from SECTRAN (1-based)
	ld	a,c
	dec	a			; FD1770 sector IDs are 0..15
	ld	(SECTOR),a
	ret

SETDMA:
	ld	(POINTR),bc
	ret

; =====================================================================
; SELDSK -- C = drive; HL = its DPH, or 0 if there is no such drive
; =====================================================================
SELDSK:
	ld	hl,0
	ld	a,c
	cp	NDRIVE
	ret	nc
	ld	(UNITDR),a
	if MIXED
	and	a			; NC (from CP above: CY)
	bit	0,e			; E bit 0 = 0: the BDOS logs the
	call	z,DETECT		; drive in -- find its format
	ret	c			; no disk: HL = 0, "Select" error
	ld	a,(UNITDR)
	endif
	ld	l,a			; 16 bytes per DPH
	add	hl,hl
	add	hl,hl
	add	hl,hl
	add	hl,hl
	ld	de,DPHTAB
	add	hl,de
	ret

; =====================================================================
; HOME -- restore the selected drive to cylinder 0
; =====================================================================
HOME:
	ld	a,(UNITDR)
	ld	c,a
	call	LIGHT
	ld	a,RSTCMD
	out	(FDCMD),a
	call	TEMP
HOMLP:
	in	a,(FDCSTS)
	bit	FDC_BUSY,a
	jr	nz,HOMLP
	call	LIGHTOF
	xor	a
	ret

; =====================================================================
; READ -- one 128-byte record to (POINTR); A = 0 ok, FFh error
; =====================================================================
READ:
	ld	(SVSTK),sp
	ld	sp,STACK
	call	SAVJMP			; RST 38h -> INTRPT while we work
	ld	a,(BLREAD)
	and	a
	jr	z,RDCONT		; buffer never filled
	call	IGUAL			; same drive/track/sector?
	and	a
	jr	z,REXISTE		; yes: just copy the half out
	ld	a,(BLALT)
	and	a
	jr	z,RDCONT		; clean: simply replace it
	call	WR256			; dirty: write it back first
	and	a
	jr	nz,DFIM
RDCONT:
	ld	hl,BLDRIV		; the buffer now describes the
	ld	a,(UNITDR)		; requested sector
	ld	(hl),a
	inc	hl
	ld	a,(TRACK)
	ld	(hl),a
	inc	hl
	ld	a,(SECTOR)
	ld	(hl),a
	inc	hl
	xor	a
	ld	(hl),a			; BLREAD <- 0 ...
	dec	a
	ld	(BLREAD),a		; ... then FFh: valid
	call	RD256
	and	a
	jr	nz,DFIM
	ld	(BLALT),a		; just read: clean
REXISTE:
	call	RTRANSF
	xor	a
DFIM:
	ld	(ERRORD),a		; remembered: a failed sector is
	call	PUTJMP			; never served from the buffer
	ld	sp,(SVSTK)
	ret

; =====================================================================
; WRITE -- one 128-byte record from (POINTR); C = 1 for directory
; =====================================================================
WRITE:
	ld	(SVSTK),sp
	ld	sp,STACK
	call	SAVJMP
	push	bc			; keep the BDOS write type
	ld	a,(BLREAD)
	and	a
	jr	z,WRCONT
	call	IGUAL
	and	a
	jr	z,WEXISTE
	ld	a,(BLALT)
	and	a
	jr	z,WRCONT
	call	WR256
	and	a
	jr	nz,WRFIM
WRCONT:
	ld	hl,BLDRIV
	ld	a,(UNITDR)
	ld	(hl),a
	inc	hl
	ld	a,(TRACK)
	ld	(hl),a
	inc	hl
	ld	a,(SECTOR)
	ld	(hl),a
	inc	hl
	xor	a
	ld	(hl),a
	dec	a
	ld	(BLREAD),a
	call	RD256			; pre-read: the other half survives
	and	a
	jr	nz,WRFIM
WEXISTE:
	call	WTRANSF			; merge the record, mark dirty
	pop	bc
	ld	a,c
	cp	001h			; directory write?
	jr	nz,WRNDIR
	call	WR256			; yes: commit now
	and	a
	jr	nz,WRPFIM
	ld	(BLREAD),a		; and forget the buffer
WRNDIR:
	xor	a
	jr	WRPFIM
WRFIM:
	pop	bc
WRPFIM:
	call	PUTJMP
	ld	sp,(SVSTK)
	ret

; =====================================================================
; INIT -- latch, FD1770 and drive table to a known state
; =====================================================================
INIT:
	ld	a,INTPRG		; DFh: all drives off, side 0, LED off
	out	(HRD),a
	ld	b,NDRIVE
	ld	a,0FEh
INIT_DRV_LOOP:				; pulse each drive select in turn
	out	(HRD),a
	rlc	a
	djnz	INIT_DRV_LOOP
	ld	a,DENSID		; 5Fh: MFM, side 0, ROM off, LED on
	out	(HRD),a
	and	0FEh			; + drive 0
	out	(HRD),a
	ld	(IMAGSEL),a		; latch shadow = 5Eh
	ld	a,RSTCMD
	out	(FDCMD),a		; restore drive 0
	call	TEMP
INIT_WAIT_BSY:
	in	a,(FDCSTS)
	bit	FDC_BUSY,a
	jr	nz,INIT_WAIT_BSY
	xor	a
	ld	(BLREAD),a
	ld	(BLALT),a
	ld	(UNIT),a
	dec	a			; FFh: head position unknown,
	ld	b,NDRIVE		; restore on first use
	ld	hl,DRVTBL
INIT_CLR_DRV:
	ld	(hl),a
	inc	hl
	djnz	INIT_CLR_DRV
	call	LIGHTOF
	ret

; =====================================================================
; RD256 / WR256 -- the buffered physical sector, NTENT attempts
; =====================================================================
; Out: A = 0 ok, FFh error.  WR256 offers Abort/Ignore/Retry when the
; diskette is write protected.
; ---------------------------------------------------------------------
RD256:
	ld	a,(BLDRIV)
	ld	c,a
	call	LIGHT
	ld	a,NTENT
	ld	(RETRY_VAR),a
	call	PREPARA			; sector register + seek (+ side)
	and	a
	jr	nz,RD256_ERR
RD256_RETRY:
	ld	hl,BLBUFF
	call	RDDSK
	and	a
	jr	z,RD256_OK
	ld	a,(RETRY_VAR)
	dec	a
	ld	(RETRY_VAR),a
	jr	nz,RD256_RETRY
RD256_ERR:
	ld	b,0FFh
RD256_EXIT:
	call	LIGHTOF
	ld	a,b
	ret
RD256_OK:
	ld	b,000h
	jr	RD256_EXIT

; RDDSK: start the read and move bytes until the FD1770 interrupts;
; INTRPT then returns to RDDSK's caller with the masked status in A.
RDDSK:
	im	1
	ei
	ld	a,RDSCMD
	out	(FDCMD),a
RDDSK_DRQ:
	in	a,(COM_PORT)
	rla				; DRQ -> carry
	jr	nc,RDDSK_DRQ
	ini				; port C = FDCDAT (set by PREPARA)
	jr	RDDSK_DRQ

WR256:
	ld	a,(BLDRIV)
	ld	c,a
	call	LIGHT
	ld	a,NTENT
	ld	(RETRY_VAR),a
	call	PREPARA
	and	a
	jr	nz,WR256_ERR
WR256_RETRY:
	ld	hl,BLBUFF
	call	WRDSK
	and	a
	jr	z,WR256_OK
	bit	FDC_WPROT,a
	call	nz,DSKPRT		; protected: ask the user
	cp	"R"
	jr	z,WR256_RETRY
	ld	a,(RETRY_VAR)
	dec	a
	ld	(RETRY_VAR),a
	jr	nz,WR256_RETRY
WR256_ERR:
	ld	b,0FFh
WR256_EXIT:
	call	LIGHTOF
	ld	a,b
	ret
WR256_OK:
	ld	b,000h
	jr	WR256_EXIT

WRDSK:					; same scheme as RDDSK
	ei
	ld	c,FDCDAT
	ld	a,WRSCMD
	out	(FDCMD),a
WRDSK_DRQ:
	in	a,(COM_PORT)
	rla
	jr	nc,WRDSK_DRQ
	outi
	jr	WRDSK_DRQ

; =====================================================================
; WD2123 drivers -- printer (channel A) and reader/punch (channel B)
; =====================================================================
PRINTER:				; C = character, waits for CTS
	ld	a,SIOWORD
	out	(SIOASTS),a
	call	ERROA
PRINTER_WAIT:
	in	a,(SIOASTS)
	bit	7,a			; CTS
	jr	z,PRINTER_WAIT
	bit	0,a			; transmitter ready
	jr	z,PRINTER_WAIT
	ld	a,c
	out	(CANALA),a
	ret

PRINSTS:
	call	ERROA
	in	a,(SIOASTS)
	bit	7,a
	jr	nz,PRINSTS_RDY
	xor	a
	ret
PRINSTS_RDY:
	ld	a,0FFh
	ret

PUN:
	ld	a,SIOWORD
	out	(SIOBSTS),a
PUN_WAIT:
	in	a,(SIOBSTS)
	and	IOMASK			; CTS and transmitter ready
	cp	IOMASK
	jr	nz,PUN_WAIT
	ld	a,c
	out	(CANALB),a
	ret

RDR:
	ld	a,SIOWORD		; RTS on
	out	(SIOBSTS),a
RDR_POLL:
	in	a,(SIOBSTS)
	and	07Fh
	cp	008h			; error bits set?
	jr	nc,RDR_ERR
	bit	RXRDY,a
	jr	z,RDR_POLL
	in	a,(CANALB)
	ld	c,a
	ld	a,ACOM			; RTS off
	out	(SIOBSTS),a
	ld	a,c
	ret
RDR_ERR:
	ld	a,IOERR
	out	(SIOBSTS),a
	jr	RDR_POLL

; =====================================================================
; WTRANSF / RTRANSF -- 128 bytes between (POINTR) and half of BLBUFF
; =====================================================================
WTRANSF:
	ld	hl,BLBUFF
	ld	bc,SECLOG
	ld	a,(HIGH1)
	and	a
	jr	z,WTRANSF_DO
	add	hl,bc
WTRANSF_DO:
	ex	de,hl
	ld	hl,(POINTR)
	ldir
	xor	a
	dec	a
	ld	(BLALT),a		; dirty
	ret

RTRANSF:
	ld	hl,BLBUFF
	ld	bc,SECLOG
	ld	a,(HIGH1)
	and	a
	jr	z,RTRANSF_DO
	add	hl,bc
RTRANSF_DO:
	ld	de,(POINTR)
	ldir
	ret

; =====================================================================
; IGUAL -- A = 0 if BLBUFF holds UNITDR/TRACK/SECTOR (and the last
; read did not fail), FFh otherwise
; =====================================================================
IGUAL:
	push	ix
	ld	ix,BLDRIV
	ld	a,(UNITDR)
	cp	(ix+0)			; BLDRIV
	jr	nz,IGUAL_DIFF
	ld	a,(TRACK)
	cp	(ix+1)			; BLPIST
	jr	nz,IGUAL_DIFF
	ld	a,(SECTOR)
	cp	(ix+2)			; BLSECT
	jr	nz,IGUAL_DIFF
	ld	a,(ERRORD)
	and	a
	jr	nz,IGUAL_DIFF
	pop	ix
	ret
IGUAL_DIFF:
	ld	a,0FFh
	pop	ix
	ret

; =====================================================================
; RDLOOP -- WBOOT's polled read: A = sector, HL = dest, C = FDCDAT,
; B = 0.  Returns Z if no error.  Interrupts stay off.
; =====================================================================
RDLOOP:
	out	(FDCSEC),a
	ld	a,RDSCMD
	out	(FDCMD),a
RDLOOP_DRQ:
	in	a,(COM_PORT)
	rla
	jr	nc,RDLOOP_DRQ
	ini
	jr	nz,RDLOOP_DRQ
RDLOOP_BUSY:
	in	a,(FDCSTS)		; also clears INTRQ
	bit	FDC_BUSY,a
	jr	nz,RDLOOP_BUSY
	and	FDC_ERR_MASK
	ret

; POINT: HL = &DRVTBL[A]
POINT:
	ld	hl,DRVTBL
	and	a
POINT_LOOP:
	ret	z
	inc	hl
	dec	a
	jr	POINT_LOOP

	if (NSIDES - 1) * (1 - MIXED) == 0	; single sided, or MIXED
; STEPIN: one cylinder in (WBOOT only, single-sided layout)
STEPIN:
	ld	a,STICMD
	out	(FDCMD),a
	call	TEMP
STEPIN_BUSY:
	in	a,(FDCSTS)
	bit	FDC_BUSY,a
	jr	nz,STEPIN_BUSY
	ret
	endif

; =====================================================================
; LIGHT -- select drive A and light its IN USE LED
; =====================================================================
; The FD1770 has one track register for all drives, so LIGHT parks the
; old drive's cylinder in DRVTBL and loads the new drive's (or restores
; the drive if its position is unknown).  The side bit in IMAGSEL is
; left alone.
; ---------------------------------------------------------------------
LIGHT:
	ld	c,a
	ld	(TUNIT),a
	ld	a,(IMAGSEL)
	res	LUZ,a			; IN USE asserted (active low)
	or	MSKDRV			; no drive selected for now
	ld	(IMAGSEL),a
	out	(HRD),a
	ld	a,(UNIT)		; save the previous drive's cylinder
	call	POINT
	in	a,(FDCTRK)
	ld	(hl),a
	ld	b,0FEh			; select mask for drive 0 ...
LIGHT_BITMASK:
	dec	c
	jp	m,LIGHT_SELECT
	rlc	b			; ... rotated for drive N
	jr	LIGHT_BITMASK
LIGHT_SELECT:
	ld	a,(IMAGSEL)
	and	b
	out	(HRD),a
	ld	(IMAGSEL),a
	ld	a,(TUNIT)
	ld	(UNIT),a
	call	POINT
	ld	a,(hl)			; known cylinder?
	cp	0FFh
	jr	nz,LIGHT_SET_TRK
	ld	a,RSTCMD		; no: restore it to 0
	out	(FDCMD),a
	call	TEMP
LIGHT_RST_BSY:
	in	a,(FDCSTS)
	bit	FDC_BUSY,a
	jr	nz,LIGHT_RST_BSY
	xor	a
LIGHT_SET_TRK:
	out	(FDCTRK),a
	ret

; =====================================================================
; INITRS / PUTMOD -- program both WD2123 channels from SIOTAB
; =====================================================================
INITRS:
	ld	hl,SIOTAB
	call	PUTMOD
	out	(SIOASTS),a		; mode word
	ld	a,ACOM
	out	(SIOASTS),a		; command: RX + TX enable
	ld	a,(hl)
	out	(SIOABR),a		; baud rate
	inc	hl
	call	PUTMOD
	out	(SIOBSTS),a
	ld	a,ACOM
	out	(SIOBSTS),a
	ld	a,(hl)
	out	(SIOBBR),a
	ret

PUTMOD:					; A = sum of the 5 mode fields
	ld	a,(hl)			; baud factor
	inc	hl
	add	a,(hl)			; bits per character
	inc	hl
	add	a,(hl)			; parity enable
	inc	hl
	add	a,(hl)			; parity select
	inc	hl
	add	a,(hl)			; stop bits
	inc	hl			; HL -> baud rate byte
	ret

; =====================================================================
; LIGHTOF -- IN USE off; the drive stays selected
; =====================================================================
LIGHTOF:
	ld	a,(IMAGSEL)
	set	LUZ,a
	ld	(IMAGSEL),a
	or	MSKDRV
	out	(HRD),a
	ld	a,(IMAGSEL)
	out	(HRD),a
	res	LUZ,a			; the shadow keeps LED-on for LIGHT
	ld	(IMAGSEL),a
	ret

; =====================================================================
; TXBYTE -- send A to the TC2068 over the nibble link (retries)
; =====================================================================
TXBYTE:
	push	de
	push	bc
	ld	(CHATMP),a
	ld	b,a
TXBYTE_TRY:
	call	TXBY
	jr	z,TXBYTE_OK
TXBYTE_ERR:				; wait for the host to reset (07h)
	in	a,(COM_PORT)
	and	PROTO_MASK
	cp	PROTO_ERR
	jr	nz,TXBYTE_ERR
	ld	a,(CHATMP)
	ld	b,a
	jr	TXBYTE_TRY
TXBYTE_OK:
	xor	a
	if REV >= 12
	pop	bc			; A1.2: restore in the right order
	pop	de
	else
	pop	de			; A1.1 pops in pushed order, so BC and
	pop	bc			; DE come back swapped (harmless: no
	endif				; caller relies on them)
	ret

; TXBY: B = byte.  Handshake: we offer BYTEON (0Ah), the host answers
; SERVICO (0Fh); low nibble + 10h, echoed; high nibble + 40h, echoed;
; then STMSK (50h).  NZ = timeout.
TXBY:
	ld	a,b
	and	00Fh
	ld	e,a			; low nibble
	ld	a,b
	and	0F0h
	rrca
	rrca
	rrca
	rrca
	ld	d,a			; high nibble
TXBY_READY:
	ld	a,BYTEON
	out	(COM_PORT),a
	in	a,(COM_PORT)
	and	PROTO_MASK
	cp	SERVICO
	jr	nz,TXBY_READY
	ld	a,e
	or	CSTAT
	out	(COM_PORT),a
	ld	b,a
	ld	c,000h			; timeout counter
TXBY_ECHO1:
	in	a,(COM_PORT)
	dec	c
	jr	z,TXBY_TIMEOUT
	and	PROTO_MASK
	cp	b
	jr	nz,TXBY_ECHO1
	ld	a,d
	or	BSTAT
	out	(COM_PORT),a
	ld	b,a
	ld	c,000h
TXBY_ECHO2:
	in	a,(COM_PORT)
	dec	c
	jr	z,TXBY_TIMEOUT
	and	PROTO_MASK
	cp	b
	jr	nz,TXBY_ECHO2
	ld	a,STMSK
	out	(COM_PORT),a
	xor	a
	ret
TXBY_TIMEOUT:
	ld	a,PROTO_ERR
	out	(COM_PORT),a
	and	a
	ret

; =====================================================================
; RXBYTE -- A = next byte from the TC2068 (7 bits)
; =====================================================================
RXBYTE:
	push	bc
	push	de
RXBYTE_TRY:
	call	RXBY
	jr	z,RXBYTE_OK
RXBYTE_ERR:
	in	a,(COM_PORT)
	and	PROTO_MASK
	cp	PROTO_ERR
	jr	z,RXBYTE_ERR
	jr	RXBYTE_TRY
RXBYTE_OK:
	ld	a,b
	pop	de
	pop	bc
	ret

RXBY:
	ld	a,WSTA			; 06h: we are waiting for a byte
	out	(COM_PORT),a
	in	a,(COM_PORT)
	and	PROTO_MASK
	cp	STANDBY			; 05h: host has one
	jr	nz,RXBY
	ld	a,SERVICO
	out	(COM_PORT),a
	ld	c,000h
RXBY_NIB1:
	in	a,(COM_PORT)
	dec	c
	jr	z,RXBY_TIMEOUT
	ld	e,a
	and	STMSK
	cp	CSTAT			; first nibble marker
	jr	nz,RXBY_NIB1
	ld	a,e
	out	(COM_PORT),a		; echo
	and	00Fh
	ld	e,a
	ld	c,000h
RXBY_NIB2:
	in	a,(COM_PORT)
	dec	c
	jr	z,RXBY_TIMEOUT
	bit	6,a			; second nibble marker
	jr	z,RXBY_NIB2
	out	(COM_PORT),a		; echo
	and	00Fh
	rlca
	rlca
	rlca
	rlca
	or	e
	and	07Fh
	ld	b,a
RXBY_ENDWAIT:
	in	a,(COM_PORT)
	and	PROTO_MASK
	cp	PROTO_ERR
	jr	z,RXBY_TIMEOUT
	cp	STMSK
	jr	nz,RXBY_ENDWAIT
	ld	a,STMSK
	out	(COM_PORT),a
	xor	a
	ret
RXBY_TIMEOUT:
	ld	a,PROTO_ERR
	out	(COM_PORT),a
	and	a
	ret

; TEMP: about 50 us at 4 MHz
TEMP:
	push	bc
	ld	b,18
TEMP_LOOP:
	djnz	TEMP_LOOP
	pop	bc
	ret

; =====================================================================
; SEEK -- put the head on SEEK_TARGET (verify), NTENT attempts
; =====================================================================
; A1.1 seeks to BLPIST itself.  A1.2 seeks to BLCYL, which PREPARA
; derives from BLPIST through FOLD.  A = 0 ok, nonzero error.
; ---------------------------------------------------------------------
SEEK:
	push	bc
	ld	a,NTENT
	ld	(TENTAT),a
	in	a,(FDCTRK)
	ld	b,a
	ld	a,(SEEK_TARGET)
	cp	b
	jr	z,SEEK_OK		; already there
SEEK_CMD:
	ld	a,(SEEK_TARGET)
	out	(FDCDAT),a		; target cylinder
	call	SEKINT
	if REV >= 12
	and	0BBh			; ignore write protect and TR00
	else
	and	0BFh			; ignore write protect (A1.1 keeps bit 2,
	endif				; TR00: every seek TO cylinder 0 "fails")
	and	a
	jr	z,SEEK_OK
	call	HOME			; failed: restore and try again
	ld	a,(TENTAT)
	dec	a
	ld	(TENTAT),a
	jr	nz,SEEK_CMD
	inc	a
	jr	SEEK_EXIT
SEEK_OK:
	xor	a
SEEK_EXIT:
	pop	bc
	ret

SEKINT:					; seek with verify, wait for INTRQ
	ld	a,SEKCMD
	im	1
	ei
	out	(FDCMD),a
SEKINT_SPIN:
	jr	SEKINT_SPIN		; INTRPT returns to SEKINT's caller

; =====================================================================
; PREPARA -- sector register, side, seek; C = FDCDAT for INI/OUTI
; =====================================================================
PREPARA:
	ld	a,(BLSECT)
	out	(FDCSEC),a
	if NSIDES == 2
	if MIXED
	ld	a,(BLDRIV)
	ld	e,a
	ld	d,0
	ld	hl,DRVDS
	add	hl,de
	ld	a,(BLPIST)		; CP/M track ...
	bit	0,(hl)			; 80DS disk in this drive?
	jr	nz,PREPARA_FOLD
	add	a,a			; no, 40-track: FOLD(2T) = cylinder T,
PREPARA_FOLD:				; side 0
	else
	ld	a,(BLPIST)		; CP/M track ...
	endif
	call	FOLD			; ... -> side latched, A = cylinder
	ld	(BLCYL),a
	endif
	ld	c,FDCDAT
	jp	SEEK

	if NSIDES == 2
; =====================================================================
; FOLD -- CP/M track A -> cylinder A, side latched (A1.2)
; =====================================================================
; Cylinder = track / 2, side = track AND 1: the double-sided order TOS
; uses (TOS FDC_POSITION), so a 640 KB disk reads in cylinder order and
; has the same track mapping as a TOS 80-track double-sided disk.  SIDE1# (HRD bit 4)
; is active low: set = side 0, reset = side 1.  The FD1770 does not
; compare the H byte of a sector ID, so nothing else changes.
; Preserves BC, DE, HL.
; ---------------------------------------------------------------------
FOLD:
	srl	a			; A = cylinder, carry = side
	push	af
	ld	a,(IMAGSEL)
	set	SIDE1N,a		; side 0 (SET leaves carry alone)
	jr	nc,FOLD_LATCH
	res	SIDE1N,a		; side 1
FOLD_LATCH:
	ld	(IMAGSEL),a
	out	(HRD),a
	call	TEMP			; let SIDE1# settle, as TOS does
	pop	af
	ret
	endif

	if MIXED
; =====================================================================
; DETECT -- format of the disk in drive C (A1.3)
; =====================================================================
; Restore, then Read Address on cylinder 0: side 0 must have an ID
; (else there is no usable disk: CY, and SELDSK returns HL = 0); side 1
; has IDs with H = 1 only on an 80DS disk.  A 40-track disk has none
; there -- or, in a single-sided drive, side 0 answers with H = 0.
; Sets DRVDS[C] (bit 0: 1 = 80DS) and the DPB word of the drive's DPH.
;
; Read Address rather than a seek-verify to a cylinder only 80-track
; disks have: some FD1770 emulations do not verify seeks.  Everything
; is polled, interrupts off, with time limits: no command here waits
; for an index pulse, which an empty drive never sends.
; Keeps HL; uses DIRBUF for the ID bytes (the BDOS reloads it).
; ---------------------------------------------------------------------
DETECT:
	push	hl
	ld	a,(BLALT)		; a clean buffered sector may come
	and	a			; from the disk that was there
	jr	nz,DET_KEEP		; before: forget it
	ld	(BLREAD),a
DET_KEEP:
	di
	ld	a,c
	call	POINT
	ld	(hl),0			; no restore in LIGHT (it would wait
	ld	a,c			; for the index of an empty drive)
	call	LIGHT			; selects drive C, UNIT = C
	call	SIDE0
	ld	a,RSTNOW		; restore, no spin-up, no verify
	ld	b,12			; up to 3.7 s
	call	FDCWAIT
	jr	c,DET_NONE
	ld	a,RDACMD		; first ID on side 0
	ld	b,6			; 1.8 s: the motor may be starting
	call	FDCWAIT
	jr	c,DET_NONE
	ld	a,(IMAGSEL)
	res	SIDE1N,a		; side 1
	ld	(IMAGSEL),a
	out	(HRD),a
	call	TEMP
	ld	a,RDACMD
	ld	b,2			; 0.6 s: a few turns
	call	FDCWAIT
	ld	b,0			; 40-track ...
	jr	c,DET_SET
	ld	a,(DIRBUF+1)		; H of that ID
	dec	a
	jr	nz,DET_SET
	inc	b			; ... or 80DS
DET_SET:
	ld	a,(UNIT)
	ld	e,a
	ld	d,0
	ld	hl,DRVDS
	add	hl,de
	ld	(hl),b
	add	a,a			; 16 bytes per DPH
	add	a,a
	add	a,a
	add	a,a
	ld	e,a
	ld	hl,DPHTAB+10		; its DPB word
	add	hl,de
	ld	de,DPB40
	dec	b			; B was 1: 80DS
	jr	nz,DET_DPB
	ld	de,DPBLKO
DET_DPB:
	ld	(hl),e
	inc	hl
	ld	(hl),d
	and	a			; NC: found
	jr	DET_END
DET_NONE:
	ld	a,0FFh			; head position unknown: restore
	out	(FDCTRK),a		; when the drive is used again
	scf
DET_END:
	push	af
	call	SIDE0
	call	LIGHTOF
	pop	af
	pop	hl
	ret

SIDE0:					; SIDE1# high (side 0)
	ld	a,(IMAGSEL)
	set	SIDE1N,a
	ld	(IMAGSEL),a
	out	(HRD),a
	ret

; FDCWAIT: issue command A and wait until it ends, at most B x 0.3 s
; (4 MHz).  Data bytes (Read Address) go to DIRBUF.  CY = timed out
; (Force Interrupt) or record not found / seek error / CRC error.
FDCWAIT:
	out	(FDCMD),a
	call	TEMP
	ld	hl,DIRBUF
FDCW_OUTER:
	ld	de,4000h
FDCW_LOOP:
	in	a,(COM_PORT)
	rla				; DRQ?
	jr	nc,FDCW_NODRQ
	in	a,(FDCDAT)
	ld	(hl),a
	inc	hl
FDCW_NODRQ:
	in	a,(FDCSTS)
	rra				; busy?
	jr	nc,FDCW_DONE
	dec	de
	ld	a,d
	or	e
	jr	nz,FDCW_LOOP
	djnz	FDCW_OUTER
	ld	a,FICMD			; time is up
	out	(FDCMD),a
	call	TEMP
	in	a,(FDCSTS)		; (clears INTRQ)
	scf
	ret
FDCW_DONE:
	in	a,(FDCSTS)		; clears INTRQ
	and	018h			; RNF / seek error, CRC
	ret	z
	scf
	ret
	endif

; =====================================================================
; ERRDSK -- "Abort, Ignore, Retry?"  A: warm boot, I: return A='I',
; R: return A='R' (WR256 retries)
; =====================================================================
ERRDSK_PROMPT:
	ld	hl,MSG_ABORT
	call	PMSG
ERRDSK_GETKEY:
	call	RXBYTE
	res	5,a			; upper case
	push	af
	call	TXBYTE			; echo
	pop	af
	cp	"A"
	jp	z,WBOOT
	cp	"I"
	ret	z
	cp	"R"
	jr	nz,ERRDSK_GETKEY
	ret

DSKPRT:
	ld	hl,MSG_PROTECTED
	call	PMSG
	jr	ERRDSK_PROMPT

; =====================================================================
; SAVJMP / PUTJMP / INTRPT -- borrow RST 38h for the FD1770
; =====================================================================
; The FDC INTRQ ends RDDSK / WRDSK / SEKINT spin loops: INTRPT drops
; the interrupt return address and returns to the caller of the spin
; routine with the masked status (not ready, RNF, CRC, lost data).
; ---------------------------------------------------------------------
SAVJMP:
	push	af
	push	bc
	ld	hl,RST38_VEC		; save the 3 bytes at 0038h
	ld	de,BUFINT
	ld	bc,3
	ldir
	dec	hl			; HL = 003Ah
	ld	de,INTRPT
	ld	a,d
	ld	(hl),a
	ld	a,e
	dec	hl
	ld	(hl),a
	dec	hl
	ld	(hl),0C3h		; 0038h: JP INTRPT
	pop	bc
	pop	af
	ret

PUTJMP:
	push	af
	ld	de,RST38_VEC
	ld	hl,BUFINT
	ld	bc,3
	ldir
	pop	af
	ret

INTRPT:
	pop	af			; drop the interrupted PC
	in	a,(FDCSTS)		; clears INTRQ
	and	05Ch			; 1Ch error bits + bit 6 (WPROT)
	ret

; PMSG: print the $-terminated string at HL
PMSG:
	ld	a,(hl)
	ld	c,a
	cp	"$"
	inc	hl
	ret	z
	call	TXBYTE
	jr	PMSG

ERROA:					; clear WD2123 channel A errors
	in	a,(SIOASTS)
	and	ERR_MASK
	ret	z
	ld	a,IOERR
	out	(SIOASTS),a
	ret
ERROB:					; (unused) same for channel B
	in	a,(SIOBSTS)
	and	ERR_MASK
	ret	z
	ld	a,IOERR
	out	(SIOBSTS),a
	ret

; =====================================================================
; MESSAGES
; =====================================================================
MSG_PROTECTED:
	defb	ESC, "Y", 55, 32	; VT52 cursor to row 23, column 0
	defb	LF, LF
	defm	"Diskette hardware protected$"
MSG_ABORT:
	defb	CR, LF
	defm	"Abort, Ignore, Retry?$"

; =====================================================================
; SECTBO -- logical (record/2) -> physical sector, 5:1 interleave
; =====================================================================
SECTBO:
	defb	1, 6, 11, 16, 5, 10, 15, 4
	defb	9, 14, 3, 8, 13, 2, 7, 12

; =====================================================================
; DPBLKO -- Disk Parameter Block (from config.inc, see cpm_equs.inc)
; =====================================================================
;                 A1.1 (40 x 1)    A1.2 (80 x 2)
;   SPT           32               32
;   BSH/BLM/EXM   3 / 7 / 0        5 / 31 / 3
;   DSM           151 (152 KB)     157 (632 KB)
;   DRM           63               127
;   AL0/AL1       F0h / 00h        80h / 00h
;   CKS           16               32
;   OFF           2                2
; ---------------------------------------------------------------------
DPBLKO:
	defw	SPT
	defb	BSH, BLM, EXM
	defw	DSM, DRM
	defb	AL0, AL1
	defw	CKS, OFF_TRACKS

	if MIXED
; DPB40 -- the A1.1 format, for 40-track disks (A1.3): 1 KB blocks,
; 152 KB, 64 directory entries in 4 reserved blocks
DPB40:
	defw	32
	defb	3, 7, 0
	defw	151, 63
	defb	0F0h, 000h
	defw	16, 2
	endif

; =====================================================================
; DPHTAB -- one Disk Parameter Header per drive (all the same DPB)
; =====================================================================
DPHTAB:
	defw	SECTBO, 0, 0, 0, DIRBUF, DPBLKO, CHK0, ALL0
	defw	SECTBO, 0, 0, 0, DIRBUF, DPBLKO, CHK1, ALL1
	defw	SECTBO, 0, 0, 0, DIRBUF, DPBLKO, CHK2, ALL2
	defw	SECTBO, 0, 0, 0, DIRBUF, DPBLKO, CHK3, ALL3

; =====================================================================
; SIOTAB -- WD2123 set-up, changed and saved to disk by CONFIGUR.COM
; =====================================================================
; Per channel: baud factor, bits/char, parity enable, parity select,
; stop bits, baud rate.  CONFIGUR finds it as WBOOT_JP + SIOTAB_OFS and
; rewrites the system sector that holds it (see configur.asm).
; ---------------------------------------------------------------------
; CONFIGUR rewrites exactly one 256-byte system sector, so SIOTAB must
; not straddle a page: skip to the next page if it would (A1.2 only;
; A1.1 needs no padding).
SIOTAB_PRE:
	if ((SIOTAB_PRE + 11) & 0FF00h) != (SIOTAB_PRE & 0FF00h)
	defs	100h - (SIOTAB_PRE & 0FFh), 0E5h
	endif
SIOTAB:
	defb	02h, 0Ch, 00h, 00h, 80h, 08h	; channel A (printer)
	defb	02h, 0Ch, 00h, 00h, 80h, 08h	; channel B (reader/punch)
SIOTAB_END:

; =====================================================================
; VARIABLES -- uninitialised; E5h is what an empty sector holds
; =====================================================================
BUFINT:		defs	3, 0E5h		; saved bytes of RST 38h
RETRY_VAR:	defb	0E5h		; read/write attempts left
TENTAT:		defb	0E5h		; seek attempts left
IMAGSEL:	defb	0E5h		; shadow of the HRD latch
HIGH1:		defb	0E5h		; record half: 0 low, 1 high
DRVTBL:		defs	4, 0E5h		; cylinder of each drive (FFh = ?)
	if MIXED
DRVDS:		defs	4, 0E5h		; bit 0: 1 = 80DS disk, 0 = 40-track
	endif
UNIT:		defb	0E5h		; drive currently selected
TUNIT:		defb	0E5h		; drive being selected (LIGHT)
UNITDR:		defb	0E5h		; drive from SELDSK
TRACK:		defb	0E5h		; CP/M track from SETTRK
SECTOR:		defb	0E5h		; sector from SETSEC (0-based)
POINTR:		defb	0E5h, 0E5h	; DMA address
BLDRIV:		defb	0E5h		; buffered sector: drive  \  IGUAL
BLPIST:		defb	0E5h		;                  track   > reads
BLSECT:		defb	0E5h		;                  sector /  them
BLREAD:		defb	0E5h		; buffer valid (FFh)
BLALT:		defb	0E5h		; buffer dirty (FFh)
	if NSIDES == 2
BLCYL:		defb	0E5h		; cylinder of BLPIST (FOLD)
SEEK_TARGET:	equ	BLCYL		; SEEK goes to the folded cylinder
	else
SEEK_TARGET:	equ	BLPIST		; SEEK goes to the CP/M track
	endif
BLBUFF:					; 256-byte sector buffer,
	if MIXED			; then the 32-byte BIOS stack
; A1.3: the sign-on lives here until the first disk access (the IPL
; loads the whole image, 31 sectors)
SIGNON:
	defb	ESC, "H", ESC, "J"
	defm	"CP/M Version 2.2"
	defb	CR, LF
	defm	"Copyright by DIGITAL RESEARCH, Inc."
	defb	CR, LF, LF
	defm	"Cbios Version A1.3 80DS (80 tracks, 2 sides)"
	defb	CR, LF
	defm	"  and 40 track A1.1 disks in any drive"
	defb	CR, LF
	defm	"based on Cbios A1.1 Copyright by TMX PORTUGAL"
	defb	CR, LF, LF
	defm	"$"
	defs	BLBUFF + SECFIS + 32 - $, 0E5h
	else
	if RESIDUE
	include	"cbios_residue.inc"
	else
	defs	SECFIS + 32, 0E5h
	endif
	endif
STACK:		defb	0E5h		; top of the BIOS stack
SVSTK:		defb	0E5h, 0E5h	; caller's SP
CHATMP:		defb	0E5h		; TXBYTE retry copy

; =====================================================================
; BDOS work areas -- RAM only, beyond the loaded image
; =====================================================================
DIRBUF:		equ	CHATMP + 1	; 128-byte directory buffer
ALL0:		equ	DIRBUF + 128	; allocation vectors (DSM <= 255)
CHK0:		equ	ALL0 + ALV_SIZE	; directory check vectors
ALL1:		equ	CHK0 + CKS
CHK1:		equ	ALL1 + ALV_SIZE
ALL2:		equ	CHK1 + CKS
CHK2:		equ	ALL2 + ALV_SIZE
ALL3:		equ	CHK2 + CKS
CHK3:		equ	ALL3 + ALV_SIZE
ERRORD:		equ	CHK3 + CKS	; last READ failed (nonzero)
RAM_END:	equ	ERRORD + 1

; Offset CONFIGUR.COM uses to find SIOTAB from the WBOOT vector
SIOTAB_OFS:	equ	SIOTAB - WBOOT_JP

; =====================================================================
; Pad the image to the system-track slot (CBIOS_BASE..CBIOS_TOP-1)
; =====================================================================
IMAGE_END:
	defs	CBIOS_TOP - $, 0E5h

; =====================================================================
; Build-time checks (an undefined symbol stops the assembly)
; =====================================================================
	if SIOTAB_END > CBIOS_BASE + 0800h
	defb	ERROR_SIOTAB_beyond_what_the_IPL_loads
	endif
	if (SIOTAB & 0FF00h) != ((SIOTAB_END - 1) & 0FF00h)
	defb	ERROR_SIOTAB_crosses_a_page_CONFIGUR_saves_one_sector
	endif
	if IMAGE_END > CBIOS_TOP
	defb	ERROR_CBIOS_image_larger_than_its_system_track_slot
	endif
	if RAM_END > 10000h
	defb	ERROR_BDOS_work_areas_beyond_64K
	endif
	if DSM > 255
	defb	ERROR_DSM_needs_16_bit_allocation_vectors
	endif
