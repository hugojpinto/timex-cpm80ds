; =====================================================================
; backup.asm -- BACKUP.COM, Timex FDD3000 CP/M whole-disk copy
; =====================================================================
;
; A1.1  "TC COMPUTERS CP/M BACKUP - Version 1.0", TMX Portugal: 40
;       tracks, side 0.
; A1.2  Version 1.1: all NTRK CP/M tracks (80 cylinders x 2 sides).
; A1.3  Version 1.2: 40 or 160 tracks, as the source disk is (the BDOS
;       logs it in and the CBIOS tells the format by its DPB); format
;       the destination the same way first.
;
; Copies track by track with a read-back verify, driving the FD1770
; directly.  The counters hold CP/M track numbers; on double-sided
; media track T is cylinder T/2, side T AND 1 (as TOS and the A1.2
; CBIOS do), so A1.2 halves them before they reach the FDC track
; register or a seek, and SELECT_DRIVE latches the side of the target
; track (CURRENT_SECTOR, despite its name).  Variable names are the
; original disassembly's; their real roles:
;   CURRENT_SECTOR   track being transferred (seek target)
;   CURRENT_TRACK    track the heads are on (two-drive mode)
;
; The A1.1 configuration reassembles to the original BACKUP.COM.
;
; =====================================================================

	include "cpm_equs.inc"


	org 00100h


; =====================================================================
; BACKUP.COM - Timex FDD3000 CP/M Disk Backup Utility
; =====================================================================
;
; Binary:  BACKUP.COM (A1.1 original: 1536 bytes)
; Origin:  0100h (CP/M TPA)
; System:  TC COMPUTERS CP/M BACKUP - Version 1.0
;          Copyright by TMX Portugal
;
; Copies all NTRK CP/M tracks (40, or 160 on 80DS) with sector-by-sector
; verification. Direct FDC access (same INTRPT pattern as CBIOS and
; FORMAT.COM). Two operational modes:
;
; TWO-DRIVE MODE (src != dst):
;   For each track:
;     1. Select source drive, seek to track, read 16 sectors -> 1000h
;     2. Select dest drive, seek to track, write 16 sectors from 1000h
;     3. Select dest, re-read track -> 3000h, compare 1000h vs 3000h
;     4. If verify fails: retry write up to 5 times
;   Buffer: 4 KB at 1000h (source) + 4 KB at 3000h (verify)
;
; SINGLE-DRIVE MODE (src == dst, disk swapping):
;   Copies in batches of 6 tracks (24 KB per batch fits in RAM):
;     1. Prompt "Insert Master", read 6 tracks -> 1000h (24 KB)
;     2. Prompt "Insert Slave", write 6 tracks from 1000h
;     3. Re-read slave -> 7000h, compare 1000h vs 7000h (24 KB each)
;     4. If verify fails: retry batch up to 5 times
;     5. Advance 6-track window, repeat until all tracks are copied
;   Buffer: 24 KB at 1000h (master) + 24 KB at 7000h (verify)
;   The last batch is 4 tracks (36-39, or 156-159 on 80DS): A1.2 takes
;   27 master/slave swaps on one drive
;
; =====================================================================
	nop			;0100
	nop			;0101
	nop			;0102
BACKUP_INIT:	; Install IM1 handler at 0038h, set stack, print title
	im 1			; set IM 1 for FDC interrupt handling
	di			; disable interrupts during setup
	ld sp,00fffh		; stack at top of available RAM (0FFFh)
	ld hl,00038h		; HL = RST 38h vector address
	ld (hl),0c3h		; plant JP opcode at 0038h
	inc hl			;010e
	ld de,INTRPT		; DE = INTRPT handler address
	ld a,e			; install low byte of handler
	ld (hl),a		;0113
	inc hl			;0114
	ld a,d			; install high byte -> 0038h now has JP INTRPT
	ld (hl),a		;0116
	ld de,STR_TITLE		; print title banner (VT52 clear + copyright)
	call PRINT_STRING		;011a
GET_SRC_DRIVE:	; Prompt for source drive letter (A-D)
	ld de,STR_SRC_PROMPT		; print "Source drive >"
	call PRINT_STRING		;0120
	call READ_DRIVE_KEY		; read drive key, force uppercase, subtract "A"
	cp 004h			; drive number must be < 4 (A-D only)
	jr nc,GET_SRC_DRIVE		; invalid drive -> re-prompt
	ld (SRC_DRIVE),a		; save source drive number (0-3)
GET_DST_DRIVE:	; Prompt for destination drive letter (A-D)
	ld de,STR_DST_PROMPT		; print "Destination drive >"
	call PRINT_STRING		;0130
	call READ_DRIVE_KEY		;0133
	cp 004h			; validate destination drive range
	jr nc,GET_DST_DRIVE		;0138
	ld (DST_DRIVE),a		; save destination drive number
GET_CONFIRM:	; "Press ENTER to execute or Q to reboot CP/M"
	ld de,STR_PRESS_ENTER		; print "Press ENTER to execute or Q to reboot"
	call PRINT_STRING		;0140
	ld c,001h		; BDOS func 1: read keypress (blocking)
	call BDOS_VEC		;0145
	cp 00dh			; ENTER (0Dh)? -> proceed with backup
	jr z,CHECK_SAME_DRV		;014a
	res 5,a			; force uppercase for Q check
	cp 051h			; "Q" (51h)? -> reboot CP/M
	jr nz,GET_CONFIRM		;0150
	jp WBOOT_VEC		; JP WBOOT: return to CP/M
