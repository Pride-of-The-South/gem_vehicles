-- =============================================================================
-- gem_vehicles :: Exterior Vehicle Door / Trunk / Hood Interactions
-- =============================================================================
-- Registers GTA 6-style 3D bone-locked 'O' -> [E] interactions via
-- `exports.gem_interaction:AddVehicleBone` for:
--   • Rear Cargo Doors on vans / box trucks / ambulances (unified seam prompt)
--   • Trunk / Tailgate ('boot') on cars, SUVs, coupes, trucks
--   • Hood / Bonnet ('bonnet') when Config.VehicleIncludeHood = true
--
-- Also owns vehicle "attachment" state (`AttachVehicle` / `DetachVehicle` /
-- `IsVehicleAttached`): exterior door circles only appear on attached,
-- stationary, unlocked vehicles.
-- =============================================================================

local CARGO_CLASSES = {
    [10] = true, -- Industrial
    [11] = true, -- Utility
    [12] = true, -- Vans (Boxville, Speedo, Rumpo, Burrito, Pony, Youga...)
    [17] = true, -- Service
    [18] = true, -- Emergency (Ambulance, Riot, Police Transporter)
    [20] = true, -- Commercial (Mule, Pounder, Benson, Stockade)
}

local modelDimCache    = {}
local attachedVehicles = {}
local savedTrunkOutfit = nil
local isSwappingOutfit = false

-- Backup civilian disguise applied from a vehicle trunk/cargo bay (clears gem_police 'clothing' badge!)
local TRUNK_DISGUISE = {
    male = {
        [3]  = { 15, 0 },  -- torso / arms
        [4]  = { 10, 0 },  -- pants
        [6]  = { 1, 0 },   -- shoes
        [8]  = { 15, 0 },  -- undershirt
        [11] = { 16, 0 },  -- top (hoodie/shirt)
    },
    female = {
        [3]  = { 14, 0 },
        [4]  = { 6, 0 },
        [6]  = { 1, 0 },
        [8]  = { 14, 0 },
        [11] = { 9, 0 },
    },
}

local function swapTrunkOutfit(veh)
    if isSwappingOutfit or not veh or not DoesEntityExist(veh) then return end
    isSwappingOutfit = true
    CreateThread(function()
        local ped = PlayerPedId()
        local dict = 'amb@prop_human_bum_bin@base'
        RequestAnimDict(dict)
        local cap = GetGameTimer() + 1800
        while not HasAnimDictLoaded(dict) and GetGameTimer() < cap do Wait(10) end
        if HasAnimDictLoaded(dict) then
            TaskPlayAnim(ped, dict, 'base', 4.0, -4.0, -1, 1, 0.0, false, false, false)
        end

        local ok = true
        if GetResourceState('ewe-ui') == 'started' then
            local pOk, res = pcall(function()
                return exports['ewe-ui']:ProgressBar({
                    label    = savedTrunkOutfit and 'Restoring Outfit...' or 'Swapping Outfit...',
                    duration = 2000,
                })
            end)
            if pOk then ok = (res == true) end
        else
            Wait(2000)
        end

        ClearPedTasks(ped)
        if ok and DoesEntityExist(ped) and not IsEntityDead(ped) then
            if not savedTrunkOutfit then
                local snap = { components = {}, hat = { GetPedPropIndex(ped, 0), GetPedPropTextureIndex(ped, 0) } }
                for _, cid in ipairs({ 1, 3, 4, 6, 8, 11 }) do
                    snap.components[cid] = {
                        GetPedDrawableVariation(ped, cid),
                        GetPedTextureVariation(ped, cid),
                    }
                end
                savedTrunkOutfit = snap

                -- Remove mask & apply clean backup outfit matching male/female freemode
                SetPedComponentVariation(ped, 1, 0, 0, 0)
                ClearPedProp(ped, 0)
                local isMale = (GetEntityModel(ped) == `mp_m_freemode_01`)
                local preset = isMale and TRUNK_DISGUISE.male or TRUNK_DISGUISE.female
                for cid, pair in pairs(preset) do
                    SetPedComponentVariation(ped, cid, pair[1], pair[2], 0)
                end
                PlaySoundFrontend(-1, 'SELECT', 'HUD_FRONTEND_DEFAULT_SOUNDSET', true)
            else
                for cid, pair in pairs(savedTrunkOutfit.components) do
                    SetPedComponentVariation(ped, cid, pair[1], pair[2], 0)
                end
                if savedTrunkOutfit.hat and savedTrunkOutfit.hat[1] >= 0 then
                    SetPedPropIndex(ped, 0, savedTrunkOutfit.hat[1], savedTrunkOutfit.hat[2] or 0, true)
                else
                    ClearPedProp(ped, 0)
                end
                savedTrunkOutfit = nil
                PlaySoundFrontend(-1, 'BACK', 'HUD_FRONTEND_DEFAULT_SOUNDSET', true)
            end
        end
        isSwappingOutfit = false
    end)
