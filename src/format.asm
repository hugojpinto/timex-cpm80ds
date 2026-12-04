; =====================================================================
; format.asm -- FORMAT.COM, Timex FDD3000 CP/M disk formatter
; =====================================================================
;
; A1.1  "TC COMPUTERS CP/M DISK FORMAT Version 1.0", TMX Portugal:
;       40 cylinders, side 0 only.
; A1.2  Version 1.1: NCYL cylinders x NSIDES sides (80 x 2), formats
;       side 0 then side 1 of each cylinder and only then steps in.
; A1.3  Version 1.2: asks for 40 tracks (A1.1, side 0) or 80 x 2.  A
;       40-track format also blanks side 1 of cylinder 0, where old
;       80DS IDs would make the CBIOS take the disk for an 80DS one.
;
; Drives the FD1770 directly: RESTORE, WRITE TRACK, READ SECTOR to
; verify, STEP IN.  A JP to FORMAT_INTRPT is planted at 0038h; Write
; Track and the verify reads spin on DRQ until the FDC interrupts.
;
; Track layout written (MFM, 6250 bytes per revolution):
;   60 x 4Eh, then per sector: 12 x 00h, 3 x F5h (A1 sync), FEh,
;   C H R N(1) F7h(CRC), 22 x 4Eh, 12 x 00h, 3 x F5h, FBh, 256 x E5h,
;   F7h(CRC), 24 x 4Eh; 4Eh until the index pulse ends the command.
; Sectors R = 0..15 in physical order (the header goes out before R is
; advanced from FMT_ID_ORDER, so sector k carries entry k-1).
; H is written as the side number in A1.2 (the FD1770 ignores it when
; reading, but other readers see a correct ID).
;
; The A1.1 configuration reassembles to the original FORMAT.COM.
;
; =====================================================================

	include "cpm_equs.inc"

	org 00100h

FORMAT_ENTRY:
	im 1			; set interrupt mode 1 for FDC completion signalling
	ld de,FORMAT_INTRPT		; DE = address of FORMAT_INTRPT handler
	ld hl,00038h		; HL = RST 38h vector address
	ld (hl),0c3h		; plant JP opcode at 0038h
	inc hl			;010a
	ld a,e			; install low byte of INTRPT handler address
	ld (hl),a		;010c
	inc hl			;010d
	ld a,d			; install high byte -- 0038h now has JP FORMAT_INTRPT
	ld (hl),a		;010f
	ld de,STR_BANNER		; banner + "ATTENTION: This program erases..."
	ld c,009h		; BDOS func 9: print $-terminated string
	call BDOS_VEC		;0115
FORMAT_PRINT_WARN:	; Ask for the drive
	ld de,STR_SELECT_DRV		; "Select drive (A: B: C: D:) or Q to return CP/M :"
	ld c,009h		;011b
	call BDOS_VEC		;011d
FORMAT_READ_KEY:	; Read keystroke via BDOS direct console I/O
	ld c,006h		; BDOS func 6, E=FFh: poll keyboard (non-blocking)
	ld e,0ffh		;0122
	call BDOS_VEC		;0124
	or a			; zero = no key pressed yet, keep polling
	jr z,FORMAT_READ_KEY		;0128
	res 5,a			; force uppercase by clearing bit 5
	cp 041h			; check for "A" (drive A)
	jr z,FORMAT_DRIVE_PROMPT		;012e
	cp 042h			; check for "B" (drive B)
	jr z,FORMAT_DRIVE_PROMPT		;0132
	cp 043h			; check for "C" (drive C)
	jr z,FORMAT_DRIVE_PROMPT		;0136
	cp 044h			; check for "D" (drive D)
	jr z,FORMAT_DRIVE_PROMPT		;013a
	cp 003h			; Ctrl-C (03h)? -> warm boot (abort)
	jp z,WBOOT_VEC		;013e
	cp 051h			; "Q" (51h)? -> quit to CP/M
	jr nz,FORMAT_READ_KEY		;0143
	jp WBOOT_VEC		;0145
