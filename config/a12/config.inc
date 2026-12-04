; =====================================================================
; config.inc -- A1.2 "80DS": 80 cylinders, double sided
; =====================================================================
; CP/M 2.2 for an 80-track double-sided 3"/3.5" drive on the FDD3000.
; Track order follows TOS on double-sided media: CP/M logical track T
; lives on cylinder T/2, side T AND 1 (side 0 first).  OFF = 2, so the
; whole system (IPL + CCP + BDOS + CBIOS) sits on cylinder 0, side 0
; then side 1, and the data area starts on cylinder 1 side 0.
;
;   2 x 80 x 16 x 256 = 640 KB raw, 158 tracks x 4 KB = 632 KB data
;   4 KB blocks: DSM = 157 < 256, so the directory keeps 8-bit block
;   numbers and the BDOS/CBIOS allocation vectors keep their size.
; =====================================================================

REV:		equ	12		; CBIOS revision A1.2
NSIDES:		equ	2		; sides per diskette
NCYL:		equ	80		; cylinders per side
BLS:		equ	4096		; CP/M allocation block size
DRM:		equ	127		; directory entries - 1 (128 entries = 4 KB)
DIRBLK:		equ	1		; one 4 KB block holds the whole directory
RESIDUE:	equ	0		; clean E5h fill instead of 1986 RAM residue
MIXED:		equ	0		; 1 = also read/write 40-track A1.1 disks (A1.3)