CHECK_SAME_DRV:	; If src==dst: single-drive mode (swap disks per track)
	if MIXED
	call SRC_FORMAT		; 40 or 160 tracks?
	endif
	ld a,(SRC_DRIVE)		; load source drive number
	ld b,a			;0158
	ld a,(DST_DRIVE)		; load destination drive number
	cp b			; source == dest? -> single-drive mode
	jp z,ONE_DRV_INIT		;015d
	ld (ACTIVE_DRIVE),a		; set active drive to destination
	call SELECT_DRIVE		; select destination drive via HRD
	ld a,00ah		; set retry counter to 10
	ld (IO_RETRIES),a		;0168
TWO_DRV_INIT:	; Two-drive mode: select source, FDC RESTORE
	call FDC_RESTORE		; FDC RESTORE: seek dest drive to track 0
	jr nz,TWO_DRV_RESTORE		; RESTORE OK? -> proceed to check write-protect
	ld a,(IO_RETRIES)		; RESTORE failed: decrement retry counter
	dec a			;0173
	ld (IO_RETRIES),a		;0174
	jp z,HW_FAULT		; all retries exhausted -> hardware fault
	jr TWO_DRV_INIT		;017a
TWO_DRV_RESTORE:	; Wait for FDC RESTORE to complete (retry loop)
	call CHECK_WRITE_PROT		; check if dest disk is write-protected
	jp nz,WP_ERROR		; write-protected -> print error
	xor a			; clear track and sector counters to 0
	ld (CURRENT_SECTOR),a		;0183
	ld (CURRENT_TRACK),a		;0186
TWO_DRV_LOOP:	; Two-drive copy: outer track loop (0..NTRK-1)
	ld a,(SRC_DRIVE)		; set active drive = source
	ld (ACTIVE_DRIVE),a		;018c
	call SELECT_DRIVE		; select source drive via HRD
	ld a,(CURRENT_TRACK)		; track the heads are on ...
	if NSIDES == 2
	if MIXED
	call TRK2CYL
	else
	srl a			; ... as a cylinder
	endif
	endif
	out (0c1h),a		;0195	; FDCTRK: FD1770 track register
	call SEEK_TO_TRACK		; seek source drive to current track
	ld a,00ah		; retry counter = 10 for read
	ld (IO_RETRIES),a		;019c
TWO_RD_SOURCE:	; Select source drive, seek to track, read 16 sectors
	ld hl,01000h		; buffer at 1000h: read source track here
	call READ_ALL_SECS		; read all 16 sectors of source track into buffer
	jr z,TWO_RD_DONE		; read OK? -> write to destination
	call SEEK_TO_TRACK		; read failed: seek again and retry
	ld a,(IO_RETRIES)		;01aa
	dec a			; decrement read retry counter
	ld (IO_RETRIES),a		;01ae
	jp z,HW_FAULT		; all read retries exhausted -> hardware fault
	jr TWO_RD_SOURCE		;01b4
TWO_RD_DONE:	; Track read OK: set 5 verify retries
	ld a,005h		; set verify retry counter to 5
	ld (VERIFY_RETRIES),a		;01b8
TWO_WR_DEST:	; Select dest drive, seek to track, write 16 sectors
	ld a,(DST_DRIVE)		; set active drive = destination
	ld (ACTIVE_DRIVE),a		;01be
	call SELECT_DRIVE		; select dest drive via HRD
	ld a,(CURRENT_TRACK)		; track the heads are on ...
	if NSIDES == 2
	if MIXED
	call TRK2CYL
	else
	srl a			; ... as a cylinder
	endif
	endif
	out (0c1h),a		;01c7	; FDCTRK: FD1770 track register
	call SEEK_TO_TRACK		; seek dest drive to current track
	ld a,00ah		; retry counter = 10 for write
	ld (IO_RETRIES),a		;01ce
TWO_WR_RETRY:	; Write retry loop with 10 retries
	ld hl,01000h		; buffer at 1000h: write to dest track
	call WRITE_ALL_SECS		; write all 16 sectors from buffer to dest
	jr z,TWO_VERIFY		; write OK? -> verify
	call SEEK_TO_TRACK		; write failed: seek again and retry
	ld a,(IO_RETRIES)		;01dc
	dec a			;01df
	ld (IO_RETRIES),a		;01e0
	jp z,HW_FAULT		; all write retries exhausted -> hardware fault
	jr TWO_WR_RETRY		;01e6
TWO_VERIFY:	; Re-read dest track into verify buffer at 3000h
	call SELECT_DRIVE		; select dest drive for verify read-back
	ld a,00ah		; retry counter = 10 for verify read
	ld (IO_RETRIES),a		;01ed
TWO_VER_RETRY:	; Verify read retry loop
	ld hl,03000h		; verify buffer at 3000h: re-read dest track here
	call READ_ALL_SECS		; read dest track into verify buffer
	jr z,TWO_COMPARE		; read OK? -> compare buffers
	call SEEK_TO_TRACK		; verify read failed: retry
	ld a,(IO_RETRIES)		;01fb
	dec a			;01fe
	ld (IO_RETRIES),a		;01ff
	jp z,HW_FAULT		; all verify read retries exhausted -> fault
	jr TWO_VER_RETRY		;0205
