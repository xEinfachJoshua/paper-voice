-- Paper Voice · client engine
--
-- The client decides nothing about who hears whom: it sends wishes (range, push-to-talk, mute) and what it
-- sees around the player (closed vehicle, under water ...). The server engine applies the rules.
-- Here: keys, surroundings, radio animation and tones, lip movement, and the state for the HUD.
--
-- Shared verbatim between rp-core (Paper RP) and the standalone resource "paper_voice"
-- (tools/voice-standalone.sh copies it). Integrations use the PaperVoiceClient table.
--
-- NUI messages sent from here (the page of the resource has to understand them):
--   { action = 'voice', data = { on, muted, blocked, talking, radio, rx, channel, level, levels, label, call, speaker, range } }
--   { action = 'voiceSound', data = { name, volume } }      tones, see ui/voice-sounds.js
--   { action = 'notify', data = { message, kind } }         short hint for the player

PaperVoiceClient = PaperVoiceClient or {}
local C = PaperVoiceClient

local user = type(PaperVoiceConfig) == 'table' and PaperVoiceConfig or {}

local TEXT = {
    de = {
        whisper = 'Flüstern', normal = 'Normal', shout = 'Rufen', megaphone = 'Lautsprecher', vehicle = 'Im Fahrzeug',
        underwater = 'Unter Wasser', unconscious = 'Bewusstlos', serverMuted = 'Stummgeschaltet',
        keyRadio = 'Funk: sprechen (halten)', keyRange = 'Sprechweite wechseln',
        busy = 'Funk belegt. Warte, bis der Kanal frei ist.',
        timeout = 'Sendezeit abgelaufen. Taste loslassen und neu drücken.',
        hands = 'Mit gefesselten Händen kannst du nicht funken.',
        blocked = 'Du kannst gerade nicht funken.',
        denied = 'Auf diesem Kanal darfst du nicht senden.',
        megaOn = 'Außenlautsprecher an: Man hört dich %d m weit.',
        sfx = 'Funktöne: %d %%',
        sfxHelp = 'Lautstärke der Funktöne (0 bis 100)',
    },
    en = {
        whisper = 'Whisper', normal = 'Normal', shout = 'Shout', megaphone = 'Loudspeaker', vehicle = 'In vehicle',
        underwater = 'Under water', unconscious = 'Unconscious', serverMuted = 'Muted',
        keyRadio = 'Radio: talk (hold)', keyRange = 'Change speaking range',
        busy = 'Channel busy. Wait until it is free.',
        timeout = 'Transmit time is up. Release the key and press again.',
        hands = 'You cannot use the radio with your hands tied.',
        blocked = 'You cannot use the radio right now.',
        denied = 'You may not transmit on this channel.',
        megaOn = 'Vehicle loudspeaker on: you are heard %d m away.',
        sfx = 'Radio tones: %d %%',
        sfxHelp = 'Volume of the radio tones (0 to 100)',
    },
}
local T = TEXT[user.locale or 'de'] or TEXT.de

-- Same bits as in the server engine.
local F_ENCLOSED, F_UNDERWATER, F_WEAK, F_HANDS, F_MEGA, F_DEAD = 1, 2, 4, 8, 16, 32

-- Until the server sends its configuration these defaults are only used for display.
local cfg = {
    ranges = { { id = 'whisper', meters = 2.0 }, { id = 'normal', meters = 8.0 }, { id = 'shout', meters = 20.0 } },
    megaphone = 50.0, vehicleRange = 3.0, weakMode = 'whisper', underwaterMute = true, speaker = true,
    clientRadio = false, clientCalls = false, maxRadioChannel = 999,
}

local st = { on = false, mode = 2, range = 0.0, radio = 0, call = false, muted = false, serverMuted = false,
    tx = false, listen = true, speaker = false }
local flags, sentFlags = 0, -1
local ext = {}                     -- flags set by the integration: weak, hands, dead
local talking = false
local rxTalkers, rxCount = {}, 0
local pttHeld, pttSent = false, false
local lastHud = nil

