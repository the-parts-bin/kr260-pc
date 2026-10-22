# Implementation-only timing constraints (the PS clocks do not exist yet when
# the top level is synthesised, so these would only warn there).

# The video clock and the AXI clock are unrelated: the control word into
# video_pattern is synchronised there, and its status word is only sampled
# by software
#
# The machine clock (clocking wizard "mclk", derived from clk_pl_0) is
# unrelated as far as the design is concerned: everything crossing between
# it and the shell goes through synchronisers or asynchronous FIFOs.
set_clock_groups -asynchronous \
    -group [get_clocks clk_pl_0] \
    -group [get_clocks dp_video_ref] \
    -group [get_clocks -filter {NAME =~ clk_out1_*mclk*}] \
    -group [get_clocks -filter {NAME =~ clk_out2_*mclk*}]

# The cycle-exact XT (EXACT=1, docs/M2.md): the state of its CPU and system
# board chips (all their registers; for the CGA its 6845's, the picture's
# run on the dot clock) only changes at CPU clock edges (cpu_ce_pos, every 12 machine
# clocks), so paths between those state registers have 12 clocks. Their
# next-state logic follows the reference's per-clock order and is deep.
# (The CPU clock enable itself reaches them in one clock, as constrained.)
# (XDC allows no loops or conditions; without EXACT=1 the sets are empty)
set_multicycle_path -setup 12 -from [get_cells -quiet -hier -filter {IS_SEQUENTIAL && (NAME =~ */machine/g_cpu8088.cpu/* || NAME =~ */machine/g_picx.picx/* || NAME =~ */machine/g_dmax.dmax/* || NAME =~ */machine/g_pitx.pit/* || NAME =~ */machine/g_ppix.ppix/* || NAME =~ */machine/g_cgax.cga_card/*cr_reg*)}] -to [get_cells -quiet -hier -filter {IS_SEQUENTIAL && (NAME =~ */machine/g_cpu8088.cpu/* || NAME =~ */machine/g_picx.picx/* || NAME =~ */machine/g_dmax.dmax/* || NAME =~ */machine/g_pitx.pit/* || NAME =~ */machine/g_ppix.ppix/* || NAME =~ */machine/g_cgax.cga_card/*cr_reg*)}]
set_multicycle_path -hold 11 -from [get_cells -quiet -hier -filter {IS_SEQUENTIAL && (NAME =~ */machine/g_cpu8088.cpu/* || NAME =~ */machine/g_picx.picx/* || NAME =~ */machine/g_dmax.dmax/* || NAME =~ */machine/g_pitx.pit/* || NAME =~ */machine/g_ppix.ppix/* || NAME =~ */machine/g_cgax.cga_card/*cr_reg*)}] -to [get_cells -quiet -hier -filter {IS_SEQUENTIAL && (NAME =~ */machine/g_cpu8088.cpu/* || NAME =~ */machine/g_picx.picx/* || NAME =~ */machine/g_dmax.dmax/* || NAME =~ */machine/g_pitx.pit/* || NAME =~ */machine/g_ppix.ppix/* || NAME =~ */machine/g_cgax.cga_card/*cr_reg*)}]
# The bus cycle's address and type (latched a clock after the CPU edge that
# starts it, read at a later edge): 11 clocks
set_multicycle_path -setup 11 -from [get_cells -quiet -hier -filter {IS_SEQUENTIAL && (NAME =~ */machine/g_cpu8088.cyc_addr_reg* || NAME =~ */machine/g_cpu8088.cyc_type_reg*)}] -to [get_cells -quiet -hier -filter {IS_SEQUENTIAL && (NAME =~ */machine/g_cpu8088.cpu/* || NAME =~ */machine/g_picx.picx/* || NAME =~ */machine/g_dmax.dmax/* || NAME =~ */machine/g_pitx.pit/* || NAME =~ */machine/g_ppix.ppix/* || NAME =~ */machine/g_cgax.cga_card/*cr_reg*)}]
set_multicycle_path -hold 10 -from [get_cells -quiet -hier -filter {IS_SEQUENTIAL && (NAME =~ */machine/g_cpu8088.cyc_addr_reg* || NAME =~ */machine/g_cpu8088.cyc_type_reg*)}] -to [get_cells -quiet -hier -filter {IS_SEQUENTIAL && (NAME =~ */machine/g_cpu8088.cpu/* || NAME =~ */machine/g_picx.picx/* || NAME =~ */machine/g_dmax.dmax/* || NAME =~ */machine/g_pitx.pit/* || NAME =~ */machine/g_ppix.ppix/* || NAME =~ */machine/g_cgax.cga_card/*cr_reg*)}]