TWO_COMPARE:	; Compare source buffer (1000h) vs verify buffer (3000h)
	ld hl,01000h		; compare 4096 bytes: source (1000h) vs verify (3000h)
	ld bc,01000h		; BC = 4096 (1000h) bytes to compare
	ld de,03000h		; DE = verify buffer at 3000h
	call MEM_COMPARE		; byte-by-byte comparison (CPI loop)
	jr nz,TWO_VER_FAIL		; mismatch? -> decrement verify retry, re-write track
	ld a,(CURRENT_SECTOR)		; load current sector counter
	ld (CURRENT_TRACK),a		; will be next track on next iteration
	inc a			; increment and save new sector/track position
	ld (CURRENT_SECTOR),a		;021c
	if MIXED
	ld hl,VAR_NTRK
	cp (hl)
	else
	cp NTRK			; all tracks done?
	endif
	jr z,COPY_COMPLETE		; yes -> backup complete, print results
	jp TWO_DRV_LOOP		; no -> loop back for next track
TWO_VER_FAIL:	; Verify mismatch: decrement retry, re-write track
	ld a,(VERIFY_RETRIES)		; load verify retry counter
	dec a			; decrement
	ld (VERIFY_RETRIES),a		;022a
	jp z,HW_FAULT		; all 5 verify retries exhausted -> hardware fault
	jp TWO_WR_DEST		; retries left -> re-write dest track and verify again
COPY_COMPLETE:	; Print "Backup completed", ask "Another?"
	ld de,STR_COMPLETED		; print "Backup completed"
	call PRINT_STRING		;0236
	ld de,STR_ANOTHER		; print "Another backup [Y/N]?"
	call PRINT_STRING		;023c
ANOTHER_PROMPT:	; Y/N loop: Y=restart, N=reboot
	ld c,001h		; BDOS func 1: read Y/N key
	call BDOS_VEC		;0241
	res 5,a			; force uppercase
	cp 059h			; "Y" (59h)? -> restart backup from IM 1 init
	jp z,BACKUP_INIT		;0248
	cp 04eh			; "N" (4Eh)? -> warm boot, return to CP/M
	jp z,WBOOT_VEC		;024d
ANOTHER_RETRY:	; Re-display prompt on invalid key
	ld de,STR_ANOTHER		; invalid key -> re-display prompt
	call PRINT_STRING		;0253
	jr ANOTHER_PROMPT		;0256
ONE_DRV_INIT:	; Single-drive mode: same src/dst, swap disks each batch

; =====================================================================
; SINGLE-DRIVE COPY MODE (0258h)
; =====================================================================
; When source and destination are the same drive, the user must swap
; diskettes between reads and writes. Tracks are copied in batches
; of 6 (fitting 24 KB of sector data in RAM at 1000h-6FFFh) to
; minimise the number of disk swaps.
; ---------------------------------------------------------------------
	ld a,(SRC_DRIVE)		; same source and dest: single-drive swap mode
	ld (ACTIVE_DRIVE),a		;025b
	call SELECT_DRIVE		; select source drive via HRD
	ld a,00ah		; retry counter = 10 for initial RESTORE
	ld (IO_RETRIES),a		;0263
ONE_DRV_RESTORE:	; Single-drive: FDC RESTORE retry loop
	call FDC_RESTORE		; FDC RESTORE: seek to track 0
	jr nz,ONE_DRV_SETUP		; RESTORE OK? -> proceed
	ld a,(IO_RETRIES)		;026b
	dec a			;026e
	ld (IO_RETRIES),a		;026f
	jp z,HW_FAULT		; all retries exhausted -> fault
	jr ONE_DRV_RESTORE		;0275
ONE_DRV_SETUP:	; Init track counters, 6 tracks per batch
	xor a			; clear all counters (track, sector, batch base)
	ld (BATCH_BASE_TRK),a		;0278
	ld (CURRENT_SECTOR),a		;027b
	ld (CURRENT_TRACK),a		;027e
	ld a,006h		; batch size = 6 tracks per swap (24KB fits in RAM)
	ld (BATCH_LIMIT_TRK),a		;0283
ONE_BATCH_LOOP:	; Outer batch loop: read master, write slave, verify
	ld a,00ah		; retry counter = 10 for this batch
	ld (IO_RETRIES),a		;0288
ONE_RD_MASTER:	; Read batch of tracks from master into 1000h
	ld hl,01000h		; read batch into buffer at 1000h (6 tracks x 4KB = 24KB)
	call READ_TRACK		;028e
	jr nz,ONE_RD_MASTER		;0291
	ld de,STR_INSERT_SLV		; print "Insert Slave diskette in drive X:"
	call PRINT_STRING		;0296
	ld a,(DST_DRIVE)		; load dest drive letter for display
	add a,041h		; add "A" (41h) to convert to letter
	ld e,a			;029e
	call PRINT_CHAR		;029f
	ld e,03ah		; print colon after drive letter
	call PRINT_CHAR		;02a4
ONE_WAIT_ENTER:	; Wait for ENTER keypress after disk swap
	ld de,STR_THEN_ENTER		; print "then type ENTER"
	call PRINT_STRING		;02aa
	ld c,001h		; BDOS func 1: wait for ENTER
	call BDOS_VEC		;02af
	cp 00dh			; ENTER pressed? -> continue
	jr nz,ONE_WAIT_ENTER		; not ENTER -> keep waiting
	call SELECT_DRIVE		; select drive for slave write
	call CHECK_WRITE_PROT		; check write-protect on slave disk
	jp nz,WP_ERROR		; write-protected -> error
	ld a,005h		; verify retry counter = 5
	ld (VERIFY_RETRIES),a		;02c1
	ld a,00ah		; retry counter = 10 for batch write
	ld (IO_RETRIES),a		;02c6