local gameDeath = user.gameDeath or 'ignore'   -- what GTA's own death means: 'weak', 'dead' or 'ignore' (the integration says)
local showMarker = user.rangeMarker ~= false

-- ---------------------------------------------------------------- tones and hints

local sfx = tonumber(GetResourceKvpString('pv_sfx') or '') or 0.6

local function sound(name)
    if sfx <= 0 then return end
    SendNUIMessage({ action = 'voiceSound', data = { name = name, volume = sfx } })
end

local function static(on)
    SendNUIMessage({ action = 'voiceSound', data = { name = 'static', on = on and sfx > 0, volume = sfx } })
end

local function notify(message, kind)
    SendNUIMessage({ action = 'notify', data = { message = message, kind = kind or 'info' } })
    TriggerEvent('pvoice:client:notify', message, kind or 'info')
end

-- ---------------------------------------------------------------- state for the HUD

local function rangeLabel(index)
    local r = cfg.ranges[index]
    if not r then return T.megaphone end
    return r.label or T[r.id] or r.id
end

local function pushHud()
    local data
    if not st.on then
        data = { on = false }
    else
        local count = #cfg.ranges
        local mega = st.mode > count
        local level, label = mega and count or st.mode, rangeLabel(st.mode)
        local blocked = nil
        if st.serverMuted then blocked = T.serverMuted
        elseif (flags & F_DEAD) ~= 0 or ((flags & F_WEAK) ~= 0 and cfg.weakMode == 'mute') then blocked = T.unconscious
        elseif (flags & F_UNDERWATER) ~= 0 and cfg.underwaterMute then blocked = T.underwater end
        if not blocked and not mega then
            if (flags & F_WEAK) ~= 0 and cfg.weakMode == 'whisper' then level, label = 1, rangeLabel(1) end
            local r = cfg.ranges[st.mode]
            if (flags & F_ENCLOSED) ~= 0 and cfg.vehicleRange > 0 and r and r.meters > cfg.vehicleRange then level, label = 1, T.vehicle end
        end
        data = { on = true, muted = st.muted or blocked ~= nil, blocked = blocked or false,
            talking = talking and not st.muted and blocked == nil, radio = st.tx, rx = rxCount > 0 and st.listen,
            channel = st.radio, level = level, levels = count, label = label, call = st.call, speaker = st.speaker, range = st.range }
    end
    local key = json.encode(data)
    if key == lastHud then return end
    lastHud = key
    SendNUIMessage({ action = 'voice', data = data })
    TriggerEvent('pvoice:client:state', data)
end

-- ---------------------------------------------------------------- radio: hand to the shoulder microphone

local RADIO_DICT, RADIO_ANIM = 'random@arrests', 'generic_radio_chatter'
local animOn = false

local function radioAnim(on)
    local ped = PlayerPedId()
    if on then
        if animOn or IsEntityDead(ped) or IsPedCuffed(ped) or IsPedSwimming(ped) then return end
        RequestAnimDict(RADIO_DICT)
        local waited = 0
        while not HasAnimDictLoaded(RADIO_DICT) and waited < 600 do Wait(20); waited = waited + 20 end
        if not HasAnimDictLoaded(RADIO_DICT) or not st.tx then return end
        animOn = true
        TaskPlayAnim(ped, RADIO_DICT, RADIO_ANIM, 8.0, 2.0, -1, 50, 2.0, false, false, false)
    elseif animOn then
        animOn = false
        StopAnimTask(ped, RADIO_DICT, RADIO_ANIM, -4.0)
    end
end

-- ---------------------------------------------------------------- messages from the server engine

local function clearRx()
    rxTalkers, rxCount = {}, 0
    static(false)
end