end

local function getVehicleDims(veh)
    local mdl = GetEntityModel(veh)
    local cached = modelDimCache[mdl]
    if cached then return cached[1], cached[2] end
    local mn, mx = GetModelDimensions(mdl)
    modelDimCache[mdl] = { mn, mx }
    return mn, mx
end

local function AttachVehicle(veh)
    if veh and veh ~= 0 and DoesEntityExist(veh) then
        attachedVehicles[veh] = true
    end
end

local function DetachVehicle(veh)
    if veh then
        attachedVehicles[veh] = nil
    end
end

local function IsVehicleAttached(veh)
    return veh ~= nil and attachedVehicles[veh] == true
end

exports('AttachVehicle',     AttachVehicle)
exports('DetachVehicle',     DetachVehicle)
exports('IsVehicleAttached', IsVehicleAttached)

-- Shared table for sibling client scripts inside gem_vehicles (e.g. client/main.lua)
GemVehiclesDoors = {
    AttachVehicle     = AttachVehicle,
    DetachVehicle     = DetachVehicle,
    IsVehicleAttached = IsVehicleAttached,
}

-- Automatically attach any vehicle the player enters, and prune deleted handles
CreateThread(function()
    while true do
        Wait(250)
        local ped = PlayerPedId()
        local veh = GetVehiclePedIsIn(ped, false)
        if veh ~= 0 and DoesEntityExist(veh) then
            attachedVehicles[veh] = true
        end
        for v in pairs(attachedVehicles) do
            if not DoesEntityExist(v) then
                attachedVehicles[v] = nil
            end
        end
    end
end)

local function isVehicleUnlockedAndAlive(veh)
    if not veh or not DoesEntityExist(veh) or IsEntityDead(veh) then return false end
    -- Must be attached to the player (entered at least once or explicitly claimed)
    if not attachedVehicles[veh] then return false end
    if NetworkGetEntityIsNetworked(veh) then
        local st = Entity(veh).state
        if st and st.gemNoDefaultDoors then return false end
    end
    -- Never show on moving vehicles or vehicles currently being driven by someone else
    if GetEntitySpeed(veh) > 1.2 then return false end
    local driver = GetPedInVehicleSeat(veh, -1)
    if driver ~= 0 and driver ~= PlayerPedId() then return false end
    local lock = GetVehicleDoorLockStatus(veh)
    -- 0 = none, 1 = unlocked; 2+ = locked
    return lock <= 1
end

local function isDoorOpen(veh, doorIdx)
    return GetVehicleDoorAngleRatio(veh, doorIdx) > 0.2
end

-- Use ewe-core's server-authoritative door state bag on networked vehicles so
-- hoods, trunks, and paired rear doors stay synced across all nearby players.
-- Non-networked local vehicles (e.g. client-only mission vans) apply locally.
local function applySyncedDoors(veh, changes)
    if NetworkGetEntityIsNetworked(veh) and GetResourceState('ewe-core') == 'started' then
        local netId = VehToNet(veh)
        if netId and netId ~= 0 then
            TriggerServerEvent('gem_vehicles:requestSetDoors', netId, changes)
            return true
        end
    end
    for idx, open in pairs(changes) do
        if open then
            SetVehicleDoorOpen(veh, idx, false, false)
        else
            SetVehicleDoorShut(veh, idx, false)
        end
    end
    return false
end