ONE_WR_SLAVE:	; Write batch from buffer to slave disk
	ld a,(BATCH_BASE_TRK)		; restore batch base track position
	ld (CURRENT_SECTOR),a		;02cc
ONE_WR_TRACKS:	; Write tracks from buffer
	ld hl,01000h		; write batch from 1000h to slave
	call WRITE_TRACK		; write failed? -> retry
	jr nz,ONE_WR_TRACKS		;02d5
	ld a,00ah		; retry counter = 10 for verify read
	ld (IO_RETRIES),a		;02d9
	ld a,(BATCH_BASE_TRK)		; restore batch base for verify
	ld (CURRENT_SECTOR),a		;02df
ONE_VER_READ:	; Re-read slave into verify buffer at 7000h
	ld hl,07000h		; verify buffer at 7000h: re-read slave
	call READ_TRACK		; verify read failed? -> retry
	jr nz,ONE_VER_READ		;02e8
	ld hl,01000h		; compare 24KB: master (1000h) vs verify (7000h)
	ld bc,06000h		; BC = 6000h (24576 bytes to compare)
	ld de,07000h		; DE = verify buffer at 7000h
	call MEM_COMPARE		; byte-by-byte comparison
	jr nz,ONE_VER_FAIL		; mismatch? -> decrement verify retry, re-write batch
	ld a,(BATCH_LIMIT_TRK)		;02f8
	if MIXED
	ld hl,VAR_NTRK
	cp (hl)
	jp z,ONE_COMPLETE
	ld (BATCH_BASE_TRK),a
	add a,006h
	ld b,a
	ld a,(hl)
	add a,2			; ran past the end (both 40 and 160
	cp b			; are 6n + 4)?
	ld a,b
	jr nz,ONE_NEXT_BATCH
	ld a,(hl)		; last batch ends at the last track
	else
	cp NTRK			; all tracks done?
	jp z,ONE_COMPLETE		; yes -> backup complete
	ld (BATCH_BASE_TRK),a		; save new batch base track
	add a,006h		; advance by 6 tracks for next batch
	cp NTRK + 2		; ran past the end? (NTRK = 6n + 4, so the
				; last batch is 4 tracks: 40 and 160 both are)
	jr nz,ONE_NEXT_BATCH		;0307
	ld a,NTRK		; last batch ends at the last track
	endif
ONE_NEXT_BATCH:	; Advance 6-track window, loop for next batch
	ld (BATCH_LIMIT_TRK),a		; save batch limit for next iteration
	call PROMPT_INSERT		; prompt to insert master disk again
	jp ONE_BATCH_LOOP		;0311
ONE_VER_FAIL:	; Verify failed: retry counter, re-write batch
	ld a,(VERIFY_RETRIES)		;0314
	dec a			;0317
	ld (VERIFY_RETRIES),a		;0318
	jp z,HW_FAULT		;031b
	jp ONE_WR_SLAVE		;031e
ONE_COMPLETE:	; Single-drive copy complete, print results
	ld de,STR_COMPLETED		;0321
	call PRINT_STRING		;0324
	call PROMPT_INSERT		;0327
	ld de,STR_ANOTHER		;032a
	call PRINT_STRING		;032d
	jp ANOTHER_PROMPT		;0330
READ_TRACK:	; Read track: select drive, seek, read 16 sectors to (HL)

; =====================================================================
; TRACK I/O SUBROUTINES (0333h-038Ch)
; =====================================================================
; READ_TRACK:  select drive, seek, read all 16 sectors to (HL)
; WRITE_TRACK: select drive, seek, write all 16 sectors from (HL)
; Both use the sector counter at CURRENT_SECTOR (04D5h) and loop
; D through 0..15, calling READ_ONE_SEC/WRITE_ONE_SEC per sector.
; ---------------------------------------------------------------------
	call SELECT_DRIVE		; select drive, seek to track, prepare for sector I/O
	call SEEK_TO_TRACK		; seek FDC head to target track
	call READ_ALL_SECS		; read all 16 sectors into buffer at HL
	jr z,READ_NEXT_SEC		;033c
	ld a,(IO_RETRIES)		;033e
	dec a			;0341
	ld (IO_RETRIES),a		;0342
	jp z,HW_FAULT		;0345
	ld a,(BATCH_BASE_TRK)		;0348
	ld (CURRENT_SECTOR),a		;034b
	ret			;034e
READ_NEXT_SEC:	; Advance sector, check if track complete (16 sectors)
	ld a,(CURRENT_SECTOR)		; heads are now on this track:
	if NSIDES == 2
	push af			; (A is the track counter below)
	if MIXED
	call TRK2CYL
	else
	srl a			; its cylinder ...
	endif
	out (0c1h),a		; ... to the FDC track register
	pop af
	else
	out (0c1h),a		; tell the FDC track register
	endif
	inc a			; increment sector counter
	ld (CURRENT_SECTOR),a		;0355
	ld b,a			; compare with batch limit
	ld a,(BATCH_LIMIT_TRK)		;0359
	cp b			;035c
	ret z			; all sectors in batch read -> return Z
	jr READ_TRACK		;035e
