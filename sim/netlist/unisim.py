#!/usr/bin/env python3
"""Copies a Vivado unisim simulation model (data/verilog/src/unisims/NAME.v)
into a form Verilator compiles, for netlist simulation (block RAMs and the
like; the small primitives have our own models in prims/):

- the specify blocks (timing) go;
- the global set/reset glbl.GSR is 0 (Verilator elaborates one top; GSR is
  only a pulse at time 0);
- inputs are not tested for high impedance (an unconnected pin's default):
  Vivado's netlists connect every pin, and Verilator takes the tests for
  tristate logic.

    unisim.py VIVADO_DIR NAME OUT.v
"""

import re
import sys


def main(argv):
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    vivado, name, out = argv
    s = open(f"{vivado}/data/verilog/src/unisims/{name}.v").read()
    s = re.sub(r"^\s*specify\b.*?^\s*endspecify\b[^\n]*\n", "", s, flags=re.M | re.S)
    s = s.replace("glbl.GSR", "1'b0")
    s = re.sub(r"\(([\w\[\]]+) === 1'bz\) \|\| ", "", s)
    s = re.sub(r"\(([\w\[\]]+) !== 1'bz\) && ", "", s)
    s = re.sub(r"^(\s*)tri[01] ", r"\1wire ", s, flags=re.M)
    with open(out, "w") as f:
        f.write(f"// {name} from Vivado's unisims, made Verilator-compatible by sim/netlist/unisim.py\n")
        f.write(s)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