local function toggleDoor(veh, doorIdx)
    if not DoesEntityExist(veh) then return end
    local opening = not isDoorOpen(veh, doorIdx)
    applySyncedDoors(veh, { [doorIdx] = opening })
    PlaySoundFrontend(-1, 'CLICK_BACK', 'WEB_NAVIGATION_SOUNDS_PHONE', true)

    -- Quick non-blocking reach gesture if preloaded & ped isn't carrying something
    local ped = PlayerPedId()
    if HasAnimDictLoaded('gestures@m@standing@casual') and not IsEntityPlayingAnim(ped, 'anim@heists@box_carry@', 'idle', 3) then
        TaskPlayAnim(ped, 'gestures@m@standing@casual', 'gesture_hand_down', 6.0, -4.0, 450, 48, 0.0, false, false, false)
    end

    -- Notify listeners locally (so bonnet stats card only shows for THIS player)
    TriggerEvent('gem_vehicles:doorToggled', veh, doorIdx, opening)
end

-- Check geometrically whether door_dside_r / door_pside_r is positioned at the REAR face
-- (like Boxville, Speedo, Rumpo, Burrito, Ambulance, Mule) vs mid-body passenger side!
local function isRearCargoDoor(veh, boneIdx)
    if boneIdx == -1 then return false end
    local worldPos = GetWorldPositionOfEntityBone(veh, boneIdx)
    if not worldPos or (worldPos.x == 0.0 and worldPos.y == 0.0 and worldPos.z == 0.0) then
        return false
    end
    local localPos = GetOffsetFromEntityGivenWorldCoords(veh, worldPos.x, worldPos.y, worldPos.z)
    local minDim, _ = getVehicleDims(veh)
    -- Rear cargo door hinges sit right near the rear edge of the vehicle bounding box
    if localPos.y <= (minDim.y + 0.95) then
        return true
    end
    -- Fallback for unusual cargo vans that don't have a separate boot bone
    local cls = GetVehicleClass(veh)
    if CARGO_CLASSES[cls] and not GetIsDoorValid(veh, 5) and localPos.y <= (minDim.y + 1.35) then
        return true
    end
    return false
end

-- Compute exact live 3D door panel/handle position for a rear cargo door, tracking swing angle!
local function getRearCargoDoorPos(veh, doorIdx, handleBoneName, doorBoneIdx, sideSign, minDim, maxDim)
    -- 1. If the vehicle model has an explicit handle bone, lock 1:1 to it!
    local handleIdx = GetEntityBoneIndexByName(veh, handleBoneName)
    if handleIdx ~= -1 then
        local hPos = GetWorldPositionOfEntityBone(veh, handleIdx)
        if hPos and (hPos.x ~= 0.0 or hPos.y ~= 0.0 or hPos.z ~= 0.0) then
            return hPos
        end
    end

    -- 2. Otherwise track the hinge bone + swing the lever arm with GetVehicleDoorAngleRatio!
    local hingePos = GetWorldPositionOfEntityBone(veh, doorBoneIdx)
    if not hingePos or (hingePos.x == 0.0 and hingePos.y == 0.0 and hingePos.z == 0.0) then
        return GetOffsetFromEntityInWorldCoords(veh, sideSign * 0.42, minDim.y - 0.05, 0.25)
    end

    local halfWidth = (maxDim.x - minDim.x) * 0.5
    local arm = math.max(0.32, math.min(0.68, halfWidth * 0.52))
    local angleRatio = math.max(0.0, math.min(1.0, GetVehicleDoorAngleRatio(veh, doorIdx)))
    local theta = angleRatio * 1.65 -- ~95 deg full swing

    local localRight = (-sideSign) * arm * math.cos(theta)
    local localFwd   = -arm * math.sin(theta) - 0.01

    local fwd, right, up = GetEntityMatrix(veh)
    local hingeLocal = GetOffsetFromEntityGivenWorldCoords(veh, hingePos.x, hingePos.y, hingePos.z)
    local zAdjust = 0.0
    if hingeLocal.z < 0.0 then
        zAdjust = 0.25
    elseif hingeLocal.z > 0.75 then
        zAdjust = -0.25
    end

    return vector3(
        hingePos.x + right.x * localRight + fwd.x * localFwd + up.x * zAdjust,
        hingePos.y + right.y * localRight + fwd.y * localFwd + up.y * zAdjust,
        hingePos.z + right.z * localRight + fwd.z * localFwd + up.z * zAdjust
    )
