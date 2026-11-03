local ADDON, ns = ...

-------------------------------------------------------------------------------
-- Curated offers shipped with the addon. Only needed for things the game does
-- not describe by itself (mainly toys, which have no source text in the API).
-- Entries learned in-game (CollectorCoinsDB.learned) use the same format and
-- can be copied here after each patch.
--
-- ["kind:id"] = {
--     kind = "mount" | "pet" | "toy" | "decor",
--     id = mountID | speciesID | toy itemID | decor recordID,
--     itemID = 12345,               -- optional
--     name = "Name",                -- fallback, the client name is preferred
--     vendor = "Vendor name", npcID = 123456, zone = "Zone",
--     costs = { { currency = 3008, amount = 500 }, { item = 12345, amount = 3 } },
-- },
-------------------------------------------------------------------------------
ns.SeedOffers = {
}
