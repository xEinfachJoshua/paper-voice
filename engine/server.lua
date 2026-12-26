-- Paper Voice · server engine
--
-- Proximity, radio and phone voice for FiveM for GTAV Enhanced, built on the server-side voice channel API
-- (CreateVoiceChannel, AddPlayerToVoiceChannel, SetPlayerMutedInVoiceChannel, SetPlayerVoiceProximityRange ...).
-- The server owns every channel. Clients only send wishes (range, push-to-talk, mute); the server decides.
--
-- This file is shared verbatim between rp-core (Paper RP) and the standalone resource "paper_voice"
-- (tools/voice-standalone.sh copies it). It depends on neither: integrations set the global table
-- PaperVoiceConfig before this file loads and then use the PaperVoice table or the exports at the bottom.
--
-- Realism rules live here, in one place:
--   * speaking range per speaker (whisper / normal / shout), capped inside a closed vehicle
--   * nobody speaks under water or while unconscious; a downed player only whispers
--   * radio is push-to-talk, one speaker per channel (talk permit like a digital trunked radio),
--     with a transmit time limit; no radio with tied hands
--   * phone calls are private channels; with the speaker on, people standing next to the phone listen in

PaperVoice = PaperVoice or {}
local V = PaperVoice
local RESOURCE = GetCurrentResourceName()

-- ---------------------------------------------------------------- configuration

local DEFAULTS = {
    enabled = true,
    -- Speaking ranges in metres, in the order the range key cycles through them.
    ranges = {
        { id = 'whisper', meters = 2.0 },
        { id = 'normal', meters = 8.0 },
        { id = 'shout', meters = 20.0 },
    },
    defaultRange = 2,
    vehicleRange = 3.0,        -- cap while sitting in a closed vehicle (windows up, doors shut); 0 = off
    megaphoneRange = 50.0,     -- vehicle loudspeaker of emergency vehicles, an extra step on the range key; 0 = off
    weakMode = 'whisper',      -- downed player: 'whisper' (only the shortest range), 'mute' or 'normal'
    weakRadio = false,         -- may a downed player still transmit on the radio?
    underwaterMute = true,     -- nobody speaks under water
    radioSingleTalker = true,  -- one speaker per channel; a second push-to-talk gets the busy tone
    radioMaxSeconds = 45,      -- transmit time limit; 0 = off
    radioHandsFree = false,    -- false: no radio with tied hands
    maxRadioChannel = 999,
    speakerRange = 3.0,        -- phone speaker: who stands this close listens in; 0 = off
    clientRadio = false,       -- may clients pick their radio channel themselves (pma-voice style, checked by addChannelCheck)?
    clientCalls = false,       -- may clients join a call channel themselves (pma-voice style)? Call ids are guessable: prefer the server export
    stateBags = false,         -- publish proximity / radioChannel / callChannel as player state bags (pma-voice names)
    locale = 'de',
    debug = false,
}

