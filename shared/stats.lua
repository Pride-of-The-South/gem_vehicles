-- =============================================================================
-- gem_vehicles :: Vehicle Stats Database & Placeholder Generator
-- =============================================================================
-- Add hand-tuned GTA V vehicle stats to `GemVehicleStats[modelHash]` anytime.
-- Any vehicle not listed automatically generates clean placeholder stats
-- derived from its GTA V native handling/class data so every car works today!
-- =============================================================================

GemVehicleStats = {
    -- Example hand-authored entries (0.0 - 10.0 scale, offroadRating & roadRating)
    [`boxville2`] = {
        make           = 'BRUTE',
        model          = 'GOPOSTAL BOXVILLE',
        speed          = 3.4,
        acceleration   = 3.1,
        asphalt        = 3.8,
        offroad        = 3.2,
        strength       = 6.8,
        offroadRating  = 245,
        roadRating     = 312,
    },
    [`dominator`] = {
        make           = 'VAPID',
        model          = 'DOMINATOR',
        speed          = 6.8,
        acceleration   = 6.4,
        asphalt        = 5.6,
        offroad        = 3.9,
        strength       = 5.2,
        offroadRating  = 338,
        roadRating     = 584,
    },
    [`adder`] = {
        make           = 'TRUFFADE',
        model          = 'ADDER',
        speed          = 9.4,
        acceleration   = 8.7,
        asphalt        = 8.5,
        offroad        = 2.6,
        strength       = 4.8,
        offroadRating  = 264,
        roadRating     = 842,
    },
}

if not IsDuplicityVersion() then
    local function clamp(v, mn, mx)
        if v < mn then return mn end
        if v > mx then return mx end
        return v
    end

    local function round1(v)
        return math.floor(v * 10.0 + 0.5) / 10.0
    end

    local function cleanLabel(raw, fallback)
        if not raw or raw == '' or raw == 'NULL' then return fallback end
        local lbl = GetLabelText(raw)
        if lbl and lbl ~= 'NULL' and lbl ~= '' then
            return lbl:upper()
        end
        return tostring(raw):upper()
    end

    -- Class-based off-road & strength bias for believable placeholder stats
    local CLASS_OFFROAD_BIAS = {
        [0]  = 3.4, [1]  = 3.6, [2]  = 6.4, [3]  = 3.2, [4]  = 4.1,
        [5]  = 3.4, [6]  = 3.3, [7]  = 2.5, [8]  = 5.2, [9]  = 8.4,
        [10] = 4.5, [11] = 5.4, [12] = 4.0, [17] = 3.8, [18] = 4.8,
        [20] = 3.6,
    }
    local CLASS_STRENGTH_BIAS = {
        [0]  = 3.2, [1]  = 4.6, [2]  = 6.6, [3]  = 4.4, [4]  = 5.5,
        [5]  = 4.0, [6]  = 4.5, [7]  = 4.4, [8]  = 2.2, [9]  = 7.2,
        [10] = 8.8, [11] = 6.8, [12] = 6.4, [17] = 6.2, [18] = 6.9,
        [20] = 8.4,
    }

    function GetVehicleStatsData(veh)
        if not veh or not DoesEntityExist(veh) then return nil end
        local mdl = GetEntityModel(veh)
        local custom = GemVehicleStats[mdl]
        if custom then
            return custom
        end

        local makeRaw  = GetMakeNameFromVehicleModel(mdl)
        local modelRaw = GetDisplayNameFromVehicleModel(mdl)
        local makeName  = cleanLabel(makeRaw, 'SAN ANDREAS')
        local modelName = cleanLabel(modelRaw, 'VEHICLE')
        local cls       = GetVehicleClass(veh)

        -- Derive clean placeholder 1.0..10.0 ratings from GTA V native model stats
        local maxSpd   = GetVehicleModelEstimatedMaxSpeed(mdl) -- ~25..55 m/s
        local accel    = GetVehicleModelAcceleration(mdl)       -- ~0.12..0.45
        local traction = GetVehicleModelMaxTraction(mdl)        -- ~1.5..2.8
        local braking  = GetVehicleModelMaxBraking(mdl)         -- ~0.3..1.4

        local speedStat   = round1(clamp(((maxSpd - 20.0) / 34.0) * 8.5 + 1.5, 1.5, 9.9))
        local accelStat   = round1(clamp(((accel - 0.10) / 0.32) * 8.2 + 1.6, 1.4, 9.9))
        local asphaltStat = round1(clamp((((traction - 1.5) / 1.2) * 6.5) + (braking * 2.0) + 1.2, 1.8, 9.8))

        local baseOff = CLASS_OFFROAD_BIAS[cls] or 4.0
        local offroadStat = round1(clamp(baseOff + ((traction - 2.0) * 1.1), 1.6, 9.6))

        local baseStr = CLASS_STRENGTH_BIAS[cls] or 4.8
        local strengthStat = round1(clamp(baseStr + ((mdl % 11) - 5) * 0.12, 2.0, 9.5))

        local roadRating    = math.floor((speedStat * 34) + (accelStat * 28) + (asphaltStat * 28) + (strengthStat * 8))
        local offroadRating = math.floor((offroadStat * 44) + (strengthStat * 22) + (accelStat * 18) + (speedStat * 10))

        return {
            make          = makeName,
            model         = modelName,
            speed         = speedStat,
            acceleration  = accelStat,
            asphalt       = asphaltStat,
            offroad       = offroadStat,
            strength      = strengthStat,
            offroadRating = offroadRating,
            roadRating    = roadRating,
            isPlaceholder = true,
        }
    end
end
