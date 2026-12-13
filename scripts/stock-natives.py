#!/usr/bin/env python3
"""List the native functions the stock 3.3.5a interface needs from the client.

    scripts/stock-natives.py <mpqx.exe> <WoW Data dir> [--check]

Reads FrameXML and every stock `Blizzard_*` addon from the install through `mpqx` (read-only),
follows the TOCs and the XML `<Script file>`/`<Include file>` elements, and collects every global
function the Lua calls that no stock file defines. Those names are the client's to define. The
result is `crates/benilla-ui/src/script/tests/wrath_stock_natives.tsv`, one `name<TAB>first call
site` a line: names and line numbers only, no game text.

The Rust gate `script::tests::wrath_stock_natives` holds the Wrath VM to that list in CI, where
there is no install. Run this with `--check` on a machine that has one, after the owner's profile
changes; without the flag it rewrites the list.
"""
import os
import re
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(REPO, "crates", "benilla-ui", "src", "script", "tests", "wrath_stock_natives.tsv")
ADDONS = (
    "AchievementUI ArenaUI AuctionUI BarbershopUI BattlefieldMinimap BindingUI Calendar CombatLog "
    "CombatText DebugTools GMChatUI GMSurveyUI GlyphUI GuildBankUI InspectUI ItemSocketingUI "
    "MacroUI RaidUI TalentUI TimeManager TokenUI TradeSkillUI TrainerUI"
).split()
# Lua 5.1's keywords and own base library; the VM has the second by birth.
LUA = set(
    "and break do else elseif end false for function if in local nil not or repeat return then "
    "true until while assert collectgarbage error getfenv getmetatable ipairs next pairs pcall "
    "print rawequal rawget rawset select setfenv setmetatable tonumber tostring type unpack "
    "xpcall loadstring newproxy".split()
)
TOKEN = re.compile(
    r"--\[(=*)\[.*?\]\1\]|--[^\n]*|\[(=*)\[.*?\]\2\]"
    r"|\"(?:\\.|[^\"\\\n])*\"|'(?:\\.|[^'\\\n])*'",
    re.S,
)
NAME = re.compile(r"(?<![\w.:])([A-Za-z_]\w*)")


def blank(text):
    """Comments and strings gone, line numbers kept."""
    return TOKEN.sub(
        lambda m: (" " if m.group().startswith("--") else '""') + "\n" * m.group().count("\n"), text
    )


def read_stock(mpqx, data):
    files = {}
    with tempfile.TemporaryDirectory() as tmp:
        out = os.path.join(tmp, "file")

        def get(path):
            r = subprocess.run([mpqx, data, path, out], capture_output=True)
            if r.returncode:
                return None
            with open(out, "rb") as f:
                return f.read().decode("utf-8", "replace")

        def walk(path):
            path = os.path.normpath(path.replace("/", "\\")).replace("/", "\\")
            if path.lower() in files:
                return
            text = get(path)
            files[path.lower()] = (path, text)
            if text is None or not path.lower().endswith(".xml"):
                return
            here = path.rsplit("\\", 1)[0]
            live = re.sub(r"<!--.*?-->", "", text, flags=re.S)
            for name in re.findall(r'<(?:Script|Include)\s+file\s*=\s*"([^"]+)"', live):
                walk(here + "\\" + name)

        def toc(path):
            text = get(path)
            if text is None:
                sys.exit(f"stock-natives: {path} is not in the install")
            here = path.rsplit("\\", 1)[0]
            for line in map(str.strip, text.splitlines()):
                if line and not line.startswith("#"):
                    walk(here + "\\" + line)

        toc("Interface\\FrameXML\\FrameXML.toc")
        walk("Interface\\FrameXML\\Bindings.xml")
        for addon in ADDONS:
            toc(f"Interface\\AddOns\\Blizzard_{addon}\\Blizzard_{addon}.toc")
    return [(p, t) for p, t in files.values() if t is not None]


