; =====================================================================
; config.inc -- A1.3 "80DS + 40": A1.2 plus 40-track A1.1 disks
; =====================================================================
; The A1.2 system (80 cylinders, 2 sides, 4 KB blocks) that also reads
; and writes 40-track single-sided A1.1 disks in any drive.  The CBIOS
; finds the format of each disk when the BDOS logs the drive in (see
; DETECT in cbios.asm) and gives that drive the matching DPB:
;
;   80DS   cylinder 0 side 1 has sector IDs with H = 1   -> A1.2 DPB
;   40x1   anything else readable on cylinder 0 side 0   -> A1.1 DPB
;
; The IPL boots from either format; FORMAT asks for 40 or 80 tracks;
; BACKUP and CONFIGUR follow the format of the disk they work on.
; =====================================================================

REV:		equ	13		; CBIOS revision A1.3
NSIDES:		equ	2		; native format: 80DS, as A1.2
NCYL:		equ	80
BLS:		equ	4096
DRM:		equ	127
DIRBLK:		equ	1
RESIDUE:	equ	0
MIXED:		equ	1		; 40-track A1.1 disks too
