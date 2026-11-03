"""Merge what the addon learned in-game into Data/Vendors.lua.

Every time a vendor window is opened, Collector Coins saves the collectibles it
sells (with exact prices) in CollectorCoinsDB.learned. This script copies those
entries into Data/Vendors.lua so they ship with the next release.

Usage (WoW must be closed or /reload done first, so SavedVariables are written):
    py tools/update_vendors.py                     # finds SavedVariables in the default WoW folder
    py tools/update_vendors.py path/to/CollectorCoins.lua [more files...]
"""
import glob
import io
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DATA_FILE = os.path.join(ROOT, "Data", "Vendors.lua")
DEFAULT_GLOB = r"E:\World of Warcraft\_retail_\WTF\Account\*\SavedVariables\CollectorCoins.lua"
FIELDS = ["kind", "id", "itemID", "name", "vendor", "npcID", "zone", "source", "seen"]


# --------------------------------------------------------------------------
# Minimal reader for the Lua tables WoW writes in SavedVariables
# --------------------------------------------------------------------------
class LuaReader:
    def __init__(self, text):
        self.s, self.i = text, 0

    def ws(self):
        s = self.s
        while self.i < len(s):
            if s[self.i].isspace():
                self.i += 1
            elif s.startswith("--", self.i):
                end = s.find("\n", self.i)
                self.i = len(s) if end < 0 else end
            else:
                break

    def value(self):
        self.ws()
        c = self.s[self.i]
        if c == "{":
            return self.table()
        if c == '"':
            return self.string()
        for word, val in (("true", True), ("false", False), ("nil", None)):
            if self.s.startswith(word, self.i):
                self.i += len(word)
                return val
        start = self.i
        while self.i < len(self.s) and (self.s[self.i] in "+-.xXeE" or self.s[self.i].isalnum()):
            self.i += 1
        num = self.s[start:self.i]
        return int(num) if num.lstrip("-").isdigit() else float(num)

    def string(self):
        self.i += 1
        out = []
        escapes = {"n": "\n", "t": "\t", "\\": "\\", '"': '"', "r": "\r"}
        while self.s[self.i] != '"':
            c = self.s[self.i]
            if c == "\\":
                self.i += 1
                c = self.s[self.i]
                if c.isdigit():
                    j = self.i
                    while j < self.i + 3 and self.s[j].isdigit():
                        j += 1
                    out.append(chr(int(self.s[self.i:j])))
                    self.i = j
                    continue
                out.append(escapes.get(c, c))
            else:
                out.append(c)
            self.i += 1
        self.i += 1
        return "".join(out)

    def table(self):
        self.i += 1
        result, n = {}, 1
        while True:
            self.ws()
            if self.s[self.i] == "}":
                self.i += 1
                return result
            if self.s[self.i] == "[":
                self.i += 1
                key = self.value()
                self.ws()
                self.i += 1  # ]
                self.ws()
                self.i += 1  # =
                result[key] = self.value()
            else:
                start = self.i
                while self.s[self.i].isalnum() or self.s[self.i] == "_":
                    self.i += 1
                ident = self.s[start:self.i]
                self.ws()
                if ident and self.s[self.i] == "=":
                    self.i += 1
                    result[ident] = self.value()
                else:
                    self.i = start
                    result[n] = self.value()
                    n += 1
            self.ws()
            if self.s[self.i] in ",;":
                self.i += 1


def read_assignment(path, name):
    text = io.open(path, encoding="utf-8").read()
    pos = text.find(name)
    if pos < 0:
        return {}
    pos = text.find("=", pos) + 1
    reader = LuaReader(text)
    reader.i = pos
    return reader.value() or {}


# --------------------------------------------------------------------------
# Lua output
# --------------------------------------------------------------------------
def lua(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return str(int(v)) if float(v).is_integer() else repr(v)
    return '"' + str(v).replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def clean_costs(costs):
    """Keep known currencies, items and gold; drop unresolved icons."""
    out = []
    for k in sorted(k for k in costs if isinstance(k, int)):
        c = costs[k]
        if "currency" in c:
            out.append("{ currency = %d, amount = %d }" % (c["currency"], c["amount"]))
        elif "item" in c:
            out.append("{ item = %d, amount = %d }" % (c["item"], c["amount"]))
    money = costs.get("money")
    if money:
        out.append("money = %d" % money)
    return out


def write_data(offers):
    header = io.open(DATA_FILE, encoding="utf-8").read().split("ns.SeedOffers = {")[0]
    lines = [header + "ns.SeedOffers = {"]
    order = {"mount": 0, "pet": 1, "toy": 2, "decor": 3}
    for key in sorted(offers, key=lambda k: (order.get(offers[k]["kind"], 9), offers[k].get("vendor") or "", offers[k].get("name") or "")):
        o = offers[key]
        parts = ["%s = %s" % (f, lua(o[f])) for f in FIELDS if o.get(f) is not None]
        parts.append("costs = { %s }" % ", ".join(clean_costs(o.get("costs") or {})))
        lines.append("    [%s] = { %s }," % (lua(key), ", ".join(parts)))
    lines.append("}")
    io.open(DATA_FILE, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")


def main():
    files = sys.argv[1:] or glob.glob(DEFAULT_GLOB)
    if not files:
        sys.exit("No SavedVariables found. Do /reload in game or pass the file path.")

    offers = read_assignment(DATA_FILE, "ns.SeedOffers")
    before = dict((k, v.get("seen") or 0) for k, v in offers.items())
    added = updated = 0
    for path in files:
        db = read_assignment(path, "CollectorCoinsDB")
        for key, o in (db.get("learned") or {}).items():
            if not clean_costs(o.get("costs") or {}):
                continue
            if key not in offers:
                added += 1
            elif (o.get("seen") or 0) > before.get(key, 0):
                updated += 1
            else:
                continue
            offers[key] = o
        print("Read %s" % path)

    write_data(offers)
    print("Data/Vendors.lua: %d new, %d updated, %d total" % (added, updated, len(offers)))


if __name__ == "__main__":
    main()
