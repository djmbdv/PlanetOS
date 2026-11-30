"""Generate ports/doom/tables.plan from the upstream C tables.

The port never initialised the doctored static tables (states, mobjinfo,
weaponinfo) that info.c and d_items.c define, so states were all zeroes: the
player's weapon psprite never came up and monsters had no health or sprites.

This script reads the two C tables, rewrites the C identifiers into the plan
enums (statenum_t.S_*, sfxenum_t.sfx_*, mobjflag_t.MF_*, ...), adds a tiny
adapter for every action function whose plan signature does not match the
actionf_t delegate, and writes the initialiser as a plan file.

Run from the repository root:

    python tools/gen-doom-tables.py
"""

import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PORT = os.path.join(ROOT, "ports", "doom")
INFO_C = os.path.join(PORT, "upstream", "info.c")
ITEMS_C = os.path.join(PORT, "upstream", "d_items.c")
DOOM_PLAN = os.path.join(PORT, "doom.plan")
OUT = os.path.join(PORT, "tables.plan")


def strip_comments(text):
    text = re.sub(r"/\*.*?\*/", " ", text, flags=re.S)
    text = re.sub(r"//[^\n]*", " ", text)
    return text


def table_body(text, header_re):
    """Return the text between the outermost braces of the matching table."""
    m = re.search(header_re, text)
    if not m:
        raise SystemExit("table not found: " + header_re)
    i = text.index("{", m.end() - 1)
    depth = 0
    for j in range(i, len(text)):
        c = text[j]
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return text[i + 1:j]
    raise SystemExit("unbalanced braces after " + header_re)


def split_top(body, sep=","):
    out = []
    depth = 0
    cur = []
    for c in body:
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
        if c == sep and depth == 0:
            out.append("".join(cur))
            cur = []
            continue
        cur.append(c)
    tail = "".join(cur).strip()
    if tail:
        out.append(tail)
    return out


def entries(body):
    """Split a table body into its top-level { ... } entries."""
    res = []
    depth = 0
    start = -1
    for i, c in enumerate(body):
        if c == "{":
            if depth == 0:
                start = i
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0 and start >= 0:
                res.append(body[start + 1:i])
                start = -1
    return res


def plan_action_signatures():
    """Map each A_* function in doom.plan to its parameter list."""
    sigs = {}
    with open(DOOM_PLAN, encoding="utf-8") as f:
        for line in f:
            m = re.match(r"void (A_[A-Za-z0-9_]+) \(([^)]*)\)", line)
            if m:
                sigs[m.group(1)] = m.group(2).strip()
    return sigs


def value(tok):
    """Turn one C table value into a plan int expression."""
    t = tok.strip()
    if not t:
        raise SystemExit("empty value")
    # fixed point
    t = re.sub(r"\b(\d+)\s*\*\s*FRACUNIT\b", r"(\1 * (1 << 16))", t)
    t = re.sub(r"\bFRACUNIT\b", "(1 << 16)", t)
    # single identifiers with a known enum
    if re.fullmatch(r"S_[A-Za-z0-9_]+", t):
        return "(int) statenum_t." + t
    if re.fullmatch(r"SPR_[A-Za-z0-9_]+", t):
        return "(int) spritenum_t." + t
    if re.fullmatch(r"sfx_[A-Za-z0-9_]+", t):
        return "(int) sfxenum_t." + t
    if re.fullmatch(r"am_[A-Za-z0-9_]+", t):
        return "(int) ammotype_t." + t
    if re.fullmatch(r"MF_[A-Za-z0-9_]+", t):
        return "(int) mobjflag_t." + t
    # flags combinations
    if "|" in t:
        parts = [p.strip() for p in t.split("|")]
        done = []
        for p in parts:
            if re.fullmatch(r"MF_[A-Za-z0-9_]+", p):
                done.append("(int) mobjflag_t." + p)
            elif re.fullmatch(r"-?\d+", p):
                done.append(p)
            else:
                raise SystemExit("unknown flag token: " + p)
        return "(" + " | ".join(done) + ")"
    if re.fullmatch(r"-?\d+", t):
        return t
    # already an arithmetic expression (the FRACUNIT rewrite above)
    if re.fullmatch(r"[0-9+\-*/() <>]+", t):
        return "(" + t + ")" if not t.startswith("(") else t
    raise SystemExit("unknown value: " + t)


def emit_ints(name, typ, values, per_line=12):
    out = ["%s = new %s[] {" % (name, typ)]
    line = []
    for v in values:
        line.append(v)
        if len(line) == per_line:
            out.append("    " + ", ".join(line) + ",")
            line = []
    if line:
        out.append("    " + ", ".join(line) + ",")
    out.append("};")
    return "\n".join(out)


