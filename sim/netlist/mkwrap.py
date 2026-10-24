#!/usr/bin/env python3
"""Wraps a Vivado funcsim netlist of module NAME (renamed NAME_net) in a
module with the RTL's interface, so the RTL's test harnesses run on it. Ports
that are unpacked arrays in the RTL appear as one port per element in the
netlist (\\name[i]); packed struct ports as one per field (\\name[field]),
in declaration order, which is the struct's from its top bit down.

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
    # The netlist's ports: struct fields (\\port[field]) with their widths
    fields = {}
    for width, port, field in re.findall(
            r"^\s*(?:input|output)\s*(\[\d+:\d+\])?\s*\\(\w+)\[([A-Za-z_]\w*)\]", open(net).read(), re.M):
        fields.setdefault(port, []).append((field, width))
    conns, decls = [], []
    for _, _, port, arr in re.findall(
            r"(input|output)\s+(?:wire|logic|\w+_t)?\s*(\[[^\]]+\])?\s*(\w+)\s*(\[\d+\])?",
            re.sub(r"//[^\n]*", "", hdr)):
        if arr:
            conns += [f".\\{port}[{i}] ({port}[{i}])" for i in range(int(arr[1:-1]))]
        elif port in fields:
            for field, width in fields[port]:
                decls.append(f"    wire {width} {port}__{field};")
                conns.append(f".\\{port}[{field}] ({port}__{field})")
            decls.append(f"    assign {port} = {{" + ", ".join(f"{port}__{f}" for f, _ in fields[port]) + "};")
        else:
            conns.append(f".{port}({port})")
    with open(out_wrap, "w") as f:
        f.write(f"// {name} as synthesised ({name}_net, from mkwrap.py) behind the RTL's interface\n")
        f.write(hdr + "\n" + "".join(d + "\n" for d in decls) + f"    {name}_net n (\n        " + ",\n        ".join(conns) + "\n    );\nendmodule\n")
    with open(net) as fi, open(out_net, "w") as fo:
        for line in fi:
            if re.match(rf"module {name}\b", line):
                line = re.sub(rf"module {name}\b", f"module {name}_net", line)
            fo.write(line)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
