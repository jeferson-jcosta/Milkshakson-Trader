# Sync format (for a future companion app)

Addons can't use the network. A remote copy is made by a separate program
that reads the SavedVariables file. The game writes it only on `/reload`,
logout or exit, so sync is never real time.

File: `WTF\Account\<account>\SavedVariables\Milkshakson-Trader.lua`

```lua
MilkshaksonTraderDB = {
  schema  = 1,              -- bump + migrate when the record format changes
  install = "6740a1c2f3e1", -- random id of this file (new if the file is deleted)
  n       = 42,             -- id counter
  seq     = 57,             -- change counter: +1 on every insert / update / delete
  sync    = { enabled = false, ackSeq = 0 },
  settings = { ... },       -- addon options, not synced
  records = {
    ["6740a1c2f3e1-42"] = {
      id = "6740a1c2f3e1-42", seq = 57, v = 2,  -- v = revision of this record
      created = 1795400000, updated = 1795400100, -- time() (Unix seconds)
      type = "trade",
      char = "Me", realm = "Realm", faction = "Horde",
      with = "Fulano", withRealm = "Realm", withGuid = "Player-...",
      zone = "Orgrimmar", mapID = 85,
      gave = { { item = 2589, link = "|cff...|r", name = "Linen Cloth", n = 20 } },
      gaveMoney = 0,                -- copper
      got  = {},
      gotMoney = 1500,              -- copper
      service = { mine = "...", theirs = "...", enchant = "..." }, -- slot 7, optional
      note = "...",                 -- optional, editable
    },
    ["6740a1c2f3e1-7"] = { id = "...", seq = 50, v = 3, deleted = true }, -- tombstone
  },
}
```

## Rules for the companion app

1. Read the file while the game is closed (or after it changed on disk).
2. Push every record with `seq > sync.ackSeq` (inserts, updates and tombstones).
   Upsert by `id`; keep the highest `v`. `deleted = true` deletes on the server.
3. After the server confirms, write `sync.ackSeq = <highest seq sent>` and
   `sync.enabled = true` back into the file - **only while the game is closed**,
   or the game overwrites it on exit.
4. With `sync.enabled = true` the addon keeps tombstones until they are
   confirmed and, when the history is over its size limit, only drops records
   the server already has.
5. Restore (optional): with the game closed, write records from the server
   into `records` (keeping `install`, `n` and `seq` at least as high as before).

`install` + `n` make ids unique per file; if the file is deleted a new
`install` starts, so ids never collide with what the server already has.