RegisterNetEvent('pvoice:config', function(data)
    if type(data) ~= 'table' then
        st.on = false
        clearRx()
        pushHud()
        return
    end
    for key, value in pairs(data) do cfg[key] = value end
    if type(cfg.ranges) ~= 'table' or #cfg.ranges == 0 then cfg.ranges = { { id = 'normal', meters = 8.0 } } end
    if data.locale and TEXT[data.locale] and not user.locale then T = TEXT[data.locale] end
    st.on = true
    sentFlags = -1
    if st.muted then TriggerServerEvent('pvoice:mute', true) end
    pushHud()
end)

RegisterNetEvent('pvoice:state', function(s)
    if type(s) ~= 'table' then return end
    local oldRadio, oldMode = st.radio, st.mode
    st.mode = tonumber(s.mode) or st.mode
    st.range = tonumber(s.range) or 0.0
    st.radio = tonumber(s.radio) or 0
    st.call = s.call == true
    st.muted = s.muted == true
    st.serverMuted = s.serverMuted == true
    st.listen = s.listen ~= false
    st.speaker = s.speaker == true
    if st.tx and s.tx ~= true then st.tx = false; radioAnim(false) end
    if st.radio ~= oldRadio then
        clearRx()
        sound(st.radio > 0 and 'join' or 'leave')
    end
    if st.mode ~= oldMode then TriggerEvent('pvoice:client:mode', st.mode) end
    pushHud()
end)

-- Answer to push-to-talk: granted, or ended / refused with a reason.
RegisterNetEvent('pvoice:tx', function(granted, reason)
    local was = st.tx
    if granted == true then
        st.tx = true
        sound('permit')
        pushHud()
        TriggerEvent('pvoice:client:radioActive', true)
        radioAnim(true)
        return
    end
    st.tx = false
    radioAnim(false)
    if was then TriggerEvent('pvoice:client:radioActive', false) end
    reason = tostring(reason or '')
    if reason == 'busy' then sound('busy'); notify(T.busy, 'error')
    elseif reason == 'timeout' then sound('timeout'); notify(T.timeout, 'info')
    elseif reason == 'hands' then notify(T.hands, 'error')
    elseif reason == 'denied' then sound('busy'); notify(T.denied, 'error')
    elseif reason == 'blocked' and not was then notify(T.blocked, 'error')
    elseif was then sound('txOff') end
    pushHud()
end)

-- Somebody else on my frequency starts or stops transmitting.
RegisterNetEvent('pvoice:rx', function(freq, talker, on)
    talker = tonumber(talker)
    if not talker or tonumber(freq) ~= st.radio then return end
    if on == true then
        if not rxTalkers[talker] then
            rxTalkers[talker] = true
            rxCount = rxCount + 1
            if rxCount == 1 and st.listen then sound('rxOn'); static(true) end
        end
    elseif rxTalkers[talker] then
        rxTalkers[talker] = nil
        rxCount = rxCount - 1
        if rxCount <= 0 then
            rxCount = 0
            static(false)
            if st.listen then sound('rxOff') end
        end
    end
    TriggerEvent('pvoice:client:radioReceive', talker, on == true)
    pushHud()
end)

-- ---------------------------------------------------------------- keys

RegisterCommand('+pv_funk', function()
    if pttHeld then return end
    pttHeld = true
    if not st.on or st.radio <= 0 or IsPauseMenuActive() then return end
    pttSent = true
    TriggerServerEvent('pvoice:ptt', true)
end, false)

RegisterCommand('-pv_funk', function()
    pttHeld = false
    if not pttSent then return end
    pttSent = false
    TriggerServerEvent('pvoice:ptt', false)
end, false)

RegisterKeyMapping('+pv_funk', T.keyRadio, 'keyboard', user.keyRadio or 'LMENU')

local markerUntil, markerRadius = 0, 0.0

local function effectiveMeters(index)
    local r = cfg.ranges[index]
    if not r then return cfg.megaphone end
    local meters = r.meters
    if (flags & F_WEAK) ~= 0 and cfg.weakMode == 'whisper' then meters = math.min(meters, cfg.ranges[1].meters) end
    if (flags & F_ENCLOSED) ~= 0 and cfg.vehicleRange > 0 then meters = math.min(meters, cfg.vehicleRange) end
    return meters
