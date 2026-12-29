# `gem_vehicles` — GTA 6-Inspired Vehicle System

Requires `gem_interaction`.

## Built-In Features
1. **Bonnet Open -> GTA 6 Stats Inspection Card**: Open the hood on any attached vehicle to display its Make, Model, Speed, Acceleration, Asphalt Handling, Off-Road Handling, Strength, and Off-Road/Asphalt Ratings. Add hand-tuned GTA V stats per model in `shared/stats.lua` (`GemVehicleStats`).
2. **NPC Traffic (Unlocked & Carjackable)**: Driving NPC cars stay unlocked and can be carjacked (`F`), rolling a chance to dispatch a police alert via export.
3. **Parked Cars (Locked) & 3-Tier Security**:
   - **Tier 1 (Old/Everyday):** Chance of alarm (`[E] Break In - Smash Window` vs red warning triangle if alarmed). Smashing an unalarmed window still carries a witness/noise police risk.
   - **Tier 2 (Newer Cars):** Always alarmed (`[E] Break In - Smash Window [⚠]`).
   - **Tier 3 (Supercars):** Always alarmed + **GPS Tracker** (`< 150 kph` activates tracker & alerts police until stripped at any Pay & Spray / LS Customs).
4. **Slim Jim (`[G] Use Slim Jim`)**: Silent entry animation with no broken window, no alarm, and no police alert (available to all players until your inventory script plugs in).

## Export Hooks (Future Police & Inventory Integration)

### Police / Dispatch Script (Server-Side)
```lua
-- Option A: Register callback handler
exports.gem_vehicles:RegisterPoliceAlertHandler(function(alert)
    -- alert = { type, make, model, plate, clothing, clothingData, location, coords, source, playerName }
end)

-- Option B: Listen to server event
AddEventHandler('gem_vehicles:policeAlert', function(alert)
    -- Dispatch to online police officers
end)
```

### Inventory Script (Client-Side — Slim Jim Item Check)
```lua
exports.gem_vehicles:SetSlimJimChecker(function()
    return exports.your_inventory:HasItem('slim_jim')
end)
```
