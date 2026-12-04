; =====================================================================
; cpm_equs.inc -- Shared constants for Timex FDD3000 CP/M 2.2
; =====================================================================
;
; Hardware: TMX Portugal FDD3000 disk interface (Z80A, 64 KB RAM,
; FD1770 FDC, WD2123 dual UART, nibble link to the TC2068 host).
; Sources:  original CBIOS source (ref/CBIOS.MAC), TOS disassembly
;           (side select), reverse engineering of the TMX utilities.
;
; Every source includes, in this order:
;   config.inc  -- the build configuration (config/a11 or config/a12)
;   base.inc    -- SYSBASE, the CCP load address of this assembly
;                  (E000h for the disk; 0000h / 0100h when MOVCPM's
;                  relocation bitmap is being derived)
; and then this file, which derives everything else from them.
;
; =====================================================================

	include	"config.inc"
	include	"base.inc"

; ---- CP/M memory layout (20K TMX system, CCP at E000h) ----
CCP_BASE:	equ	SYSBASE		; Console Command Processor
BDOS_BASE:	equ	SYSBASE + 0806h	; Basic Disk Operating System entry
CBIOS_BASE:	equ	SYSBASE + 1600h	; CBIOS jump table
CBIOS_TOP:	equ	SYSBASE + 1F00h	; end of the CBIOS image (2304 bytes)
IPL_BASE:	equ	03F00h		; IPL: the boot ROM loads sector 0 here
TPA_BASE:	equ	00100h		; Transient Program Area (.COM load address)

; ---- CP/M page 0 vectors ----
WBOOT_VEC:	equ	00000h		; JP WBOOT vector
IOBYTE:		equ	00003h		; I/O byte (not implemented on FDD3000)
CDISK:		equ	00004h		; Current drive number (0-3)
BDOS_VEC:	equ	00005h		; JP BDOS vector
RST38_VEC:	equ	00038h		; IM 1 interrupt vector (used by FDC)
FCB:		equ	0005Ch		; Default File Control Block (36 bytes)
DMA_DEFAULT:	equ	00080h		; Default DMA buffer address

; ---- CP/M BDOS function numbers ----
BDOS_CONIN:	equ	1		; Console input
BDOS_CONOUT:	equ	2		; Console output
BDOS_AUXIN:	equ	3		; Auxiliary input (reader)
BDOS_AUXOUT:	equ	4		; Auxiliary output (punch)
BDOS_LSTOUT:	equ	5		; List output (printer)
BDOS_DCONIO:	equ	6		; Direct console I/O
BDOS_GETIO:	equ	7		; Get I/O byte
BDOS_SETIO:	equ	8		; Set I/O byte
BDOS_PRNSTR:	equ	9		; Print $-terminated string
BDOS_RDBUF:	equ	10		; Read console buffer
BDOS_CONSTAT:	equ	11		; Console status
BDOS_GETVER:	equ	12		; Get CP/M version
BDOS_RSTDSK:	equ	13		; Reset disk system
BDOS_SELDSK:	equ	14		; Select disk
BDOS_OPEN:	equ	15		; Open file
BDOS_CLOSE:	equ	16		; Close file
BDOS_SEARCH1:	equ	17		; Search for first
BDOS_SEARCHN:	equ	18		; Search for next
BDOS_DELETE:	equ	19		; Delete file
BDOS_READ:	equ	20		; Read sequential
BDOS_WRITE:	equ	21		; Write sequential
BDOS_CREATE:	equ	22		; Create file
BDOS_RENAME:	equ	23		; Rename file
BDOS_GETLOG:	equ	24		; Get login vector
BDOS_GETDRV:	equ	25		; Get current disk
BDOS_SETDMA:	equ	26		; Set DMA address
BDOS_GETALL:	equ	27		; Get allocation address
BDOS_WRTPRT:	equ	28		; Write-protect disk
BDOS_GETROV:	equ	29		; Get read-only vector
BDOS_SETATTR:	equ	30		; Set file attributes
BDOS_GETDPB:	equ	31		; Get DPB address
BDOS_GETSET:	equ	32		; Get/set user code
BDOS_READRND:	equ	33		; Read random
BDOS_WRTRND:	equ	34		; Write random
BDOS_FILSIZ:	equ	35		; Compute file size
BDOS_SETREC:	equ	36		; Set random record
BDOS_RSTDRV:	equ	37		; Reset drive
BDOS_WRTRNDF:	equ	40		; Write random with zero fill