def main():
    with open(INFO_C, encoding="latin-1") as f:
        info = strip_comments(f.read())
    with open(ITEMS_C, encoding="latin-1") as f:
        items = strip_comments(f.read())

    state_rows = [split_top(e) for e in entries(table_body(info, r"state_t\s+states\s*\[[^\]]*\]\s*="))]
    mobj_rows = [split_top(e) for e in entries(table_body(info, r"mobjinfo_t\s+mobjinfo\s*\[[^\]]*\]\s*="))]
    weap_rows = [split_top(e) for e in entries(table_body(items, r"weaponinfo_t\s+weaponinfo\s*\[[^\]]*\]\s*="))]

    for i, r in enumerate(state_rows):
        if len(r) != 7:
            raise SystemExit("state %d has %d fields: %r" % (i, len(r), r))
    for i, r in enumerate(mobj_rows):
        if len(r) != 23:
            raise SystemExit("mobjinfo %d has %d fields: %r" % (i, len(r), r))
    for i, r in enumerate(weap_rows):
        if len(r) != 6:
            raise SystemExit("weaponinfo %d has %d fields: %r" % (i, len(r), r))

    spr = []
    frame = []
    tics = []
    nxt = []
    misc1 = []
    misc2 = []
    actions = []  # (index, action name or None)
    for i, r in enumerate(state_rows):
        spr.append(value(r[0]))
        frame.append(value(r[1]))
        tics.append(value(r[2]))
        act = r[3].strip()
        act = act[1:-1].strip() if act.startswith("{") else act
        actions.append(None if act in ("NULL", "0", "") else act)
        nxt.append(value(r[4]))
        misc1.append(value(r[5]))
        misc2.append(value(r[6]))

    sigs = plan_action_signatures()
    wrappers = []
    action_target = {}
    for name in sorted({a for a in actions if a}):
        if name not in sigs:
            raise SystemExit("action %s is not defined in doom.plan" % name)
        params = sigs[name]
        if re.fullmatch(r"mobj_s\[\] \w+", params):
            action_target[name] = ("acp1", name)
        elif re.fullmatch(r"mobj_s\? \w+", params):
            wrapper = "WA_" + name
            wrappers.append(
                "void %s (mobj_s[] m) {\n    %s (m[0]);\n}\n" % (wrapper, name))
            action_target[name] = ("acp1", wrapper)
        elif re.fullmatch(r"player_s\? \w+, pspdef_t\? \w+", params):
            wrapper = "WA_" + name
            wrappers.append(
                "void %s (player_s? p, pspdef_t[] psp) {\n    %s (p, psp[0]);\n}\n"
                % (wrapper, name))
            action_target[name] = ("acp2", wrapper)
        else:
            raise SystemExit("unexpected action signature for %s: %s" % (name, params))

    mobj_fields = [
        "doomednum", "spawnstate", "spawnhealth", "seestate", "seesound",
        "reactiontime", "attacksound", "painstate", "painchance", "painsound",
        "meleestate", "missilestate", "deathstate", "xdeathstate", "deathsound",
        "speed", "radius", "height", "mass", "damage", "activesound", "flags",
        "raisestate",
    ]
    mobj_cols = list(zip(*[[value(c) for c in r] for r in mobj_rows]))

    out = []
    out.append("// Generated by tools/gen-doom-tables.py from upstream/info.c and")
    out.append("// upstream/d_items.c. Do not edit by hand: rerun the generator.")
    out.append("//")
    out.append("// The C tables are compile-time initialisers; the port allocates the")
    out.append("// arrays in c2vala_init_globals (), so this fills them afterwards and is")
    out.append("// called from main () right after it.")
    out.append("")
    out.append("public void doom_init_tables () {")
    out.append(emit_ints("int[] st_sprite", "int", spr))
    out.append(emit_ints("int[] st_frame", "int", frame))
    out.append(emit_ints("int[] st_tics", "int", tics))
    out.append(emit_ints("int[] st_next", "int", nxt))
    out.append(emit_ints("int[] st_misc1", "int", misc1))
    out.append(emit_ints("int[] st_misc2", "int", misc2))
    out.append("    for (int i = 0; i < states.length; i++) {")
    out.append("        states[i].sprite = (spritenum_t) st_sprite[i];")
    out.append("        states[i].frame = st_frame[i];")
    out.append("        states[i].tics = st_tics[i];")
    out.append("        states[i].nextstate = (statenum_t) st_next[i];")
    out.append("        states[i].misc1 = st_misc1[i];")
    out.append("        states[i].misc2 = st_misc2[i];")
    out.append("    }")
    out.append("")
    for i, a in enumerate(actions):
        if a:
            field, target = action_target[a]
            out.append("    states[%d].action.%s = %s;" % (i, field, target))
    out.append("")
    for idx, field in enumerate(mobj_fields):
        out.append(emit_ints("int[] mi_" + field, "int", mobj_cols[idx]))
    out.append("    for (int i = 0; i < mobjinfo.length; i++) {")
    for idx, field in enumerate(mobj_fields):
        out.append("        mobjinfo[i].%s = mi_%s[i];" % (field, field))
    out.append("    }")
    out.append("")
    w = list(zip(*[[value(c) for c in r] for r in weap_rows]))
    out.append("    int[] wi_ammo = new int[] { %s };" % ", ".join(w[0]))
    for i, row in enumerate(weap_rows):
        out.append("    weaponinfo[%d].ammo = (ammotype_t) wi_ammo[%d];" % (i, i))
        for f, col in zip(["upstate", "downstate", "readystate", "atkstate", "flashstate"], w[1:]):
            out.append("    weaponinfo[%d].%s = %s;" % (i, f, col[i]))
    out.append("}")
    out.append("")
    out.extend(wrappers)

    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")

    print("states: %d, mobjinfo: %d, weapons: %d, actions: %d, wrappers: %d"
          % (len(state_rows), len(mobj_rows), len(weap_rows),
             len([a for a in actions if a]), len(wrappers)))
    print("wrote", OUT)


if __name__ == "__main__":
    sys.exit(main())
