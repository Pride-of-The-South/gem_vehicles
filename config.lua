Config = {}

-- =============================================================================
-- EXTERIOR VEHICLE DOORS, TRUNK & HOOD (VIA gem_interaction)
-- =============================================================================
Config.EnableVehicleTrunkAndDoors = true
Config.EnableTrunkOutfitSwap      = false -- Retired: outfits are now 1-slot ewe-inventory items (`clothing_outfit`) storable in any trunk!
Config.VehicleViewDist            = 4.2
Config.VehicleInteractDist        = 1.85
Config.VehicleIncludeHood         = true -- Attach 'O' circle to hood (bonnet) when standing at front

-- Front-trunk (frunk) vehicles where `ewe-inventory` owns the `bonnet` bone for trunk storage.
-- Suppressing `gem_veh_hood` on these prevents overlapping "Open Hood" vs "Open Trunk" prompts.
Config.FrontTrunkModels = {
    [`adder`] = true,
}

-- =============================================================================
-- HOOD / BONNET STATS INSPECTION UI
-- =============================================================================
Config.HoodInspectDist = 3.8 -- Show GTA 6 stats card while hood is open & player is within this distance

-- =============================================================================
-- POLICE ALERT CHANCES & EXPORT HOOKS
-- =============================================================================
Config.CarjackPoliceChance      = 0.60 -- 60% chance carjacking an NPC driver alerts police
Config.Tier1AlarmChance         = 0.45 -- 45% chance a parked Tier 1 (old/everyday) vehicle has an alarm
Config.SmashNoAlarmPoliceChance = 0.35 -- 35% chance smashing a no-alarm Tier 1 window alerts police

-- =============================================================================
-- SLIM JIM (SILENT ENTRY — NO BROKEN WINDOW, NO ALARM, NO POLICE)
-- =============================================================================
-- Strictly requires the `slim_jim` item in `ewe-inventory` (carried on ped)
-- whenever `ewe-inventory` is running. No GI prompt shows unless carried.
Config.SlimJimItem       = 'slim_jim' -- Registered automatically in ewe-inventory
Config.DefaultHasSlimJim = false      -- Only used as fallback if ewe-inventory is NOT running
Config.SlimJimDurationMs = 3200       -- 3.2s door-jimmying animation
Config.SlimJimKey        = 'G'
Config.SlimJimKeyCode    = 47         -- INPUT_DETONATE (G)

-- =============================================================================
-- VEHICLE DEBUG UI (OFF BY DEFAULT — TOGGLE WITH /vehdebug OR F9)
-- =============================================================================
Config.DebugUiEnabledByDefault = false
Config.DebugUiCommand          = 'vehdebug'
Config.DebugUiKey              = 'F9'  -- Rebindable in FiveM Settings -> Key Bindings
Config.DebugUiMaxDist          = 4.8   -- Proximity (m) on foot to show debug panel for nearest vehicle

-- =============================================================================
-- TIER 3 GPS TRACKER (STAY ABOVE 150 KPH OR TRACKER ACTIVATES!)
-- =============================================================================
Config.TrackerMinSpeedKph    = 150.0 -- Dropping below 150 kph triggers tracker & alerts police
Config.TrackerGraceSeconds   = 12    -- Initial pull-out window before low-speed alerts fire
Config.TrackerPingIntervalMs = 15000 -- Police ping interval while below 150 kph
Config.TrackerRemoveMs       = 3500  -- Time inside Pay & Spray to disable tracker

-- Pay & Spray / Los Santos Customs bays where Tier 3 GPS trackers can be removed
Config.PayAndSprayLocations = {
    { name = 'LS Customs — Burton',        coords = vector3(-337.9, -136.6, 39.0),  radius = 8.5 },
    { name = 'LS Customs — La Mesa',       coords = vector3(732.9, -1088.8, 22.2),  radius = 8.5 },
    { name = 'LS Customs — LSIA',          coords = vector3(-1155.5, -2007.1, 13.2), radius = 8.5 },
    { name = 'LS Customs — Route 68',      coords = vector3(1174.9, 2640.2, 37.8),  radius = 8.5 },
    { name = 'Beeker\'s Garage — Paleto',  coords = vector3(110.9, 6626.8, 31.8),   radius = 8.5 },
    { name = 'Benny\'s Original Motor',    coords = vector3(-211.7, -1324.4, 30.9), radius = 8.5 },
}