; ---- I/O ports ----
COM_PORT:	equ	02Fh		; Communication port (nibble protocol + FDC DRQ)
;   Bits 0-6: nibble protocol data/handshake
;   Bit 7:    FDC DRQ (read only, directly wired to FD1770)
CANALA:		equ	080h		; WD2123 Channel A data register
SIOASTS:	equ	081h		; WD2123 Channel A status/command
SIOABR:		equ	010h		; WD2123 Channel A baud rate register
CANALB:		equ	040h		; WD2123 Channel B data register
SIOBSTS:	equ	041h		; WD2123 Channel B status/command
SIOBBR:		equ	011h		; WD2123 Channel B baud rate register

; ---- FD1770 FDC registers ----
FDC:		equ	0C0h		; FDC base address
FDCSTS:		equ	FDC		; Status register (read)
FDCMD:		equ	FDC		; Command register (write)
FDCTRK:		equ	FDC + 1		; Track register (C1h)
FDCSEC:		equ	FDC + 2		; Sector register (C2h)
FDCDAT:		equ	FDC + 3		; Data register (C3h)

; ---- System control port (E0h) ----
HRD:		equ	0E0h		; 74LS273 latch (write-only: keep a shadow)
;   Bits 0-3: Drive select 0-3 (active low: 0=selected)
;   Bit 4:    Shugart SIDE1# (active low): 1 = side 0, 0 = side 1.
;             CP/M A1.1 never clears it; TOS clears it for odd logical
;             tracks on double-sided media (TOS FDC_POSITION).
;   Bit 5:    /DDEN density (0=MFM double, 1=FM single)
;   Bit 6:    /BOOT (1=boot ROM disabled, RAM visible)
;   Bit 7:    IN USE (active low): 0 = asserted, drive LED on.
;             CBIOS LIGHT clears it ("acende a luz"), LIGHTOF sets it.

; ---- FD1770 commands ----
RSTCMD:		equ	005h		; Restore: seek track 0, head load, verify
SEKCMD:		equ	015h		; Seek with verify
STICMD:		equ	055h		; Step in (towards centre)
STUCMD:		equ	075h		; Step out (towards edge)
RDSCMD:		equ	080h		; Read single sector
RDMCMD:		equ	098h		; Read multiple sectors
WRSCMD:		equ	0A0h		; Write sector (with precompensation)
RDACMD:		equ	0CCh		; Read address (diagnostic)
RSTNOW:		equ	009h		; Restore: no spin-up wait, no verify (A1.3)
FICMD:		equ	0D0h		; Force interrupt

; ---- FD1770 status bits ----
FDC_BUSY:	equ	0		; Bit 0: command in progress
FDC_DLOST:	equ	2		; Bit 2: data lost (overrun)
FDC_RNF:	equ	4		; Bit 4: record not found
FDC_WPROT:	equ	6		; Bit 6: write protected
FDC_ERR_MASK:	equ	01Ch		; Bits 2,3,4: error mask (lost, CRC, RNF)
FDC_ALL_ERR:	equ	09Ch		; Bits 2,3,4,7: all error bits

; ---- HRD programming constants ----
DENSID:		equ	05Fh		; All drives off, side 0, MFM, ROM off, LED on (INIT ANDs FEh -> drive 0)
INTPRG:		equ	0DFh		; All drives off, side 0, MFM, ROM off, LED off
MSKDRV:		equ	00Fh		; Mask for drive select bits (all deselected)
LUZ:		equ	7		; Bit position of IN USE (active low: RES = LED on)