FORMAT_DRIVE_PROMPT:	; Prompt user to select drive (A-D) or Q to quit

; =====================================================================
; DRIVE SELECTION AND CONFIRMATION
; =====================================================================
	ld e,a			; echo the selected drive letter
	sub 041h		; subtract "A" (41h) to get drive number 0-3
	ld (VAR_DRIVE_SEL),a		; save drive number to VAR_DRIVE_SEL
	ld c,002h		; BDOS func 2: echo drive letter to console
	call BDOS_VEC		;0150
	if MIXED
	ld de,STR_TRACKS	; "40 or 80 tracks (4/8)? "
	ld c,009h
	call BDOS_VEC
FMT_TRACKS_KEY:
	ld c,006h
	ld e,0ffh
	call BDOS_VEC
	cp 003h			; Ctrl-C
	jp z,WBOOT_VEC
	cp "4"
	jr z,FMT_TRACKS_SET
	cp "8"
	jr nz,FMT_TRACKS_KEY
FMT_TRACKS_SET:
	ld e,a
	sub "4"			; 0: 40 x 1, 4: 80 x 2
	ld (VAR_FMT80),a
	ld c,002h		; echo it
	call BDOS_VEC
	endif
	ld de,STR_PUT_DISK		; "Put the diskette to be formatted in drive "
	ld c,009h		;0156
	call BDOS_VEC		;0158
	ld a,(VAR_DRIVE_SEL)		; reload drive number for display
	add a,041h		; convert back to letter "A"-"D" for colon display
	ld e,a			;0160
	ld c,002h		;0161
	call BDOS_VEC		;0163
	ld de,STR_THEN_ENTER		; ":" CR LF "Then type ENTER"
	ld c,009h		;0169
	call BDOS_VEC		;016b
FORMAT_CHECK_BREAK:	; Check for Ctrl-C (03h) -> warm boot if pressed
	ld c,001h		; BDOS func 1: read one keypress (blocking)
	call BDOS_VEC		;0170
	cp 003h			; Ctrl-C? -> warm boot
	jp z,WBOOT_VEC		;0175
	cp 00dh			; CR (0Dh = ENTER)? -> proceed to format
	jr nz,FORMAT_CHECK_BREAK		;017a
	ld de,STR_FORMAT_YN		; print "Format: (Y/N)?"
	ld c,009h		;017f
	call BDOS_VEC		;0181
FORMAT_POLL_KEY:	; Poll for keypress (BDOS func 6, E=FFh): loop until key
	ld c,006h		; BDOS func 6: poll keyboard for Y/N answer
	ld e,0ffh		;0186
	call BDOS_VEC		;0188
	or a			; no key yet -> keep polling
	jr z,FORMAT_POLL_KEY		;018c
	res 5,a			; force uppercase
	cp 059h			; "Y" (59h)? -> start formatting
	jr z,FORMAT_STORE_DRV		;0192
	cp 04eh			; "N" (4Eh)? -> return to CP/M
	jp z,WBOOT_VEC		;0196
	jr FORMAT_POLL_KEY		;0199
FORMAT_STORE_DRV:	; Store selected drive, print confirmation
	ld e,a			; echo "Y" to console
	ld c,002h		;019c
	call BDOS_VEC		;019e
	call DRIVE_SELECT_LED_ON		; select drive N via HRD, LED on, side 0
	call BDOS_VEC		;01a4	; (original: a second BDOS call with the registers
				;  the first one left behind; kept as found)
	call FDC_RESTORE		; FDC RESTORE: seek to track 0
	ld de,STR_NEWLINE2		; CR LF LF (RESTORE status is not checked)
	ld c,009h		;01ad
	call BDOS_VEC		;01af
	call BUILD_SECTOR_ID		; build sector header template for Write Track
	if MIXED
	ld a,(VAR_FMT80)
	or a
	ld b,NCYL * NSIDES	; 80 x 2 ...
	jr nz,FMT_PASSES_SET
	call FMT_BLANK_S1	; ... or 40: no IDs on side 1 of cylinder 0
	ld b,40
