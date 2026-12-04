; =====================================================================
; ipl.asm -- FDD3000 CP/M 2.2 Initial Program Loader (boot sector)
; =====================================================================
;
; Physical sector 0 of track 0.  The 2 KB bootstrap ROM of the FDD3000
; is OS-agnostic: it reads this sector to 3F00h and jumps to it.  The
; IPL then loads the rest of the system -- 30 sectors, CCP + BDOS +
; CBIOS -- to CCP_BASE (E000h) and enters the CBIOS cold boot.
;
; It runs before any BIOS exists, so it drives the FD1770 itself and
; reads the system sectors in plain physical order 1..15 of track 0,
; then 0..14 of track 1 (SYSGEN writes them that way: its sector
; table is sequential, no interleave).
;
; Where "track 1" is depends on the geometry:
;   A1.1, single sided : cylinder 1  -> Step In
;   A1.2, 80DS         : cylinder 0, side 1 (CP/M track T = cylinder
;                        T/2, side T AND 1) -> flip SIDE1# low, no step
;   A1.3, either       : Read Address on side 1 -- IDs with H = 1 make
;                        it an 80DS disk (side 1), else as A1.1 (step)
;                        A1.3 loads 31 sectors: the whole CBIOS image
; Only that one transition happens: the IPL never reads past track 1.
;
; =====================================================================

	include	"cpm_equs.inc"

HRD_BOOT:	equ	05Eh		; 0101_1110b, see below
HRD_BOOT_S1:	equ	HRD_BOOT & ~(1 << SIDE1N) & 0FFh ; same, side 1 (4Eh)
	if MIXED
IPL_SECTORS:	equ	31		; 15 + 16 sectors: E000h-FEFFh
	else
IPL_SECTORS:	equ	30		; 15 + 15 sectors = 7680 bytes
	endif

	org	IPL_BASE

; =====================================================================
; IPL ENTRY POINT
; =====================================================================
IPL_ENTRY:
	im	1			; FDC INTRQ -> RST 38h

; --- Select drive 0 and let the drive settle ---
	ld	b,02Fh			; 47 iterations
	ld	a,HRD_BOOT		; HRD: 0101_1110b
					;   bit 0=0:    drive 0 selected (active low)
					;   bits 1-3=1: drives 1-3 deselected
					;   bit 4=1:    side 0 (SIDE1# is active low)
					;   bit 5=0:    /DDEN high = MFM double density
					;   bit 6=1:    /BOOT high = boot ROM paged out
					;   bit 7=0:    IN USE asserted = LED on
IPL_SETTLE:
	out	(HRD),a			; (re)write the latch while waiting
	djnz	IPL_SETTLE

; --- Neutralise RST 38h while loading ---
; A spurious INTRQ must not jump into garbage: plant a RET at 0038h.
; The Step In below relies on it too (HALT, then RET straight back).
	ld	hl,RST38_VEC
	ld	(hl),0C9h		; RET

; --- Load parameters ---
; D = CP/M track (0), E = sector (1: sector 0 is this IPL),
; B = sectors to load, HL = destination.
	ld	de,00001h
	ld	b,IPL_SECTORS
	ld	hl,CCP_BASE

; =====================================================================
; SECTOR READ LOOP -- one 256-byte sector per pass, polled DRQ
; =====================================================================
IPL_READ_SECTOR:
	push	bc			; save sector countdown
	ld	c,FDCDAT		; INI port

	ld	a,e
	out	(FDCSEC),a		; sector register
	ld	b,000h			; INI counter: 256 bytes
	ld	a,RDSCMD		; 80h: read sector
	out	(FDCMD),a

IPL_POLL_DRQ:
	in	a,(COM_PORT)		; bit 7 = FD1770 DRQ
	rla
	jr	nc,IPL_POLL_DRQ
	ini				; (HL) <- FDC data, HL++, B--
	jr	nz,IPL_POLL_DRQ

IPL_WAIT_DONE:
	in	a,(FDCSTS)		; reading status also clears INTRQ
	bit	FDC_BUSY,a
	jr	nz,IPL_WAIT_DONE
	and	FDC_ERR_MASK		; lost data / CRC / record not found
	jr	nz,IPL_ENTRY		; any error: start all over again

	pop	bc
	djnz	IPL_NEXT_SECTOR		; more to load?

; =====================================================================
; SYSTEM LOADED -- enter the CBIOS cold boot (BOOT, first JP of the
; jump table)
; =====================================================================
	jp	CBIOS_BASE

; =====================================================================
; NEXT SECTOR / NEXT TRACK
; =====================================================================
IPL_NEXT_SECTOR:
	inc	e
	ld	a,e
	cp	NSECTORS		; past sector 15?
	jr	nz,IPL_READ_SECTOR

IPL_NEXT_TRACK:
	inc	d			; CP/M track 1
	ld	e,000h
	if MIXED
; Which format?  Side 1 of cylinder 0 has IDs with H = 1 only on an
; 80DS disk.  The 6 ID bytes go to (HL), where the next sector lands.
	ld	a,HRD_BOOT_S1		; side 1
	out	(HRD),a
	push	bc
	push	hl
	ld	b,00Ah
IPL_RA_SETTLE:
	djnz	IPL_RA_SETTLE
	ld	a,RDACMD
	out	(FDCMD),a
	ld	b,12h			; let BUSY come up
IPL_RA_START:
	djnz	IPL_RA_START
IPL_RA_POLL:
	in	a,(COM_PORT)
	rla
	jr	nc,IPL_RA_NODRQ
	in	a,(FDCDAT)
	ld	(hl),a
	inc	hl
IPL_RA_NODRQ:
	in	a,(FDCSTS)
	rra
	jr	c,IPL_RA_POLL
	pop	hl
	pop	bc
	in	a,(FDCSTS)		; (clears INTRQ)
	and	018h			; RNF, CRC: no ID there
	jr	nz,IPL_TRACK_40
	inc	hl
	ld	a,(hl)			; H
	dec	hl
	dec	a
	jr	z,IPL_READ_SECTOR	; H = 1: 80DS, stay on side 1
IPL_TRACK_40:
	ld	a,HRD_BOOT		; 40-track: side 0, cylinder 1
	out	(HRD),a
	ei
	ld	a,STICMD
	out	(FDCMD),a
	halt
	jr	IPL_READ_SECTOR
	else
	if NSIDES == 2
; Track 1 is the other side of cylinder 0: no head movement at all,
; just pull SIDE1# low.  (Cylinder and the FDC track register stay 0,
; matching the C field of the side 1 sector IDs.)
	ld	a,HRD_BOOT_S1		; 4Eh: drive 0, SIDE 1, MFM, ROM off
	out	(HRD),a
	push	bc			; B = sectors still to load
	ld	b,00Ah			; brief settle, as TOS does after
IPL_SIDE_SETTLE:			; changing SIDE1#
	djnz	IPL_SIDE_SETTLE
	pop	bc
	else
; Track 1 is cylinder 1: Step In and HALT until the FD1770 interrupts
; (RST 38h hits the RET planted above and resumes after the HALT).
	ei
	ld	a,STICMD		; 55h: step in, update track register
	out	(FDCMD),a
	halt
	endif
	endif
	jr	IPL_READ_SECTOR

; =====================================================================
; PADDING -- the rest of the 256-byte boot sector
; =====================================================================
IPL_PADDING:
	defs	IPL_BASE + 256 - $, 000h
