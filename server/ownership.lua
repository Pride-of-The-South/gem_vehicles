-- =============================================================================
-- gem_vehicles :: Server-Side SQL Vehicle Ownership, Access & Ped Name Lookup
-- =============================================================================
-- Persists owned vehicles, lock state, access mode ('everyone' | 'passengers' |
-- 'friends' | 'owner'), and per-vehicle allowed character/ped lists.
--
-- Storage backend:
--   • Automatically uses `oxmysql` (MySQL/MariaDB table `gem_owned_vehicles`)
--     when `oxmysql` is started on the server.
--   • Automatically queries character/ped names from your SQL database
--     (`characters`, `users`, `players`, or custom Config.CharacterNameSQL)
--     so Dev Tools -> Vehicle Access displays real SQL character/ped names.
--   • Gracefully falls back to persistent JSON (`data/owned_vehicles.json`)
--     if `oxmysql` is not installed yet so dev servers never error out.
-- =============================================================================

local ownedByPlate   = {} -- [normalizedPlate] = { plate, ownerIdentifier, ownerName, model, modelHash, accessMode, locked, sharedWith = { [identifier] = name } }
local sqlCharacters  = {} -- [identifier] = { identifier, name }
local detectedSchema = nil
local useOxMySQL     = false
local JSON_PATH      = 'data/owned_vehicles.json'

local VALID_ACCESS_MODES = {
    everyone   = true,
    passengers = true,
    friends    = true,
    owner      = true,
}

local function normalizePlate(plate)
    if not plate then return '' end
    return tostring(plate):upper():gsub('^%s*(.-)%s*$', '%1'):gsub('%s+', ' ')
end