FMT_PASSES_SET:
	else
	ld b,NCYL * NSIDES	; one pass per side-track (40, or 80 x 2)
	endif
	ld a,00ah		; 10 attempts per track
	ld (VAR_RETRY),a		;01b9
FORMAT_TRACK_LOOP:	; Format + verify one side-track
	push bc			; save track counter
	if NSIDES == 2
	call FMT_SELECT_SIDE	; latch side FMT_ID_H (drive N, LED on)
	endif
	ei			; enable interrupts for FDC
	call FORMAT_WRITE	; Write Track (status in A)
	bit 6,a			; check write-protect (FDC status bit 6)
	jp nz,FORMAT_WPROT_ERR		; write-protected -> print error, abort
	call VERIFY_TRACK		; verify all 16 sectors on this track
	jr z,FORMAT_TRACK_OK		; verified -> next track
	ld a,(VAR_RETRY)		; verify failed: one attempt less
	dec a
	ld (VAR_RETRY),a		;01cf
	jr nz,FORMAT_TRACK_LOOP		; re-format this track (A1.1 leaks one
					; stack word per retry; harmless)
	ld de,STR_HW_FAULT		; all 10 attempts failed: "Hardware fault on drive X:"
	ld c,009h		;01d7
	call BDOS_VEC		;01d9
	ld a,(VAR_DRIVE_SEL)		; get drive number for error display
	add a,041h		; convert to letter A-D
	ld e,a			;01e1
	ld c,002h		;01e2
	call BDOS_VEC		;01e4
	ld e,03ah		; print colon after drive letter
	ld c,002h		;01e9
	call BDOS_VEC		;01eb
	ld a,(VAR_DRIVE_SEL)		;01ee
	cp 000h			;01f1
	jp nz,FORMAT_PRINT_NL		;01f3
	ld de,STR_INSERT_MASTER		;01f6
	ld c,009h		;01f9
	call BDOS_VEC		;01fb
FORMAT_FAULT_WAIT:	; Wait for ENTER (master back in A:)
	ld c,001h		;01fe
	call BDOS_VEC		;0200
	cp 00dh			;0203
	jr nz,FORMAT_FAULT_WAIT		;0205
	jp FORMAT_PRINT_NL		;0207
FORMAT_TRACK_OK:	; Track verified: progress star, next track
	ld e,02ah		; print "*" progress indicator
	ld c,002h		;020c
	call BDOS_VEC		;020e
	if NSIDES == 2
	call FMT_NEXT_TRACK	; other side, or step in to the next cylinder
	else
	call FDC_STEP_IN		; next cylinder
	endif
	ld a,00ah		; 10 attempts again
	ld (VAR_RETRY),a		;0216
	pop bc
	djnz FORMAT_TRACK_LOOP
	call DRIVE_SELECT_LED_OFF		; done: drive stays selected, LED off
	ld c,009h		;021f
	ld de,STR_COMPLETED		; print "Format completed"
	call BDOS_VEC		;0224
	ld a,(VAR_DRIVE_SEL)		;0227
	cp 000h			;022a
	jp nz,FORMAT_PRINT_NL		;022c
	ld de,STR_INSERT_MASTER		;022f
	ld c,009h		;0232
	call BDOS_VEC		;0234
FORMAT_DONE_WAIT:	; Wait for ENTER (master back in A:)
	ld c,001h		; read keypress (blocking)
	call BDOS_VEC		;0239
	cp 00dh			; ENTER? -> continue to another format prompt
	jr nz,FORMAT_DONE_WAIT		;023e
FORMAT_PRINT_NL:	; "Format another (Y/N)?"
	ld de,STR_ANOTHER		; "Format another (Y/N)? "
	ld c,009h		;0243
	call BDOS_VEC		;0245
FORMAT_GET_KEY:	; Read single keypress via BDOS
	ld c,001h		;0248
	call BDOS_VEC		;024a
	res 5,a			; force uppercase for Y/N check
	cp 059h			; "Y"? -> restart FORMAT from drive selection
	jp z,FORMAT_PRINT_WARN		;0251
	cp 04eh			; "N"? -> return to CP/M (warm boot)
	jr nz,FORMAT_GET_KEY		;0256
	jp WBOOT_VEC		;0258
