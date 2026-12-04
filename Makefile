# =====================================================================
# timex-cpm80ds -- Timex FDD3000 CP/M 2.2, CBIOS A1.1 and A1.2 (80DS)
# =====================================================================
#
#   make            build all configurations (build/a11, a12, a13)
#   make verify     A1.1 must be byte-identical to the original (ref/)
#   make test       verify + emulator tests (tests/)
#   make clean
#
# Needs: z80asm (Bas Wijnen, 1.8: `brew install z80asm`), python3 and,
# for `make test` only, the `z80` Python package (`pip install z80`).
#
# Each configuration is assembled three times: for the disk (CCP at
# E000h) and, IPL + CBIOS only, for CCP at 0000h and 0100h -- the two
# MOVCPM needs to derive its relocation bitmap.
# =====================================================================

ASM     ?= z80asm
PYTHON  ?= python3
CONFIGS := a11 a12 a13
GEOM_a11 := cpm40
GEOM_a12 := cpm80ds
GEOM_a13 := cpm80ds

# DRI utilities copied unchanged onto the generated disks
DRI_COMS := PIP STAT ED ASM DDT DUMP LOAD SUBMIT XSUB
# TMX utilities built here
TMX_COMS := SYSGEN FORMAT BACKUP CONFIGUR MOVCPM
# programs that are the same for every configuration (build/), and the
# disks that get them (A1.1 keeps the original set)
NEW_COMS := EDIT
NEW_a12 := $(NEW_COMS)
NEW_a13 := $(NEW_COMS)

SRC := src
INC := include

.PHONY: all verify test clean $(CONFIGS)
all: $(CONFIGS)

define CONFIG_RULES
# ---------------------------------------------------------------- $(1)
B$(1) := build/$(1)
ASM$(1) = $(ASM) -I config/$(1) -I $$(B$(1)) -I $(INC) -I $(SRC)

$$(B$(1))/disk/base.inc:
	@mkdir -p $$(@D)
	@printf 'SYSBASE:\tequ\t0E000h\t; CCP load address (system disk)\n' > $$@
$$(B$(1))/reloc0/base.inc:
	@mkdir -p $$(@D)
	@printf 'SYSBASE:\tequ\t00000h\t; MOVCPM bitmap: assembly at 0\n' > $$@
$$(B$(1))/reloc1/base.inc:
	@mkdir -p $$(@D)
	@printf 'SYSBASE:\tequ\t00100h\t; MOVCPM bitmap: assembly at 1 page\n' > $$@

DEPS$(1) := config/$(1)/config.inc $(INC)/cpm_equs.inc

# system components, CCP at E000h
$$(B$(1))/ipl.bin: $(SRC)/ipl.asm $$(DEPS$(1)) $$(B$(1))/disk/base.inc
	$$(ASM$(1)) -I $$(B$(1))/disk $$< -o $$@ --label=$$(B$(1))/ipl.lbl
$$(B$(1))/cbios.bin: $(SRC)/cbios.asm $(SRC)/cbios_residue.inc $$(DEPS$(1)) $$(B$(1))/disk/base.inc
	$$(ASM$(1)) -I $$(B$(1))/disk $$< -o $$@ --label=$$(B$(1))/cbios.lbl
	$$(ASM$(1)) -I $$(B$(1))/disk $$< -o $$@ -p CB_ --label=$$(B$(1))/cbios_cb.inc
$$(B$(1))/ccp.bin: $(SRC)/ccp.asm $$(DEPS$(1)) $$(B$(1))/disk/base.inc
	$$(ASM$(1)) -I $$(B$(1))/disk $$< -o $$@
$$(B$(1))/bdos.bin: $(SRC)/bdos.asm $$(DEPS$(1)) $$(B$(1))/disk/base.inc
	$$(ASM$(1)) -I $$(B$(1))/disk $$< -o $$@

# the 8 KB system tracks: IPL sector + CCP + BDOS + CBIOS
$$(B$(1))/system.bin: $$(B$(1))/ipl.bin $$(B$(1))/ccp.bin $$(B$(1))/bdos.bin $$(B$(1))/cbios.bin
	cat $$^ > $$@
	@test `wc -c < $$@` -eq 8192 || { echo "system.bin is not 8192 bytes"; exit 1; }

# IPL + CBIOS for CCP at 0000h / 0100h (MOVCPM)
$$(B$(1))/reloc%/ipl.bin: $(SRC)/ipl.asm $$(DEPS$(1)) $$(B$(1))/reloc%/base.inc
	$$(ASM$(1)) -I $$(@D) $$< -o $$@
$$(B$(1))/reloc%/cbios.bin: $(SRC)/cbios.asm $(SRC)/cbios_residue.inc $$(DEPS$(1)) $$(B$(1))/reloc%/base.inc
	$$(ASM$(1)) -I $$(@D) $$< -o $$@ --label=$$(@D)/cbios.lbl

