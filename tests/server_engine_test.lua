-- Test der Sprach-Engine (server/voice_engine.lua) ohne FiveM: Die Server-Funktionen sind nachgebaut, die Engine
-- läuft unverändert. Aufruf aus dem Projektordner, mit Lua 5.3 oder neuer:
--     lua tests/voice/server_engine_test.lua            (neuer Server: Reichweite je Sprecher)
--     lua tests/voice/server_engine_test.lua kanaele    (älterer Server: ein Kanal je Reichweite)
-- In der eigenständigen Ressource paper_voice aus deren Ordner: lua tests/server_engine_test.lua
local legacy = arg and arg[1] == 'kanaele'

-- ---------------------------------------------------------------- nachgebautes FiveM
local time = 0
local names, buckets, positions, inVehicle, notReady = {}, {}, {}, {}, {}
local channels, nextChannel, ranges = {}, 0, {}
local handlers, threads, sent = {}, {}, {}

function GetCurrentResourceName() return 'test' end
function GetConvar(_, default) return default end
function GetGameTimer() return time end
function GetPlayerName(src) return names[tonumber(src)] end
function GetPlayers() local list = {} for id in pairs(names) do list[#list + 1] = tostring(id) end return list end
function GetPlayerRoutingBucket(src) return buckets[tonumber(src)] or 0 end
function GetPlayerPed(src) return tonumber(src) end
function GetVehiclePedIsIn(ped) return inVehicle[ped] and 1 or 0 end

local Vec = {}
Vec.__index = Vec
Vec.__sub = function(a, b) return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = a.z - b.z }, Vec) end
Vec.__len = function(a) return math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z) end
function GetEntityCoords(ped) local p = positions[ped] or { 0, 0, 0 } return setmetatable({ x = p[1], y = p[2], z = p[3] }, Vec) end

function CreateVoiceChannel(mode, distance)
    local id = nextChannel
    nextChannel = nextChannel + 1
    channels[id] = { mode = mode, distance = distance, members = {} }
    return id
end
function DeleteVoiceChannel(id) channels[id] = nil end
function AddPlayerToVoiceChannel(id, src)
    assert(channels[id], 'Kanal gibt es nicht')
    if notReady[src] then return false end
    channels[id].members[src] = { muted = false, deaf = false }   -- erneutes Hinzufügen setzt zurück, wie beim echten Server
    return true
end
function RemovePlayerFromVoiceChannel(id, src) assert(channels[id], 'Kanal gibt es nicht') channels[id].members[src] = nil end
function SetPlayerMutedInVoiceChannel(id, src, muted)
    local member = assert(channels[id], 'Kanal gibt es nicht').members[src]
    assert(member, 'stumm schalten: Spieler ' .. tostring(src) .. ' ist nicht im Kanal ' .. id)
    member.muted = muted
end
function SetPlayerDeafInVoiceChannel(id, src, deaf)
    local member = assert(channels[id]).members[src]
    assert(member, 'taub schalten: Spieler ist nicht im Kanal')
    member.deaf = deaf
end
if not legacy then function SetPlayerVoiceProximityRange(src, range) ranges[src] = range return 1 end end

