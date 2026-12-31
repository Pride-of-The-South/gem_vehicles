-- =============================================================================
-- gem_vehicles :: GTA 6-Inspired Vehicle System
-- =============================================================================
-- Features:
--   1. Bonnet Open -> GTA 6 Vehicle Stats Inspection Card (placeholder + custom DB)
--   2. Driving NPC cars stay unlocked -> carjackable with police alert export
--   3. Parked cars auto-locked with 3-Tier Security:
--        • Tier 1 (old/everyday): chance of alarm; no-alarm smash still risks cops
--        • Tier 2 (newer cars):   always has alarm (red warning icon)
--        • Tier 3 (supercars):    always has alarm + 150 kph GPS Tracker -> Pay & Spray
--   4. Slim Jim silent entry ([G] stacked under [E] Smash Window) — no glass, no cops
-- =============================================================================

local vehStates          = {} -- [veh] = { tier, hasAlarm, hasTracker, initializedLock, unlockedByPlayer, stolen, wasNpcDriven, carjackAlerted, revealedUntil, trackerArmedAt, trackerRemoved, lastTrackerPing, lastBeepAt }
local isBreakingIn       = false
local activeInspectVeh   = nil
local statsVisible       = false
local paySprayBlip       = nil
local removingTracker    = false
local hasNearbyLockedCar = false
local hasAnyRevealed     = false
local serverHasSlimJim   = false -- Strictly false until confirmed carried in ewe-inventory!
local lastSlimJimPollAt  = 0
local debugUiEnabled     = (Config.DebugUiEnabledByDefault == true) and (GetResourceKvpInt('gem_veh_debug_hide') ~= 1)
local debugUiVisible     = false
local lastDebugSig       = nil

-- Ownership & SQL-synced vehicle state
local myIdentifier   = nil
local ownedByPlate   = {} -- synced from server/ownership.lua
local onlinePlayers  = {}
local storageBackend = 'sql'
local ownedBlips     = {} -- [plate] = { blip = handle, veh = handle }

local function removeOwnedBlip(plate)
    local entry = ownedBlips[plate]
    if entry then
        if entry.blip and DoesBlipExist(entry.blip) then
            RemoveBlip(entry.blip)
        end
        ownedBlips[plate] = nil
    end
end

local function clearAllOwnedBlips()
    for plate in pairs(ownedBlips) do
        removeOwnedBlip(plate)
    end
end

local function ensureOwnedBlipAndPersistence(veh, rec, plate, ped)
    -- Prevent GTA V's world population manager from despawning your owned vehicle!
    if not IsEntityAMissionEntity(veh) then
        SetEntityAsMissionEntity(veh, true, true)
    end
    SetVehicleHasBeenOwnedByPlayer(veh, true)

    -- Show personal vehicle map blip whenever you are NOT currently sitting inside it
    local inThisVeh = (GetVehiclePedIsIn(ped, false) == veh)
    local existing = ownedBlips[plate]

    if inThisVeh then
        if existing then
            removeOwnedBlip(plate)
        end
        return
    end

    if existing and existing.veh == veh and existing.blip and DoesBlipExist(existing.blip) then
        return
    end

    removeOwnedBlip(plate)
    local blip = AddBlipForEntity(veh)
    SetBlipSprite(blip, Config.OwnedVehicleBlipSprite or 225)
    SetBlipColour(blip, Config.OwnedVehicleBlipColour or 3)
    SetBlipScale(blip, Config.OwnedVehicleBlipScale or 0.85)
    SetBlipAsShortRange(blip, false)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName(('Personal Vehicle (%s)'):format(rec.model or plate))
    EndTextCommandSetBlipName(blip)
    ownedBlips[plate] = { blip = blip, veh = veh }
end

local function normalizePlate(plate)
    if not plate then return '' end
    return tostring(plate):upper():gsub('^%s*(.-)%s*$', '%1'):gsub('%s+', ' ')
end

local function getOwnedRecord(veh)
    if not veh or not DoesEntityExist(veh) then return nil end
    local plate = normalizePlate(GetVehicleNumberPlateText(veh))
    if plate == '' then return nil end
    return ownedByPlate[plate], plate
end

local function isPlayerOwnerOrFriend(rec)
    if not rec or not myIdentifier then return false, false end
    local isOwner = (rec.ownerIdentifier == myIdentifier)
    local isFriend = (rec.sharedWith ~= nil and rec.sharedWith[myIdentifier] ~= nil)
    return isOwner, isFriend
end

-- Future inventory hook (override via exports.gem_vehicles:SetSlimJimChecker(fn))
local customSlimJimChecker = nil

local function isCallable(v)
    local t = type(v)
    if t == 'function' then return true end
    if t == 'table' then
        local mt = getmetatable(v)
        return mt ~= nil and mt.__call ~= nil
    end
    return false
end

local function hasSlimJim()
    if isCallable(customSlimJimChecker) then
        local ok, res = pcall(customSlimJimChecker)
        if ok then return res == true end
    end
    if GetResourceState('ewe-inventory') ~= 'started' then
        return Config.DefaultHasSlimJim == true
    end
    return serverHasSlimJim == true
end

RegisterNetEvent('gem_vehicles:slimJimStatus', function(has)
    serverHasSlimJim = (has == true)
end)

local function isPlayerIncapacitated(ped)
    if not ped or ped == 0 or not DoesEntityExist(ped) then return true end
    return IsEntityDead(ped) or IsPedFatallyInjured(ped) or IsPedRagdoll(ped) or IsPedSwimming(ped) or IsPedCuffed(ped)
end

local function hasAnyPlayerInside(veh)
    if not veh or veh == 0 or not DoesEntityExist(veh) then return false end
    local maxPass = GetVehicleMaxNumberOfPassengers(veh)
    for seat = -1, maxPass - 1 do
        local occupant = GetPedInVehicleSeat(veh, seat)
        if occupant ~= 0 and DoesEntityExist(occupant) and IsPedAPlayer(occupant) then
            return true
        end
    end
    return false
end

local function isBreakInBlockedByState(veh)
    if not veh or veh == 0 or not DoesEntityExist(veh) then return true end
    if NetworkGetEntityIsNetworked(veh) then
        local es = Entity(veh).state
        if es and (es.gemNoBreakIn == true or es.gemMissionVeh == true or es.gemUnlocked == true) then
            return true
        end
    end
    return false
end

-- =============================================================================
-- HELPERS: ANIMS, SUBTITLES, STREET LOCATION, CLOTHING SUMMARY & POLICE ALERT
-- =============================================================================
local function loadAnimDict(dict, timeoutMs)
    RequestAnimDict(dict)
    local t = GetGameTimer() + (timeoutMs or 3000)
    while not HasAnimDictLoaded(dict) and GetGameTimer() < t do
        Wait(10)
    end
    return HasAnimDictLoaded(dict)
end

local function loadModel(model)
    RequestModel(model)
    local t = GetGameTimer() + 4000
    while not HasModelLoaded(model) and GetGameTimer() < t do
        Wait(10)
    end
    return HasModelLoaded(model)
end

local function showNotify(text, ms, kind)
    local raw = tostring(text or '')
    local inferredKind = kind
    if not inferredKind then
        if raw:find('~r~') then inferredKind = 'error'
        elseif raw:find('~g~') then inferredKind = 'success'
        elseif raw:find('~y~') then inferredKind = 'warning'
        else inferredKind = 'info' end
    end
    if GetResourceState('ewe-ui') == 'started' then
        local clean = raw:gsub('~[a-zA-Z]~', '')
        local ok = pcall(function()
            exports['ewe-ui']:Notify({
                title    = 'Vehicle',
                message  = clean,
                type     = inferredKind,
                duration = ms or 3600,
            })
        end)
        if ok then return end
    end
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(raw)
    EndTextCommandThefeedPostTicker(false, true)
end

local function getVehicleMakeAndModel(veh)
    local mdl = GetEntityModel(veh)
    local makeRaw  = GetMakeNameFromVehicleModel(mdl)
    local modelRaw = GetDisplayNameFromVehicleModel(mdl)
    local makeLbl  = (makeRaw and makeRaw ~= '' and GetLabelText(makeRaw) ~= 'NULL') and GetLabelText(makeRaw) or tostring(makeRaw or 'Unknown')
    local modelLbl = (modelRaw and modelRaw ~= '' and GetLabelText(modelRaw) ~= 'NULL') and GetLabelText(modelRaw) or tostring(modelRaw or 'Vehicle')
    return makeLbl, modelLbl
end