WRITE_TRACK:	; Write track: select drive, seek, write 16 sectors from (HL)
	call SELECT_DRIVE		; select drive, seek, prepare for write
	call SEEK_TO_TRACK		;0363
	call WRITE_ALL_SECS		; write all 16 sectors from buffer at HL
	jr z,WRITE_NEXT_SEC		;0369
	ld a,(IO_RETRIES)		;036b
	dec a			;036e
	ld (IO_RETRIES),a		;036f
	jp z,HW_FAULT		;0372
	ld a,(BATCH_BASE_TRK)		;0375
	ld (CURRENT_SECTOR),a		;0378
	ret			;037b
WRITE_NEXT_SEC:	; Advance sector, check if track complete
	ld a,(CURRENT_SECTOR)		; heads are now on this track:
	if NSIDES == 2
	push af			; (A is the track counter below)
	if MIXED
	call TRK2CYL
	else
	srl a			; its cylinder ...
	endif
	out (0c1h),a		; ... to the FDC track register
	pop af
	else
	out (0c1h),a		; tell the FDC track register
	endif
	inc a			;0381
	ld (CURRENT_SECTOR),a		;0382
	ld b,a			;0385
	ld a,(BATCH_LIMIT_TRK)		;0386
	cp b			;0389
	ret z			;038a
	jr WRITE_TRACK		;038b
FDC_RESTORE:	; FDC RESTORE (05h): seek track 0, check drive ready

; =====================================================================
; LOW-LEVEL FDC ROUTINES (038Dh-0441h)
; =====================================================================
; Same patterns as CBIOS: FDC commands terminated by IM1 INTRPT
; handler (POP AF breaks JR $ spin-wait). Polled DRQ via COM_PORT
; bit 7, sector data transferred by INI (read) or OUTI (write).
; SEEK uses SEKCMD (15h) with verify and 10-retry + RESTORE logic.
; Drive select via HRD port E0h with bitmask rotation.
; ---------------------------------------------------------------------
	call FDC_RESTORE_CMD		; issue FDC RESTORE (05h) + wait BUSY clear
	in a,(0c0h)		;0390	; FDCSTS/FDCMD: FD1770 status/command
	bit 2,a			;0392
	ret			;0394
FDC_RESTORE_CMD:	; EI + issue RSTCMD, then JR $ (broken by INTRPT)
	ei			; EI for interrupt-driven FDC completion
	ld a,005h		; RSTCMD (05h): seek track 0 with verify
	out (0c0h),a		;0398	; FDCSTS/FDCMD: FD1770 status/command
FDC_RESTORE_SPIN:	; JR $ spin-wait for FDC completion interrupt
	jr FDC_RESTORE_SPIN		; JR $: spin-wait (broken by INTRPT POP AF)
READ_ALL_SECS:	; Read 16 sectors into buffer at HL (polled DRQ)
	ld c,0c3h		; C = FDC data port (C3h) for INI instruction
	ld d,000h		; D = sector number (starts at 0)
	ld b,000h		; B = 0: 256-byte counter for INI (wraps 0->255->0)
READ_SEC_LOOP:	; Read sector loop: iterate D=0..15
	call READ_ONE_SEC		;03a2
	ret nz			;03a5
	inc d			;03a6
	ld a,d			;03a7
	cp 010h			;03a8
	jr nz,READ_SEC_LOOP		;03aa
	call DRIVE_SELECT_LED_OFF		;03ac
	xor a			;03af
	ret			;03b0
READ_ONE_SEC:	; Read single sector: RDSCMD (80h), INI loop, JR $ wait
	ei			; EI: enable interrupts before FDC command
	ld a,d			; A = current sector number
	out (0c2h),a		;03b3	; FDCSEC: FD1770 sector register
	ld a,080h		; RDSCMD (80h): read single sector
	out (0c0h),a		;03b7	; FDCSTS/FDCMD: FD1770 status/command
READ_DRQ_POLL:	; Poll DRQ (COM_PORT bit 7), INI byte transfer
	in a,(02fh)		;03b9	; COM_PORT: nibble protocol + FDC DRQ (bit 7)
	rla			; DRQ -> carry; not set -> keep polling
	jr nc,READ_DRQ_POLL		;03bc
	ini			; INI: read FDC data byte -> (HL), HL++, B--
	jr nz,READ_DRQ_POLL		; B != 0 -> more bytes to read (256 total)
READ_INTRPT_SPIN:	; JR $ spin: broken by INTRPT on FDC completion
	jr READ_INTRPT_SPIN		; JR $: spin-wait for FDC interrupt (sector complete)
WRITE_ALL_SECS:	; Write 16 sectors from buffer at HL (polled DRQ)
	ld c,0c3h		; C = FDC data port for OUTI
	ld d,000h		;03c6
	ld b,000h		;03c8
WRITE_SEC_LOOP:	; Write sector loop: iterate D=0..15
	call WRITE_ONE_SEC		;03ca
	ret nz			;03cd
	inc d			;03ce
	ld a,d			;03cf
	cp 010h			;03d0
	jr nz,WRITE_SEC_LOOP		;03d2
	call DRIVE_SELECT_LED_OFF		;03d4
	xor a			;03d7
	ret			;03d8
WRITE_ONE_SEC:	; Write single sector: WRSCMD (A0h), OUTI loop, JR $ wait
	ei			; EI before write command
	ld a,d			; A = sector number for write
	out (0c2h),a		;03db	; FDCSEC: FD1770 sector register
	ld a,0a0h		; WRSCMD (A0h): write single sector
	out (0c0h),a		;03df	; FDCSTS/FDCMD: FD1770 status/command