FORMAT_WRITE:	; Write Track on the current cylinder/side
	push bc			; save track counter on stack
	call WRITE_TRACK
	if NSIDES == 1
	ld hl,FMT_ID_C		; A1.1 advances C here, before the verify,
	inc (hl)		; so a retried track gets the wrong C
	endif			; (A1.2: FMT_NEXT_TRACK, after the verify)
	pop bc			;0263
	ret			;0264
FORMAT_WPROT_ERR:	; Print "Diskette hardware protected", abort
	ld de,STR_PROTECTED		; print "Diskette hardware protected"
	ld c,009h		;0268
	call BDOS_VEC		;026a
	ld a,(VAR_DRIVE_SEL)		;026d
	cp 000h			;0270
	jp nz,FORMAT_PRINT_NL		;0272
	ld de,STR_INSERT_MASTER		;0275
	ld c,009h		;0278
	call BDOS_VEC		;027a
FORMAT_ANOTHER:	; Prompt "Format another (Y/N)?" after completion
	ld c,001h		;027d
	call BDOS_VEC		;027f
	cp 00dh			;0282
	jr nz,FORMAT_ANOTHER		;0284
	jp FORMAT_PRINT_NL		;0286
FDC_RESTORE:	; Issue FDC RESTORE command (05h), wait not busy
	ld a,005h		; RSTCMD (05h): seek to track 0 with head load + verify
	out (0c0h),a		;028b	; FDCSTS/FDCMD: FD1770 status/command
	call FDC_DELAY		; let the restore get going
FDC_WAIT_BUSY:	; Poll FDC BUSY bit until clear
	in a,(0c0h)		;0290	; FDCSTS/FDCMD: FD1770 status/command
	bit 0,a			; bit 0 = BUSY: still executing?
	jr nz,FDC_WAIT_BUSY		;0294
	ret			;0296
FDC_DELAY:	; Delay ~140 ms (128 x 256 loops); reads nothing
	push bc			; save BC across the FDC command
	ld a,080h		; outer count 128 (not an FDC command)
	ld b,000h		;029a
FDC_SETTLE_DELAY:	; Short delay for head settle
	nop			; short delay for FDC head settle (NOP loop)
	djnz FDC_SETTLE_DELAY		;029d
	dec a			;029f
	jr nz,FDC_SETTLE_DELAY		;02a0
	pop bc			;02a2
	ret			;02a3
FDC_STEP_IN:	; Step in one track (STICMD 55h), wait busy
	ld a,055h		; STICMD (55h): step head inward one track
	out (0c0h),a		;02a6	; FDCSTS/FDCMD: FD1770 status/command
	call FDC_DELAY		;02a8
FDC_STEP_BUSY:	; Poll FDC BUSY after step
	in a,(0c0h)		;02ab	; FDCSTS/FDCMD: FD1770 status/command
	bit 0,a			;02ad
	jr nz,FDC_STEP_BUSY		;02af
	ret			;02b1
VERIFY_TRACK:	; Verify all sectors on current track
	push de			; save DE (track state) and BC
	push bc			;02b3
	push hl			;02b4
	ld c,0c3h		;02b5
	ld d,000h		;02b7
	ld b,000h		;02b9
	ld hl,03000h		;02bb
VERIFY_SECTOR:	; Verify single sector: read + check status
	call READ_SECTOR_DRQ		; verify one sector: read back + check status
	jr nz,VERIFY_DONE		;02c1
	inc d			;02c3
	ld a,d			;02c4
	if REV >= 12
	cp NSECTORS		; A1.2 verifies all 16 sectors
	else
	cp 00ah			; A1.1 verifies sectors 0-9 only
	endif
	jr nz,VERIFY_SECTOR		;02c7
	xor a			;02c9
VERIFY_DONE:	; Verify complete: pop regs, return status
	pop hl			; all sectors verified -> restore regs, return
	pop bc			;02cb
	pop de			;02cc
	ret			;02cd