end

local function hasValidRearDoor(veh, doorIdx, boneName)
    if not GetIsDoorValid(veh, doorIdx) or IsVehicleDoorDamaged(veh, doorIdx) then return false end
    local boneIdx = GetEntityBoneIndexByName(veh, boneName)
    return isRearCargoDoor(veh, boneIdx)
end

local function toggleDoorList(veh, doorIndices)
    if not DoesEntityExist(veh) then return end
    local anyOpen = false
    for i = 1, #doorIndices do
        if isDoorOpen(veh, doorIndices[i]) then
            anyOpen = true
            break
        end
    end
    local opening = not anyOpen
    local changes = {}
    for i = 1, #doorIndices do
        local idx = doorIndices[i]
        changes[idx] = opening
    end
    applySyncedDoors(veh, changes)
    for i = 1, #doorIndices do
        TriggerEvent('gem_vehicles:doorToggled', veh, doorIndices[i], opening)
    end
    PlaySoundFrontend(-1, 'CLICK_BACK', 'WEB_NAVIGATION_SOUNDS_PHONE', true)

    local ped = PlayerPedId()
    if HasAnimDictLoaded('gestures@m@standing@casual') and not IsEntityPlayingAnim(ped, 'anim@heists@box_carry@', 'idle', 3) then
        TaskPlayAnim(ped, 'gestures@m@standing@casual', 'gesture_hand_down', 6.0, -4.0, 450, 48, 0.0, false, false, false)
    end
end

-- =============================================================================
-- MISSION / EXTERNAL TRUNK OUTFIT SUPPRESSION (AUTO-CLEARS ON RESOURCE STOP)
-- =============================================================================
local trunkOutfitBlockers = {}

local function isTrunkOutfitBlocked()
    return next(trunkOutfitBlockers) ~= nil
end

exports('SetTrunkOutfitEnabled', function(enabled)
    local owner = GetInvokingResource() or GetCurrentResourceName()
    if enabled == false then
        trunkOutfitBlockers[owner] = true
    else
        trunkOutfitBlockers[owner] = nil
    end
    return not isTrunkOutfitBlocked()
end)

AddEventHandler('onResourceStop', function(res)
    trunkOutfitBlockers[res] = nil
end)

