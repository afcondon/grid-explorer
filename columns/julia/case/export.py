"""pandapower's case30, written out as a MATPOWER file for PowerModels.jl.

    .venv/bin/python columns/julia/case/export.py            write case30.m
    .venv/bin/python columns/julia/case/export.py --check    compare, write nothing

The Julia column must solve the network the Python column solves. That is
pandapower's `case30`, which is MATPOWER's case30 as pandapower converts and
stores it, not the case30.m MATPOWER ships (they differ: see
columns/julia/README.md, "The network"). So the Julia column's input is
derived from pandapower, once, and committed; `--check` (run by `make
check`) regenerates it and requires the committed file byte for byte, so a
pandapower that changes its case30 cannot go unnoticed.

What is written, and from where:

- the branch impedances (r, x, b, per unit) are pandapower's own internal
  model (`to_ppc`), the numbers its Newton-Raphson is handed, not the
  ohms-per-km table they were converted from;
- every other number is pandapower's element table as it stands (a load's
  21.7 MW, a line's `max_i_ka`, a generator's set-point and limits), so
  that PowerModels reads back exactly what `Grid.Pandapower` describes;
- two tables MATPOWER has no column for, which PowerModels' parser merges
  into its own rows (`mpc.<table>_<suffix>`, PowerModels' extension
  syntax): each branch's pandapower index and `max_i_ka`, and each
  generator's pandapower table (external grid or generator) and index.

Floats are written with `repr`, the shortest text that reads back as the
same double, so nothing is rounded on the way.
"""

import io
import math
import os
import sys

import numpy as np
import pandapower.networks as pn
from pandapower.converter.pypower import to_ppc

HERE = os.path.dirname(os.path.abspath(__file__))
TARGET = os.path.join(HERE, "case30.m")

# Which pandapower table a generator row comes from.
EXT_GRID, GEN = 1, 2


def num(x):
    """A float as the shortest text that reads back as the same double."""
    x = float(x)
    if not math.isfinite(x):
        raise ValueError(f"not finite: {x}")
    if x == int(x) and abs(x) < 1e15:
        return str(int(x))
    return repr(x)


