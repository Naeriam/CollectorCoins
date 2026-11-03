"""Build Data/ATT.lua from an AllTheThings install (MIT licensed).

AllTheThings (https://github.com/ATTWoWAddon/AllTheThings) keeps a curated
database of every vendor and what it sells, with prices. This script runs
ATT's retail database files in a real Lua 5.1 interpreter (lupa) with stub
constructors, walks the result and keeps only mounts, pets, toys and housing
decor that an NPC sells for a price.

Usage:
    py -m pip install lupa
    py tools/extract_att.py [path/to/AllTheThings]

Default ATT path: the local WoW AddOns folder. Collector Coins does NOT need
ATT installed to run; the data is baked into Data/ATT.lua.
"""
import argparse
import glob
import io
import os
import re

from lupa import lua51

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_FILE = os.path.join(ROOT, "Data", "ATT.lua")
DEFAULT_ATT = r"E:\World of Warcraft\_retail_\Interface\AddOns\AllTheThings"
# Categories that are not real, current vendors
SKIP_FILES = {"NeverImplemented", "Unsorted", "InGameShop", "BlackMarket", "Promotions"}

LUA_SETUP = r"""
local CURRENT = ...
local handlers = {}
local stub
stub = setmetatable({}, { __index = function() return stub end, __call = function() return stub end })

local function ctor(name)
    return function(...)
        local n = select("#", ...)
        local args = { ... }
        local fields = args[n]
        local node = {}
        -- Copy: ATT shares field tables between entries
        if n >= 2 and type(fields) == "table" then
            for k, v in pairs(fields) do node[k] = v end
        end
        node.__c = name
        node.__id = args[1]
        return node
    end
end

local _ = setmetatable({}, { __index = function(t, k)
    if type(k) == "string" and k:sub(1, 6) == "Create" then
        local f = ctor(k:sub(7)); rawset(t, k, f); return f
    end
    return stub
end })
-- Game globals used by some files (GetCVar, Enum...) become harmless stubs
setmetatable(_G, { __index = function() return stub end })
_.WOWAPI = setmetatable({ GetItemCount = function() return 0 end }, { __index = function() return stub end })
_.L = setmetatable({}, { __index = function(_, k) return k end })
_.AddEventHandler = function(name, fn)
    if name == "OnBuildDataCache" then handlers[#handlers + 1] = fn end
end

local KIND = { Mount = "m", Toy = "t", Species = "p", Decor = "d" }
local out = {}
local stats = { cost = 0, nonpc = 0, removed = 0, nonpcSample = {} }

local function walk(node, ctx)
    if type(node) ~= "table" or type(rawget(node, "__c")) ~= "string" then return end
    if node.u == 1 or node.u == 2 or (type(node.rwp) == "number" and node.rwp <= CURRENT) then
        if KIND[node.__c] and node.cost then stats.removed = stats.removed + 1 end
        return
    end
    local c = node.__c
    local my = ctx
    local function own()
        if my == ctx then my = setmetatable({}, { __index = ctx }) end
        return my
    end
    if c == "NPC" and type(node.__id) == "number" and node.__id > 0 then
        own().npc = node.__id
        if type(node.coords) == "table" then
            for mapID in pairs(node.coords) do own().map = mapID; break end
        end
    elseif c == "Map" and type(node.__id) == "number" then
        own().map = node.__id
    end
    if c and c ~= "NPC" then own().path = (ctx.path and (ctx.path .. ">") or "") .. c .. tostring(node.__id) end
    if node.r then own().r = node.r end
    if node.minReputation then own().req = 1 end
    local kind = KIND[c]
    if kind and node.cost then
        stats.cost = stats.cost + 1
        if not my.npc then
            stats.nonpc = stats.nonpc + 1
            if #stats.nonpcSample < 8 then stats.nonpcSample[#stats.nonpcSample + 1] = kind .. node.__id .. " in " .. tostring(ctx.path) end
        end
    end
    if kind and node.cost and my.npc and type(node.__id) == "number" then
        out[#out + 1] = { kind, node.__id, node.itemID or 0, my.npc, my.map or 0, node.cost, my.r or 0, my.req or 0 }
    end
    if type(node.g) == "table" then
        for _, child in pairs(node.g) do walk(child, my) end
    end
    -- Some constructors take the children list directly: x(4, { h(...), ... })
    for _, child in ipairs(node) do walk(child, my) end
end

return {
    run = function(src, name)
        local chunk, err = loadstring(src, name)
        if not chunk then return err end
        local ok, e = pcall(chunk, "AllTheThings", _)
        if not ok then return e end
        local categories = {}
        for _, fn in ipairs(handlers) do
            local ok2, e2 = pcall(fn, categories)
            if not ok2 then handlers = {}; return e2 end
        end
        handlers = {}
        for _, root in pairs(categories) do walk(root, {}) end
    end,
    result = function() return out end,
    stats = function() return stats end,
}
"""


ATT_LICENSE = """--
-- Vendor data derived from AllTheThings, https://github.com/ATTWoWAddon/AllTheThings
-- MIT License - Copyright (c) 2026 AllTheThings WoW Addon
-- Permission is hereby granted, free of charge, to any person obtaining a copy of this
-- software and associated documentation files (the "Software"), to deal in the Software
-- without restriction, including without limitation the rights to use, copy, modify,
-- merge, publish, distribute, sublicense, and/or sell copies of the Software, and to
-- permit persons to whom the Software is furnished to do so, subject to the following
-- conditions: The above copyright notice and this permission notice shall be included in
-- all copies or substantial portions of the Software.
-- THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED,
-- INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR
-- PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE
-- FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
-- OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
-- DEALINGS IN THE SOFTWARE.
--
"""