READ_SECTOR_DRQ:	; Read sector with DRQ polling (polled, no interrupt)
	ld a,d			; set FDC sector register for this sector
	out (0c2h),a		;02cf	; FDCSEC: FD1770 sector register
	ld a,080h		; RDSCMD (80h): read sector back from disk
	out (0c0h),a		;02d3	; FDCSTS/FDCMD: FD1770 status/command
	ei			;02d5
READ_DRQ_POLL:	; Poll DRQ on COM_PORT bit 7, INI to read byte
	in a,(02fh)		;02d6	; COM_PORT: nibble protocol + FDC DRQ (bit 7)
	rla			; DRQ -> carry; not ready -> keep polling
	jr nc,READ_DRQ_POLL		;02d9
	ini			;02db
	jr READ_DRQ_POLL		;02dd
DRIVE_SELECT_LED_ON:	; Select drive N, IN USE asserted (LED on); side 0 (bit 4 stays 1)
	push bc			; save BC across drive select
	ld a,(VAR_DRIVE_SEL)		; A = drive number 0-3 (not an HRD image)
	inc a			;02e3
	ld b,a			;02e4
	ld a,05fh		; 5Fh: all drives off, side 0, MFM, boot ROM off, IN USE on (LED on)
	out (0e0h),a		;02e7	; HRD: system control latch
	ld a,07fh		; 7Fh: single 0 bit, rotated into the drive N select position
DRIVE_ON_MASK:	; Rotate the single 0 bit into drive N select position
	rlca			; 7Fh rotated N+1 times: bit N clear = drive N select
	djnz DRIVE_ON_MASK		;02ec
	and 05fh		; merge: drive N selected, side 0, MFM, ROM off, LED on
	out (0e0h),a		;02f0	; HRD: system control latch
	pop bc			;02f2
	ret			;02f3
DRIVE_SELECT_LED_OFF:	; Select drive N, IN USE released (LED off); side 0 (bit 4 stays 1)
	push bc			; save BC across drive select (LED off variant)
	ld a,(VAR_DRIVE_SEL)		;02f5
	inc a			;02f8
	ld b,a			;02f9
	ld a,0dfh		; DFh: all drives off, side 0, MFM, boot ROM off, IN USE off (LED off)
	out (0e0h),a		;02fc	; HRD: system control latch
	ld a,07fh		; 7Fh: single 0 bit, rotated into the drive N select position
DRIVE_OFF_MASK:	; Rotate the single 0 bit into drive N select position
	rlca			; 7Fh rotated N+1 times: bit N clear = drive N select
	djnz DRIVE_OFF_MASK		;0301
	and 0dfh		; merge: drive N stays selected, side 0, MFM, ROM off, LED off
	out (0e0h),a		;0305	; HRD: system control latch
	pop bc			;0307
	ret			;0308

	if NSIDES == 2
; =====================================================================
; FMT_SELECT_SIDE -- drive N selected, LED on, side = FMT_ID_H (A1.2)
; =====================================================================
; Same select pattern as DRIVE_SELECT_LED_ON, plus SIDE1# (HRD bit 4,
; active low) pulled low for side 1.
; ---------------------------------------------------------------------
FMT_SELECT_SIDE:
	push bc
	ld a,(VAR_DRIVE_SEL)
	inc a
	ld b,a
	ld a,07fh		; single 0 bit ...
FMT_SIDE_MASK:
	rlca			; ... rotated into drive N's select bit
	djnz FMT_SIDE_MASK
	and 05fh		; drive N, side 0, MFM, ROM off, LED on
	ld b,a
	ld a,(FMT_ID_H)
	and a
	ld a,b
	jr z,FMT_SIDE_LATCH
	res SIDE1N,a		; side 1: SIDE1# low
FMT_SIDE_LATCH:
	out (HRD),a
	ld b,00ah		; brief settle, as TOS does
FMT_SIDE_SETTLE:
	djnz FMT_SIDE_SETTLE
	pop bc
	ret