WRITE_DRQ_POLL:	; Poll DRQ, OUTI byte transfer
	in a,(02fh)		;03e1	; COM_PORT: nibble protocol + FDC DRQ (bit 7)
	rla			;03e3
	jr nc,WRITE_DRQ_POLL		;03e4
	outi			; OUTI: write byte from (HL) -> FDC, HL++, B--
	jr nz,WRITE_DRQ_POLL		; B != 0 -> more bytes to write
WRITE_INTRPT_SPIN:	; JR $ spin: broken by INTRPT on FDC completion
	jr WRITE_INTRPT_SPIN		; JR $: spin-wait for FDC interrupt
MEM_COMPARE:	; Compare BC bytes: (HL) vs (DE). CPI loop. Z=match
	ld a,(de)		; compare (HL) with (DE), advance both, decrement BC
	cpi			; CPI: compare A with (HL), HL++, BC--
	ret nz			; mismatch -> return NZ
	ret po			; BC = 0 (overflow)? -> all bytes compared, return Z
	inc de			; advance DE to match HL advance from CPI
	jr MEM_COMPARE		;03f2
SEEK_TO_TRACK:	; Seek FDC head to track with 10 retries + RESTORE on error
	ld a,00ah		; set seek retry counter to 10
	ld (SEEK_RETRIES),a		;03f6
SEEK_RETRY:	; Seek retry loop: issue seek, check status bits 3-4
	ld a,(CURRENT_SECTOR)		; target track ...
	if NSIDES == 2
	if MIXED
	call TRK2CYL
	else
	srl a			; ... as a cylinder (side: SELECT_DRIVE)
	endif
	endif
	call SEEK_CMD		; issue SEEK with verify (SEKCMD 15h)
	and 018h		; check status bits 3-4 (CRC error, RNF)
	push af			;0401
	ld a,(SEEK_RETRIES)		; load seek retry counter
	dec a			; decrement
	ld (SEEK_RETRIES),a		;0406
	jp z,HW_FAULT		; all 10 seek retries exhausted -> hardware fault
	pop af			;040c
	ret z			;040d
	call FDC_RESTORE		; seek failed: do FDC RESTORE (re-home) before retry
	jr SEEK_RETRY		;0411
SEEK_CMD:	; Issue FDC SEEK (15h) with verify, JR $ wait
	out (0c3h),a		;0413	; FDCDAT: FD1770 data register
	ei			; EI for interrupt-driven seek
	ld a,015h		; SEKCMD (15h): seek with verify
	out (0c0h),a		;0418	; FDCSTS/FDCMD: FD1770 status/command
SEEK_SPIN:	; JR $ spin: broken by INTRPT after seek complete
	jr SEEK_SPIN		; JR $: spin-wait for seek complete (broken by INTRPT)
SELECT_DRIVE:	; Select drive via HRD (E0h): build bitmask, LED on
	ld a,(ACTIVE_DRIVE)		; load active drive number
	inc a			; B = drive + 1 (for rotate count)
	ld b,a			;0420
	ld a,05fh		; 5Fh: all drives off, side 0, MFM, boot ROM off, IN USE on (LED on)
	out (0e0h),a		;0423	; HRD: system control latch
	ld a,07fh		; 7Fh: single 0 bit, rotated into the drive N select position
SELECT_BITMASK:	; Rotate bitmask to select correct drive bit
	rlca			; rotate bitmask left once per drive number
	djnz SELECT_BITMASK		;0428
	and 05fh		; merge: drive N selected, side 0, MFM, ROM off, LED on
	if NSIDES == 2
	ld b,a
	if MIXED
	ld a,(VAR_DS)		; 40-track: always side 0
	rra
	jr nc,SELECT_SIDE
	endif
	ld a,(CURRENT_SECTOR)	; side of the target track
	rra			; carry = side
SELECT_SIDE:
	ld a,b
	jr nc,SELECT_LATCH
	res SIDE1N,a		; side 1: SIDE1# low
SELECT_LATCH:
	endif
	out (0e0h),a		;042c	; HRD: system control latch
	ret			;042e
DRIVE_SELECT_LED_OFF:	; Select drive N with IN USE released (LED off); does NOT deselect
	ld a,(ACTIVE_DRIVE)		; load active drive number
	inc a			;0432
	ld b,a			;0433
	ld a,0dfh		; DFh: all drives off, side 0, MFM, boot ROM off, IN USE off (LED off)
	out (0e0h),a		;0436	; HRD: system control latch
	ld a,07fh		; 7Fh: single 0 bit, rotated into the drive N select position
DRIVE_OFF_MASK:	; Rotate the single 0 bit into drive N select position
	rlca			;043a
	djnz DRIVE_OFF_MASK		;043b
	and 0dfh		; merge: drive N stays selected, side 0, MFM, ROM off, LED off
	out (0e0h),a		;043f	; HRD: system control latch
	ret			;0441
CHECK_WRITE_PROT:	; Test write-protect: write sector 0, check status bit 6
	ei			; EI for interrupt-driven write test
	xor a			; sector 0: test write on first sector
	out (0c2h),a		;0444	; FDCSEC: FD1770 sector register
	ld a,0a0h		; WRSCMD (A0h): attempt write
	out (0c0h),a		;0448	; FDCSTS/FDCMD: FD1770 status/command
	call WP_DRQ_WAIT		;044a
	and 040h		; check bit 6 of FDC status: write-protect?
	push af			;044f
	call DRIVE_SELECT_LED_OFF		; LED off after the write-protect test (drive stays selected)
	pop af			;0453
	ret			;0454