$$(B$(1))/movcpm_module.bin: tools/mkmovcpm.py ref/MOVCPM.COM \
		$$(B$(1))/reloc0/ipl.bin $$(B$(1))/reloc1/ipl.bin \
		$$(B$(1))/reloc0/cbios.bin $$(B$(1))/reloc1/cbios.bin
	$(PYTHON) tools/mkmovcpm.py --ref ref/MOVCPM.COM --dir $$(B$(1)) \
		--residue `sed -n 's/^RESIDUE:[^0-9]*\([0-9]\).*/\1/p' config/$(1)/config.inc` \
		--out $$@

# utilities (CONFIGUR includes the CBIOS labels, MOVCPM the module)
$$(B$(1))/SYSGEN.COM: $(SRC)/sysgen.asm $$(DEPS$(1)) $$(B$(1))/disk/base.inc
	$$(ASM$(1)) -I $$(B$(1))/disk $$< -o $$@
$$(B$(1))/FORMAT.COM: $(SRC)/format.asm $$(DEPS$(1)) $$(B$(1))/disk/base.inc
	$$(ASM$(1)) -I $$(B$(1))/disk $$< -o $$@ --label=$$(B$(1))/format.lbl
$$(B$(1))/BACKUP.COM: $(SRC)/backup.asm $$(DEPS$(1)) $$(B$(1))/disk/base.inc
	$$(ASM$(1)) -I $$(B$(1))/disk $$< -o $$@ --label=$$(B$(1))/backup.lbl
$$(B$(1))/CONFIGUR.COM: $(SRC)/configur.asm $$(DEPS$(1)) $$(B$(1))/disk/base.inc $$(B$(1))/cbios.bin
	$$(ASM$(1)) -I $$(B$(1))/disk $$< -o $$@ --label=$$(B$(1))/configur.lbl
$$(B$(1))/MOVCPM.COM: $(SRC)/movcpm.asm $$(DEPS$(1)) $$(B$(1))/disk/base.inc $$(B$(1))/movcpm_module.bin
	$$(ASM$(1)) -I $$(B$(1))/disk $$< -o $$@

# bootable disk image with the system, the TMX and the DRI utilities
$$(B$(1))/$$(GEOM_$(1)).dsk: tools/mkdisk.py tools/dsk.py tools/cpmfs.py $$(B$(1))/system.bin \
		$$(TMX_COMS:%=$$(B$(1))/%.COM) $$(DRI_COMS:%=ref/%.COM) $$(NEW_$(1):%=build/%.COM)
	$(PYTHON) tools/mkdisk.py -g $$(GEOM_$(1)) -s $$(B$(1))/system.bin -o $$@ \
		$$(TMX_COMS:%=$$(B$(1))/%.COM) $$(DRI_COMS:%=ref/%.COM) $$(NEW_$(1):%=build/%.COM)

$(1): $$(B$(1))/system.bin $$(TMX_COMS:%=$$(B$(1))/%.COM) $$(B$(1))/$$(GEOM_$(1)).dsk
endef

$(foreach c,$(CONFIGS),$(eval $(call CONFIG_RULES,$(c))))

# EDIT.COM: full-screen editor, the same for every configuration (the
# terminal settings are in a patch area at its start)
build/EDIT.COM: $(SRC)/edit.asm
	@mkdir -p build
	$(ASM) $< -o $@ --label=build/edit.lbl

# ---------------------------------------------------------------------
# A1.1 must rebuild the original system and utilities byte for byte
# ---------------------------------------------------------------------
verify: a11
	@ok=1; \
	for p in "boot_ipl.bin ipl.bin" "cpm_system_tracks.bin system.bin" \
	         "SYSGEN.COM SYSGEN.COM" "FORMAT.COM FORMAT.COM" \
	         "BACKUP.COM BACKUP.COM" "CONFIGUR.COM CONFIGUR.COM" \
	         "MOVCPM.COM MOVCPM.COM"; do \
	    set -- $$p; \
	    if cmp -s ref/$$1 build/a11/$$2; then echo "  ok    A1.1 $$2 == ref/$$1"; \
	    else echo "  FAIL  A1.1 $$2 != ref/$$1"; ok=0; fi; \
	done; \
	test $$ok = 1 && echo "verify: A1.1 is byte-identical to the original"

test: verify a12 a13
	$(PYTHON) tests/test_emu_a11.py
	$(PYTHON) tests/test_a11_build.py
	$(PYTHON) tests/test_a12.py
	$(PYTHON) tests/test_a13.py
	$(PYTHON) tests/test_edit.py

clean:
	rm -rf build