; =====================================================================
; FMT_NEXT_TRACK -- after a verified track (A1.2)
; =====================================================================
; Side 0 done: switch the ID fields (and, next pass, the latch) to
; side 1 of the same cylinder.  Side 1 done: back to side 0, next
; cylinder number in the ID fields, and step the head in.  Advancing C
; only after the verify also lets a retried track keep its C.
; ---------------------------------------------------------------------
FMT_NEXT_TRACK:
	if MIXED
	ld a,(VAR_FMT80)
	or a
	jr z,FMT_NEXT_CYL	; 40-track: side 0 only
	endif
	ld hl,FMT_ID_H
	ld a,(hl)
	xor 001h
	ld (hl),a
	ret nz			; now side 1 of the same cylinder
FMT_NEXT_CYL:
	ld hl,FMT_ID_C
	inc (hl)		; next cylinder
	jp FDC_STEP_IN
	endif

	if MIXED
; =====================================================================
; FMT_BLANK_S1 -- side 1 of cylinder 0 gets a track of 4Eh, no IDs
; =====================================================================
; (A single-sided drive writes it on side 0, which is formatted right
; after.)  Write protection shows up on the first real track.
; ---------------------------------------------------------------------
FMT_BLANK_S1:
	ld hl,FMT_ID_H
	inc (hl)		; side 1 ...
	call FMT_SELECT_SIDE
	dec (hl)		; ... and back to 0 for the format
	ei
	call FMT_BLANK_TRACK
	ret
FMT_BLANK_TRACK:		; Write Track, all 4Eh; FORMAT_INTRPT
	ld c,0c3h		; returns to FMT_BLANK_S1
	ld l,04eh
	ld a,0feh
	out (0c0h),a
FMT_BLANK_DRQ:
	in a,(02fh)
	rla
	jr nc,FMT_BLANK_DRQ
	out (c),l
	jr FMT_BLANK_DRQ
	endif