end

--- Next speaking range. In the front seats of an emergency vehicle the vehicle loudspeaker is the last step.
function C.cycleRange()
    if not st.on then return end
    local count = #cfg.ranges
    local megaOk = cfg.megaphone > 0 and (flags & F_MEGA) ~= 0
    local mode = st.mode + 1
    if mode > count + (megaOk and 1 or 0) then mode = 1 end
    st.mode = mode   -- shown at once; the server confirms or corrects with pvoice:state
    TriggerServerEvent('pvoice:mode', mode)
    markerRadius = effectiveMeters(mode)
    markerUntil = GetGameTimer() + 1200
    if mode > count then notify(T.megaOn:format(math.floor(cfg.megaphone + 0.5)), 'info') end
    TriggerEvent('pvoice:client:mode', mode)
    pushHud()
end

RegisterCommand('pv_weite', function() C.cycleRange() end, false)
RegisterKeyMapping('pv_weite', T.keyRange, 'keyboard', user.keyRange or 'F11')

-- How far the new range reaches: a ring on the ground for a moment.
CreateThread(function()
    while true do
        if showMarker and GetGameTimer() < markerUntil then
            local pos = GetEntityCoords(PlayerPedId())
            DrawMarker(1, pos.x, pos.y, pos.z - 0.95, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, markerRadius * 2.0, markerRadius * 2.0, 0.3,
                167, 139, 250, 80, false, false, 2, false, nil, nil, false)
            Wait(0)
        else
            Wait(200)
        end
    end
end)

-- /funkton 0-100 (the command name can be changed: PaperVoiceConfig.sfxCommand)
RegisterCommand(user.sfxCommand or 'funkton', function(_, args)
    local percent = tonumber(args[1] or '')
    if percent then
        sfx = math.max(0, math.min(100, percent)) / 100.0
        SetResourceKvp('pv_sfx', tostring(sfx))
        if sfx <= 0 then static(false) else sound('permit') end
    end
    notify(T.sfx:format(math.floor(sfx * 100 + 0.5)), 'info')
end, false)

-- ---------------------------------------------------------------- surroundings

local WINDOWS = { 'window_lf', 'window_rf', 'window_lr', 'window_rr' }

-- Closed cabin: a roof, every side window up, every door shut. Then the voice stays in the vehicle.
local function enclosed(vehicle)
    local model = GetEntityModel(vehicle)
    if IsThisModelABike(model) or IsThisModelABicycle(model) or IsThisModelAQuadbike(model)
        or IsThisModelABoat(model) or IsThisModelAJetski(model) then return false end
    if not DoesVehicleHaveRoof(vehicle) then return false end
    if IsVehicleAConvertible(vehicle, false) and GetConvertibleRoofState(vehicle) ~= 0 then return false end
    for index, bone in ipairs(WINDOWS) do
        if GetEntityBoneIndexByName(vehicle, bone) ~= -1 and not IsVehicleWindowIntact(vehicle, index - 1) then return false end
    end
    for door = 0, 3 do
        if GetVehicleDoorAngleRatio(vehicle, door) > 0.1 then return false end
    end
    return true
end

-- Vehicle loudspeaker: driver or front passenger of an emergency vehicle.
local function megaSeat(ped, vehicle)
    if GetVehicleClass(vehicle) ~= 18 then return false end
    return GetPedInVehicleSeat(vehicle, -1) == ped or GetPedInVehicleSeat(vehicle, 0) == ped
end

