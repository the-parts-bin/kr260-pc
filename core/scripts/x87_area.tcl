# Pre-synthesis hook of the shell's run (create_project.tcl, P5 builds):
# the x87 unit synthesized for area, the rest of the design as before.
read_xdc [file normalize [file dirname [info script]]/../constraints/x87_area.xdc]