-- =============================================================================
-- REGISTER EXTERIOR VEHICLE BONES VIA exports.gem_interaction
-- =============================================================================
local function registerVehicleDoorInteractions()
    if not Config.EnableVehicleTrunkAndDoors then return end
    if GetResourceState('gem_interaction') ~= 'started' then return end

    local viewDist     = Config.VehicleViewDist or 4.2
    local interactDist = Config.VehicleInteractDist or 1.85

    -- 1. UNIFIED REAR CARGO DOORS (door 2 & 3 — opens/closes BOTH from one prompt!)
    exports.gem_interaction:AddVehicleBone({ 'door_dside_r', 'door_pside_r' }, {
        id           = 'gem_veh_rear_doors',
        viewDist     = math.max(viewDist, 5.0),
        interactDist = math.max(interactDist, 2.35),
        priority     = 0,
        canAttach    = function(veh, boneName, boneIdx)
            if boneName == 'door_dside_r' then
                return GetIsDoorValid(veh, 2) and not IsVehicleDoorDamaged(veh, 2) and isRearCargoDoor(veh, boneIdx)
            end
            if hasValidRearDoor(veh, 2, 'door_dside_r') then
                return false
            end
            return GetIsDoorValid(veh, 3) and not IsVehicleDoorDamaged(veh, 3) and isRearCargoDoor(veh, boneIdx)
        end,
        getPos       = function(veh, boneName, boneIdx, minDim, maxDim)
            local hasLeft  = hasValidRearDoor(veh, 2, 'door_dside_r')
            local hasRight = hasValidRearDoor(veh, 3, 'door_pside_r')

            if hasLeft and hasRight then
                local leftIdx  = GetEntityBoneIndexByName(veh, 'door_dside_r')
                local rightIdx = GetEntityBoneIndexByName(veh, 'door_pside_r')
                local leftPos  = getRearCargoDoorPos(veh, 2, 'handle_dside_r', leftIdx, -1, minDim, maxDim)
                local rightPos = getRearCargoDoorPos(veh, 3, 'handle_pside_r', rightIdx, 1, minDim, maxDim)
                return vector3(
                    (leftPos.x + rightPos.x) * 0.5,
                    (leftPos.y + rightPos.y) * 0.5,
                    (leftPos.z + rightPos.z) * 0.5
                )
            elseif hasLeft then
                return getRearCargoDoorPos(veh, 2, 'handle_dside_r', boneIdx, -1, minDim, maxDim)
            else
                return getRearCargoDoorPos(veh, 3, 'handle_pside_r', boneIdx, 1, minDim, maxDim)
            end
        end,
        canInteract  = function(ctx)
            if not isVehicleUnlockedAndAlive(ctx.entity) then return false end
            return hasValidRearDoor(ctx.entity, 2, 'door_dside_r') or hasValidRearDoor(ctx.entity, 3, 'door_pside_r')
        end,
        label        = function(ctx)
            local veh = ctx.entity
            local hasLeft  = hasValidRearDoor(veh, 2, 'door_dside_r')
            local hasRight = hasValidRearDoor(veh, 3, 'door_pside_r')
            local plural   = (hasLeft and hasRight) and 'Doors' or 'Door'
            local anyOpen  = (hasLeft and isDoorOpen(veh, 2)) or (hasRight and isDoorOpen(veh, 3))
            return (anyOpen and 'Close Rear ' or 'Open Rear ') .. plural
        end,
        onSelect     = function(ctx)
            local veh = ctx.entity
            local doors = {}
            if hasValidRearDoor(veh, 2, 'door_dside_r') then doors[#doors + 1] = 2 end
            if hasValidRearDoor(veh, 3, 'door_pside_r') then doors[#doors + 1] = 3 end
            if #doors > 0 then
                toggleDoorList(veh, doors)
            end
        end,
        secondary    = {
            key         = 'G',
            label       = function()
                return savedTrunkOutfit and 'Restore Outfit (Trunk)' or 'Swap Outfit (Trunk)'
            end,
            canInteract = function(ctx)
                if isTrunkOutfitBlocked() or isSwappingOutfit or not isVehicleUnlockedAndAlive(ctx.entity) then return false end
                local veh = ctx.entity
                local hasLeft  = hasValidRearDoor(veh, 2, 'door_dside_r')
                local hasRight = hasValidRearDoor(veh, 3, 'door_pside_r')
                return (hasLeft and isDoorOpen(veh, 2)) or (hasRight and isDoorOpen(veh, 3))
            end,
            onSelect    = function(ctx)
                swapTrunkOutfit(ctx.entity)
            end,
        },
    })

    -- 2. TRUNK / TAILGATE (door 5 — boot)
    exports.gem_interaction:AddVehicleBone('boot', {
        id           = 'gem_veh_trunk',
        viewDist     = viewDist,
        interactDist = interactDist,
        priority     = 0,
        canAttach    = function(veh, _, boneIdx)
            if boneIdx == -1 then return false end
            return GetIsDoorValid(veh, 5) and not IsVehicleDoorDamaged(veh, 5)
        end,
        getPos       = function(veh, _, boneIdx, minDim, _)
            local handleIdx = GetEntityBoneIndexByName(veh, 'handle_boot')
            if handleIdx ~= -1 then
                local hPos = GetWorldPositionOfEntityBone(veh, handleIdx)
                if hPos and (hPos.x ~= 0.0 or hPos.y ~= 0.0 or hPos.z ~= 0.0) then
                    return hPos
                end
            end

            local hingePos = GetWorldPositionOfEntityBone(veh, boneIdx)
            if not hingePos or (hingePos.x == 0.0 and hingePos.y == 0.0 and hingePos.z == 0.0) then
                return GetOffsetFromEntityInWorldCoords(veh, 0.0, minDim.y - 0.05, 0.25)
            end

            local hingeLocal = GetOffsetFromEntityGivenWorldCoords(veh, hingePos.x, hingePos.y, hingePos.z)
            local lipDist = math.max(0.0, math.min(0.95, (hingeLocal.y - minDim.y) - 0.06)) * 0.85
            local angleRatio = math.max(0.0, math.min(1.0, GetVehicleDoorAngleRatio(veh, 5)))
            local pitch = angleRatio * 1.15 -- ~66 deg open

            local fwd, _, up = GetEntityMatrix(veh)
            local backAmt = lipDist * math.cos(pitch) + 0.01
            local upAmt   = lipDist * math.sin(pitch) - (0.04 * (1.0 - angleRatio))

            return vector3(
                hingePos.x - fwd.x * backAmt + up.x * upAmt,
                hingePos.y - fwd.y * backAmt + up.y * upAmt,
                hingePos.z - fwd.z * backAmt + up.z * upAmt
            )
        end,
        canInteract  = function(ctx)
            if not isVehicleUnlockedAndAlive(ctx.entity) then return false end
            return not IsVehicleDoorDamaged(ctx.entity, 5)
        end,
        label        = function(ctx)
            return isDoorOpen(ctx.entity, 5) and 'Close Trunk' or 'Open Trunk'
        end,
        onSelect     = function(ctx)
            toggleDoor(ctx.entity, 5)
        end,
        secondary    = {
            key         = 'G',
            label       = function()
                return savedTrunkOutfit and 'Restore Outfit (Trunk)' or 'Swap Outfit (Trunk)'
            end,
            canInteract = function(ctx)
                if isTrunkOutfitBlocked() or isSwappingOutfit or not isVehicleUnlockedAndAlive(ctx.entity) then return false end
                return isDoorOpen(ctx.entity, 5)
            end,
            onSelect    = function(ctx)
                swapTrunkOutfit(ctx.entity)
            end,
        },
    })

    -- 3. HOOD / BONNET (door 4 — bonnet)
    if Config.VehicleIncludeHood then
        exports.gem_interaction:AddVehicleBone('bonnet', {
            id           = 'gem_veh_hood',
            viewDist     = viewDist - 1.0,
            interactDist = interactDist,
            priority     = -1,
            canAttach    = function(veh, _, boneIdx)
                if boneIdx == -1 then return false end
                return GetIsDoorValid(veh, 4) and not IsVehicleDoorDamaged(veh, 4)
            end,
            getPos       = function(veh, _, boneIdx, _, maxDim)
                local hingePos = GetWorldPositionOfEntityBone(veh, boneIdx)
                if not hingePos or (hingePos.x == 0.0 and hingePos.y == 0.0 and hingePos.z == 0.0) then
                    return GetOffsetFromEntityInWorldCoords(veh, 0.0, maxDim.y + 0.04, 0.2)
                end

                local hingeLocal = GetOffsetFromEntityGivenWorldCoords(veh, hingePos.x, hingePos.y, hingePos.z)
                local lipDist = math.max(0.0, math.min(1.15, (maxDim.y - hingeLocal.y) - 0.12)) * 0.72
                local angleRatio = math.max(0.0, math.min(1.0, GetVehicleDoorAngleRatio(veh, 4)))
                local pitch = angleRatio * 0.95

                local fwd, _, up = GetEntityMatrix(veh)
                local fwdAmt = lipDist * math.cos(pitch) + 0.01
                local upAmt  = lipDist * math.sin(pitch) - (0.10 * (1.0 - angleRatio))

                return vector3(
                    hingePos.x + fwd.x * fwdAmt + up.x * upAmt,
                    hingePos.y + fwd.y * fwdAmt + up.y * upAmt,
                    hingePos.z + fwd.z * fwdAmt + up.z * upAmt
                )
            end,
            canInteract  = function(ctx)
                if not isVehicleUnlockedAndAlive(ctx.entity) then return false end
                return not IsVehicleDoorDamaged(ctx.entity, 4)
            end,
            label        = function(ctx)
                return isDoorOpen(ctx.entity, 4) and 'Close Hood' or 'Open Hood'
            end,
            onSelect     = function(ctx)
                toggleDoor(ctx.entity, 4)
            end,
        })
    end
end

CreateThread(function()
    RequestAnimDict('gestures@m@standing@casual')
    Wait(250)
    registerVehicleDoorInteractions()
end)

AddEventHandler('onClientResourceStart', function(res)
    if res == 'gem_interaction' then
        Wait(250)
        registerVehicleDoorInteractions()
    end
end)