local function readFlags()
    local ped = PlayerPedId()
    local vehicle = GetVehiclePedIsIn(ped, false)
    local f = 0
    if vehicle ~= 0 and enclosed(vehicle) then f = f | F_ENCLOSED end
    -- diving, or sitting in a vehicle that has gone under
    if IsPedSwimmingUnderWater(ped) or (vehicle ~= 0 and GetEntitySubmergedLevel(vehicle) >= 0.9) then f = f | F_UNDERWATER end
    local dead = gameDeath ~= 'ignore' and IsEntityDead(ped)
    if ext.weak or (dead and gameDeath == 'weak') then f = f | F_WEAK end
    if ext.hands or IsPedCuffed(ped) then f = f | F_HANDS end
    if vehicle ~= 0 and megaSeat(ped, vehicle) then f = f | F_MEGA end
    if ext.dead or (dead and gameDeath == 'dead') then f = f | F_DEAD end
    return f
end

CreateThread(function()
    local round = 0
    while true do
        Wait(150)
        if st.on then
            round = round + 1
            if round % 2 == 0 then
                flags = readFlags()
                if flags ~= sentFlags then
                    sentFlags = flags
                    TriggerServerEvent('pvoice:flags', flags)
                end
            end
            local now = NetworkIsPlayerTalking(PlayerId())
            talking = now == true or now == 1
            pushHud()
        end
    end
end)

-- Lips move while somebody speaks.
CreateThread(function()
    local moving = {}
    while true do
        Wait(250)
        if st.on then
            local me = GetEntityCoords(PlayerPedId())
            for _, player in ipairs(GetActivePlayers()) do
                local ped = GetPlayerPed(player)
                if ped ~= 0 and #(GetEntityCoords(ped) - me) < 30.0 then
                    local speaks = NetworkIsPlayerTalking(player)
                    speaks = speaks == true or speaks == 1
                    if speaks and not moving[player] then
                        moving[player] = true
                        PlayFacialAnim(ped, 'mic_chatter', 'mp_facial')
                    elseif not speaks and moving[player] then
                        moving[player] = nil
                        PlayFacialAnim(ped, 'mood_normal_1', 'facials@gen_male@variations@normal')
                    end
                elseif moving[player] then
                    moving[player] = nil
                end
            end
        end
    end
end)

-- Say hello once the session is up; repeat until the server engine answers (it may start later).
CreateThread(function()
    while not NetworkIsSessionStarted() do Wait(250) end
    Wait(1500)
    local tries = 0
    while not st.on and tries < 12 do
        TriggerServerEvent('pvoice:ready')
        tries = tries + 1
        Wait(5000)
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() and animOn then StopAnimTask(PlayerPedId(), RADIO_DICT, RADIO_ANIM, -4.0) end
end)

-- ---------------------------------------------------------------- API for integrations (client side)

--- Microphone off / on for nearby players and phone calls. Radio push-to-talk still works: pressing it is a decision.
function C.setMuted(on)
    st.muted = on == true
    if st.on then TriggerServerEvent('pvoice:mute', st.muted) end
    pushHud()
end

function C.isMuted() return st.muted end
function C.isOn() return st.on end

--- What the framework knows better than the game: 'weak' (downed), 'hands' (tied), 'dead' (unconscious, silent).
function C.setFlag(name, on)
    ext[name] = on and true or nil
end

function C.setSpeaker(on)
    if st.on then TriggerServerEvent('pvoice:speaker', on == true) end
end

function C.setRadioListen(on)
    if st.on then TriggerServerEvent('pvoice:listen', on == true) end
end

--- Only with clientRadio / clientCalls in the server configuration (pma-voice style).
function C.setRadioChannel(freq)
    if st.on then TriggerServerEvent('pvoice:radio', math.floor(tonumber(freq) or 0)) end
end

function C.setCallChannel(id)
    if st.on then TriggerServerEvent('pvoice:call', math.floor(tonumber(id) or 0)) end
end

--- Send the HUD state again (e.g. after the NUI page has finished loading).
function C.refresh()
    lastHud = nil
    pushHud()
end

function C.getState()
    return { on = st.on, mode = st.mode, range = st.range, radio = st.radio, call = st.call, muted = st.muted,
        transmitting = st.tx, receiving = rxCount > 0, speaker = st.speaker, talking = talking }
end
