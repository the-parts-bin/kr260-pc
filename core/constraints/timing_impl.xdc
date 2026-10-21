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
