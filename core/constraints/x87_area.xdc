# Read by scripts/x87_area.tcl in the shell's synthesis run (P5 builds only)
set_property BLOCK_SYNTH.STRATEGY {AREA_OPTIMIZED} [get_cells -hierarchical -filter {ORIG_REF_NAME == x87_unit || REF_NAME =~ x87_unit*}]