WRITE_TRACK:	; Write Track (FEh): write complete track format data
	ld de,FMT_ID_ORDER		; R values for sectors 1..15 (+ next track's 0)
	ld c,0c3h		; C = FDC data port (C3h) for OUT (C),reg

; =====================================================================
; WRITE TRACK - FDC Format Data Stream
; =====================================================================
; Issues the WD1770 Write Track command (0FEh). The CPU must feed
; format data bytes to the FDC in real-time via DRQ polling on port
; 2Fh bit 7. The data stream defines the physical track layout:
; gaps (4Eh), sync (00h), ID address marks (FEh), sector data (E5h),
; CRC placeholders (F7h), and data address marks (FBh).
; ---------------------------------------------------------------------
	ld a,0feh		; WRTRACK (FEh): write complete track format to disk
	out (0c0h),a		;0310	; FDCSTS/FDCMD: FD1770 status/command
	ld b,03ch		; B = 60 (3Ch): pre-index gap is 60 bytes of 4Eh
	ld l,04eh		; L = 4Eh: gap fill byte
WT_PRE_GAP_DRQ:	; Write Track: poll DRQ for pre-index gap bytes (4Eh)
	in a,(02fh)		;0316	; COM_PORT: nibble protocol + FDC DRQ (bit 7)
	rla			;0318
	jr nc,WT_PRE_GAP_DRQ		;0319
	out (c),l		;031b
	djnz WT_PRE_GAP_DRQ		;031d
WT_SECTOR_LOOP:	; Write Track: sector data loop (16 sectors)
	ld b,03bh		; B = 59 (3Bh): sector header template byte count
	ld hl,FMT_HDR		; 59-byte sector header (gap, sync, ID, gap, sync, DAM)
WT_SECHDR_DRQ:	; Write Track: poll DRQ for sector header template bytes
	in a,(02fh)		;0324	; COM_PORT: nibble protocol + FDC DRQ (bit 7)
	rla			;0326
	jr nc,WT_SECHDR_DRQ		;0327
	outi			;0329
	jr nz,WT_SECHDR_DRQ		;032b
	push hl			;032d
	ld l,0e5h		;032e
	ld a,(de)		;0330
	ld (FMT_ID_R),a		;0331
WT_FILL_DRQ:	; Write Track: poll DRQ for E5h data fill bytes
	in a,(02fh)		;0334	; COM_PORT: nibble protocol + FDC DRQ (bit 7)
	rla			;0336
	jr nc,WT_FILL_DRQ		;0337
	out (c),l		;0339
	djnz WT_FILL_DRQ		;033b
	inc de			;033d
	pop hl			;033e
	ld b,019h		;033f
WT_POSTHDR_DRQ:	; Write Track: poll DRQ for post-header/CRC gap bytes
	in a,(02fh)		;0341	; COM_PORT: nibble protocol + FDC DRQ (bit 7)
	rla			;0343
	jr nc,WT_POSTHDR_DRQ		;0344
	outi			;0346
	jr nz,WT_POSTHDR_DRQ		;0348
	ld a,(de)		;034a
	cp 0ffh			;034b
	jr nz,WT_SECTOR_LOOP		;034d
	ld l,04eh		;034f
WT_FINAL_DRQ:	; Write Track: poll DRQ for final gap fill to end of track
	in a,(02fh)		;0351	; COM_PORT: nibble protocol + FDC DRQ (bit 7)
	rla			;0353
	jr nc,WT_FINAL_DRQ		;0354
	out (c),l		;0356
	jr WT_FINAL_DRQ		;0358
BUILD_SECTOR_ID:	; Build sector ID field bytes
	ld de,FMT_GAPS		; (count, byte) pairs
	ld hl,FMT_HDR		; build the header template here
	call FILL_PATTERN		;0360
	call FILL_PATTERN		;0363
	ld (hl),0feh		;0366
	inc hl			;0368
	ld a,000h		;0369
	ld (hl),a		;036b
	inc hl			;036c
	ld (hl),000h		;036d
	inc hl			;036f
	ld (hl),000h		;0370
	inc hl			;0372
	ld (hl),001h		;0373
	inc hl			;0375
	ld (hl),0f7h		;0376
	inc hl			;0378
	call FILL_PATTERN		;0379
	call FILL_PATTERN		;037c
	call FILL_PATTERN		;037f
	ld (hl),0fbh		;0382
	inc hl			;0384
	ld (hl),0f7h		;0385
	inc hl			;0387
	call FILL_PATTERN		;0388
	ret			;038b
FILL_PATTERN:	; Fill N bytes with pattern value (B=count, A=value)
	ld a,(de)		; read byte count from (DE)
	ld b,a			; B = count
	inc de			;038e
	ld a,(de)		; read fill value from (DE)
	inc de			;0390
FILL_LOOP:	; Fill inner loop: LD (HL),A / INC HL / DJNZ
	ld (hl),a		; store pattern byte at (HL)
	inc hl			; advance destination pointer
	djnz FILL_LOOP		;0393
	ret			;0395
FMT_ID_ORDER:	; R of the NEXT sector, taken after each header goes out
	defb 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 0
	defb 0FFh		; end of track
FMT_GAPS:	; FILL_PATTERN (count, byte) pairs for BUILD_SECTOR_ID
	defb 12, 000h		; pre-ID sync zeros
	defb 3, 0F5h		; -> A1 A1 A1 (missing clock)
	defb 22, 04Eh		; gap 2
	defb 12, 000h		; pre-data sync zeros
	defb 3, 0F5h		; -> A1 A1 A1
	defb 24, 04Eh		; gap 3
FORMAT_INTRPT:	; IM1 FDC handler: POP AF, IN A,(C0h), mask errors, RET

; =====================================================================
; INTRPT - FDC Interrupt Handler (installed at 0038h)
; =====================================================================
; Identical pattern to CBIOS INTRPT: POP AF destroys the return
; address of the polling loop, reads FDC status, masks error bits,
; returns to the caller of the FDC command routine.
; ---------------------------------------------------------------------
	pop af			; discard return address (breaks FDC polling loop)
	in a,(0c0h)		;03b4	; FDCSTS/FDCMD: FD1770 status/command
	bit 6,a			; check write-protect (bit 6): return NZ if protected
	ret nz			; mask CRC error (bit 3), RNF (bit 4), lost data (bit 2)
	and 01ch		;03b9
	ret			;03bb

; =====================================================================
; WORK AREA (E5h = uninitialised in the .COM file)
; =====================================================================
FMT_HDR:	; header template, built by BUILD_SECTOR_ID: 16 bytes
	defs 16, 0E5h	; of sync + FEh, then C H R N F7h, 22x4Eh,
FMT_ID_C:	; ID field C: cylinder
	defb 0E5h
FMT_ID_H:	; ID field H: side (always 0 in A1.1)
	defb 0E5h
FMT_ID_R:	; ID field R: sector, set per sector from FMT_ID_ORDER
	defb 0E5h
	defs 65, 0E5h	; 12x00h, 3xF5h, FBh | F7h, 24x4Eh (post-data part)
FMT_ALT_ORDER:	; unused 2:1 ID order, left over from an earlier FORMAT
	defb 1, 3, 5, 7, 9, 11, 13, 15, 0, 2, 4, 6, 8, 10, 12, 14, 0FFh
VAR_DRIVE_SEL:	; drive to format (0-3)
	defb 0E5h
VAR_RETRY:	; attempts left for the current track
	defb 0E5h, 0E5h
	if MIXED
VAR_FMT80:	; 0: 40 tracks, side 0; else 80 x 2
	defb 0E5h
	endif

; =====================================================================
; MESSAGES ($-terminated, BDOS function 9)
; =====================================================================
STR_BANNER:
	defb CR, LF
	if MIXED
	defm "     *** TC COMPUTERS CP/M DISK FORMAT Version 1.2 ***"
	defb CR, LF
	defm "     80DS (80 tracks, 2 sides) or 40 tracks (A1.1)"
	else
	if REV >= 12
	defm "     *** TC COMPUTERS CP/M DISK FORMAT Version 1.1 ***"
	defb CR, LF
	defm "     80DS: 80 tracks, 2 sides -- based on Version 1.0"
	else
	defm "     *** TC COMPUTERS CP/M DISK FORMAT Version 1.0 ***"
	endif
	endif
	defb CR, LF
	defm "         Copyright by TMX Portugal"
	defb CR, LF, LF
	defm "ATTENTION: This program erases and formats"
	defb CR, LF
	defm "           the diskette in the specified drive$"
STR_SELECT_DRV:
	defb CR, LF, LF
	defm "Select drive (A: B: C: D:) or Q to return CP/M :$"
STR_PUT_DISK:
	defb CR, LF, CR, LF
	defm "Put the diskette to be formatted in drive $"
STR_THEN_ENTER:
	defm ":"
	defb CR, LF
	defm "Then type ENTER"
	defb LF, CR, LF, CR
	defm "$"
STR_FORMAT_YN:
	defm "Format: (Y/N)? $"
STR_INSERT_MASTER:
	defb CR, LF, CR, LF
	defm "Insert master in drive A then type ENTER"
	defb CR, LF
	defm "$"
STR_COMPLETED:
	defb CR, LF, LF
	defm "Format completed"
	defb CR, LF
	defm "$"
STR_UNUSED:	; not referenced
	defb CR, LF
	defm "       $"
STR_PROTECTED:
	defm "Diskette hardware protected$"
STR_NEWLINE2:
	defb CR, LF, LF
	defm "$"
STR_HW_FAULT:
	defb CR, LF
	defm "Hardware fault on drive $"
STR_ANOTHER:
	defb CR, LF, LF
	defm "Format another (Y/N)? $"
	if MIXED
STR_TRACKS:
	defm "  40 or 80 tracks (4/8)? $"
	endif

; =====================================================================
; Pad to whole 128-byte records with E5h (the original file is 1536
; bytes: 12 records)
; =====================================================================
FORMAT_END:
	if REV >= 12
	defs (FORMAT_END + 127) / 128 * 128 - FORMAT_END, 0E5h
	else
	defs 0700h - FORMAT_END, 0E5h
	endif