def scripts_of(xml):
    """An XML file with everything but its handlers' Lua blanked."""
    xml = re.sub(r"<!--.*?-->", lambda m: "\n" * m.group().count("\n"), xml, flags=re.S)
    out, at = [], 0
    handler = r"<(On\w+|PreClick|PostClick|Binding|Script)\b[^>]*(?<!/)>(.*?)</\1>"
    for m in re.finditer(handler, xml, re.S):
        out.append("\n" * xml.count("\n", at, m.start(2)))
        out.append(m.group(2))
        at = m.end(2)
    text = " ".join(out)
    for entity, char in (("&lt;", "<"), ("&gt;", ">"), ("&quot;", '"'), ("&amp;", "&")):
        text = text.replace(entity, char)
    return text


def scan(files):
    defined, calls = set(), {}
    for path, text in files:
        where = path.split("\\", 1)[1].replace("\\", "/")
        if path.lower().endswith(".xml"):
            defined.update(re.findall(r'name="(\w+)"', text))
            for m in re.finditer(r'\bfunction="(\w+)"', text):
                line = text.count("\n", 0, m.start()) + 1
                calls.setdefault(m.group(1), f"{where}:{line}")
            text = scripts_of(text)
        elif not path.lower().endswith(".lua"):
            continue
        text = blank(text)
        # A parameter or a local shadows a global of its name; stock never reuses a native's.
        shadows = set()
        for params in re.findall(r"\bfunction\b[^(\n]*\(([^)]*)\)", text):
            shadows.update(re.findall(r"\w+", params))
        for names in re.findall(r"\b(?:local|for)\s+((?:\w+\s*,\s*)*\w+)", text):
            shadows.update(re.findall(r"\w+", names))
        aliases = set(re.findall(r"(?<![.\w])(\w+)\s*=\s*\1\b(?!\s*\()", text))
        for m in NAME.finditer(text):
            name = m.group(1)
            if name in LUA:
                continue
            before = text[max(0, m.start() - 24) : m.start()]
            after = text[m.end() : m.end() + 80]
            if re.search(r"\bfunction\s+$", before):
                # `function Table:Method(` and `Table.Method(` name a field, not this global.
                if re.match(r"\s*\(", after):
                    defined.add(name)
            elif re.match(r"\s*=(?!=)", after):
                # `local InCombatLockdown = InCombatLockdown` and a table's `GetTime = GetTime`
                # read the global.
                if not re.match(rf"\s*=\s*{name}\b", after) and not before.endswith("local "):
                    defined.add(name)
            elif name in shadows and name not in aliases:
                continue
            # Called, or handed over as a handler (`OnAccept = HearthAndResurrectFromArea`).
            elif re.match(r"\s*\(", after) or re.search(r"(?:\bOn\w+|\.func|Accessor)\s*=\s*$", before):
                line = text.count("\n", 0, m.start()) + 1
                calls.setdefault(name, f"{where}:{line}")
    return {n: w for n, w in calls.items() if n not in defined}


def main():
    args = [a for a in sys.argv[1:] if a != "--check"]
    if len(args) != 2:
        sys.exit(__doc__)
    rows = scan(read_stock(*args))
    text = "name\tfirst call\n" + "".join(f"{n}\t{rows[n]}\n" for n in sorted(rows))
    if "--check" in sys.argv[1:]:
        with open(OUT, encoding="utf-8") as f:
            old = f.read()
        if old != text:
            was = {line.split("\t")[0] for line in old.splitlines()[1:]}
            print("new:", *sorted(set(rows) - was))
            print("gone:", *sorted(was - set(rows)))
            sys.exit("stock-natives: the list differs from the install; rerun without --check")
        print(f"stock-natives: {len(rows)} names, up to date")
        return
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    print(f"stock-natives: wrote {len(rows)} names to {OUT}")


if __name__ == "__main__":
    main()
