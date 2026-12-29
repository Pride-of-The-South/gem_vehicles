# `gem_vehicles` — GTA 6-Inspired Vehicle System

Requires `gem_interaction`.

## Built-In Features
1. **Exterior Vehicle Doors, Trunk & Hood (`client/doors.lua`)**: Registers bone-locked `O` → `[E]` interactions via `exports.gem_interaction:AddVehicleBone` for trunks (`boot`), hoods (`bonnet`), and unified dual rear cargo doors (`door_dside_r` + `door_pside_r`) on attached, stationary vehicles.
2. **Bonnet Open -> GTA 6 Stats Inspection Card**: Open the hood on any attached vehicle to display its Make, Model, Speed, Acceleration, Asphalt Handling, Off-Road Handling, Strength, and Off-Road/Asphalt Ratings. Add hand-tuned GTA V stats per model in `shared/stats.lua` (`GemVehicleStats`).
3. **NPC Traffic (Unlocked & Carjackable)**: Driving NPC cars stay unlocked and can be carjacked (`F`), rolling a chance to dispatch a police alert via export.
4. **Parked Cars (Locked) & 3-Tier Security**:
   - **Tier 1 (Old/Everyday):** Chance of alarm (`[E] Break In - Smash Window` vs red warning triangle if alarmed). Smashing an unalarmed window still carries a witness/noise police risk.
   - **Tier 2 (Newer Cars):** Always alarmed (`[E] Break In - Smash Window [⚠]`).
   - **Tier 3 (Supercars):** Always alarmed + **GPS Tracker** (`< 150 kph` activates tracker & alerts police until stripped at any Pay & Spray / LS Customs).
5. **Slim Jim (`[G] Use Slim Jim`)**: Silent entry animation with no broken window, no alarm, and no police alert (available to all players until your inventory script plugs in).

## Door & Attachment Exports / Events (Client-Side)
- `exports.gem_vehicles:AttachVehicle(veh)` / `DetachVehicle(veh)` / `IsVehicleAttached(veh)`
- Event fired on door/trunk/hood toggle: `AddEventHandler('gem_vehicles:doorToggled', function(veh, doorIdx, isNowOpen) ... end)`
- Suppress exterior door prompts on a specific vehicle: `Entity(veh).state.gemNoDefaultDoors = true`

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
