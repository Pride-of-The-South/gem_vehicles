-- =============================================================================
-- gem_vehicles :: Server Police Alert Dispatcher & Export Hub
-- =============================================================================
-- Future police / CAD / dispatch scripts can subscribe either via:
--   1. exports.gem_vehicles:RegisterPoliceAlertHandler(function(alert) ... end)
--   2. AddEventHandler('gem_vehicles:policeAlert', function(alert) ... end)
--
-- Until a police script is wired in, alerts cleanly print "COP ALERTED" with
-- vehicle make/model, suspect clothing, and location to the server console.
-- =============================================================================

local externalHandlers = {}
local lastAlertBySrc   = {} -- [src] = { [alertType] = gameTimer }
local lastDoorReqBySrc = {} -- [src] = gameTimer

local function isCallable(v)
    local t = type(v)
    if t == 'function' then return true end
    if t == 'table' then
        local mt = getmetatable(v)
        return mt ~= nil and mt.__call ~= nil
    end
    return false
end

--- Register an external police/dispatch handler from another server resource.
local function RegisterPoliceAlertHandler(handler)
    if not isCallable(handler) then
        print('^1[gem_vehicles]^7 RegisterPoliceAlertHandler requires a callable function')
        return false
    end
    local owner = GetInvokingResource() or GetCurrentResourceName()
    externalHandlers[owner] = handler
    return true
end

--- Server export: Dispatch a police alert (carjacking, alarm break-in, Tier 3 GPS tracker ping).
local function AlertPolice(data)
    if type(data) ~= 'table' then return false end

    local alertType = tostring(data.type or 'VEHICLE_THEFT'):upper()
    local make      = tostring(data.make or 'Unknown')
    local model     = tostring(data.model or 'Unknown')
    local plate     = tostring(data.plate or 'UNKNOWN')
    local clothing  = tostring(data.clothing or 'Unknown outfit')
    local location  = tostring(data.location or 'Unknown location')
    local coords    = data.coords or { x = 0.0, y = 0.0, z = 0.0 }

    -- Default server console output as requested ("COP ALERTED")
    print(('^1[COP ALERTED]^7 [%s] | Vehicle: ^3%s %s^7 (Plate: %s) | Suspect Wearing: ^5%s^7 | Location: ^2%s^7 (%.1f, %.1f, %.1f)'):format(
        alertType,
        make,
        model,
        plate,
        clothing,
        location,
        coords.x or 0.0,
        coords.y or 0.0,
        coords.z or 0.0
    ))

    -- Fire server event for any future police/CAD script listening
    TriggerEvent('gem_vehicles:policeAlert', data)

    -- Invoke any registered export handlers safely
    for owner, fn in pairs(externalHandlers) do
        local ok, err = pcall(fn, data)
        if not ok then
            print(('^1[gem_vehicles]^7 Police handler error (%s): %s'):format(owner, tostring(err)))
        end
    end

    return true
end

exports('AlertPolice',                AlertPolice)
exports('RegisterPoliceAlertHandler', RegisterPoliceAlertHandler)

AddEventHandler('onResourceStop', function(res)
    if externalHandlers[res] then
        externalHandlers[res] = nil
    end
end)

RegisterNetEvent('gem_vehicles:reportPoliceAlert', function(payload)
    local src = source
    if type(payload) ~= 'table' then return end

    local alertType = tostring(payload.type or 'VEHICLE_THEFT'):upper()
    local now = GetGameTimer()
    local perSrc = lastAlertBySrc[src]
    if not perSrc then
        perSrc = {}
        lastAlertBySrc[src] = perSrc
    end
    if perSrc[alertType] and (now - perSrc[alertType]) < 2500 then
        return
    end
    perSrc[alertType] = now

    payload.source     = src
    payload.playerName = GetPlayerName(src) or ('ID:' .. tostring(src))
    AlertPolice(payload)
end)

-- =============================================================================
-- SLIM JIM ITEM REGISTRATION & STATUS (ewe-inventory + ewe-core)
-- =============================================================================
local function registerSlimJimItem()
    if GetResourceState('ewe-inventory') ~= 'started' then return end
    local item = Config.SlimJimItem or 'slim_jim'
    local ok, err = pcall(function()
        exports['ewe-inventory']:RegisterItem(item, {
            Label       = 'Slim Jim',
            Description = 'Flexible spring-steel tool for silently unlocking parked car doors without breaking glass.',
            Image       = 'https://cfx-nui-gem_shops/web/images/lockpick.svg',
            Width       = 2,
            Height      = 1,
            Stackable   = true,
            MaxStack    = 5,
        })
    end)
    if not ok then
        print(('^3[gem_vehicles]^7 Could not register slim_jim in ewe-inventory: %s'):format(tostring(err)))
    end
end

local function playerHasSlimJimItem(src)
    if GetResourceState('ewe-inventory') ~= 'started' then
        return Config.DefaultHasSlimJim == true
    end
    local ok, has = pcall(function()
        return exports['ewe-inventory']:HasItem(src, Config.SlimJimItem or 'slim_jim', 1, nil, 'carried')
    end)
    if ok and has == true then return true end
    return Config.DefaultHasSlimJim == true