def toc_interface():
    toc = io.open(os.path.join(ROOT, "CollectorCoins.toc"), encoding="utf-8-sig").read()
    return int(re.search(r"^## Interface:\s*(\d+)", toc, re.M).group(1))


def to_py(v):
    if lua51.lua_type(v) == "table":
        keys = list(v.keys())
        if keys and all(isinstance(k, int) for k in keys):
            return [to_py(v[i]) for i in range(1, max(keys) + 1)]
        return {k: to_py(v[k]) for k in keys}
    return v


def norm_cost(cost):
    """ATT cost -> (list of ("c"|"i", id, amount), copper)."""
    if isinstance(cost, (int, float)):
        return [], int(cost)
    items, copper = [], 0
    for entry in cost if isinstance(cost, list) else []:
        if not isinstance(entry, list) or len(entry) < 2:
            continue
        kind = entry[0]
        if kind in ("c", "i") and len(entry) >= 3:
            items.append((kind, int(entry[1]), int(entry[2])))
        elif kind == "g":
            copper += int(entry[1])
    return items, copper


def check_limits(rows):
    """Warn when ATT has IDs above the scan limits hardcoded in the addon."""
    limits = {}
    for fname, var in (("Currencies.lua", "MAX_CURRENCY_ID"), ("Sources.lua", "MAX_SPECIES_ID"),
                       ("Sources.lua", "MAX_DECOR_ID")):
        src = io.open(os.path.join(ROOT, fname), encoding="utf-8").read()
        limits[var] = (fname, int(re.search(r"local %s = (\d+)" % var, src).group(1)))
    biggest = {"MAX_CURRENCY_ID": 0, "MAX_SPECIES_ID": 0, "MAX_DECOR_ID": 0}
    for kind, id_, items in rows:
        if kind == "p":
            biggest["MAX_SPECIES_ID"] = max(biggest["MAX_SPECIES_ID"], id_)
        elif kind == "d":
            biggest["MAX_DECOR_ID"] = max(biggest["MAX_DECOR_ID"], id_)
        for c in items:
            if c[0] == "c":
                biggest["MAX_CURRENCY_ID"] = max(biggest["MAX_CURRENCY_ID"], c[1])
    ok = True
    for var, (fname, limit) in limits.items():
        print("  %s = %d, largest ID in ATT: %d" % (var, limit, biggest[var]))
        if biggest[var] > limit * 0.9:
            ok = False
            print("  WARNING: raise %s in %s (IDs are near or above the limit)" % (var, fname))
    return ok


def att_version(att_dir):
    toc = io.open(os.path.join(att_dir, "AllTheThings.toc"), encoding="utf-8-sig").read()
    m = re.search(r"^## Version:\s*(\S+)", toc, re.M)
    return m.group(1) if m else "?"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("att_dir", nargs="?", default=DEFAULT_ATT)
    ap.add_argument("--patch", type=int, default=None, help="current WoW interface number (default: from the TOC)")
    args = ap.parse_args()
    args.patch = args.patch or toc_interface()

    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    api = lua.execute(LUA_SETUP, args.patch)
    files = sorted(glob.glob(os.path.join(args.att_dir, "db", "Standard", "Categories", "*.lua")))
    if not files:
        raise SystemExit("ATT database not found in " + args.att_dir)
    for path in files:
        name = os.path.splitext(os.path.basename(path))[0]
        if name in SKIP_FILES:
            continue
        err = api.run(io.open(path, encoding="utf-8-sig").read(), name)
        if err:
            print("  warning: %s: %s" % (name, err))

    st = api.stats()
    print("collectibles with cost: %d, removed: %d, without NPC: %d" % (st.cost, st.removed, st.nonpc))
    for x in to_py(st.nonpcSample) or []:
        print("   e.g.", x)
    rows, seen, kept = [], set(), []
    for kind, id_, item_id, npc, map_id, cost, faction, req in to_py(api.result()):
        items, copper = norm_cost(cost)
        if not items and not copper:
            continue
        key = (kind, id_, npc)
        if key in seen:
            continue
        seen.add(key)
        kept.append((kind, id_, items))
        costs = ",".join('{"%s",%d,%d}' % c for c in items)
        rows.append('{"%s",%d,%d,%d,%d,{%s},%d,%d,%d}' % (
            kind, id_, item_id or 0, npc, map_id or 0, costs, copper, faction or 0, req or 0))
    rows.sort()

    version = att_version(args.att_dir)
    with io.open(OUT_FILE, "w", encoding="utf-8", newline="\n") as f:
        f.write("-- Generated by tools/extract_att.py from AllTheThings %s. Do not edit by hand.\n" % version)
        f.write(ATT_LICENSE)
        f.write("-- Row: kind (m=mount spellID, p=pet speciesID, t=toy itemID, d=decor), id, itemID,\n")
        f.write("--      npcID, mapID, { {\"c\"=currency|\"i\"=item, id, amount} }, copper, faction (1=H 2=A), needsRep\n")
        f.write("local ADDON, ns = ...\n")
        f.write('ns.ATTVersion = "%s"\n' % version)
        f.write("ns.ATTData = {\n")
        for r in rows:
            f.write(r + ",\n")
        f.write("}\n")
    counts = {}
    for r in rows:
        counts[r[2]] = counts.get(r[2], 0) + 1
    print("ATT %s -> Data/ATT.lua: %d rows %s (%d KB)" % (
        version, len(rows), counts, os.path.getsize(OUT_FILE) // 1024))
    check_limits(kept)


if __name__ == "__main__":
    main()
