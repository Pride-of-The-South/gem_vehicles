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
    payload.source     = src
    payload.playerName = GetPlayerName(src) or ('ID:' .. tostring(src))
    AlertPolice(payload)
end)

-- =============================================================================
-- NETWORKED VEHICLE DOORS / HOOD / TRUNK SYNC (VIA ewe-core)
-- =============================================================================
RegisterNetEvent('gem_vehicles:requestSetDoors', function(netId, doorChanges)
    local src = source
    if type(netId) ~= 'number' or type(doorChanges) ~= 'table' then return end
    if GetResourceState('ewe-core') ~= 'started' then return end

    local veh = NetworkGetEntityFromNetworkId(netId)
    if not veh or veh == 0 or not DoesEntityExist(veh) or GetEntityType(veh) ~= 2 then return end

    -- Validate routing bucket, proximity, and unlock status before syncing doors
    if GetPlayerRoutingBucket(src) ~= GetEntityRoutingBucket(veh) then return end
    local ped = GetPlayerPed(src)
    if not ped or ped == 0 or not DoesEntityExist(ped) then return end
    if #(GetEntityCoords(ped) - GetEntityCoords(veh)) > 8.0 then return end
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