local function getStreetLocation(coords)
    local s1, s2 = GetStreetNameAtCoord(coords.x, coords.y, coords.z)
    local street1 = GetStreetNameFromHashKey(s1)
    local street2 = (s2 and s2 ~= 0) and GetStreetNameFromHashKey(s2) or ''
    local zoneRaw = GetNameOfZone(coords.x, coords.y, coords.z)
    local zoneLbl = (zoneRaw and GetLabelText(zoneRaw) ~= 'NULL') and GetLabelText(zoneRaw) or zoneRaw or ''

    local loc = street1 or 'Unknown Street'
    if street2 ~= '' and street2 ~= street1 then
        loc = loc .. ' / ' .. street2
    end
    if zoneLbl ~= '' then
        loc = loc .. ', ' .. zoneLbl
    end
    return loc
end

local function describePedClothing(ped)
    local mdl = GetEntityModel(ped)
    local gender = 'Ped'
    if mdl == `mp_m_freemode_01` then
        gender = 'Male'
    elseif mdl == `mp_f_freemode_01` then
        gender = 'Female'
    else
        gender = ('Ped(0x%X)'):format(mdl & 0xFFFFFFFF)
    end

    local topD, topT       = GetPedDrawableVariation(ped, 11), GetPedTextureVariation(ped, 11)
    local underD, underT   = GetPedDrawableVariation(ped, 8),  GetPedTextureVariation(ped, 8)
    local pantsD, pantsT   = GetPedDrawableVariation(ped, 4),  GetPedTextureVariation(ped, 4)
    local shoesD, shoesT   = GetPedDrawableVariation(ped, 6),  GetPedTextureVariation(ped, 6)
    local maskD            = GetPedDrawableVariation(ped, 1)
    local vestD            = GetPedDrawableVariation(ped, 9)
    local hatD, hatT       = GetPedPropIndex(ped, 0), GetPedPropTextureIndex(ped, 0)
    local glassD           = GetPedPropIndex(ped, 1)

    local parts = {
        gender,
        ('Top #%d (tex %d)'):format(topD, topT),
        ('Undershirt #%d (tex %d)'):format(underD, underT),
        ('Pants #%d (tex %d)'):format(pantsD, pantsT),
        ('Shoes #%d (tex %d)'):format(shoesD, shoesT),
    }
    if vestD > 0 then parts[#parts + 1] = ('Vest #%d'):format(vestD) end
    if maskD > 0 then parts[#parts + 1] = ('Mask #%d'):format(maskD) end
    if hatD >= 0 then parts[#parts + 1] = ('Hat #%d (tex %d)'):format(hatD, hatT) end
    if glassD >= 0 then parts[#parts + 1] = ('Glasses #%d'):format(glassD) end

    local structured = {
        gender     = gender,
        top        = { drawable = topD, texture = topT },
        undershirt = { drawable = underD, texture = underT },
        pants      = { drawable = pantsD, texture = pantsT },
        shoes      = { drawable = shoesD, texture = shoesT },
        vest       = vestD,
        mask       = maskD,
        hat        = { drawable = hatD, texture = hatT },
        glasses    = glassD,
    }

    return table.concat(parts, ' | '), structured
end

local function triggerPoliceAlert(alertType, veh)
    local ped = PlayerPedId()
    local coords = (veh and DoesEntityExist(veh)) and GetEntityCoords(veh) or GetEntityCoords(ped)
    local make, model = 'Unknown', 'Unknown'
    local plate = 'UNKNOWN'
    if veh and DoesEntityExist(veh) then
        make, model = getVehicleMakeAndModel(veh)
        plate = (GetVehicleNumberPlateText(veh) or 'UNKNOWN'):gsub('^%s*(.-)%s*$', '%1')
    end

    local clothingText, clothingData = describePedClothing(ped)
    local location = getStreetLocation(coords)

    local payload = {
        type         = alertType or 'VEHICLE_THEFT',
        make         = make,
        model        = model,
        plate        = plate,
        clothing     = clothingText,
        clothingData = clothingData,
        location     = location,
        coords       = { x = coords.x, y = coords.y, z = coords.z },
    }

    TriggerServerEvent('gem_vehicles:reportPoliceAlert', payload)
    TriggerEvent('gem_vehicles:clientPoliceAlert', payload)
end

-- =============================================================================
-- 3-TIER SECURITY STATE (DETERMINISTIC PER VEHICLE)
-- =============================================================================
local function getSecurityTier(veh)
    if not veh or not DoesEntityExist(veh) then return 0 end
    local mdl = GetEntityModel(veh)
    if Config.ExcludedModels[mdl] then return 0 end
    local override = Config.ModelTierOverrides[mdl]
    if override ~= nil then return override end
    local cls = GetVehicleClass(veh)
    return Config.ClassTiers[cls] or 0
end

local function deterministicHash(veh)
    local mdl = GetEntityModel(veh) & 0xFFFF
    local plate = GetVehicleNumberPlateText(veh) or ''
    local sum = mdl
    for i = 1, #plate do
        sum = (sum * 31 + string.byte(plate, i)) % 1000003
    end
    return sum
end

local function getVehState(veh)
    local st = vehStates[veh]
    if st then return st end

    local tier = getSecurityTier(veh)
    local hasAlarm = false
    local hasTracker = false

    if tier == 1 then
        local roll = (deterministicHash(veh) % 100) / 100.0
        hasAlarm = (roll < Config.Tier1AlarmChance)
    elseif tier == 2 then
        hasAlarm = true
    elseif tier == 3 then
        hasAlarm = true
        hasTracker = true
    end

    st = {
        tier             = tier,
        hasAlarm         = hasAlarm,
        hasTracker       = hasTracker,
        initializedLock  = false,
        unlockedByPlayer = false,
        stolen           = false,
        wasNpcDriven     = false,
        carjackAlerted   = false,
        revealedUntil    = 0,
        trackerRemoved   = false,
        trackerArmedAt   = 0,
        lastTrackerPing  = 0,
        lastBeepAt       = 0,
    }
    vehStates[veh] = st
    return st
end

-- =============================================================================
-- BREAK-IN ACTIONS: SMASH WINDOW ([E]) & SLIM JIM ([G])
-- =============================================================================
local function getDoorBoneWorldPos(veh, handleBone, doorBone, fallbackX)
    local hIdx = GetEntityBoneIndexByName(veh, handleBone)
    if hIdx ~= -1 then
        local pos = GetWorldPositionOfEntityBone(veh, hIdx)
        if pos and (pos.x ~= 0.0 or pos.y ~= 0.0 or pos.z ~= 0.0) then
            return pos
        end
    end
    local dIdx = GetEntityBoneIndexByName(veh, doorBone)
    if dIdx ~= -1 then
        local pos = GetWorldPositionOfEntityBone(veh, dIdx)
        if pos and (pos.x ~= 0.0 or pos.y ~= 0.0 or pos.z ~= 0.0) then
            local fwd, _, up = GetEntityMatrix(veh)
            return vector3(
                pos.x - fwd.x * 0.48 + up.x * 0.06,
                pos.y - fwd.y * 0.48 + up.y * 0.06,
                pos.z - fwd.z * 0.48 + up.z * 0.06
            )
        end
    end
    return GetOffsetFromEntityInWorldCoords(veh, fallbackX, 0.2, 0.2)
end

local function performSmashWindow(veh, isPassengerSide)
    if isBreakingIn or not DoesEntityExist(veh) then return end
    local startPed = PlayerPedId()
    if isPlayerIncapacitated(startPed) or IsPedInAnyVehicle(startPed, false) then return end
    if hasAnyPlayerInside(veh) or isBreakInBlockedByState(veh) then return end
    isBreakingIn = true

    CreateThread(function()
        local ped = PlayerPedId()
        local okRun, err = pcall(function()
            local st = getVehState(veh)
            local doorPos = isPassengerSide
                and getDoorBoneWorldPos(veh, 'handle_pside_f', 'door_pside_f', 0.95)
                or  getDoorBoneWorldPos(veh, 'handle_dside_f', 'door_dside_f', -0.95)

            TaskTurnPedToFaceCoord(ped, doorPos.x, doorPos.y, doorPos.z, 550)
            Wait(380)
            if isPlayerIncapacitated(ped) or not DoesEntityExist(veh) then return end

            -- Elbow / window smash animation
            local dict = 'veh@break_in@0h@p_m_one@'
            local anim = isPassengerSide and 'low_force_entry_ps' or 'low_force_entry_ds'
            if loadAnimDict(dict, 1500) then
                TaskPlayAnim(ped, dict, anim, 6.0, -4.0, 1250, 16, 0.0, false, false, false)
            elseif loadAnimDict('melee@unarmed@streamed_variations', 1200) then
                TaskPlayAnim(ped, 'melee@unarmed@streamed_variations', 'plyr_takedown_front_elbow', 6.0, -4.0, 900, 16, 0.0, false, false, false)
            end

            Wait(480)

            if DoesEntityExist(veh) and not isPlayerIncapacitated(ped) then
                -- Shatter the side window & unlock (locally + server-synced for crew & ewe-inventory trunk!)
                SmashVehicleWindow(veh, isPassengerSide and 1 or 0)
                SetVehicleDoorsLocked(veh, 1)
                SetVehicleDoorsLockedForAllPlayers(veh, false)
                if NetworkGetEntityIsNetworked(veh) then
                    local netId = VehToNet(veh)
                    if netId and netId ~= 0 then
                        TriggerServerEvent('gem_vehicles:unlockStreetVehicle', netId, 'smash')
                    end
                end
                st.unlockedByPlayer = true
                st.stolen = true
                st.revealedUntil = 0
                GemVehiclesDoors.AttachVehicle(veh)

                if st.hasAlarm then
                    SetVehicleAlarm(veh, true)
                    StartVehicleAlarm(veh)
                    triggerPoliceAlert(st.tier == 3 and 'TIER3_ALARM_BREAK_IN' or 'ALARM_BREAK_IN', veh)
                    showNotify('~r~Car alarm triggered!~s~ Police have been alerted.', 4500, 'error')
                else
                    if math.random() < Config.SmashNoAlarmPoliceChance then
                        triggerPoliceAlert('WINDOW_SMASH_BREAK_IN', veh)
                        showNotify('~y~Someone heard the glass shatter!~s~ Police may be on the way.', 4500, 'warning')
                    else
                        showNotify('~g~Door unlocked.~s~ No alarm on this vehicle.', 3200, 'success')
                    end
                end
            end

            Wait(450)
        end)
        if not okRun then
            print(('^3[gem_vehicles]^7 performSmashWindow error: %s'):format(tostring(err)))
        end
        if DoesEntityExist(ped) then ClearPedTasks(ped) end
        isBreakingIn = false
    end)
end

local function performSlimJim(veh, isPassengerSide)
    if isBreakingIn or not DoesEntityExist(veh) then return end
    if not hasSlimJim() then return end
    local startPed = PlayerPedId()
    if isPlayerIncapacitated(startPed) or IsPedInAnyVehicle(startPed, false) then return end
    if hasAnyPlayerInside(veh) or isBreakInBlockedByState(veh) then return end
    isBreakingIn = true

    CreateThread(function()
        local ped = PlayerPedId()
        local toolProp = nil
        local okRun, err = pcall(function()
            local st = getVehState(veh)
            local doorPos = isPassengerSide
                and getDoorBoneWorldPos(veh, 'handle_pside_f', 'door_pside_f', 0.95)
                or  getDoorBoneWorldPos(veh, 'handle_dside_f', 'door_dside_f', -0.95)

            TaskTurnPedToFaceCoord(ped, doorPos.x, doorPos.y, doorPos.z, 550)
            Wait(380)
            if isPlayerIncapacitated(ped) or not DoesEntityExist(veh) then return end

            -- Attach thin metal slim-jim tool in right hand
            local toolModel = `prop_tool_screwdvr02`
            if loadModel(toolModel) then
                toolProp = CreateObject(toolModel, 0.0, 0.0, 0.0, false, true, false)
                SetEntityCollision(toolProp, false, false)
                AttachEntityToEntity(toolProp, ped, GetPedBoneIndex(ped, 57005), 0.12, 0.03, -0.02, -80.0, 15.0, 0.0, true, true, false, true, 1, true)
                SetModelAsNoLongerNeeded(toolModel)
            end

            -- Upright door-shim / slim-jim working animation
            local dict = 'anim@amb@clubhouse@tutorial@bkr_tut_ig3@'
            local anim = 'machinic_loop_mechandplayer'
            if loadAnimDict(dict, 1500) then
                TaskPlayAnim(ped, dict, anim, 4.0, -4.0, -1, 1, 0.0, false, false, false)
            end

            local startMs = GetGameTimer()
            local durMs   = Config.SlimJimDurationMs
            local cancelled = false

            while (GetGameTimer() - startMs) < durMs do
                Wait(0)
                if not DoesEntityExist(veh) or isPlayerIncapacitated(ped) or IsControlJustPressed(0, 73) then
                    cancelled = true
                    break
                end
                if #(GetEntityCoords(ped) - GetEntityCoords(veh)) > 4.2 then
                    cancelled = true
                    break
                end
                -- Cancel if player tries to walk away
                if IsControlPressed(0, 32) or IsControlPressed(0, 33) or IsControlPressed(0, 34) or IsControlPressed(0, 35) then
                    cancelled = true
                    break
                end
                local pct = math.min(100.0, ((GetGameTimer() - startMs) / durMs) * 100.0)
                SendNUIMessage({ action = 'actionBar', show = true, label = 'Using Slim Jim...', progress = pct })
            end

            if not cancelled and DoesEntityExist(veh) and not isPlayerIncapacitated(ped) then
                -- Silent unlock! Window stays intact, NO alarm, NO police alert!
                SetVehicleDoorsLocked(veh, 1)
                SetVehicleDoorsLockedForAllPlayers(veh, false)
                if NetworkGetEntityIsNetworked(veh) then
                    local netId = VehToNet(veh)
                    if netId and netId ~= 0 then
                        TriggerServerEvent('gem_vehicles:unlockStreetVehicle', netId, 'slim_jim')
                    end
                end
                PlaySoundFrontend(-1, 'PIN_BUTTON', 'ATM_SOUNDS', true)
                st.unlockedByPlayer = true
                st.stolen = true
                st.revealedUntil = 0
                GemVehiclesDoors.AttachVehicle(veh)

                -- Automatically climb into the driver's seat after unlocking!
                TaskEnterVehicle(ped, veh, 5000, -1, 1.5, 1, 0)

                if st.hasTracker then
                    showNotify('~g~Door unlocked silently.~s~ ~y~Warning:~s~ This Tier 3 vehicle has a GPS tracker.', 5000, 'warning')
                else
                    showNotify('~g~Door unlocked silently with Slim Jim.~s~', 3200, 'success')
                end
            elseif cancelled then
                showNotify('~y~Cancelled Slim Jim.~s~', 2200, 'info')
            end
        end)
        if not okRun then
            print(('^3[gem_vehicles]^7 performSlimJim error: %s'):format(tostring(err)))
        end

        SendNUIMessage({ action = 'actionBar', show = false })
        if DoesEntityExist(ped) then ClearPedTasks(ped) end
        if toolProp and DoesEntityExist(toolProp) then
            DeleteEntity(toolProp)
        end
        isBreakingIn = false
    end)
end

-- =============================================================================
-- REGISTER LOCKED PARKED CAR BREAK-IN PROMPTS VIA gem_interaction EXPORTS
-- =============================================================================
local function registerLockedCarBreakInInteractions()
    if GetResourceState('gem_interaction') ~= 'started' then return end

    local function registerLockedDoorRule(boneName, handleBone, fallbackX, isPassengerSide)
        exports.gem_interaction:AddVehicleBone(boneName, {
            id           = 'gem_veh_breakin_' .. boneName,
            viewDist     = 4.2,
            interactDist = 1.9,
            priority     = 4,
            canAttach    = function(veh, _, boneIdx)
                if boneIdx == -1 then return false end
                return getSecurityTier(veh) >= 1
            end,
            getPos       = function(veh)
                return getDoorBoneWorldPos(veh, handleBone, boneName, fallbackX)
            end,
            canInteract  = function(ctx)
                if isBreakingIn then return false end
                local ped = PlayerPedId()
                if isPlayerIncapacitated(ped) then return false end
                local veh = ctx.entity
                if not veh or not DoesEntityExist(veh) or IsEntityDead(veh) then return false end
                if GemVehiclesDoors.IsVehicleAttached(veh) then return false end
                if isBreakInBlockedByState(veh) then return false end
                if GetEntitySpeed(veh) > 1.0 then return false end
                -- Must be unoccupied (no driver & no players in any seat) & locked
                if GetPedInVehicleSeat(veh, -1) ~= 0 or hasAnyPlayerInside(veh) then return false end
                if GetVehicleDoorLockStatus(veh) < 2 then return false end
                -- Player-owned vehicles use owner lock/access rules, not street break-in
                local owned = getOwnedRecord(veh)
                if owned then return false end
                local st = getVehState(veh)
                return st.tier >= 1 and not st.unlockedByPlayer
            end,
            -- Walk up -> shows crisp 'O' only; press F (Enter Vehicle) -> reveals break-in prompts!
            canFocus     = function(ctx)
                local st = getVehState(ctx.entity)
                return GetGameTimer() < (st.revealedUntil or 0)
            end,
            label        = 'Break In - Smash Window',
            warning      = function(ctx)
                return getVehState(ctx.entity).hasAlarm == true
            end,
            onSelect     = function(ctx)
                performSmashWindow(ctx.entity, isPassengerSide)
            end,
            secondary    = {
                key         = Config.SlimJimKey,
                keyCode     = Config.SlimJimKeyCode,
                label       = 'Use Slim Jim',
                warning     = false,
                canInteract = function()
                    return hasSlimJim()
                end,
                onSelect    = function(ctx)
                    performSlimJim(ctx.entity, isPassengerSide)
                end,
            },
        })
    end

    registerLockedDoorRule('door_dside_f', 'handle_dside_f', -0.95, false)
    registerLockedDoorRule('door_pside_f', 'handle_pside_f',  0.95, true)
end

CreateThread(function()
    Wait(250)
    registerLockedCarBreakInInteractions()
end)

AddEventHandler('onClientResourceStart', function(res)
    if res == 'gem_interaction' then
        Wait(250)
        registerLockedCarBreakInInteractions()
    end
end)

-- =============================================================================
-- PRESS [F] ON A LOCKED PARKED CAR TO REVEAL BREAK-IN / SLIM JIM PROMPTS!
-- Flow: walk up -> see 'O' -> press F (try handle) -> interact text shows!
-- ULTRA-LOW RESMON: sleeps 300ms whenever no locked street car is within 5.5m!
-- =============================================================================
CreateThread(function()
    while true do
        local ped = PlayerPedId()
        if isBreakingIn or IsPedInAnyVehicle(ped, false) or IsPauseMenuActive() or isPlayerIncapacitated(ped) then
            Wait(300)
        elseif not hasNearbyLockedCar and not hasAnyRevealed then
            Wait(300)
        else
            local pressedEnter = IsControlJustPressed(0, 23) -- F / Enter Vehicle
            local pPos = GetEntityCoords(ped)
            local now  = GetGameTimer()

            if pressedEnter then
                local bestVeh, bestDist = nil, 2.75
                local vehicles = GetGamePool('CVehicle')
                for i = 1, #vehicles do
                    local veh = vehicles[i]
                    if DoesEntityExist(veh) and not IsEntityDead(veh) and GetEntitySpeed(veh) < 1.0
                       and GetPedInVehicleSeat(veh, -1) == 0 and not hasAnyPlayerInside(veh)
                       and GetVehicleDoorLockStatus(veh) >= 2
                       and not GemVehiclesDoors.IsVehicleAttached(veh)
                       and not isBreakInBlockedByState(veh) then
                        local owned = getOwnedRecord(veh)
                        if not owned and getSecurityTier(veh) >= 1 then
                            local dL = #(pPos - getDoorBoneWorldPos(veh, 'handle_dside_f', 'door_dside_f', -0.95))
                            local dR = #(pPos - getDoorBoneWorldPos(veh, 'handle_pside_f', 'door_pside_f',  0.95))
                            local d  = math.min(dL, dR)
                            if d < bestDist then
                                bestDist = d
                                bestVeh = veh
                            end
                        end
                    end
                end

                if bestVeh then
                    local st = getVehState(bestVeh)
                    st.revealedUntil = now + 12000
                    hasAnyRevealed = true
                    if (now - lastSlimJimPollAt) > 3000 then
                        lastSlimJimPollAt = now
                        TriggerServerEvent('gem_vehicles:requestSlimJimStatus')
                    end
                    PlaySoundFrontend(-1, 'CLICK_BACK', 'WEB_NAVIGATION_SOUNDS_PHONE', true)
                end
            end

            -- Auto-hide revealed prompt if player walks away from that car
            local stillRevealed = false
            for veh, st in pairs(vehStates) do
                if st.revealedUntil and st.revealedUntil > now then
                    if not DoesEntityExist(veh) or #(pPos - GetEntityCoords(veh)) > 4.2 then
                        st.revealedUntil = 0
                    else
                        stillRevealed = true
                    end
                end
            end
            hasAnyRevealed = stillRevealed

            Wait(0)
        end
    end
end)

-- =============================================================================
-- TRAFFIC & PARKED CAR LOCK MANAGER (DRIVING = UNLOCKED, PARKED = LOCKED)
-- =============================================================================
CreateThread(function()
    while true do
        local ped = PlayerPedId()
        local pPos = GetEntityCoords(ped)
        local inInterior = (GetInteriorFromEntity(ped) ~= 0)
        local vehicles = GetGamePool('CVehicle')
        local seenOwnedPlates = {}
        local foundLockedNear = false
        local anyOwned = false

        for i = 1, #vehicles do
            local veh = vehicles[i]
            if DoesEntityExist(veh) and not IsEntityDead(veh) then
                -- Keep owned vehicle map blips & anti-despawn active at ANY distance across the map!
                local owned, plate = getOwnedRecord(veh)
                if owned then
                    anyOwned = true
                    local isOwner, isFriend = isPlayerOwnerOrFriend(owned)
                    if isOwner then
                        seenOwnedPlates[plate] = true
                        ensureOwnedBlipAndPersistence(veh, owned, plate, ped)
                    end
                    if isOwner or isFriend then
                        GemVehiclesDoors.AttachVehicle(veh)
                    end
                    -- Enforce synced lock state cleanly
                    local wantLock = owned.locked and 2 or 1
                    if not isOwner and not owned.locked then
                        if owned.accessMode == 'owner' then
                            wantLock = 2
                        elseif owned.accessMode == 'friends' and not isFriend then
                            wantLock = 2
                        end
                    end
                    if GetVehicleDoorLockStatus(veh) ~= wantLock then
                        SetVehicleDoorsLocked(veh, wantLock)
                    end
                elseif not inInterior then
                    local vPos = GetEntityCoords(veh)
                    local dist = #(pPos - vPos)
                    if dist <= 48.0 then
                        local tier = getSecurityTier(veh)
                        if tier >= 1 then
                            local st = getVehState(veh)
                            -- Sync crew break-in unlock state from server state bag
                            if NetworkGetEntityIsNetworked(veh) then
                                local es = Entity(veh).state
                                if es and es.gemUnlocked == true and not st.unlockedByPlayer then
                                    st.unlockedByPlayer = true
                                    GemVehiclesDoors.AttachVehicle(veh)
                                end
                                if es and es.gemTrackerRemoved == true then
                                    st.trackerRemoved = true
                                end
                            end

                            local driver = GetPedInVehicleSeat(veh, -1)
                            if driver ~= 0 and driver ~= ped and not IsPedAPlayer(driver) then
                                -- Actively driven by an NPC -> keep UNLOCKED so players can carjack!
                                st.wasNpcDriven = true
                                if GetVehicleDoorLockStatus(veh) >= 2 then
                                    SetVehicleDoorsLocked(veh, 1)
                                end
                            elseif driver == 0 and not hasAnyPlayerInside(veh)
                                   and not st.unlockedByPlayer and not st.wasNpcDriven
                                   and not IsEntityAMissionEntity(veh)
                                   and not GemVehiclesDoors.IsVehicleAttached(veh)
                                   and not isBreakInBlockedByState(veh) then
                                -- Unoccupied ambient parked car -> lock it (never locks mission or player-occupied vehicles!)
                                if not st.initializedLock and GetEntitySpeed(veh) < 0.8 then
                                    SetVehicleDoorsLocked(veh, 2)
                                    SetVehicleNeedsToBeHotwired(veh, false)
                                    st.initializedLock = true
                                end
                                if dist <= 5.5 and GetVehicleDoorLockStatus(veh) >= 2 then
                                    foundLockedNear = true
                                end
                            end
                        end
                    end
                end
            end
        end

        hasNearbyLockedCar = foundLockedNear
        if foundLockedNear then
            local now = GetGameTimer()
            if (now - lastSlimJimPollAt) >= 2200 then
                lastSlimJimPollAt = now
                TriggerServerEvent('gem_vehicles:requestSlimJimStatus')
            end
        end

        -- Clean up blips for owned vehicles that were deleted, released, or destroyed
        for plate, entry in pairs(ownedBlips) do
            if not seenOwnedPlates[plate] or not DoesEntityExist(entry.veh) or IsEntityDead(entry.veh) then
                removeOwnedBlip(plate)
            end
        end

        -- Prune deleted vehicles from state cache
        for v in pairs(vehStates) do
            if not DoesEntityExist(v) then
                vehStates[v] = nil
            end
        end

        Wait((inInterior and not anyOwned) and 1200 or 500)
    end
end)

-- =============================================================================
-- NPC CARJACKING MONITOR -> POLICE ALERT EXPORT
-- =============================================================================
CreateThread(function()
    while true do
        local ped = PlayerPedId()
        local curVeh = GetVehiclePedIsIn(ped, false)
        local inInterior = (GetInteriorFromEntity(ped) ~= 0)

        -- Detect player actively yanking an NPC out of a vehicle
        if curVeh == 0 and not inInterior then
            local targetVeh = GetVehiclePedIsTryingToEnter(ped)
            if targetVeh ~= 0 and DoesEntityExist(targetVeh) then
                local driver = GetPedInVehicleSeat(targetVeh, -1)
                if driver ~= 0 and driver ~= ped and not IsPedAPlayer(driver) then
                    local st = getVehState(targetVeh)
                    st.wasNpcDriven = true
                    if IsPedJacking(ped) and not st.carjackAlerted then
                        st.carjackAlerted = true
                        st.stolen = true
                        st.unlockedByPlayer = true
                        GemVehiclesDoors.AttachVehicle(targetVeh)

                        if math.random() < Config.CarjackPoliceChance then
                            triggerPoliceAlert('CARJACKING', targetVeh)
                            showNotify('~r~Witness spotted the carjacking!~s~ Police have been alerted.', 4500, 'error')
                        end
                    end
                end
            end
            Wait(180)
        else
            -- Backup check: if player just took the driver seat of an NPC-driven vehicle
            if curVeh ~= 0 and GetPedInVehicleSeat(curVeh, -1) == ped then
                local st = vehStates[curVeh]
                if st and st.wasNpcDriven and not st.carjackAlerted then
                    st.carjackAlerted = true
                    st.stolen = true
                    st.unlockedByPlayer = true
                    if math.random() < Config.CarjackPoliceChance then
                        triggerPoliceAlert('CARJACKING', curVeh)
                        showNotify('~r~Witness spotted the carjacking!~s~ Police have been alerted.', 4500, 'error')
                    end
                end
            end
            Wait(450)
        end
    end
end)

-- =============================================================================
-- BONNET OPEN -> GTA 6 VEHICLE STATS INSPECTION CARD
-- =============================================================================
local function setStatsCardVisible(show, veh)
    if show and veh and DoesEntityExist(veh) then
        if activeInspectVeh ~= veh or not statsVisible then
            local data = GetVehicleStatsData(veh)
            if data then
                activeInspectVeh = veh
                statsVisible = true
                SendNUIMessage({
                    action        = 'stats',
                    show          = true,
                    make          = data.make,
                    model         = data.model,
                    speed         = data.speed,
                    acceleration  = data.acceleration,
                    asphalt       = data.asphalt,
                    offroad       = data.offroad,
                    strength      = data.strength,
                    offroadRating = data.offroadRating,
                    roadRating    = data.roadRating,
                })
            end
        end
    elseif statsVisible then
        statsVisible = false
        activeInspectVeh = nil
        SendNUIMessage({ action = 'stats', show = false })
    end
end

local hoodOpenedAt = 0

-- React ONLY when THIS local player opens/closes the hood via gem_vehicles!
AddEventHandler('gem_vehicles:doorToggled', function(veh, doorIdx, isNowOpen)
    if doorIdx ~= 4 then return end
    if isNowOpen then
        hoodOpenedAt = GetGameTimer()
        setStatsCardVisible(true, veh)
    elseif activeInspectVeh == veh then
        setStatsCardVisible(false, nil)
    end
end)

-- Keep the active hood stats card open ONLY for the vehicle THIS player opened;
-- auto-hide if closed, walked away, entered a vehicle, or paused!
CreateThread(function()
    while true do
        if not statsVisible or not activeInspectVeh then
            Wait(250)
            goto continue_hood
        end

        local ped = PlayerPedId()
        local veh = activeInspectVeh
        local swingGraceDone = (GetGameTimer() - hoodOpenedAt) > 1200
        if IsPedInAnyVehicle(ped, false) or IsPauseMenuActive() or IsEntityDead(ped)
           or not DoesEntityExist(veh)
           or (swingGraceDone and GetVehicleDoorAngleRatio(veh, 4) <= 0.15) then
            setStatsCardVisible(false, nil)
            Wait(250)
            goto continue_hood
        end

        local bIdx = GetEntityBoneIndexByName(veh, 'bonnet')
        local hoodPos = (bIdx ~= -1)
            and GetWorldPositionOfEntityBone(veh, bIdx)
            or  GetOffsetFromEntityInWorldCoords(veh, 0.0, 2.0, 0.3)

        if #(GetEntityCoords(ped) - hoodPos) > Config.HoodInspectDist then
            setStatsCardVisible(false, nil)
        end

        Wait(200)

        ::continue_hood::
    end
end)

-- =============================================================================
-- OWNED VEHICLE ACCESS ENFORCEMENT (PASSENGERS ONLY / OWNER / FRIENDS)
-- =============================================================================
CreateThread(function()
    while true do
        local ped = PlayerPedId()
        local veh = GetVehiclePedIsIn(ped, false)
        if veh == 0 or not DoesEntityExist(veh) then
            Wait(500)
        else
            local owned = getOwnedRecord(veh)
            if owned then
                local isOwner, isFriend = isPlayerOwnerOrFriend(owned)
                if not isOwner then
                    local inDriverSeat = (GetPedInVehicleSeat(veh, -1) == ped)
                    local denied = false
                    if owned.locked then
                        denied = true
                    elseif owned.accessMode == 'owner' then
                        denied = true
                    elseif owned.accessMode == 'friends' and not isFriend then
                        denied = true
                    elseif owned.accessMode == 'passengers' and inDriverSeat then
                        denied = true
                    end
                    if denied then
                        TaskLeaveVehicle(ped, veh, 16)
                        showNotify('~r~Access denied:~s~ Vehicle access is restricted by its owner.', 3500, 'error')
                    end
                end
            end
            Wait(220)
        end
    end
end)

-- =============================================================================
-- TIER 3 SUPERCAR 150 KPH GPS TRACKER (SOUND ONLY — NO NUI!) & PAY & SPRAY
-- =============================================================================
local function clearPaySprayBlip()
    if paySprayBlip and DoesBlipExist(paySprayBlip) then
        RemoveBlip(paySprayBlip)
        paySprayBlip = nil
    end
end

local function getNearestPayAndSpray(coords)
    local best, bestD = nil, 999999.0
    for i = 1, #Config.PayAndSprayLocations do
        local shop = Config.PayAndSprayLocations[i]
        local d = #(coords - shop.coords)
        if d < bestD then
            bestD = d
            best = shop
        end
    end
    return best, bestD
end

local function ensureNearestPaySprayBlip(coords)
    local shop = getNearestPayAndSpray(coords)
    if not shop then return end
    if not paySprayBlip or not DoesBlipExist(paySprayBlip) then
        paySprayBlip = AddBlipForCoord(shop.coords.x, shop.coords.y, shop.coords.z)
        SetBlipSprite(paySprayBlip, 72) -- Pay & Spray / LS Customs spray can icon
        SetBlipColour(paySprayBlip, 5)
        SetBlipScale(paySprayBlip, 0.9)
        SetBlipRoute(paySprayBlip, true)
        SetBlipRouteColour(paySprayBlip, 5)
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentSubstringPlayerName('Pay & Spray (Remove GPS Tracker)')
        EndTextCommandSetBlipName(paySprayBlip)
    end
end

CreateThread(function()
    while true do
        local ped = PlayerPedId()
        local veh = GetVehiclePedIsIn(ped, false)

        if veh == 0 or GetPedInVehicleSeat(veh, -1) ~= ped or IsPauseMenuActive() then
            clearPaySprayBlip()
            Wait(350)
            goto continue_tracker
        end

        local st = getVehState(veh)
        local stateCleaned = NetworkGetEntityIsNetworked(veh) and Entity(veh).state and (Entity(veh).state.gemTrackerRemoved == true)
        if stateCleaned then st.trackerRemoved = true end
        if not (st.hasTracker and st.stolen and not st.trackerRemoved) or getOwnedRecord(veh) ~= nil then
            clearPaySprayBlip()
            Wait(450)
            goto continue_tracker
        end

        local now = GetGameTimer()
        local vPos = GetEntityCoords(veh)
        local speedKph = GetEntitySpeed(veh) * 3.6
        ensureNearestPaySprayBlip(vPos)

        -- Arm grace window on first time driving the stolen Tier 3 car (subtle arm beep only)
        if st.trackerArmedAt == 0 then
            st.trackerArmedAt = now + (Config.TrackerGraceSeconds * 1000)
            PlaySoundFrontend(-1, 'Beep_Green', 'DLC_HEIST_HACKING_SNAKE_SOUNDS', true)
        end

        -- Reaching 150 kph immediately arms the live speed floor
        if speedKph >= Config.TrackerMinSpeedKph and now < st.trackerArmedAt then
            st.trackerArmedAt = now
        end

        -- Check if player drove into any Pay & Spray bay to strip the tracker
        local nearestShop, shopDist = getNearestPayAndSpray(vPos)
        if nearestShop and shopDist < nearestShop.radius and not removingTracker then
            removingTracker = true
            CreateThread(function()
                local okRun, err = pcall(function()
                    BringVehicleToHalt(veh, 6.0, 2, false)
                    local startMs = GetGameTimer()
                    local durMs = Config.TrackerRemoveMs
                    while (GetGameTimer() - startMs) < durMs do
                        Wait(0)
                        local me = PlayerPedId()
                        if not DoesEntityExist(veh) or isPlayerIncapacitated(me) or GetVehiclePedIsIn(me, false) ~= veh then
                            return
                        end
                        local pct = math.min(100.0, ((GetGameTimer() - startMs) / durMs) * 100.0)
                        SendNUIMessage({ action = 'actionBar', show = true, label = 'Disabling GPS Tracker...', progress = pct })
                    end
                    st.trackerRemoved = true
                    SetVehicleAlarm(veh, false)
                    if NetworkGetEntityIsNetworked(veh) then
                        local netId = VehToNet(veh)
                        if netId and netId ~= 0 then
                            TriggerServerEvent('gem_vehicles:markTrackerRemoved', netId)
                        end
                    end
                    clearPaySprayBlip()
                    PlaySoundFrontend(-1, 'WEAPON_PURCHASE', 'HUD_AMMO_SHOP_SOUNDSET', true)
                    showNotify('~g~GPS Tracker Removed!~s~ Vehicle is now clean.', 5000, 'success')
                end)
                if not okRun then
                    print(('^3[gem_vehicles]^7 tracker removal error: %s'):format(tostring(err)))
                end
                SendNUIMessage({ action = 'actionBar', show = false })
                removingTracker = false
            end)
        end

        -- Sound-only tracker alert when below 150 kph (no NUI!)
        if not removingTracker then
            local inGrace = (now < st.trackerArmedAt)
            local alerting = (not inGrace) and (speedKph < Config.TrackerMinSpeedKph)
            if alerting then
                if (now - (st.lastBeepAt or 0)) >= 1100 then
                    st.lastBeepAt = now
                    PlaySoundFrontend(-1, 'Beep_Red', 'DLC_HEIST_HACKING_SNAKE_SOUNDS', true)
                end
                if (now - st.lastTrackerPing) >= Config.TrackerPingIntervalMs then
                    st.lastTrackerPing = now
                    triggerPoliceAlert('TIER3_GPS_TRACKER', veh)
                end
            end
        end

        Wait(120)

        ::continue_tracker::
    end
end)

-- =============================================================================
-- OWNERSHIP SYNC, LOCK/UNLOCK FX & DEVTOOLS / SCRIPT EXPORTS
-- =============================================================================
local function findTargetVehicleForControls(plateOverride)
    local ped = PlayerPedId()
    local pPos = GetEntityCoords(ped)

    if plateOverride and plateOverride ~= '' then
        local want = normalizePlate(plateOverride)
        for _, v in ipairs(GetGamePool('CVehicle')) do
            if DoesEntityExist(v) and normalizePlate(GetVehicleNumberPlateText(v)) == want then
                return v
            end
        end
    end

    local inVeh = GetVehiclePedIsIn(ped, false)
    if inVeh ~= 0 and DoesEntityExist(inVeh) then
        return inVeh
    end

    -- Prefer closest player-owned vehicle within 18m, else closest attached/any vehicle within 10m
    local bestOwned, bestOwnedD = nil, 18.0
    local bestAny, bestAnyD = nil, 10.0
    for _, v in ipairs(GetGamePool('CVehicle')) do
        if DoesEntityExist(v) and not IsEntityDead(v) then
            local d = #(pPos - GetEntityCoords(v))
            local rec = getOwnedRecord(v)
            local isOwner, isFriend = isPlayerOwnerOrFriend(rec)
            if (isOwner or isFriend) and d < bestOwnedD then
                bestOwned, bestOwnedD = v, d
            end
            if d < bestAnyD then
                bestAny, bestAnyD = v, d
            end
        end
    end
    return bestOwned or bestAny
end

local function playLockChirpAndLights(veh, locked)
    if not veh or not DoesEntityExist(veh) then return end
    SetVehicleDoorsLocked(veh, locked and 2 or 1)
    PlaySoundFromEntity(-1, locked and 'Remote_Control_Fob' or 'Remote_Control_Close', veh, 'PI_Menu_Sounds', false, 0)
    PlaySoundFrontend(-1, 'PIN_BUTTON', 'ATM_SOUNDS', true)
    CreateThread(function()
        local flashes = locked and 1 or 2
        for _ = 1, flashes do
            if not DoesEntityExist(veh) then return end
            SetVehicleLights(veh, 2)
            Wait(140)
            if not DoesEntityExist(veh) then return end
            SetVehicleLights(veh, 0)
            Wait(130)
        end
    end)
end

RegisterNetEvent('gem_vehicles:initPlayerOwnership', function(data)
    if type(data) ~= 'table' then return end
    myIdentifier   = data.identifier
    ownedByPlate   = data.owned or {}
    onlinePlayers  = data.players or {}
    storageBackend = data.storage or 'sql'
    TriggerEvent('gem_vehicles:ownershipUpdated')
end)

RegisterNetEvent('gem_vehicles:syncAllOwned', function(allOwned)
    ownedByPlate = allOwned or {}
    TriggerEvent('gem_vehicles:ownershipUpdated')
end)

RegisterNetEvent('gem_vehicles:syncOwnedEntry', function(plate, rec)
    if not plate then return end
    ownedByPlate[normalizePlate(plate)] = rec
    TriggerEvent('gem_vehicles:ownershipUpdated')
end)

RegisterNetEvent('gem_vehicles:onlinePlayers', function(list)
    onlinePlayers = list or {}
    TriggerEvent('gem_vehicles:ownershipUpdated')
end)

RegisterNetEvent('gem_vehicles:ownershipActionResult', function(ok, msg)
    if msg and msg ~= '' then
        showNotify((ok and '~g~' or '~r~') .. tostring(msg) .. '~s~', 3200)
    end
    TriggerEvent('gem_vehicles:ownershipUpdated')
end)

RegisterNetEvent('gem_vehicles:applyLockFx', function(plate, locked, netId)
    local veh = nil
    if netId and netId ~= 0 and NetworkDoesNetworkIdExist(netId) then
        veh = NetworkGetEntityFromNetworkId(netId)
    end
    if not veh or not DoesEntityExist(veh) then
        for _, v in ipairs(GetGamePool('CVehicle')) do
            if DoesEntityExist(v) and normalizePlate(GetVehicleNumberPlateText(v)) == plate then
                veh = v
                break
            end
        end
    end
    if veh and DoesEntityExist(veh) then
        playLockChirpAndLights(veh, locked)
    end
end)

CreateThread(function()
    Wait(500)
    TriggerServerEvent('gem_vehicles:requestOwnershipSync')
    TriggerServerEvent('gem_vehicles:requestSlimJimStatus')
end)

-- Resync ownership, blips & Slim Jim status cleanly whenever a player switches characters in ewe-characters
AddEventHandler('ewe:player:ready', function()
    clearAllOwnedBlips()
    clearPaySprayBlip()
    setStatsCardVisible(false, nil)
    TriggerServerEvent('gem_vehicles:requestOwnershipSync')
    TriggerServerEvent('gem_vehicles:requestSlimJimStatus')
end)

-- =============================================================================
-- PUBLIC CLIENT EXPORTS (FOR DEVTOOLS, INVENTORY, POLICE, & MISSION SCRIPTS)
-- =============================================================================
exports('SetSlimJimChecker', function(fn)
    customSlimJimChecker = fn
end)

exports('TriggerPoliceAlert', function(alertType, veh)
    triggerPoliceAlert(alertType, veh)
end)

exports('GetVehicleSecurityTier', function(veh)
    local st = getVehState(veh)
    return st.tier, st.hasAlarm, st.hasTracker
end)

exports('IsVehicleTracked', function(veh)
    local st = vehStates[veh]
    return st ~= nil and st.hasTracker and st.stolen and not st.trackerRemoved
end)

exports('RemoveTracker', function(veh)
    local st = vehStates[veh]
    if st then
        st.trackerRemoved = true
    end
end)

exports('RefreshOnlinePlayers', function()
    TriggerServerEvent('gem_vehicles:requestOnlinePlayers')
end)

exports('GetVehicleControlSnapshot', function()
    local veh = findTargetVehicleForControls(nil)
    local current = nil
    if veh and DoesEntityExist(veh) then
        local make, model = getVehicleMakeAndModel(veh)
        local rec, plate = getOwnedRecord(veh)
        local isOwner, isFriend = isPlayerOwnerOrFriend(rec)
        current = {
            plate      = plate,
            make       = make,
            model      = model,
            modelHash  = GetEntityModel(veh),
            locked     = rec and rec.locked or (GetVehicleDoorLockStatus(veh) >= 2),
            isOwned    = rec ~= nil,
            isOwner    = isOwner,
            isFriend   = isFriend,
            ownerName  = rec and rec.ownerName or nil,
            accessMode = rec and rec.accessMode or 'owner',
            sharedWith = rec and rec.sharedWith or {},
        }
    end

    local ownedList = {}
    for _, rec in pairs(ownedByPlate) do
        if myIdentifier and rec.ownerIdentifier == myIdentifier then
            ownedList[#ownedList + 1] = {
                plate      = rec.plate,
                model      = rec.model,
                accessMode = rec.accessMode,
                locked     = rec.locked,
                sharedWith = rec.sharedWith or {},
            }
        end
    end
    table.sort(ownedList, function(a, b) return a.plate < b.plate end)

    return {
        storage      = storageBackend,
        myIdentifier = myIdentifier,
        players      = onlinePlayers,
        current      = current,
        ownedList    = ownedList,
        owned        = ownedList, -- Alias for depot_devtools debug_overlay compatibility
    }
end)

exports('ClaimNearestVehicle', function()
    if isPlayerIncapacitated(PlayerPedId()) then return false end
    local veh = findTargetVehicleForControls(nil)
    if not veh or not DoesEntityExist(veh) then
        showNotify('~y~Get in or stand next to a vehicle first.~s~', 2500, 'warning')
        return false
    end
    local plate = normalizePlate(GetVehicleNumberPlateText(veh))
    local make, model = getVehicleMakeAndModel(veh)
    local mdlHash = GetEntityModel(veh)
    SetEntityAsMissionEntity(veh, true, true)
    SetVehicleHasBeenOwnedByPlayer(veh, true)
    GemVehiclesDoors.AttachVehicle(veh)
    -- Clear stolen/tracker state so claiming a supercar never alerts cops on yourself
    local st = getVehState(veh)
    st.stolen = false
    st.trackerRemoved = true
    st.unlockedByPlayer = true
    clearPaySprayBlip()
    TriggerServerEvent('gem_vehicles:claimVehicle', plate, (make .. ' ' .. model), mdlHash)
    return true
end)

exports('ReleaseOwnedVehicle', function(plate)
    if not plate or plate == '' then return false end
    local norm = normalizePlate(plate)
    local entry = ownedBlips[norm]
    if entry and entry.veh and DoesEntityExist(entry.veh) then
        SetEntityAsNoLongerNeeded(entry.veh)
    end
    removeOwnedBlip(norm)
    TriggerServerEvent('gem_vehicles:releaseVehicle', norm)
    return true
end)

exports('ToggleVehicleLock', function(plateOverride)
    if isPlayerIncapacitated(PlayerPedId()) then return false end
    local veh = findTargetVehicleForControls(plateOverride)
    if not veh or not DoesEntityExist(veh) then
        showNotify('~y~No vehicle found nearby.~s~', 2500, 'warning')
        return false
    end
    local rec, plate = getOwnedRecord(veh)
    if rec then
        local isOwner, isFriend = isPlayerOwnerOrFriend(rec)
        if not isOwner and not isFriend then
            showNotify('~r~You do not have keys for this vehicle.~s~', 3000, 'error')
            return false
        end
        local nextLocked = not rec.locked
        local netId = NetworkGetEntityIsNetworked(veh) and NetworkGetNetworkIdFromEntity(veh) or 0
        TriggerServerEvent('gem_vehicles:setLockState', plate, nextLocked, netId)
        showNotify(nextLocked and '~r~Vehicle Locked.~s~' or '~g~Vehicle Unlocked.~s~', 2200, nextLocked and 'warning' or 'success')
        return true
    else
        -- Unowned / attached vehicle local lock toggle
        local nextLocked = (GetVehicleDoorLockStatus(veh) < 2)
        playLockChirpAndLights(veh, nextLocked)
        showNotify(nextLocked and '~r~Vehicle Locked.~s~' or '~g~Vehicle Unlocked.~s~', 2200, nextLocked and 'warning' or 'success')
        return true
    end
end)

exports('SetOwnedVehicleAccess', function(plate, mode)
    if not plate or plate == '' then return false end
    TriggerServerEvent('gem_vehicles:setAccessMode', normalizePlate(plate), mode)
    return true
end)

exports('ToggleOwnedVehicleFriend', function(plate, targetId, targetName)
    if not plate or plate == '' or not targetId then return false end
    TriggerServerEvent('gem_vehicles:toggleAllowedPlayer', normalizePlate(plate), targetId, targetName)
    return true
end)

-- =============================================================================
-- ALWAYS-ON VEHICLE DEBUG UI (WHEN INTERACTING WITH A VEHICLE — /vehdebug / F9)
-- =============================================================================
local VEH_CLASS_NAMES = {
    [0] = 'Compacts', [1] = 'Sedans', [2] = 'SUVs', [3] = 'Coupes', [4] = 'Muscle',
    [5] = 'Sports Classics', [6] = 'Sports', [7] = 'Super', [8] = 'Motorcycles',
    [9] = 'Off-Road', [10] = 'Industrial', [11] = 'Utility', [12] = 'Vans',
    [13] = 'Cycles', [14] = 'Boats', [15] = 'Helicopters', [16] = 'Planes',
    [17] = 'Service', [18] = 'Emergency', [19] = 'Military', [20] = 'Commercial',
    [21] = 'Trains', [22] = 'Open Wheel',
}

local DOOR_SHORT_NAMES = {
    [0] = 'FL', [1] = 'FR', [2] = 'RL', [3] = 'RR', [4] = 'Hood', [5] = 'Trunk',
}

local function hideVehDebugUi()
    if debugUiVisible then
        debugUiVisible = false
        lastDebugSig = nil
        SendNUIMessage({ action = 'vehDebug', show = false })
    end
end

local function toggleVehDebugUi()
    debugUiEnabled = not debugUiEnabled
    SetResourceKvpInt('gem_veh_debug_hide', debugUiEnabled and 0 or 1)
    if not debugUiEnabled then
        hideVehDebugUi()
        showNotify('Vehicle Debug UI hidden. Use /' .. (Config.DebugUiCommand or 'vehdebug') .. ' or [' .. (Config.DebugUiKey or 'F9') .. '] to show.', 2600, 'info')
    else
        lastDebugSig = nil
        showNotify('Vehicle Debug UI enabled.', 2000, 'success')
    end
end

do
    local cmd = Config.DebugUiCommand or 'vehdebug'
    RegisterCommand(cmd, toggleVehDebugUi, false)
    RegisterKeyMapping(cmd, 'Toggle Vehicle Debug UI', 'keyboard', Config.DebugUiKey or 'F9')
end

local function resolveInteractingVehicle(ped)
    -- 1. Seated inside a vehicle
    local veh = GetVehiclePedIsIn(ped, false)
    if veh ~= 0 and DoesEntityExist(veh) then return veh end

    -- 2. Entering or jacking a vehicle
    veh = GetVehiclePedIsTryingToEnter(ped)
    if veh ~= 0 and DoesEntityExist(veh) then return veh end

    -- 3. Actively inspecting bonnet stats card
    if statsVisible and activeInspectVeh and DoesEntityExist(activeInspectVeh) then
        return activeInspectVeh
    end

    -- 4. Currently focused by gem_interaction on a vehicle entity
    if GetResourceState('gem_interaction') == 'started' then
        local okF, foc = pcall(function() return exports.gem_interaction:GetFocused() end)
        if okF and type(foc) == 'table' and foc.entity and foc.entity ~= 0
           and DoesEntityExist(foc.entity) and IsEntityAVehicle(foc.entity) then
            return foc.entity
        end
    end

    -- 5. Nearest vehicle within Config.DebugUiMaxDist on foot
    local pPos = GetEntityCoords(ped)
    local bestVeh, bestDist = 0, (Config.DebugUiMaxDist or 4.8)
    local vehicles = GetGamePool('CVehicle')
    for i = 1, #vehicles do
        local v = vehicles[i]
        if DoesEntityExist(v) and not IsEntityDead(v) then
            local d = #(pPos - GetEntityCoords(v))
            if d < bestDist then
                bestDist = d
                bestVeh = v
            end
        end
    end
    return bestVeh
end

CreateThread(function()
    while true do
        if not debugUiEnabled or IsPauseMenuActive() then
            hideVehDebugUi()
            Wait(1000)
            goto continue_vehdbg
        end

        local ped = PlayerPedId()
        if not ped or ped == 0 or not DoesEntityExist(ped) then
            hideVehDebugUi()
            Wait(450)
            goto continue_vehdbg
        end

        local veh = resolveInteractingVehicle(ped)
        if not veh or veh == 0 or not DoesEntityExist(veh) then
            hideVehDebugUi()
            Wait(350)
            goto continue_vehdbg
        end

        local now = GetGameTimer()
        if (now - lastSlimJimPollAt) >= 2500 then
            lastSlimJimPollAt = now
            TriggerServerEvent('gem_vehicles:requestSlimJimStatus')
        end

        local make, model = getVehicleMakeAndModel(veh)
        local mdlHash     = GetEntityModel(veh)
        local spawnName   = tostring(GetDisplayNameFromVehicleModel(mdlHash) or '?'):lower()
        local clsName     = VEH_CLASS_NAMES[GetVehicleClass(veh)] or ('Class ' .. tostring(GetVehicleClass(veh)))
        local rec, plate  = getOwnedRecord(veh)
        local isOwner, isFriend = isPlayerOwnerOrFriend(rec)
        local st          = getVehState(veh)
        local attached    = GemVehiclesDoors.IsVehicleAttached(veh)
        local lockStatus  = GetVehicleDoorLockStatus(veh)
        local isLocked    = lockStatus >= 2

        -- Owner label
        local ownerTxt, ownerTone = 'Unowned (Street)', nil
        if rec then
            if isOwner then
                ownerTxt, ownerTone = (rec.ownerName or 'You') .. ' (You)', 'ok'
            elseif isFriend then
                ownerTxt, ownerTone = (rec.ownerName or 'Friend') .. ' (Shared)', 'info'
            else
                ownerTxt, ownerTone = (rec.ownerName or 'Player'), 'warn'
            end
        end

        -- Access & Lock label
        local accessTxt = rec and tostring(rec.accessMode or 'owner') or (attached and 'attached' or 'street')
        local lockTxt   = (isLocked and 'LOCKED' or 'UNLOCKED') .. ' · ' .. accessTxt
        local lockTone  = isLocked and 'warn' or 'ok'

        -- Tier label
        local tierLabels = {
            [0] = 'Tier 0 (Exempt)',
            [1] = 'Tier 1 (Everyday)',
            [2] = 'Tier 2 (Alarm)',
            [3] = 'Tier 3 (Super + GPS)',
        }
        local tierTxt  = tierLabels[st.tier or 0] or ('Tier ' .. tostring(st.tier))
        local tierTone = (st.tier == 3) and 'err' or ((st.tier == 2) and 'warn' or nil)

        -- Alarm label
        local alarmTxt, alarmTone = 'No', nil
        if IsVehicleAlarmActivated(veh) then
            alarmTxt, alarmTone = 'SOUNDING!', 'err'
        elseif st.hasAlarm then
            alarmTxt, alarmTone = 'Yes (Armed)', 'warn'
        end

        -- Tracker label (Yes / No + live status)
        local stateCleaned = NetworkGetEntityIsNetworked(veh) and Entity(veh).state and (Entity(veh).state.gemTrackerRemoved == true)
        if stateCleaned then st.trackerRemoved = true end
        local speedKph = math.floor(GetEntitySpeed(veh) * 3.6 + 0.5)
        local trackerTxt, trackerTone = 'No', 'ok'
        if st.hasTracker then
            if st.trackerRemoved or rec ~= nil then
                trackerTxt, trackerTone = 'No (Disabled)', 'ok'
            elseif st.stolen then
                local inGrace = (st.trackerArmedAt or 0) > now
                if inGrace then
                    local rem = math.max(1, math.ceil((st.trackerArmedAt - now) / 1000))
                    trackerTxt, trackerTone = ('Yes (Arming %ds)'):format(rem), 'warn'
                elseif speedKph < (Config.TrackerMinSpeedKph or 150.0) then
                    trackerTxt, trackerTone = 'Yes (ALERT <150 kph!)', 'err'
                else
                    trackerTxt, trackerTone = 'Yes (Active · Safe)', 'warn'
                end
            else
                trackerTxt, trackerTone = 'Yes (150 kph GPS)', 'warn'
            end
        end

        -- Slim Jim carried status
        local slimOk = hasSlimJim()
        local slimTxt  = slimOk and 'Yes (On Ped)' or 'No (Not Carried)'
        local slimTone = slimOk and 'ok' or nil

        -- Health & Fuel
        local engPct  = math.max(0, math.min(100, math.floor((GetVehicleEngineHealth(veh) / 1000.0) * 100.0 + 0.5)))
        local bodyPct = math.max(0, math.min(100, math.floor((GetVehicleBodyHealth(veh) / 1000.0) * 100.0 + 0.5)))
        local fuelPct = math.max(0, math.min(100, math.floor(GetVehicleFuelLevel(veh) + 0.5)))
        local healthTxt  = ('Eng %d%% · Body %d%% · Fuel %d%%'):format(engPct, bodyPct, fuelPct)
        local healthTone = (engPct < 35) and 'err' or ((engPct < 65) and 'warn' or 'ok')

        -- Speed & Stolen state
        local stateTag  = st.stolen and 'Stolen' or (attached and 'Attached' or 'Ambient')
        local speedTxt  = ('%d kph · %s'):format(speedKph, stateTag)
        local speedTone = st.stolen and 'warn' or nil

        -- Open doors & NetID
        local openList = {}
        for dIdx = 0, 5 do
            if GetIsDoorValid(veh, dIdx) and GetVehicleDoorAngleRatio(veh, dIdx) > 0.2 then
                openList[#openList + 1] = DOOR_SHORT_NAMES[dIdx] or tostring(dIdx)
            end
        end
        local doorStr = #openList > 0 and table.concat(openList, ',') or 'Closed'
        local netStr  = NetworkGetEntityIsNetworked(veh) and ('Net#' .. tostring(VehToNet(veh))) or 'Local'
        local doorsTxt = doorStr .. ' · ' .. netStr

        local title = (make .. ' ' .. model):upper()
        local plateTxt = (plate and plate ~= '') and plate or '--------'
        local clsTxt = clsName .. ' · ' .. spawnName
        local keyHint = Config.DebugUiKey or 'F9'
        local cmdHint = '/' .. (Config.DebugUiCommand or 'vehdebug')

        local sig = table.concat({
            title, plateTxt, ownerTxt, lockTxt, tierTxt, alarmTxt, trackerTxt,
            slimTxt, clsTxt, healthTxt, speedTxt, doorsTxt
        }, '|')

        if not debugUiVisible or sig ~= lastDebugSig then
            debugUiVisible = true
            lastDebugSig = sig
            SendNUIMessage({
                action      = 'vehDebug',
                show        = true,
                title       = title,
                plate       = plateTxt,
                owner       = ownerTxt,
                ownerTone   = ownerTone,
                lock        = lockTxt,
                lockTone    = lockTone,
                tier        = tierTxt,
                tierTone    = tierTone,
                alarm       = alarmTxt,
                alarmTone   = alarmTone,
                tracker     = trackerTxt,
                trackerTone = trackerTone,
                slimJim     = slimTxt,
                slimJimTone = slimTone,
                cls         = clsTxt,
                health      = healthTxt,
                healthTone  = healthTone,
                speed       = speedTxt,
                speedTone   = speedTone,
                doors       = doorsTxt,
                keyHint     = keyHint,
                cmdHint     = cmdHint,
            })
        end

        Wait(250)

        ::continue_vehdbg::
    end
end)

exports('SetVehicleDebugUiEnabled', function(enabled)
    debugUiEnabled = (enabled == true)
    SetResourceKvpInt('gem_veh_debug_hide', debugUiEnabled and 0 or 1)
    if not debugUiEnabled then hideVehDebugUi() else lastDebugSig = nil end
    return debugUiEnabled
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    clearPaySprayBlip()
    clearAllOwnedBlips()
    setStatsCardVisible(false, nil)
    hideVehDebugUi()
end)