; ---- WD2123 UART constants ----
ACOM:		equ	007h		; I/O enable (input + output)
SIOWORD:	equ	027h		; Normal command: assert RTS, enable RX/TX
IOERR:		equ	037h		; Error reset command (clears error flags)
PTS:		equ	020h		; Printer/CTS control bit
RXRDY:		equ	001h		; Receiver ready (status bit 0)
ERR_MASK:	equ	078h		; Error bits mask (status bits 3-6)
IOMASK:		equ	081h		; I/O status mask (bits 0 and 7)

; ---- Nibble communication protocol ----
PROTO_MASK:	equ	05Fh		; Read mask: strips bits 7 (DRQ) and 5 (NC)
BYTEON:		equ	00Ah		; Controller TX: "byte ready to send"
STANDBY:	equ	005h		; Host TX: "byte ready to send"
WSTA:		equ	006h		; Controller: "waiting for byte"
SERVICO:	equ	00Fh		; Host: "ready to receive"
CSTAT:		equ	010h		; Nibble 1 marker (bit 4)
BSTAT:		equ	040h		; Nibble 2 marker (bit 6)
STMSK:		equ	050h		; End-of-byte marker (bits 4+6)
PROTO_ERR:	equ	007h		; Error signal (sent on timeout)
PROTO_RDY:	equ	004h		; Console status: character available

; ---- Disk geometry (physical) ----
NDRIVE:		equ	4		; Maximum drives supported
NSECTORS:	equ	16		; Physical sectors per track (IDs 0-15)
SECFIS:		equ	256		; Physical sector size (bytes)
SECLOG:		equ	128		; Logical sector size (CP/M standard)
NTENT:		equ	10		; I/O retry count
NTRACKS:	equ	NCYL		; Cylinders (kept for the old name)

; ---- Disk geometry (CP/M view) ----
; A CP/M "track" is one side of one cylinder: 16 x 256 = 4 KB = 32
; records.  On double-sided media logical track T is cylinder T/2,
; side T AND 1 -- the order TOS uses (TOS FDC_POSITION).
NTRK:		equ	NCYL * NSIDES	; CP/M logical tracks
OFF_TRACKS:	equ	2		; System tracks (IPL+CCP+BDOS+CBIOS = 8 KB)
SPT:		equ	32		; 128-byte records per CP/M track
DSM:		equ	(NTRK - OFF_TRACKS) * 4096 / BLS - 1
CKS:		equ	(DRM + 1) / 4	; directory check vector bytes
AL0:		equ	(0FF00h >> DIRBLK) & 0FFh
AL1:		equ	0		; DIRBLK <= 8 in every configuration
	if MIXED
ALV_SIZE:	equ	DSM / 8 + 1	; A1.3: just what DSM needs (RAM is short)
	else
ALV_SIZE:	equ	32		; allocation vector bytes (DSM <= 255)
	endif
BLOCK_SIZE:	equ	BLS
	if BLS == 1024
BSH:		equ	3
	endif
	if BLS == 2048
BSH:		equ	4
	endif
	if BLS == 4096
BSH:		equ	5
	endif
BLM:		equ	BLS / 128 - 1
EXM:		equ	BLS / 1024 - 1	; valid because DSM < 256

; ---- Side select (HRD bit 4 drives the Shugart SIDE1# line) ----
SIDE1N:		equ	4		; bit number: 1 = side 0, 0 = side 1

; ---- ASCII characters ----
CR:		equ	00Dh		; Carriage return
LF:		equ	00Ah		; Line feed
EOF_MARK:	equ	01Ah		; Ctrl-Z (CP/M text file EOF)
ESC:		equ	01Bh		; Escape (VT52 sequences)
TERM_CHAR:	equ	024h		; '$' - CP/M string terminator