WP_DRQ_WAIT:	; Poll DRQ during write-protect test write
	in a,(02fh)		;0455	; COM_PORT: nibble protocol + FDC DRQ (bit 7)
	rla			;0457
	jr nc,WP_DRQ_WAIT		;0458
WP_SPIN:	; JR $ spin: broken by INTRPT after WP test
	jr WP_SPIN		; JR $: spin-wait for FDC interrupt
WP_ERROR:	; Write-protected: print error message
	ld de,STR_SLAVE_PROT		; write-protected: print "Slave Diskette is hardware protected"
	call PRINT_STRING		;045f
	jp ANOTHER_RETRY		;0462
HW_FAULT:	; Hardware fault: print drive letter, reboot
	ld de,STR_HW_FAULT		; print "Hardware fault on drive"
	call PRINT_STRING		;0468
	ld a,(ACTIVE_DRIVE)		; load current active drive number
	add a,041h		; add "A" (41h) to convert to letter
	ld e,a			;0470
	call PRINT_CHAR		;0471
	ld e,03ah		; print colon after drive letter
	call PRINT_CHAR		;0476
	ld a,(ACTIVE_DRIVE)		;0479
	ld b,a			;047c
	ld a,(DST_DRIVE)		; is current drive the destination?
	cp b			;0480
	jp nz,WBOOT_VEC		; destination drive error -> warm boot (disk may be corrupt)
	xor a			; source drive error -> clear source, try to salvage
	ld (SRC_DRIVE),a		;0485
	call PROMPT_INSERT		;0488
	jp WBOOT_VEC		; warm boot: return to CP/M
PROMPT_INSERT:	; Print "Insert [type] in drive X:" + wait ENTER
	ld de,STR_INSERT_MSTR		; print "Insert Master/Slave diskette in drive"
	call PRINT_STRING		;0491
	ld a,(SRC_DRIVE)		; load source drive number
	add a,041h		; add "A" to convert to letter
	ld e,a			;0499
	call PRINT_CHAR		;049a
	ld e,03ah		; print colon separator
	call PRINT_CHAR		;049f
PROMPT_WAIT_ENT:	; Wait for ENTER keypress (loop on other keys)
	ld de,STR_THEN_ENTER		; print "then type ENTER"
	call PRINT_STRING		;04a5
	ld c,001h		; BDOS func 1: wait for keypress
	call BDOS_VEC		;04aa
	cp 00dh			; ENTER (0Dh)? -> proceed
	jr nz,PROMPT_WAIT_ENT		; not ENTER -> keep waiting
	ret			;04b1
INTRPT:	; FDC interrupt: POP AF, wait BUSY clear, mask errors
	pop af			; discard return address (breaks JR $ spin-wait)
INTRPT_BUSY:	; INTRPT: poll BUSY until clear, then AND 5Ch
	in a,(0c0h)		;04b3	; FDCSTS/FDCMD: FD1770 status/command
	bit 0,a			; bit 0 = BUSY: still executing?
	jr nz,INTRPT_BUSY		; BUSY set -> keep polling until clear
	and 05ch		; mask error bits: RNF (4), CRC (3), lost data (2)
	ret			;04bb
READ_DRIVE_KEY:	; Read keypress, force uppercase, subtract "A" -> drive# 0-3
	ld c,001h		; BDOS func 1: read one keypress
	call BDOS_VEC		;04be
	res 5,a			; force uppercase by clearing bit 5
	sub 041h		; subtract "A" (41h) -> drive number 0-3
	ret			;04c5
PRINT_CHAR:	; BDOS func 2: output char in E to console
	ld c,002h		; BDOS func 2: console output, char in E
	call BDOS_VEC		;04c8
	ret			;04cb
PRINT_STRING:	; BDOS func 9: print $-terminated string at DE
	ld c,009h		; BDOS func 9: print $-terminated string at DE
	call BDOS_VEC		;04ce
	ret			;04d1

	if MIXED
; SRC_FORMAT: log the source disk in through the BDOS; its DPB says
; 40-track A1.1 (DSM 151) or 80DS (DSM 157).  No disk: the BDOS
; reports "Select" and warm boots.
SRC_FORMAT:
	ld c,BDOS_RSTDSK	; forget earlier log-ins
	call BDOS_VEC
	ld a,(SRC_DRIVE)
	ld e,a
	ld c,BDOS_SELDSK
	call BDOS_VEC
	ld c,BDOS_GETDPB
	call BDOS_VEC		; HL = DPB
	ld de,5
	add hl,de
	ld a,(hl)		; DSM, low byte
	cp 155
	ld a,40
	ld b,0
	jr c,SRC_FORMAT_SET
	ld a,NTRK
	inc b
SRC_FORMAT_SET:
	ld (VAR_NTRK),a
	ld a,b
	ld (VAR_DS),a
	ret

; TRK2CYL: A = CP/M track -> A = cylinder (80DS: track / 2)
TRK2CYL:
	push hl
	ld hl,VAR_DS
	bit 0,(hl)
	pop hl
	ret z
	srl a
	ret

VAR_NTRK:	; tracks to copy: 40 or 160
	defb NTRK
VAR_DS:		; 1: 80DS, 0: 40-track
	defb 1
	endif