end

local function sendSlimJimStatus(src)
    if not src or src <= 0 then return end
    TriggerClientEvent('gem_vehicles:slimJimStatus', src, playerHasSlimJimItem(src))
end

RegisterNetEvent('gem_vehicles:requestSlimJimStatus', function()
    sendSlimJimStatus(source)
end)

CreateThread(function()
    Wait(500)
    registerSlimJimItem()

    local registered = false
    if GetResourceState('ewe-core') == 'started' then
        local ok, res = pcall(function()
            return exports['ewe-core']:RegisterCommand('giveslimjim', {
                permission = nil,
                help       = 'Give yourself a Slim Jim for silent vehicle entry',
                params     = {},
            }, function(src)
                if not src or src <= 0 then return end
                registerSlimJimItem()
                local okAdd, added = pcall(function()
                    return exports['ewe-inventory']:AddItem(src, Config.SlimJimItem or 'slim_jim', 1)
                end)
                if okAdd and added == true then
                    sendSlimJimStatus(src)
                    TriggerClientEvent('gem_vehicles:ownershipActionResult', src, true, 'Added 1x Slim Jim to inventory.')
                else
                    TriggerClientEvent('gem_vehicles:ownershipActionResult', src, false, 'Could not add Slim Jim (check inventory space).')
                end
            end)
        end)
        registered = (ok and res == true)
    end
    if not registered then
        RegisterCommand('giveslimjim', function(src)
            if not src or src <= 0 then return end
            registerSlimJimItem()
            local okAdd, added = pcall(function()
                return exports['ewe-inventory']:AddItem(src, Config.SlimJimItem or 'slim_jim', 1)
            end)
            if okAdd and added == true then
                sendSlimJimStatus(src)
                TriggerClientEvent('gem_vehicles:ownershipActionResult', src, true, 'Added 1x Slim Jim to inventory.')
            end
        end, false)
    end
end)

AddEventHandler('onResourceStart', function(res)
    if res == 'ewe-inventory' then
        SetTimeout(400, registerSlimJimItem)
    end
end)

AddEventHandler('playerDropped', function()
    local src = source
    lastAlertBySrc[src]   = nil
    lastDoorReqBySrc[src] = nil
end)

-- =============================================================================
-- NETWORKED VEHICLE DOORS, BREAK-IN UNLOCK & TRACKER STATE SYNC (ewe-core)
-- =============================================================================
local function validateNearbyNetworkVehicle(src, netId, maxDist)
    if type(netId) ~= 'number' or netId <= 0 then return nil end
    local veh = NetworkGetEntityFromNetworkId(netId)
    if not veh or veh == 0 or not DoesEntityExist(veh) or GetEntityType(veh) ~= 2 then return nil end
    if GetPlayerRoutingBucket(src) ~= GetEntityRoutingBucket(veh) then return nil end
    local ped = GetPlayerPed(src)
    if not ped or ped == 0 or not DoesEntityExist(ped) then return nil end
    if #(GetEntityCoords(ped) - GetEntityCoords(veh)) > (maxDist or 8.0) then return nil end
    return veh
end

-- Server-authoritative unlock after Smash Window or Slim Jim so ALL crew members
-- AND ewe-inventory's server trunk check immediately see the vehicle as unlocked!
RegisterNetEvent('gem_vehicles:unlockStreetVehicle', function(netId, method)
    local src = source
    if method == 'slim_jim' and not playerHasSlimJimItem(src) then return end
    local veh = validateNearbyNetworkVehicle(src, netId, 7.5)
    if not veh then return end

    SetVehicleDoorsLocked(veh, 1)
    Entity(veh).state:set('gemUnlocked', true, true)
end)

-- Sync Tier 3 GPS tracker removal across all players via entity state bag
RegisterNetEvent('gem_vehicles:markTrackerRemoved', function(netId)
    local src = source
    local veh = validateNearbyNetworkVehicle(src, netId, 10.0)
    if not veh then return end
    Entity(veh).state:set('gemTrackerRemoved', true, true)
end)

RegisterNetEvent('gem_vehicles:requestSetDoors', function(netId, doorChanges)
    local src = source
    if type(netId) ~= 'number' or type(doorChanges) ~= 'table' then return end
    if GetResourceState('ewe-core') ~= 'started' then return end

    local now = GetGameTimer()
    if lastDoorReqBySrc[src] and (now - lastDoorReqBySrc[src]) < 200 then return end
    lastDoorReqBySrc[src] = now

    local veh = validateNearbyNetworkVehicle(src, netId, 8.0)
    if not veh then return end
    if GetVehicleDoorLockStatus(veh) > 1 then return end

    -- Sanitize doorChanges to integer keys 0..7 and boolean values only
    local cleanChanges = {}
    local count = 0
    for k, v in pairs(doorChanges) do
        local idx = tonumber(k)
        if not idx or (idx % 1 ~= 0) then return end
        idx = math.floor(idx)
        if idx < 0 or idx > 7 or type(v) ~= 'boolean' then return end
        cleanChanges[idx] = v
        count = count + 1
    end
    if count == 0 then return end

    exports['ewe-core']:SetVehicleDoors(veh, cleanChanges)
end)
