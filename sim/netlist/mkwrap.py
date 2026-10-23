#!/usr/bin/env python3
"""Wraps a Vivado funcsim netlist of module NAME (renamed NAME_net) in a
module with the RTL's interface, so the RTL's test harnesses run on it. Ports
that are unpacked arrays in the RTL appear as one port per element in the
netlist (\\name[i]).

    mkwrap.py NAME RTL.sv NETLIST.v OUT_NETLIST.v OUT_WRAPPER.sv
"""

import re
import sys


def main(argv):
    if len(argv) != 5:
        print(__doc__, file=sys.stderr)
        return 2
    name, rtl, net, out_net, out_wrap = argv
    src = open(rtl).read()
    hdr = src[src.index(f"module {name}"):]
    hdr = hdr[:hdr.index(");") + 2]
    conns = []
    for _, _, port, arr in re.findall(
            r"(input|output)\s+(?:wire|logic)?\s*(\[[^\]]+\])?\s*(\w+)\s*(\[\d+\])?", hdr):
        if arr:
            conns += [f".\\{port}[{i}] ({port}[{i}])" for i in range(int(arr[1:-1]))]
        else:
            conns.append(f".{port}({port})")
    with open(out_wrap, "w") as f:
        f.write(f"// {name} as synthesised ({name}_net, from mkwrap.py) behind the RTL's interface\n")
        f.write(hdr + f"\n    {name}_net n (\n        " + ",\n        ".join(conns) + "\n    );\nendmodule\n")
    with open(net) as fi, open(out_net, "w") as fo:
        for line in fi:
            if re.match(rf"module {name}\b", line):
                line = re.sub(rf"module {name}\b", f"module {name}_net", line)
            fo.write(line)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