SRC_DRIVE:	; Source drive number (0=A, 1=B, 2=C, 3=D)
	defb 000h	;04d2
DST_DRIVE:	; Destination drive number (0-3)
	defb 000h	;04d3
CURRENT_TRACK:	; Track the heads are on (two-drive mode)
	defb 000h	;04d4
CURRENT_SECTOR:	; Track being transferred: the seek target (not a sector)
	defb 000h	;04d5
ACTIVE_DRIVE:	; Drive currently selected via HRD
	defb 000h	;04d6
IO_RETRIES:	; I/O retry counter (starts at 10)
	defb 000h	;04d7
VERIFY_RETRIES:	; Verify retry counter (starts at 5)
	defb 000h	;04d8
SEEK_RETRIES:	; Seek retry counter (starts at 10)
	defb 000h	;04d9
BATCH_BASE_TRK:	; Single-drive: first track of current 6-track batch
	defb 000h	;04da
BATCH_LIMIT_TRK:	; Single-drive: last track+1 of current batch (max NTRK)
	defb 000h	;04db
STR_TITLE:	; VT52 clear + "*** TC COMPUTERS CP/M BACKUP Version 1.0 ***"

; =====================================================================
; STRING DATA ($-terminated messages for BDOS function 9)
; =====================================================================
	defb 01Bh	;04dc  ESC
	defm "H"	;04dd
	defb 01Bh	;04de  ESC
	if MIXED
	defm "J*** TC COMPUTERS CP/M BACKUP - Version 1.2 ***"
	defb 00Dh, 00Ah
	defm "    80DS or 40 tracks, as the source diskette is"
	else
	if REV >= 12
	defm "J*** TC COMPUTERS CP/M BACKUP - Version 1.1 ***"
	defb 00Dh, 00Ah
	defm "    80DS: 80 tracks, 2 sides -- based on Version 1.0"
	else
	defm "J*** TC COMPUTERS CP/M BACKUP - Version 1.0 ***"	;04df
	endif
	endif
	defb 00Dh, 00Ah	;050e  CR, LF
	defm "          Copyright by TMX Portugal"	;0510
	defb 00Dh, 00Ah, 00Ah, 00Ah	;0533  CR, LF, LF, LF
	defm "Backup utility copy and verify the whole disk$"	;0537
STR_SRC_PROMPT:	; "Source drive >"
	defb 01Bh	;0565  ESC
	defm "Y( Source drive         >  "	;0566
	defb 01Bh	;0581  ESC
	defm "D$"	;0582
STR_DST_PROMPT:	; "Destination drive >"
	defb 01Bh	;0584  ESC
	defm "Y) Destination drive    >  "	;0585
	defb 01Bh	;05a0  ESC
	defm "D$"	;05a1
STR_PRESS_ENTER:	; "Press ENTER to execute or Q to reboot CP/M"
	defb 01Bh	;05a3  ESC
	defm "Y, Press ENTER to execute or Q to reboot CP/M  "	;05a4
	defb 01Bh	;05d3  ESC
	defm "D$"	;05d4
STR_HW_FAULT:	; "Hardware fault on drive"
	defb 01Bh	;05d6  ESC
	defm "Y. "	;05d7
	defb 01Bh	;05da  ESC
	defm "JHardware fault on drive $"	;05db
STR_INSERT_MSTR:	; "Insert Master diskette in drive"
	defb 01Bh	;05f5  ESC
	defm "Y2 "	;05f6
	defb 01Bh	;05f9  ESC
	defm "JInsert Master diskette in drive $"	;05fa
STR_THEN_ENTER:	; "then type ENTER"
	defb 01Bh	;061c  ESC
	defm "Y3 then type ENTER  "	;061d
	defb 01Bh	;0631  ESC
	defm "D$"	;0632
STR_SLAVE_PROT:	; "Slave Diskette is hardware protected"
	defb 01Bh	;0634  ESC
	defm "Y. "	;0635
	defb 01Bh	;0638  ESC
	defm "JSlave Diskette is hardware protected$"	;0639
STR_COMPLETED:	; "Backup completed"
	defb 01Bh	;065f  ESC
	defm "Y. "	;0660
	defb 01Bh	;0663  ESC
	defm "JBackup completed$"	;0664
STR_ANOTHER:	; "Another backup [Y/N]?"
	defb 01Bh	;0676  ESC
	defm "Y0 "	;0677
	defb 01Bh	;067a  ESC
	defm "JAnother backup  [Y/N]?  "	;067b
	defb 01Bh	;0694  ESC
	defm "D$"	;0695
STR_INSERT_SLV:	; "Insert Slave diskette in drive"
	defb 01Bh	;0697  ESC
	defm "Y2 "	;0698
	defb 01Bh	;069b  ESC
	defm "JInsert Slave diskette in drive $"
BACKUP_END:
	if RESIDUE
; Leftover bytes of an older string table (no function), kept so the
; A1.1 build matches the original file
	defm "ve Diskette is hardware protected$"
	defb 01Bh
	defm "Y. "
	defb 01Bh
	defm "JBackup completed$"
	defb 01Bh
	defm "Y0 "
	defb 01Bh
	defm "JAnot"
	else
	defs (BACKUP_END + 127) / 128 * 128 - BACKUP_END, 01Ah
	endif

	if NTRK - (NTRK / 6) * 6 != 4
	defb ERROR_single_drive_batching_assumes_NTRK_mod_6_equals_4
	endif