def export():
    net = pn.case30()
    ppc = to_ppc(net, init="flat")

    # The internal model numbers buses as the table does, and its branch
    # rows are the line table's rows, in order; nothing below would mean
    # anything otherwise.
    n_bus = len(net.bus)
    assert list(net.bus.index) == list(range(n_bus)), "bus index is not 0..n-1"
    assert [int(b) for b in ppc["bus"][:, 0]] == list(range(n_bus)), "ppc reorders buses"
    assert len(net.trafo) == 0 and len(net.trafo3w) == 0, "transformers are not exported"
    assert len(net.sgen) == 0 and len(net.storage) == 0, "sgen/storage are not exported"
    assert len(ppc["branch"]) == len(net.line), "ppc branches are not the lines"
    for k, (i, row) in enumerate(net.line.iterrows()):
        assert int(ppc["branch"][k, 0].real) == row.from_bus and int(ppc["branch"][k, 1].real) == row.to_bus, \
            f"ppc branch {k} is not line {i}"
        assert row.df == 1.0 and row.parallel == 1, f"line {i}: df/parallel not modelled"

    # PowerModels makes one load per bus with demand, in bus order. So the
    # load table must be in bus order with at most one load a bus, each
    # with some demand, for load k to be PowerModels' load k + 1.
    buses = list(net.load.bus)
    assert buses == sorted(buses) and len(set(buses)) == len(buses), "loads not one per bus, in bus order"
    assert all((p != 0 or q != 0) for p, q in zip(net.load.p_mw, net.load.q_mvar)), "a load with no demand"
    assert all(s == 1.0 for s in net.load.scaling), "load scaling is not modelled"
    assert all(s == 1.0 for s in net.gen.scaling), "generator scaling is not modelled"
    assert (net.load[["const_z_p_percent", "const_i_p_percent", "const_z_q_percent", "const_i_q_percent"]] == 0).all().all(), \
        "voltage-dependent loads are not modelled"
    load_at = {int(r.bus): r for _, r in net.load.iterrows()}

    ext_buses = set(int(b) for b in net.ext_grid.bus)
    gen_buses = set(int(b) for b in net.gen.bus)
    assert len(net.ext_grid) == 1, "one external grid"
    assert not (ext_buses & gen_buses), "a generator at the slack bus"

    out = io.StringIO()
    w = out.write
    w("function mpc = case30\n")
    w("% pandapower's case30, exported for PowerModels.jl by columns/julia/case/export.py.\n")
    w("% Generated: do not edit. `make check` requires this file byte for byte.\n")
    w("%\n")
    w("% Branch impedances are pandapower's internal model (to_ppc); every other\n")
    w("% number is pandapower's element tables. mpc.branch_pandapower and\n")
    w("% mpc.gen_pandapower are PowerModels extension tables, merged into its\n")
    w("% branch and gen rows by its parser.\n\n")
    w("mpc.version = '2';\n")
    w(f"mpc.baseMVA = {num(net.sn_mva)};\n\n")

    w("%% bus data\n")
    w("%\tbus_i\ttype\tPd\tQd\tGs\tBs\tarea\tVm\tVa\tbaseKV\tzone\tVmax\tVmin\n")
    w("mpc.bus = [\n")
    for i, b in net.bus.iterrows():
        kind = 3 if i in ext_buses else (2 if i in gen_buses else 1)
        load = load_at.get(i)
        pd_ = load.p_mw if load is not None else 0.0
        qd = load.q_mvar if load is not None else 0.0
        if load is not None:
            assert load.in_service, f"load at bus {i} out of service"
        gs, bs = ppc["bus"][i, 4].real, ppc["bus"][i, 5].real
        vm = float(net.ext_grid.vm_pu.iloc[0]) if kind == 3 else 1.0
        # pandapower keeps MATPOWER's area as the bus's zone.
        area = b.zone if b.zone == b.zone else 1
        w("\t" + "\t".join([str(i + 1), str(kind), num(pd_), num(qd), num(gs), num(bs), num(area),
                             num(vm), "0", num(b.vn_kv), "1", num(b.max_vm_pu), num(b.min_vm_pu)]) + ";\n")
    w("];\n\n")

    w("%% generator data: the external grid first, then the generator table\n")
    w("%\tbus\tPg\tQg\tQmax\tQmin\tVg\tmBase\tstatus\tPmax\tPmin\n")
    w("mpc.gen = [\n")
    gen_rows = []
    for i, g in net.ext_grid.iterrows():
        gen_rows.append((EXT_GRID, i, [str(int(g.bus) + 1), "0", "0", num(g.max_q_mvar), num(g.min_q_mvar), num(g.vm_pu),
                                       num(net.sn_mva), "1" if g.in_service else "0", num(g.max_p_mw), num(g.min_p_mw)]))
    for i, g in net.gen.iterrows():
        gen_rows.append((GEN, i, [str(int(g.bus) + 1), num(g.p_mw), "0", num(g.max_q_mvar), num(g.min_q_mvar), num(g.vm_pu),
                                  num(net.sn_mva), "1" if g.in_service else "0", num(g.max_p_mw), num(g.min_p_mw)]))
    for _, _, cols in gen_rows:
        w("\t" + "\t".join(cols) + ";\n")
    w("];\n\n")

    w("%% branch data: the line table, in order\n")
    w("%\tfbus\ttbus\tr\tx\tb\trateA\trateB\trateC\tratio\tangle\tstatus\tangmin\tangmax\n")
    w("mpc.branch = [\n")
    sqrt3 = np.sqrt(3)
    for k, (i, row) in enumerate(net.line.iterrows()):
        r, x, bb = (ppc["branch"][k, c] for c in (2, 3, 4))
        assert r.imag == 0 and x.imag == 0 and bb.imag == 0
        # MATPOWER's rating, in MVA, at the from-bus's nominal voltage. Not
        # read by the power flow or by the column, which rates a line by
        # max_i_ka as pandapower does; written so the file is a valid case.
        rate = row.max_i_ka * net.bus.vn_kv[row.from_bus] * sqrt3
        w("\t" + "\t".join([str(int(row.from_bus) + 1), str(int(row.to_bus) + 1), num(r.real), num(x.real), num(bb.real),
                             num(rate), num(rate), num(rate), "0", "0", "1" if row.in_service else "0", "-360", "360"]) + ";\n")
    w("];\n\n")

    w("%% pandapower's own numbering and line ratings (extends mpc.branch)\n")
    w("%column_names% pandapower_index max_i_ka\n")
    w("mpc.branch_pandapower = [\n")
    for i, row in net.line.iterrows():
        w(f"\t{int(i)}\t{num(row.max_i_ka)};\n")
    w("];\n\n")

    w(f"%% pandapower's own numbering (extends mpc.gen): table {EXT_GRID} is ext_grid, {GEN} is gen\n")
    w("%column_names% pandapower_table pandapower_index\n")
    w("mpc.gen_pandapower = [\n")
    for table, i, _ in gen_rows:
        w(f"\t{table}\t{int(i)};\n")
    w("];\n\n")

    w("%% pandapower's bus names\n")
    w("mpc.bus_name = {\n")
    for _, b in net.bus.iterrows():
        name = str(b["name"])
        assert "'" not in name
        w(f"\t'{name}';\n")
    w("};\n")
    return out.getvalue()


def main():
    text = export()
    if "--check" in sys.argv[1:]:
        with open(TARGET, encoding="utf-8") as f:
            committed = f.read()
        if committed == text:
            print("PASS  columns/julia/case/case30.m is pandapower's case30, byte for byte")
            return 0
        print("FAIL  columns/julia/case/case30.m is not what pandapower's case30 exports now:"
              " run columns/julia/case/export.py and read the diff")
        return 1
    with open(TARGET, "w", encoding="utf-8") as f:
        f.write(text)
    print(f"wrote {TARGET}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