-- =============================================================================
-- 3-TIER SECURITY CLASSIFICATION
--   Tier 1: Old / everyday vehicles -> chance of alarm (Config.Tier1AlarmChance)
--   Tier 2: Newer sedans, SUVs, coupes, sports -> ALWAYS alarm
--   Tier 3: Supercars / hypercars -> ALWAYS alarm + 150 kph GPS tracker
--   Tier 0: Exempt (bikes, boats, aircraft, trains — no lock/window break-in)
-- =============================================================================
Config.ClassTiers = {
    [0]  = 1, -- Compacts
    [1]  = 2, -- Sedans
    [2]  = 2, -- SUVs
    [3]  = 2, -- Coupes
    [4]  = 1, -- Muscle
    [5]  = 2, -- Sports Classics
    [6]  = 2, -- Sports
    [7]  = 3, -- Super (Alarm + 150 kph Tracker!)
    [8]  = 0, -- Motorcycles (exempt)
    [9]  = 1, -- Off-Road
    [10] = 1, -- Industrial
    [11] = 1, -- Utility
    [12] = 1, -- Vans
    [13] = 0, -- Cycles (exempt)
    [14] = 0, -- Boats (exempt)
    [15] = 0, -- Helicopters (exempt)
    [16] = 0, -- Planes (exempt)
    [17] = 1, -- Service
    [18] = 2, -- Emergency
    [19] = 0, -- Military (exempt)
    [20] = 1, -- Commercial
    [21] = 0, -- Trains (exempt)
    [22] = 3, -- Open Wheel (Super-tier security)
}

-- Optional per-model overrides (add any specific GTA V or addon vehicle here!)
Config.ModelTierOverrides = {
    -- Old beaters / classics -> Tier 1 even if in Sedan/Coupe/Sports Classic class
    [`emperor`]   = 1,
    [`emperor2`]  = 1,
    [`regina`]    = 1,
    [`ingot`]     = 1,
    [`glendale`]  = 1,
    [`primo`]     = 1,
    [`stanier`]   = 1,
    [`tornado`]   = 1,
    [`tornado2`]  = 1,
    [`tornado3`]  = 1,
    [`peyote`]    = 1,
    [`manana`]    = 1,
    [`voodoo`]    = 1,
    [`voodoo2`]   = 1,
    [`ratloader`] = 1,
    [`rebel`]     = 1,
    [`surfer`]    = 1,
    [`surfer2`]   = 1,
    [`bfinjection`] = 1,

    -- High-end non-super exotics that still have Tier 3 GPS trackers
    [`italigto`]  = 3,
    [`pariah`]    = 3,
    [`neo`]       = 3,
    [`coquette4`] = 3,
    [`jugular`]   = 3,
    [`growler`]   = 3,
    [`comet6`]    = 3,
    [`jester4`]   = 3,
}

-- Models that should NEVER be auto-locked by the parked-car system (e.g. GoPostal fleet/forklift)
Config.ExcludedModels = {
    [`gpforklift`] = true,
    [`forklift`]   = true,
}

-- =============================================================================
-- OWNED VEHICLE MAP BLIP & SQL CHARACTER/PED NAME LOOKUP
-- =============================================================================
Config.OwnedVehicleBlipSprite = 225  -- Classic GTA Personal Vehicle icon
Config.OwnedVehicleBlipColour = 3    -- Crisp light blue
Config.OwnedVehicleBlipScale  = 0.85

-- Pulls character / ped names from SQL for the Dev Tools -> Vehicle Access list.
-- mode = 'auto' automatically detects common RP tables (`characters`, `users`, `players`)
-- via INFORMATION_SCHEMA. Set mode = 'custom' to point directly at your own schema.
Config.CharacterNameSQL = {
    mode            = 'auto',       -- 'auto' | 'custom'
    table           = 'characters', -- used when mode = 'custom'
    identifierCol   = 'identifier',
    firstNameCol    = 'firstname',
    lastNameCol     = 'lastname',
    fullNameCol     = nil,          -- set if full name is stored in a single column (e.g. 'name')
    charinfoJsonCol = nil,          -- set if using QB/QBX JSON column (e.g. 'charinfo')
}
