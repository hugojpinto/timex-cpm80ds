; =====================================================================
; config.inc -- A1.1 REFERENCE configuration
; =====================================================================
; Rebuilds the original TMX Portugal CP/M 2.2 (CBIOS A1.1, 3 June 1986)
; for the 40-track single-sided 3" FDD3000 diskette, byte for byte.
; `make verify` compares every output against ref/.  Nothing here is
; meant to be changed: this configuration exists to prove that the
; shared sources still describe the original system exactly, so that
; every difference in the A1.2 build is a deliberate one.
; =====================================================================

REV:		equ	11		; CBIOS revision A1.1
NSIDES:		equ	1		; sides per diskette
NCYL:		equ	40		; cylinders per side
BLS:		equ	1024		; CP/M allocation block size
DRM:		equ	63		; directory entries - 1
DIRBLK:		equ	4		; blocks reserved by AL0/AL1 (A1.1 reserves 4
					; although 64 entries need only 2)
RESIDUE:	equ	1		; keep the 1986 RAM residue that SYSGEN
					; captured in the sector buffer / stack area
MIXED:		equ	0		; 1 = also read/write 40-track A1.1 disks (A1.3)