function Player() return { state = { set = function() end } } end
exports = setmetatable({}, { __call = function() end })
function RegisterNetEvent(name, fn) handlers[name] = handlers[name] or {} table.insert(handlers[name], fn) end
AddEventHandler = RegisterNetEvent
function TriggerEvent() end
function TriggerClientEvent(name, src, ...) sent[#sent + 1] = { name = name, to = src, args = { ... } } end
function CreateThread(fn) threads[#threads + 1] = { co = coroutine.create(fn), at = 0 } end
function Wait(ms) coroutine.yield(ms) end
_G.print = (function(real) return function(...) if os.getenv('VOICE_TEST_LOG') then real(...) end end end)(print)

local function emit(name, src, ...)
    source = src
    for _, fn in ipairs(handlers[name] or {}) do fn(...) end
end

local function advance(ms)
    local stop = time + ms
    while true do
        local soonest
        for _, t in ipairs(threads) do
            if coroutine.status(t.co) ~= 'dead' and t.at <= stop and (not soonest or t.at < soonest.at) then soonest = t end
        end
        if not soonest then break end
        time = math.max(time, soonest.at)
        local ok, wait = coroutine.resume(soonest.co)
        assert(ok, wait)
        soonest.at = time + (tonumber(wait) or 0)
    end
    time = stop
end

-- ---------------------------------------------------------------- Engine laden
PaperVoiceConfig = { speakerRange = 3.0, radioMaxSeconds = 45 }
-- im Projekt liegt die Engine unter src/…, in der eigenständigen Ressource unter engine/
local function exists(path) local f = io.open(path) if f then f:close() return true end return false end
dofile(exists('engine/server.lua') and 'engine/server.lua' or 'src/RpServer.Adapters.FiveM/server/voice_engine.lua')
local V = PaperVoice
assert(V.enabled, 'Engine sollte laufen')

-- ---------------------------------------------------------------- Helfer
local checks = 0
local function expect(condition, what)
    checks = checks + 1
    if not condition then error('FEHLER: ' .. what, 2) end
end

local function connect(src, x)
    names[src] = 'Spieler ' .. src
    positions[src] = { x or 0, 0, 0 }
    emit('playerJoining', src)
end

-- Wie weit ist der Spieler in der Nähe zu hören? 0 = gar nicht.
local function heard(src)
    local best = 0
    for _, ch in pairs(channels) do
        local m = ch.members[src]
        if ch.mode == 1 and m and not m.muted then
            best = math.max(best, legacy and ch.distance or math.min(ch.distance, ranges[src] or ch.distance))
        end
    end
    return best
end

-- Nicht-räumliche Kanäle (Funk, Anruf), in denen der Spieler ist: Liste von { id, muted }
local function flat(src)
    local list = {}
    for id, ch in pairs(channels) do
        if ch.mode == 0 and ch.members[src] then list[#list + 1] = { id = id, muted = ch.members[src].muted } end
    end
    return list
end

local function lastEvent(name, to)
    for i = #sent, 1, -1 do
        if sent[i].name == name and sent[i].to == to then return sent[i].args end
    end
end

local function sameRoom(a, b)
    for _, ch in pairs(channels) do
        if ch.mode == 1 and ch.members[a] and ch.members[b] then return true end
    end
    return false
end

-- ---------------------------------------------------------------- Ablauf
connect(1, 0)
connect(2, 2)
advance(2500)
expect(heard(1) == 8.0 and heard(2) == 8.0, 'Vorgabe ist Normal, 8 m')
expect(sameRoom(1, 2), 'beide im selben Raum')

-- Sprechweite
emit('pvoice:mode', 1, 3)
expect(heard(1) == 20.0, 'Rufen: 20 m')
emit('pvoice:mode', 1, 4)
expect(heard(1) == 20.0 and V.getPlayerState(1).mode == 3, 'Außenlautsprecher ohne Einsatzfahrzeug wird abgelehnt')
emit('pvoice:mode', 1, 99)
expect(V.getPlayerState(1).mode == 3, 'ungültige Sprechweite wird abgelehnt')

-- Umgebung: geschlossenes Fahrzeug, unter Wasser, am Boden
emit('pvoice:flags', 1, 1)
expect(heard(1) == 3.0, 'im geschlossenen Fahrzeug höchstens 3 m')
emit('pvoice:flags', 1, 2)
expect(heard(1) == 0, 'unter Wasser ist niemand zu hören')
emit('pvoice:flags', 1, 4)
expect(heard(1) == 2.0, 'am Boden nur Flüstern')
emit('pvoice:flags', 1, 0)
expect(heard(1) == 20.0, 'danach wieder Rufen')

-- Außenlautsprecher: vorn im Einsatzfahrzeug
inVehicle[1] = true
emit('pvoice:flags', 1, 16 + 1)
emit('pvoice:mode', 1, 4)
expect(heard(1) == 50.0, 'Außenlautsprecher: 50 m, auch bei geschlossenem Fahrzeug')
inVehicle[1] = nil
emit('pvoice:flags', 1, 0)
expect(heard(1) == 8.0, 'ausgestiegen: zurück auf Normal')

-- Mikro stumm
emit('pvoice:mute', 1, true)
expect(heard(1) == 0, 'Mikro aus')
emit('pvoice:mute', 1, false)
expect(heard(1) == 8.0, 'Mikro an')

-- Funk: einer spricht, der zweite bekommt den Besetztton
V.setPlayerRadio(1, 5)
V.setPlayerRadio(2, 5)
expect(#flat(1) == 1 and flat(1)[1].muted and flat(2)[1].muted, 'im Funkkanal hören alle, niemand sendet')
expect(flat(1)[1].id == flat(2)[1].id, 'gleiche Frequenz, gleicher Kanal')
emit('pvoice:ptt', 1, true)
expect(not flat(1)[1].muted and flat(2)[1].muted, 'Funktaste: nur der Sprecher sendet')
expect(lastEvent('pvoice:tx', 1)[1] == true, 'Sprecher bekommt die Freigabe')
expect(lastEvent('pvoice:rx', 2)[3] == true, 'der andere hört, dass jemand funkt')
emit('pvoice:ptt', 2, true)
expect(flat(2)[1].muted and lastEvent('pvoice:tx', 2)[2] == 'busy', 'zweiter Sprecher: belegt')
emit('pvoice:mute', 1, true)
expect(not flat(1)[1].muted, 'Mikro stumm beendet keine Durchsage')
emit('pvoice:mute', 1, false)
emit('pvoice:ptt', 1, false)
expect(flat(1)[1].muted and lastEvent('pvoice:rx', 2)[3] == false, 'Taste los: Durchsage zu Ende')
emit('pvoice:ptt', 2, true)
expect(not flat(2)[1].muted, 'jetzt darf der zweite')
emit('pvoice:ptt', 2, false)

-- Sendezeit
emit('pvoice:ptt', 1, true)
advance(47000)
expect(flat(1)[1].muted and lastEvent('pvoice:tx', 1)[2] == 'timeout', 'nach 45 s endet die Durchsage von selbst')

-- gefesselt, unter Wasser
emit('pvoice:flags', 1, 8)
emit('pvoice:ptt', 1, true)
expect(flat(1)[1].muted and lastEvent('pvoice:tx', 1)[2] == 'hands', 'gefesselt: kein Funk')
emit('pvoice:flags', 1, 0)
emit('pvoice:ptt', 1, true)
emit('pvoice:flags', 1, 2)
expect(flat(1)[1].muted, 'taucht der Sprecher unter, endet die Durchsage')
emit('pvoice:flags', 1, 0)

-- Kanal selbst wählen ist aus
emit('pvoice:radio', 2, 9)
expect(V.getPlayerState(2).radio == 5, 'Client darf den Funkkanal nicht selbst setzen')

-- Funk aus
V.setPlayerRadio(1, 0)
V.setPlayerRadio(2, 0)
expect(#flat(1) == 0 and #flat(2) == 0, 'Funk aus: aus dem Kanal')

-- Anruf mit Lautsprecher
connect(3, 1)
advance(1500)
V.setPlayerCall(1, 77)
V.setPlayerCall(2, 77)
expect(#flat(1) == 1 and not flat(1)[1].muted and not flat(2)[1].muted, 'Anruf: beide sprechen')
local callChannel = flat(1)[1].id
emit('pvoice:call', 3, 77)
expect(#flat(3) == 0, 'Client darf sich nicht selbst in einen Anruf setzen')
emit('pvoice:speaker', 1, true)
advance(1500)
expect(#flat(3) == 1 and flat(3)[1].muted, 'Lautsprecher: wer daneben steht, hört mit und spricht nicht hinein')
positions[3] = { 30, 0, 0 }
advance(1500)
expect(#flat(3) == 0, 'weggegangen: hört nicht mehr mit')
emit('pvoice:mute', 1, true)
expect(flat(1)[1].muted, 'Mikro stumm gilt auch im Anruf')
emit('pvoice:mute', 1, false)
V.setPlayerCall(1, 0)
V.setPlayerCall(2, 0)
expect(#flat(1) == 0 and #flat(2) == 0, 'aufgelegt')
V.setPlayerRadio(3, 12)
expect(flat(3)[1].id == callChannel, 'freie Kanäle werden wiederverwendet, nicht neu angelegt')
V.setPlayerRadio(3, 0)

-- Instanz (Routing-Bucket)
buckets[2] = 7
advance(1500)
expect(not sameRoom(1, 2) and heard(2) == 8.0, 'andere Instanz: eigener Raum')
buckets[2] = nil
advance(1500)
expect(sameRoom(1, 2), 'zurück in der offenen Welt')

-- Sprachverbindung kommt später
notReady[4] = true
connect(4, 5)
V.setPlayerRadio(4, 3)
advance(2500)
expect(heard(4) == 0 and #flat(4) == 0, 'noch nicht verbunden: in keinem Kanal')
notReady[4] = nil
advance(1500)
expect(heard(4) == 8.0 and #flat(4) == 1, 'verbunden: Raum und gewünschter Funkkanal werden nachgeholt')

-- Server-Stumm und benannte Sperre
V.setPlayerMuted(4, true)
emit('pvoice:ptt', 4, true)
expect(heard(4) == 0 and flat(4)[1].muted, 'Server-Stumm: weder Nähe noch Funk')
V.setPlayerMuted(4, false)
V.setPlayerBlocked(4, 'knebel', true)
expect(heard(4) == 0, 'benannte Sperre')
V.setPlayerBlocked(4, 'knebel', false)
expect(heard(4) == 8.0, 'Sperre weg')

-- Client meldet sich neu (Ressource neu gestartet)
emit('pvoice:ready', 4)
expect(heard(4) == 8.0 and #flat(4) == 1 and lastEvent('pvoice:config', 4)[1].ranges[2].meters == 8.0, 'neu angemeldet: alles wieder da')

-- Verbindung weg, während jemand funkt
V.setPlayerRadio(1, 3)
emit('pvoice:ptt', 4, true)
expect(lastEvent('pvoice:rx', 1)[3] == true, 'Spieler 1 hört Spieler 4')
names[4] = nil
emit('playerDropped', 4)
expect(lastEvent('pvoice:rx', 1)[3] == false, 'Sprecher weg: Durchsage endet für die anderen')
emit('pvoice:ptt', 1, true)
expect(not flat(1)[1].muted, 'der Kanal ist wieder frei')
V.setPlayerRadio(4, 0)
V.setPlayerCall(4, 0)
expect(V.getPlayerState(4) == nil, '„Funk aus“ für einen Gegangenen legt ihn nicht wieder an')

-- zu viele Nachrichten in kurzer Zeit werden verworfen
for _ = 1, 100 do emit('pvoice:mode', 2, 3) emit('pvoice:mode', 2, 1) end
advance(3000)
emit('pvoice:mode', 2, 2)
expect(V.getPlayerState(2).mode == 2, 'nach der Flut geht es normal weiter')

local total = nextChannel
emit('onResourceStop', nil, 'test')
expect(next(channels) == nil, 'beim Stoppen werden alle Kanäle gelöscht')

io.write(('Sprach-Engine (%s): %d Prüfungen bestanden, %d Kanäle angelegt\n'):format(legacy and 'ein Kanal je Reichweite' or 'Reichweite je Sprecher', checks, total))