local function getPlayerIdentifier(src)
    local preferred = { 'license:', 'fivem:', 'steam:', 'discord:' }
    local ids = GetPlayerIdentifiers(src)
    for _, prefix in ipairs(preferred) do
        for _, id in ipairs(ids) do
            if id:sub(1, #prefix) == prefix then
                return id
            end
        end
    end
    return 'src:' .. tostring(src)
end

local function trimStr(s)
    if not s then return '' end
    return tostring(s):gsub('^%s*(.-)%s*$', '%1')
end

-- =============================================================================
-- SQL CHARACTER / PED NAME AUTO-DETECTION & QUERY (oxmysql)
-- =============================================================================
local function getLiveEweCharName(src)
    if GetResourceState('ewe-core') ~= 'started' then return nil end
    local ok, char = pcall(function() return exports['ewe-core']:GetCharacter(src) end)
    if ok and type(char) == 'table' and type(char.identity) == 'table' then
        local first = trimStr(char.identity.first)
        local last  = trimStr(char.identity.last)
        local full  = trimStr(first .. (last ~= '' and (' ' .. last) or ''))
        if full ~= '' then return full end
    end
    return nil
end

local function buildCharacterListForClient()
    local onlineSet = {}
    local merged = {}

    -- 1. Start with all characters loaded from SQL
    for id, entry in pairs(sqlCharacters) do
        merged[id] = {
            identifier = id,
            name       = entry.name,
            online     = false,
            fromSql    = true,
        }
    end

    -- 2. Mark online players & prefer their live active ewe-core character name!
    for _, sid in ipairs(GetPlayers()) do
        local src = tonumber(sid)
        if src then
            local id = getPlayerIdentifier(src)
            onlineSet[id] = true
            local liveName = getLiveEweCharName(src)
            local fallbackName = liveName or GetPlayerName(src) or ('Player ' .. sid)
            if merged[id] then
                merged[id].online = true
                merged[id].source = src
                if liveName then merged[id].name = liveName end
            else
                merged[id] = {
                    identifier = id,
                    name       = fallbackName,
                    online     = true,
                    source     = src,
                    fromSql    = false,
                }
            end
        end
    end

    local list = {}
    for _, item in pairs(merged) do
        list[#list + 1] = item
    end
    table.sort(list, function(a, b)
        if a.online ~= b.online then return a.online end
        return tostring(a.name):lower() < tostring(b.name):lower()
    end)
    return list
end

local function resolveCharacterDisplayName(src)
    local liveName = getLiveEweCharName(src)
    if liveName then return liveName end
    local id = getPlayerIdentifier(src)
    if sqlCharacters[id] and sqlCharacters[id].name ~= '' then
        return sqlCharacters[id].name
    end
    return GetPlayerName(src) or ('Player ' .. tostring(src))
end

local function refreshSqlCharacters(cb)
    if not useOxMySQL or not detectedSchema then
        if cb then cb() end
        return
    end

    local s = detectedSchema

    -- Native ewe-core schema: `ewe_characters` JOIN `ewe_accounts` (identity_data JSON)
    if s.isEwe then
        local q = [[
            SELECT a.primary_identifier AS _id, c.identity_data AS _identity
            FROM `ewe_characters` c
            INNER JOIN `ewe_accounts` a ON a.id = c.account_id
            WHERE c.deleted_at IS NULL
            ORDER BY c.id DESC
            LIMIT 250
        ]]
        exports.oxmysql:query(q, {}, function(rows)
            local fresh = {}
            local count = 0
            if type(rows) == 'table' then
                for _, r in ipairs(rows) do
                    local id = trimStr(r._id)
                    if id ~= '' and not fresh[id] and r._identity then
                        local ok, ident = pcall(json.decode, r._identity)
                        if ok and type(ident) == 'table' then
                            local f = trimStr(ident.first)
                            local l = trimStr(ident.last)
                            local name = trimStr(f .. (l ~= '' and (' ' .. l) or ''))
                            if name ~= '' then
                                fresh[id] = { identifier = id, name = name }
                                count = count + 1
                            end
                        end
                    end
                end
            end
            sqlCharacters = fresh
            if cb then cb(count) end
        end)
        return
    end

    local cols = { ('`%s` AS _id'):format(s.idCol) }
    if s.charinfoCol then
        cols[#cols + 1] = ('`%s` AS _charinfo'):format(s.charinfoCol)
    elseif s.fullNameCol then
        cols[#cols + 1] = ('`%s` AS _full'):format(s.fullNameCol)
    else
        cols[#cols + 1] = ('`%s` AS _first'):format(s.firstCol)
        if s.lastCol then
            cols[#cols + 1] = ('`%s` AS _last'):format(s.lastCol)
        end
    end

    local q = ('SELECT %s FROM `%s` LIMIT 250'):format(table.concat(cols, ', '), s.table)
    exports.oxmysql:query(q, {}, function(rows)
        local fresh = {}
        local count = 0
        if type(rows) == 'table' then
            for _, r in ipairs(rows) do
                local id = trimStr(r._id)
                if id ~= '' then
                    local name = ''
                    if s.charinfoCol and r._charinfo then
                        local ok, ci = pcall(json.decode, r._charinfo)
                        if ok and type(ci) == 'table' then
                            name = trimStr((tostring(ci.firstname or '') .. ' ' .. tostring(ci.lastname or '')))
                        end
                    elseif s.fullNameCol then
                        name = trimStr(r._full)
                    else
                        local f = trimStr(r._first)
                        local l = s.lastCol and trimStr(r._last) or ''
                        name = trimStr(f .. (l ~= '' and (' ' .. l) or ''))
                    end
                    if name ~= '' then
                        fresh[id] = { identifier = id, name = name }
                        count = count + 1
                    end
                end
            end
        end
        sqlCharacters = fresh
        if cb then cb(count) end
    end)
end

local function detectCharacterSqlSchema(cb)
    if not useOxMySQL then
        if cb then cb() end
        return
    end

    local cfg = Config.CharacterNameSQL or { mode = 'auto' }
    if cfg.mode == 'custom' and cfg.table and cfg.identifierCol then
        detectedSchema = {
            table       = cfg.table,
            idCol       = cfg.identifierCol,
            firstCol    = cfg.firstNameCol,
            lastCol     = cfg.lastNameCol,
            fullNameCol = cfg.fullNameCol,
            charinfoCol = cfg.charinfoJsonCol,
        }
        print(('^2[gem_vehicles]^7 Using custom SQL character table `%s`.'):format(cfg.table))
        refreshSqlCharacters(cb)
        return
    end

    -- Auto-detect ewe-core (`ewe_characters` + `ewe_accounts`) or standard RP character tables
    exports.oxmysql:query([[
        SELECT TABLE_NAME, COLUMN_NAME
        FROM INFORMATION_SCHEMA.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME IN ('ewe_characters', 'ewe_accounts', 'characters', 'users', 'players', 'qbx_players', 'gem_characters')
    ]], {}, function(rows)
        local tables = {}
        if type(rows) == 'table' then
            for _, r in ipairs(rows) do
                local tn = tostring(r.TABLE_NAME or ''):lower()
                local cn = tostring(r.COLUMN_NAME or ''):lower()
                if tn ~= '' and cn ~= '' then
                    tables[tn] = tables[tn] or {}
                    tables[tn][cn] = r.COLUMN_NAME
                end
            end
        end

        if tables['ewe_characters'] and tables['ewe_accounts']
            and tables['ewe_characters']['identity_data']
            and tables['ewe_accounts']['primary_identifier'] then
            detectedSchema = { isEwe = true, table = 'ewe_characters' }
            print('^2[gem_vehicles]^7 Auto-bound SQL character names to `ewe_characters` (ewe-core).')
            refreshSqlCharacters(cb)
            return
        end

        local priority = { 'characters', 'players', 'users', 'qbx_players', 'gem_characters' }
        for _, tn in ipairs(priority) do
            local cols = tables[tn]
            if cols then
                local idCol = cols['license'] or cols['identifier'] or cols['citizenid'] or cols['charid'] or cols['steam']
                if idCol then
                    if cols['charinfo'] then
                        detectedSchema = { table = tn, idCol = idCol, charinfoCol = cols['charinfo'] }
                    elseif cols['firstname'] and cols['lastname'] then
                        detectedSchema = { table = tn, idCol = idCol, firstCol = cols['firstname'], lastCol = cols['lastname'] }
                    elseif cols['first_name'] and cols['last_name'] then
                        detectedSchema = { table = tn, idCol = idCol, firstCol = cols['first_name'], lastCol = cols['last_name'] }
                    elseif cols['name'] then
                        detectedSchema = { table = tn, idCol = idCol, fullNameCol = cols['name'] }
                    elseif cols['ped_name'] then
                        detectedSchema = { table = tn, idCol = idCol, fullNameCol = cols['ped_name'] }
                    end
                    if detectedSchema then
                        print(('^2[gem_vehicles]^7 Auto-bound SQL ped/character names to table `%s` (key: `%s`).'):format(tn, idCol))
                        refreshSqlCharacters(cb)
                        return
                    end
                end
            end
        end

        print('^3[gem_vehicles]^7 No character table auto-detected yet — configure Config.CharacterNameSQL when your character table is created.')
        if cb then cb() end
    end)
end

-- =============================================================================
-- PERSISTENCE LAYER (oxmysql + JSON FALLBACK)
-- =============================================================================
local function saveJsonFallback()
    if useOxMySQL then return end
    local ok, encoded = pcall(json.encode, ownedByPlate)
    if ok and encoded then
        SaveResourceFile(GetCurrentResourceName(), JSON_PATH, encoded, -1)
    end
end

local function persistVehicleRow(rec)
    if useOxMySQL then
        local sharedJson = json.encode(rec.sharedWith or {})
        exports.oxmysql:execute([[
            INSERT INTO gem_owned_vehicles
                (plate, owner_identifier, owner_name, model, model_hash, access_mode, locked, shared_with)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON DUPLICATE KEY UPDATE
                owner_identifier = VALUES(owner_identifier),
                owner_name       = VALUES(owner_name),
                model            = VALUES(model),
                model_hash       = VALUES(model_hash),
                access_mode      = VALUES(access_mode),
                locked           = VALUES(locked),
                shared_with      = VALUES(shared_with)
        ]], {
            rec.plate,
            rec.ownerIdentifier,
            rec.ownerName or '',
            rec.model or 'VEHICLE',
            rec.modelHash or 0,
            rec.accessMode or 'owner',
            rec.locked and 1 or 0,
            sharedJson,
        })
    else
        saveJsonFallback()
    end
end

local function deleteVehicleRow(plate)
    if useOxMySQL then
        exports.oxmysql:execute('DELETE FROM gem_owned_vehicles WHERE plate = ?', { plate })
    else
        saveJsonFallback()
    end
end

local function loadAllOwnedVehicles()
    ownedByPlate = {}
    useOxMySQL = (GetResourceState('oxmysql') == 'started')

    if useOxMySQL then
        exports.oxmysql:execute([[
            CREATE TABLE IF NOT EXISTS `gem_owned_vehicles` (
                `id` INT AUTO_INCREMENT PRIMARY KEY,
                `plate` VARCHAR(16) NOT NULL UNIQUE,
                `owner_identifier` VARCHAR(80) NOT NULL,
                `owner_name` VARCHAR(64) NOT NULL DEFAULT '',
                `model` VARCHAR(64) NOT NULL,
                `model_hash` BIGINT NOT NULL DEFAULT 0,
                `access_mode` VARCHAR(24) NOT NULL DEFAULT 'owner',
                `locked` TINYINT(1) NOT NULL DEFAULT 0,
                `shared_with` LONGTEXT NOT NULL,
                `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
                `updated_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
                INDEX `idx_owner_identifier` (`owner_identifier`)
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
        ]], {}, function()
            exports.oxmysql:query('SELECT * FROM gem_owned_vehicles', {}, function(rows)
                local count = 0
                if type(rows) == 'table' then
                    for _, r in ipairs(rows) do
                        local p = normalizePlate(r.plate)
                        if p ~= '' then
                            local ok, decoded = pcall(json.decode, r.shared_with or '{}')
                            ownedByPlate[p] = {
                                plate           = p,
                                ownerIdentifier = r.owner_identifier,
                                ownerName       = r.owner_name or '',
                                model           = r.model or 'VEHICLE',
                                modelHash       = tonumber(r.model_hash) or 0,
                                accessMode      = VALID_ACCESS_MODES[r.access_mode] and r.access_mode or 'owner',
                                locked          = (tonumber(r.locked) == 1),
                                sharedWith      = (ok and type(decoded) == 'table') and decoded or {},
                            }
                            count = count + 1
                        end
                    end
                end
                print(('^2[gem_vehicles]^7 SQL connected (oxmysql) — loaded %d owned vehicle(s).'):format(count))
                detectCharacterSqlSchema(function()
                    TriggerClientEvent('gem_vehicles:syncAllOwned', -1, ownedByPlate)
                    TriggerClientEvent('gem_vehicles:onlinePlayers', -1, buildCharacterListForClient())
                end)
            end)
        end)
    else
        local raw = LoadResourceFile(GetCurrentResourceName(), JSON_PATH)
        if raw and raw ~= '' then
            local ok, decoded = pcall(json.decode, raw)
            if ok and type(decoded) == 'table' then
                ownedByPlate = decoded
            end
        end
        local count = 0
        for _ in pairs(ownedByPlate) do count = count + 1 end
        print(('^3[gem_vehicles]^7 oxmysql not detected — using persistent JSON fallback (%d owned vehicle(s)). Start oxmysql anytime to switch to SQL.'):format(count))
    end
end

CreateThread(function()
    Wait(300)
    loadAllOwnedVehicles()
end)

AddEventHandler('onResourceStart', function(res)
    if res == 'oxmysql' then
        SetTimeout(400, loadAllOwnedVehicles)
    end
end)

-- =============================================================================
-- BROADCAST & SYNC HELPERS
-- =============================================================================
local function broadcastVehicleUpdate(plate)
    TriggerClientEvent('gem_vehicles:syncOwnedEntry', -1, plate, ownedByPlate[plate])
end

local function sendIdentityAndStateToPlayer(src)
    refreshSqlCharacters(function()
        TriggerClientEvent('gem_vehicles:initPlayerOwnership', src, {
            identifier = getPlayerIdentifier(src),
            owned      = ownedByPlate,
            players    = buildCharacterListForClient(),
            storage    = useOxMySQL and 'sql' or 'json',
        })
    end)
end

-- Resync ownership & refreshed EWE character name whenever a player selects/switches characters
AddEventHandler('ewe:player:ready', function(src)
    if src and tonumber(src) and tonumber(src) > 0 then
        SetTimeout(400, function()
            if GetPlayerPing(src) > 0 then
                sendIdentityAndStateToPlayer(src)
            end
        end)
    end
end)

-- =============================================================================
-- CORE OWNERSHIP OPERATIONS + SERVER EXPORTS
-- =============================================================================
local function ClaimVehicleOwnership(src, plate, modelName, modelHash)
    local p = normalizePlate(plate)
    if p == '' then return false, 'Invalid plate' end
    local id = getPlayerIdentifier(src)
    local existing = ownedByPlate[p]
    if existing and existing.ownerIdentifier ~= id then
        return false, 'Vehicle is already owned by ' .. (existing.ownerName or 'another player')
    end

    local charName = resolveCharacterDisplayName(src)
    local rec = existing or {
        plate           = p,
        ownerIdentifier = id,
        ownerName       = charName,
        model           = tostring(modelName or 'VEHICLE'),
        modelHash       = tonumber(modelHash) or 0,
        accessMode      = 'owner',
        locked          = false,
        sharedWith      = {},
    }
    rec.ownerName = charName
    if modelName and modelName ~= '' then rec.model = tostring(modelName) end
    if modelHash and modelHash ~= 0 then rec.modelHash = tonumber(modelHash) end

    ownedByPlate[p] = rec
    persistVehicleRow(rec)
    broadcastVehicleUpdate(p)
    return true, rec
end

local function SetVehicleLocked(src, plate, locked)
    local p = normalizePlate(plate)
    local rec = ownedByPlate[p]
    if not rec then return false, 'Vehicle not registered' end
    local id = getPlayerIdentifier(src)
    if rec.ownerIdentifier ~= id and not (rec.sharedWith and rec.sharedWith[id]) then
        return false, 'No keys for this vehicle'
    end
    rec.locked = (locked == true)
    persistVehicleRow(rec)
    broadcastVehicleUpdate(p)
    return true, rec
end

local function SetVehicleAccessMode(src, plate, mode)
    local p = normalizePlate(plate)
    local rec = ownedByPlate[p]
    if not rec then return false, 'Vehicle not owned' end
    local id = getPlayerIdentifier(src)
    if rec.ownerIdentifier ~= id then
        return false, 'Only the owner can change vehicle access'
    end
    if not VALID_ACCESS_MODES[mode] then
        return false, 'Invalid access mode'
    end
    rec.accessMode = mode
    persistVehicleRow(rec)
    broadcastVehicleUpdate(p)
    return true, rec
end

local function ToggleAllowedPlayer(src, plate, targetId, targetName)
    local p = normalizePlate(plate)
    local rec = ownedByPlate[p]
    if not rec then return false, 'Vehicle not owned' end
    local id = getPlayerIdentifier(src)
    if rec.ownerIdentifier ~= id then
        return false, 'Only the owner can manage allowed players'
    end
    if not targetId or targetId == '' or targetId == id then
        return false, 'Invalid target character'
    end
    rec.sharedWith = rec.sharedWith or {}
    if rec.sharedWith[targetId] then
        rec.sharedWith[targetId] = nil
    else
        local sqlEntry = sqlCharacters[targetId]
        local displayName = (sqlEntry and sqlEntry.name) or tostring(targetName or targetId)
        rec.sharedWith[targetId] = displayName
    end
    persistVehicleRow(rec)
    broadcastVehicleUpdate(p)
    return true, rec
end

local function RevokeVehicleOwnership(src, plate)
    local p = normalizePlate(plate)
    local rec = ownedByPlate[p]
    if not rec then return false, 'Vehicle not owned' end
    local id = getPlayerIdentifier(src)
    if rec.ownerIdentifier ~= id then
        return false, 'Only the owner can release ownership'
    end
    ownedByPlate[p] = nil
    deleteVehicleRow(p)
    broadcastVehicleUpdate(p)
    return true
end

local function GetVehicleOwnership(plate)
    return ownedByPlate[normalizePlate(plate)]
end

local function GetPlayerOwnedVehicles(src)
    local id = getPlayerIdentifier(src)
    local out = {}
    for _, rec in pairs(ownedByPlate) do
        if rec.ownerIdentifier == id then
            out[#out + 1] = rec
        end
    end
    return out
end

local function CanPlayerAccessVehicle(src, plate, seat)
    local rec = ownedByPlate[normalizePlate(plate)]
    if not rec then return true end
    local id = getPlayerIdentifier(src)
    if rec.ownerIdentifier == id then return true end
    if rec.locked then return false end
    if rec.accessMode == 'everyone' then return true end
    if rec.accessMode == 'passengers' then
        return seat ~= nil and seat ~= -1
    end
    if rec.accessMode == 'friends' then
        return rec.sharedWith ~= nil and rec.sharedWith[id] ~= nil
    end
    return false -- 'owner' only
end

exports('ClaimVehicleOwnership',  ClaimVehicleOwnership)
exports('RevokeVehicleOwnership', RevokeVehicleOwnership)
exports('GetVehicleOwnership',    GetVehicleOwnership)
exports('GetPlayerOwnedVehicles', GetPlayerOwnedVehicles)
exports('SetVehicleAccessMode',   SetVehicleAccessMode)
exports('SetVehicleLocked',       SetVehicleLocked)
exports('ToggleAllowedPlayer',    ToggleAllowedPlayer)
exports('CanPlayerAccessVehicle', CanPlayerAccessVehicle)

-- =============================================================================
-- NETWORK EVENTS
-- =============================================================================
RegisterNetEvent('gem_vehicles:requestOwnershipSync', function()
    sendIdentityAndStateToPlayer(source)
end)

RegisterNetEvent('gem_vehicles:requestOnlinePlayers', function()
    local src = source
    refreshSqlCharacters(function()
        TriggerClientEvent('gem_vehicles:onlinePlayers', src, buildCharacterListForClient())
    end)
end)

RegisterNetEvent('gem_vehicles:claimVehicle', function(plate, modelName, modelHash)
    local src = source
    local ok, res = ClaimVehicleOwnership(src, plate, modelName, modelHash)
    TriggerClientEvent('gem_vehicles:ownershipActionResult', src, ok, ok and 'Vehicle registered to you!' or tostring(res))
end)

RegisterNetEvent('gem_vehicles:releaseVehicle', function(plate)
    local src = source
    local ok, err = RevokeVehicleOwnership(src, plate)
    TriggerClientEvent('gem_vehicles:ownershipActionResult', src, ok, ok and 'Vehicle ownership released.' or tostring(err))
end)

RegisterNetEvent('gem_vehicles:setLockState', function(plate, locked, netId)
    local src = source
    local ok, res = SetVehicleLocked(src, plate, locked)
    if ok then
        local norm = normalizePlate(plate)
        -- Enforce lock status server-side too so ewe-inventory trunk access stays 100% synced!
        if type(netId) == 'number' and netId > 0 then
            local veh = NetworkGetEntityFromNetworkId(netId)
            if veh and veh ~= 0 and DoesEntityExist(veh) and GetEntityType(veh) == 2 then
                if GetPlayerRoutingBucket(src) == GetEntityRoutingBucket(veh) then
                    local ped = GetPlayerPed(src)
                    if ped and ped ~= 0 and DoesEntityExist(ped) and #(GetEntityCoords(ped) - GetEntityCoords(veh)) <= 35.0 then
                        SetVehicleDoorsLocked(veh, locked and 2 or 1)
                    end
                end
            end
        end
        TriggerClientEvent('gem_vehicles:applyLockFx', -1, norm, locked == true, netId)
    else
        TriggerClientEvent('gem_vehicles:ownershipActionResult', src, false, tostring(res))
    end
end)

RegisterNetEvent('gem_vehicles:setAccessMode', function(plate, mode)
    local src = source
    local ok, res = SetVehicleAccessMode(src, plate, mode)
    TriggerClientEvent('gem_vehicles:ownershipActionResult', src, ok, ok and ('Vehicle access set to: ' .. tostring(mode)) or tostring(res))
end)

RegisterNetEvent('gem_vehicles:toggleAllowedPlayer', function(plate, targetId, targetName)
    local src = source
    local ok, res = ToggleAllowedPlayer(src, plate, targetId, targetName)
    TriggerClientEvent('gem_vehicles:ownershipActionResult', src, ok, ok and 'Updated allowed characters list.' or tostring(res))
end)