local cfg = {}
do
    local user = type(PaperVoiceConfig) == 'table' and PaperVoiceConfig or {}
    for key, value in pairs(DEFAULTS) do
        if user[key] ~= nil then cfg[key] = user[key] else cfg[key] = value end
    end
    local ranges = {}
    for _, r in ipairs(type(cfg.ranges) == 'table' and cfg.ranges or {}) do
        local meters = tonumber(type(r) == 'table' and r.meters or r)
        if meters then
            meters = math.max(0.5, math.min(100.0, meters)) + 0.0
            ranges[#ranges + 1] = { id = type(r) == 'table' and tostring(r.id or ('range' .. (#ranges + 1))) or ('range' .. (#ranges + 1)),
                meters = meters, label = type(r) == 'table' and r.label or nil }
        end
    end
    if #ranges == 0 then ranges = DEFAULTS.ranges end
    cfg.ranges = ranges
    cfg.defaultRange = math.max(1, math.min(#ranges, math.floor(tonumber(cfg.defaultRange) or 1)))
    cfg.vehicleRange = math.max(0.0, tonumber(cfg.vehicleRange) or 0.0) + 0.0
    cfg.megaphoneRange = math.max(0.0, math.min(150.0, tonumber(cfg.megaphoneRange) or 0.0)) + 0.0
    cfg.speakerRange = math.max(0.0, tonumber(cfg.speakerRange) or 0.0) + 0.0
    cfg.radioMaxSeconds = math.max(0, tonumber(cfg.radioMaxSeconds) or 0)
    cfg.maxRadioChannel = math.max(1, math.floor(tonumber(cfg.maxRadioChannel) or 999))
end
V.config = cfg

local MEGA = #cfg.ranges + 1   -- range index of the vehicle loudspeaker

-- What the client reports about its surroundings (bit flags, see client engine). All of them only restrict.
local F_ENCLOSED, F_UNDERWATER, F_WEAK, F_HANDS, F_MEGA, F_DEAD = 1, 2, 4, 8, 16, 32

-- ---------------------------------------------------------------- availability

local hasRange = type(SetPlayerVoiceProximityRange) == 'function'
local hasDeaf = type(SetPlayerDeafInVoiceChannel) == 'function'

local function log(message, ...)
    print(('[voice] ' .. message):format(...))
end
local function trace(message, ...)
    if cfg.debug then log(message, ...) end
end

do
    local missing = type(CreateVoiceChannel) ~= 'function' or type(DeleteVoiceChannel) ~= 'function'
        or type(AddPlayerToVoiceChannel) ~= 'function' or type(RemovePlayerFromVoiceChannel) ~= 'function'
        or type(SetPlayerMutedInVoiceChannel) ~= 'function'
    V.enabled = not missing and cfg.enabled ~= false
    if missing then
        log('OFF: this server build has no voice channel API. Paper Voice needs FiveM for GTAV Enhanced.')
    elseif cfg.enabled == false then
        log('OFF: disabled by configuration.')
    else
        local mumble = GetConvar('sv_mumble', 'false')
        if mumble == 'true' or mumble == '1' then
            log('WARNING: sv_mumble is on. With it, clients can join and listen to any channel. Remove "setr sv_mumble true" from server.cfg.')
        end
        log('ready (%s). Ranges: %s', hasRange and 'one proximity channel, range per speaker' or 'one proximity channel per range (older server build)',
            (function()
                local parts = {}
                for _, r in ipairs(cfg.ranges) do parts[#parts + 1] = ('%s %.1f m'):format(r.id, r.meters) end
                return table.concat(parts, ', ')
            end)())
    end
end

-- ---------------------------------------------------------------- channel pool
-- Channel ids are a limited resource (65535) and nothing says freed ids come back, so empty channels are
-- kept and reused instead of deleted. Everything created here is deleted when the resource stops.

local owned = {}   -- channel id → pool key
local free = {}    -- pool key → list of empty channel ids

local function acquire(mode, distance)
    local key = ('%d:%.1f'):format(mode, distance)
    local list = free[key]
    if list and #list > 0 then return table.remove(list) end
    local id = CreateVoiceChannel(mode, distance + 0.0)
    if type(id) ~= 'number' or id < 0 or id >= 65535 then
        log('no voice channel left (mode %d)', mode)
        return nil
    end
    owned[id] = key
    return id
end

local function release(id)
    local key = id and owned[id]
    if not key then return end
    free[key] = free[key] or {}
    table.insert(free[key], id)
end

-- Some server builds return nothing from AddPlayerToVoiceChannel; only an explicit false / 0 means "not connected yet".
local function join(channel, src)
    local result = AddPlayerToVoiceChannel(channel, src)
    return result ~= false and result ~= 0
end

AddEventHandler('onResourceStop', function(name)
    if name ~= RESOURCE then return end
    for id in pairs(owned) do pcall(DeleteVoiceChannel, id) end
end)

-- ---------------------------------------------------------------- players

local players = {}   -- server id → state
local rooms = {}     -- routing bucket → proximity room
local radios = {}    -- frequency → radio
local calls = {}     -- call id → call

local function now() return GetGameTimer() end
local function has(p, flag) return (p.flags & flag) ~= 0 end
local function online(src) return GetPlayerName(tostring(src)) ~= nil end

local function ensure(src)
    src = tonumber(src)
    if not src or src <= 0 then return nil end
    local p = players[src]
    if not p then
        p = { src = src, mode = cfg.defaultRange, flags = 0, micMuted = false, serverMuted = false, blocked = {},
            radio = 0, wantRadio = 0, radioListen = true, tx = false, txSince = 0,
            call = nil, wantCall = nil, speaker = false, range = 0.0, window = 0, events = 0, bags = {} }
        players[src] = p
    end
    return p
end

local function allow(p)
    local t = now()
    if t - p.window > 2000 then p.window = t; p.events = 0 end
    p.events = p.events + 1
    return p.events <= 40
end

local function snapshot(p)
    return { mode = p.mode, range = p.range, radio = p.radio, call = p.call ~= nil, muted = p.micMuted, serverMuted = p.serverMuted,
        tx = p.tx, listen = p.radioListen, speaker = p.speaker, ready = p.room ~= nil }
end

local function setBag(p, key, value, signature)
    if p.bags[key] == signature then return end
    p.bags[key] = signature
    Player(p.src).state:set(key, value, true)
end

local function sync(p)
    if p.gone then return end
    TriggerClientEvent('pvoice:state', p.src, snapshot(p))
    if cfg.stateBags then
        local range = cfg.ranges[p.mode]
        setBag(p, 'proximity', { index = p.mode, distance = p.range, mode = range and range.id or 'megaphone' }, p.mode .. ':' .. p.range)
        setBag(p, 'radioChannel', p.radio, p.radio)
        setBag(p, 'callChannel', p.call or 0, tostring(p.call or 0))
    end
end

-- ---------------------------------------------------------------- who is heard how far

local function silenced(p)
    if p.serverMuted or has(p, F_DEAD) then return true end
    if cfg.underwaterMute and has(p, F_UNDERWATER) then return true end
    if has(p, F_WEAK) and cfg.weakMode == 'mute' then return true end
    return next(p.blocked) ~= nil
end

-- Metres the player is heard right now; 0 = nobody hears them.
local function proximityRange(p)
    if p.micMuted or silenced(p) then return 0.0 end
    if p.mode == MEGA then return cfg.megaphoneRange end
    local range = (cfg.ranges[p.mode] or cfg.ranges[cfg.defaultRange]).meters
    if has(p, F_WEAK) and cfg.weakMode == 'whisper' then range = math.min(range, cfg.ranges[1].meters) end
    if cfg.vehicleRange > 0 and has(p, F_ENCLOSED) then range = math.min(range, cfg.vehicleRange) end
    return range
end

-- Without the per-speaker range native every distance gets its own spatial channel per room.
local distances = {}
do
    local seen = {}
    local function add(d) if d > 0 and not seen[d] then seen[d] = true; distances[#distances + 1] = d end end
    for _, r in ipairs(cfg.ranges) do add(r.meters) end
    add(cfg.vehicleRange)
    add(cfg.megaphoneRange)
end
local maxDistance = 0.0
for _, d in ipairs(distances) do maxDistance = math.max(maxDistance, d) end

local function applyProximity(p)
    local room = p.room
    if not room or p.gone then return end
    local range = proximityRange(p)
    if hasRange then
        if range > 0 then SetPlayerVoiceProximityRange(p.src, range + 0.0) end
        SetPlayerMutedInVoiceChannel(room.channel, p.src, range <= 0)
    else
        for distance, channel in pairs(room.channels) do
            SetPlayerMutedInVoiceChannel(channel, p.src, distance ~= range)
        end
    end
    p.range = range
end

local function leaveRoom(p)
    local room = p.room
    if not room then return end
    p.room = nil
    if not p.gone then
        if hasRange then RemovePlayerFromVoiceChannel(room.channel, p.src)
        else for _, channel in pairs(room.channels) do RemovePlayerFromVoiceChannel(channel, p.src) end end
    end
    room.count = room.count - 1
    if room.count <= 0 and room.bucket ~= 0 then
        -- instance is empty: hand the channels back (bucket 0, the open world, keeps its room)
        if hasRange then release(room.channel)
        else for _, channel in pairs(room.channels) do release(channel) end end
        rooms[room.bucket] = nil
    end
end

local function roomOf(bucket)
    local room = rooms[bucket]
    if room then return room end
    room = { bucket = bucket, count = 0 }
    if hasRange then
        room.channel = acquire(1, maxDistance)
        if not room.channel then return nil end
    else
        room.channels = {}
        for _, distance in ipairs(distances) do
            local channel = acquire(1, distance)
            if not channel then
                for _, made in pairs(room.channels) do release(made) end
                return nil
            end
            room.channels[distance] = channel
        end
    end
    rooms[bucket] = room
    return room
end

-- Players in different routing buckets (instances) never hear each other: one room per bucket.
local function joinRoom(p, bucket)
    leaveRoom(p)
    local room = roomOf(bucket)
    if not room then return false end
    local ok = true
    if hasRange then
        ok = join(room.channel, p.src)
    else
        for _, channel in pairs(room.channels) do ok = join(channel, p.src) and ok end
        if not ok then for _, channel in pairs(room.channels) do RemovePlayerFromVoiceChannel(channel, p.src) end end
    end
    if not ok then return false end   -- voice connection not up yet: the tick tries again
    room.count = room.count + 1
    p.room = room
    p.bucket = bucket
    applyProximity(p)
    return true
end

-- ---------------------------------------------------------------- radio

local function stopTx(p, reason)
    if not p.tx then return end
    p.tx = false
    local radio = radios[p.radio]
    if radio then
        radio.talkers[p.src] = nil
        if not p.gone then SetPlayerMutedInVoiceChannel(radio.channel, p.src, true) end
        for member in pairs(radio.members) do
            if member ~= p.src then TriggerClientEvent('pvoice:rx', member, radio.freq, p.src, false) end
        end
    end
    if not p.gone then
        TriggerClientEvent('pvoice:tx', p.src, false, reason or '')
        sync(p)
    end
end

local function canTransmit(p)
    if p.radio <= 0 then return false, 'off' end
    if silenced(p) then return false, 'blocked' end
    if has(p, F_WEAK) and not cfg.weakRadio and cfg.weakMode ~= 'normal' then return false, 'blocked' end
    if has(p, F_HANDS) and not cfg.radioHandsFree then return false, 'hands' end
    if V.canTransmit and V.canTransmit(p.src, p.radio) == false then return false, 'denied' end
    return true
end

local function startTx(p)
    if p.tx then return end
    local ok, reason = canTransmit(p)
    local radio = radios[p.radio]
    if ok and not radio then ok, reason = false, 'off' end
    if ok and cfg.radioSingleTalker and next(radio.talkers) ~= nil then ok, reason = false, 'busy' end
    if not ok then
        TriggerClientEvent('pvoice:tx', p.src, false, reason)
        return
    end
    radio.talkers[p.src] = true
    p.tx = true
    p.txSince = now()
    SetPlayerMutedInVoiceChannel(radio.channel, p.src, false)
    TriggerClientEvent('pvoice:tx', p.src, true, '')
    for member in pairs(radio.members) do
        if member ~= p.src then TriggerClientEvent('pvoice:rx', member, radio.freq, p.src, true) end
    end
    sync(p)
end

local function leaveRadio(p)
    if p.radio <= 0 then return end
    stopTx(p, 'left')
    local radio = radios[p.radio]
    p.radio = 0
    if not radio then return end
    radio.members[p.src] = nil
    radio.count = radio.count - 1
    if not p.gone then RemovePlayerFromVoiceChannel(radio.channel, p.src) end
    if radio.count <= 0 then
        release(radio.channel)
        radios[radio.freq] = nil
    end
end

local function enterRadio(p, freq)
    leaveRadio(p)
    if freq <= 0 then return true end
    local radio = radios[freq]
    if not radio then
        local channel = acquire(0, 0.0)
        if not channel then return false end
        radio = { freq = freq, channel = channel, members = {}, talkers = {}, count = 0 }
        radios[freq] = radio
    end
    if not join(radio.channel, p.src) then
        if radio.count <= 0 then release(radio.channel); radios[freq] = nil end
        return false
    end
    -- everybody listens, nobody transmits until the server grants push-to-talk
    SetPlayerMutedInVoiceChannel(radio.channel, p.src, true)
    if hasDeaf and not p.radioListen then SetPlayerDeafInVoiceChannel(radio.channel, p.src, true) end
    radio.members[p.src] = true
    radio.count = radio.count + 1
    p.radio = freq
    -- the client has to know its frequency before it hears that somebody is already transmitting
    sync(p)
    for talker in pairs(radio.talkers) do TriggerClientEvent('pvoice:rx', p.src, freq, talker, true) end
    return true
end

-- ---------------------------------------------------------------- phone calls

local function applyCall(p)
    local call = p.call ~= nil and calls[p.call]
    if not call or p.gone then return end
    SetPlayerMutedInVoiceChannel(call.channel, p.src, p.micMuted or silenced(p))
end

local function leaveCall(p)
    local id = p.call
    if id == nil then return end
    p.call = nil
    p.speaker = false
    local call = calls[id]
    if not call then return end
    call.members[p.src] = nil
    call.count = call.count - 1
    if not p.gone then RemovePlayerFromVoiceChannel(call.channel, p.src) end
    if call.count <= 0 then
        for guest in pairs(call.guests) do
            if online(guest) then RemovePlayerFromVoiceChannel(call.channel, guest) end
        end
        release(call.channel)
        calls[id] = nil
    end
end

local function enterCall(p, id)
    leaveCall(p)
    if id == nil then return true end
    local call = calls[id]
    if not call then
        local channel = acquire(0, 0.0)
        if not channel then return false end
        call = { id = id, channel = channel, members = {}, guests = {}, count = 0 }
        calls[id] = call
    end
    if call.guests[p.src] then
        call.guests[p.src] = nil
        RemovePlayerFromVoiceChannel(call.channel, p.src)
    end
    if not join(call.channel, p.src) then
        if call.count <= 0 then release(call.channel); calls[id] = nil end
        return false
    end
    call.members[p.src] = true
    call.count = call.count + 1
    p.call = id
    applyCall(p)
    return true
end

-- Phone speaker: whoever stands next to a phone on speaker hears the call (listen only).
local function updateSpeakers()
    for _, call in pairs(calls) do
        local want = {}
        if cfg.speakerRange > 0 then
            for member in pairs(call.members) do
                local host = players[member]
                if host and host.speaker and not host.gone then
                    local at = GetEntityCoords(GetPlayerPed(tostring(member)))
                    for src, p in pairs(players) do
                        if not call.members[src] and not want[src] and not p.gone and p.bucket == host.bucket then
                            if #(at - GetEntityCoords(GetPlayerPed(tostring(src)))) <= cfg.speakerRange then want[src] = true end
                        end
                    end
                end
            end
        end
        for src in pairs(call.guests) do
            if not want[src] then
                if online(src) then RemovePlayerFromVoiceChannel(call.channel, src) end
                call.guests[src] = nil
            end
        end
        for src in pairs(want) do
            if not call.guests[src] and join(call.channel, src) then
                SetPlayerMutedInVoiceChannel(call.channel, src, true)
                call.guests[src] = true
            end
        end
    end
end

-- ---------------------------------------------------------------- applying changes

local function applyAll(p)
    applyProximity(p)
    applyCall(p)
    if p.tx and not canTransmit(p) then stopTx(p, 'blocked') end
end

local function megaAllowed(p)
    if cfg.megaphoneRange <= 0 or not has(p, F_MEGA) then return false end
    local ped = GetPlayerPed(tostring(p.src))
    if not ped or ped == 0 or GetVehiclePedIsIn(ped, false) == 0 then return false end
    return not (V.canMegaphone and V.canMegaphone(p.src) == false)
end

local function setMode(p, index)
    index = math.floor(tonumber(index) or 0)
    if index == MEGA then
        if not megaAllowed(p) then return false end
    elseif index < 1 or index > #cfg.ranges then
        return false
    end
    p.mode = index
    applyProximity(p)
    sync(p)
    return true
end

-- Bring the real channel membership in line with what is wanted. Runs every second for everybody, so a
-- client whose voice connection came up late, or who changed instance, is picked up without extra events.
local function reconcile(p)
    local bucket = GetPlayerRoutingBucket(tostring(p.src)) or 0
    local changed = false
    if not p.room or p.bucket ~= bucket then changed = joinRoom(p, bucket) or changed end
    if p.radio ~= p.wantRadio then changed = enterRadio(p, p.wantRadio) or changed end
    if p.call ~= p.wantCall then changed = enterCall(p, p.wantCall) or changed end
    if changed then sync(p) end
end

local function cleanup(p)
    p.gone = true
    leaveRadio(p)
    leaveCall(p)
    for _, call in pairs(calls) do call.guests[p.src] = nil end
    leaveRoom(p)
end

local function clientConfig()
    local ranges = {}
    for i, r in ipairs(cfg.ranges) do ranges[i] = { id = r.id, meters = r.meters, label = r.label } end
    return { ranges = ranges, megaphone = cfg.megaphoneRange, vehicleRange = cfg.vehicleRange, weakMode = cfg.weakMode,
        underwaterMute = cfg.underwaterMute, clientRadio = cfg.clientRadio, clientCalls = cfg.clientCalls,
        maxRadioChannel = cfg.maxRadioChannel, speaker = cfg.speakerRange > 0, locale = cfg.locale }
end

-- ---------------------------------------------------------------- lifecycle

AddEventHandler('playerJoining', function()
    if V.enabled then ensure(source) end
end)

AddEventHandler('playerDropped', function()
    local p = players[tonumber(source)]
    if not p then return end
    cleanup(p)
    players[p.src] = nil
end)

CreateThread(function()
    if not V.enabled then return end
    Wait(500)
    for _, id in ipairs(GetPlayers()) do ensure(id) end
    while true do
        Wait(1000)
        local t = now()
        for src, p in pairs(players) do
            if not online(src) then
                cleanup(p)
                players[src] = nil
            else
                local ok, err = pcall(reconcile, p)
                if not ok then trace('reconcile %d: %s', src, tostring(err)) end
                if p.tx and cfg.radioMaxSeconds > 0 and t - p.txSince > cfg.radioMaxSeconds * 1000 then stopTx(p, 'timeout') end
                if p.mode == MEGA and not megaAllowed(p) then setMode(p, cfg.defaultRange) end
            end
        end
        local ok, err = pcall(updateSpeakers)
        if not ok then trace('speakers: %s', tostring(err)) end
    end
end)

-- ---------------------------------------------------------------- wishes from the client

local function from(src)
    if not V.enabled then return nil end
    local p = ensure(src)
    if not p or p.gone or not allow(p) then return nil end
    return p
end

-- Client script is up (first spawn or resource restart): start clean, the tick rebuilds everything.
RegisterNetEvent('pvoice:ready', function()
    local src = source
    if not V.enabled then
        TriggerClientEvent('pvoice:config', src, false)
        return
    end
    local p = from(src)
    if not p then return end
    stopTx(p)
    local radio, call = p.wantRadio, p.wantCall
    leaveRadio(p)
    leaveCall(p)
    leaveRoom(p)
    p.wantRadio, p.wantCall = radio, call
    TriggerClientEvent('pvoice:config', src, clientConfig())
    pcall(reconcile, p)
    sync(p)
end)

RegisterNetEvent('pvoice:mode', function(index)
    local p = from(source)
    if p and not setMode(p, index) then sync(p) end
end)

RegisterNetEvent('pvoice:flags', function(flags)
    local p = from(source)
    flags = math.floor(tonumber(flags) or -1)
    if not p or flags < 0 or flags > 63 or flags == p.flags then return end
    p.flags = flags
    if p.mode == MEGA and not megaAllowed(p) then p.mode = cfg.defaultRange end
    applyAll(p)
    sync(p)
end)

RegisterNetEvent('pvoice:mute', function(on)
    local p = from(source)
    if not p then return end
    p.micMuted = on == true
    applyAll(p)
    sync(p)
end)

RegisterNetEvent('pvoice:ptt', function(on)
    local p = from(source)
    if not p then return end
    if on == true then startTx(p) else stopTx(p) end
end)

RegisterNetEvent('pvoice:listen', function(on)
    local p = from(source)
    if p then V.setRadioListen(p.src, on == true) end
end)

RegisterNetEvent('pvoice:speaker', function(on)
    local p = from(source)
    if not p or p.call == nil or cfg.speakerRange <= 0 then return end
    p.speaker = on == true
    sync(p)
end)

-- pma-voice style: the client asks for a channel, the channel checks decide. Off unless configured.
V.channelChecks = {}

RegisterNetEvent('pvoice:radio', function(freq)
    local p = from(source)
    freq = math.floor(tonumber(freq) or -1)
    if not p or not cfg.clientRadio or freq < 0 or freq > cfg.maxRadioChannel then return end
    local check = V.channelChecks[freq]
    if freq > 0 and check then
        local ok, allowed = pcall(check, p.src)
        if not ok or not allowed then
            TriggerClientEvent('pvoice:tx', p.src, false, 'denied')
            sync(p)
            return
        end
    end
    V.setPlayerRadio(p.src, freq)
end)

RegisterNetEvent('pvoice:call', function(id)
    local p = from(source)
    id = math.floor(tonumber(id) or -1)
    if not p or not cfg.clientCalls or id < 0 or id > 1000000 then return end
    V.setPlayerCall(p.src, id)
end)

-- ---------------------------------------------------------------- API for integrations (server side)

local function normalizeCall(id)
    if id == nil or id == false or id == 0 or id == '' or id == '0' then return nil end
    return tonumber(id) or tostring(id)
end

--- Put a player on a radio frequency (0 = radio off). The caller decides who may: there is no further check.
function V.setPlayerRadio(src, freq)
    freq = math.floor(tonumber(freq) or 0)
    -- "radio off" for somebody who has already left must not bring their entry back
    local p = V.enabled and (players[tonumber(src) or -1] or (freq > 0 and ensure(src)))
    if not p then return freq == 0 end
    if freq < 0 or freq > cfg.maxRadioChannel then return false end
    p.wantRadio = freq
    if p.radio ~= freq then
        enterRadio(p, freq)   -- if the voice connection is not up yet, the tick retries
        sync(p)
    end
    return true
end

--- Put a player into a call (any id; all players with the same id talk to each other). 0 / nil = hang up.
function V.setPlayerCall(src, id)
    local want = normalizeCall(id)
    local p = V.enabled and (players[tonumber(src) or -1] or (want ~= nil and ensure(src)))
    if not p then return want == nil end
    p.wantCall = want
    if p.call ~= p.wantCall then
        enterCall(p, p.wantCall)
        sync(p)
    end
    return true
end

--- Phone speaker on or off for a player who is in a call.
function V.setCallSpeaker(src, on)
    local p = players[tonumber(src) or -1]
    if not p or p.call == nil then return false end
    p.speaker = on == true
    sync(p)
    return true
end

--- Server mute (admin, jail, ...): nobody hears the player anywhere, radio included.
function V.setPlayerMuted(src, on)
    local p = V.enabled and ensure(src)
    if not p then return false end
    p.serverMuted = on == true
    applyAll(p)
    sync(p)
    return true
end

--- Named block, e.g. setPlayerBlocked(id, 'gagged', true). While any block is set the player is silent.
function V.setPlayerBlocked(src, reason, on)
    local p = V.enabled and ensure(src)
    if not p or type(reason) ~= 'string' or reason == '' then return false end
    p.blocked[reason] = on and true or nil
    applyAll(p)
    sync(p)
    return true
end

--- Radio reception on or off (the player stays on the frequency and may still transmit).
function V.setRadioListen(src, on)
    local p = V.enabled and ensure(src)
    if not p or not hasDeaf then return false end
    p.radioListen = on == true
    local radio = radios[p.radio]
    if radio then SetPlayerDeafInVoiceChannel(radio.channel, p.src, not p.radioListen) end
    sync(p)
    return true
end

function V.getPlayerState(src)
    local p = players[tonumber(src) or -1]
    return p and snapshot(p) or nil
end

--- { [serverId] = isTalking } like pma-voice.
function V.getPlayersInRadioChannel(freq)
    local list = {}
    local radio = radios[math.floor(tonumber(freq) or 0)]
    if radio then for member in pairs(radio.members) do list[member] = radio.talkers[member] == true end end
    return list
end

--- pma-voice style check for client-chosen channels: cb(source) → true / false. Only used with clientRadio.
function V.addChannelCheck(freq, cb)
    freq = math.floor(tonumber(freq) or 0)
    if freq > 0 and (type(cb) == 'function' or type(cb) == 'table') then V.channelChecks[freq] = cb end
end

function V.removeChannelCheck(freq)
    V.channelChecks[math.floor(tonumber(freq) or 0)] = nil
end

exports('setPlayerRadio', V.setPlayerRadio)
exports('setPlayerCall', V.setPlayerCall)
exports('setCallSpeaker', V.setCallSpeaker)
exports('setPlayerMuted', V.setPlayerMuted)
exports('setPlayerBlocked', V.setPlayerBlocked)
exports('setRadioListen', V.setRadioListen)
exports('getPlayerState', V.getPlayerState)
exports('getPlayersInRadioChannel', V.getPlayersInRadioChannel)
exports('addChannelCheck', V.addChannelCheck)
exports('removeChannelCheck', V.removeChannelCheck)
