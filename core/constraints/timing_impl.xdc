# Implementation-only timing constraints (the PS clocks do not exist yet when
# the top level is synthesised, so these would only warn there).

# The video clock and the AXI clock are unrelated: the control word into
# video_pattern is synchronised there, and its status word is only sampled
# by software
set_clock_groups -asynchronous -group [get_clocks clk_pl_0] -group [get_clocks dp_video_ref]
