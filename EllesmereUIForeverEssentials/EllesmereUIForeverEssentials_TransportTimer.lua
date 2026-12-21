if EUI_CLIENT_BLOCKED then return end -- pre-12.1 client failsafe (EllesmereUI_ClientGate.lua)
-------------------------------------------------------------------------------
--  EllesmereUIForeverEssentials_TransportTimer.lua  (WoW Forever only)
--  Transport Timer: when the next boat, zeppelin or tram departs.
--  Settings only so far; the timer itself is not built yet.
-------------------------------------------------------------------------------
local _, module = ...

-- Settings live in EllesmereUIDB.transportTimer; unset keys read these.
--   enabled  the timer is on
--   share    send our departure times to other players who have it on, and
--            take theirs
local F = module.Feature("transportTimer", { enabled = false, share = true })

-- Options-page entry points.
EllesmereUI._TransportTimer = {
    Get = F.Get,
    Cfg = F.Cfg,
}
