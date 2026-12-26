-- Rauchtest der Sprach-Engine auf dem Client (client/voice_engine.lua) ohne FiveM: Spiel-Funktionen sind Attrappen,
-- geprüft wird, was die Engine an Server und Oberfläche schickt. Aufruf aus dem Projektordner:
--     lua tests/voice/client_engine_test.lua
local time = 0
local handlers, threads, toServer, toUi, commands = {}, {}, {}, {}, {}
local world = { vehicle = 0, class = 0, underwater = false, talking = false, windows = true }

function GetGameTimer() return time end
function GetResourceKvpString() return nil end
function SetResourceKvp() end
function GetCurrentResourceName() return 'test' end
function PlayerPedId() return 1 end
function PlayerId() return 0 end
function GetActivePlayers() return { 0 } end
function GetPlayerPed() return 1 end
function GetVehiclePedIsIn() return world.vehicle end
function GetVehicleClass() return world.class end
function GetPedInVehicleSeat(_, seat) return seat == -1 and 1 or 0 end
function GetEntityModel() return 123 end
function DoesVehicleHaveRoof() return true end
function IsVehicleAConvertible() return false end
function GetEntityBoneIndexByName() return 4 end
function IsVehicleWindowIntact() return world.windows end
function GetVehicleDoorAngleRatio() return 0.0 end
function GetEntitySubmergedLevel() return 0.0 end
function IsPedSwimmingUnderWater() return world.underwater end
function NetworkIsPlayerTalking() return world.talking end
function NetworkIsSessionStarted() return true end
function HasAnimDictLoaded() return true end
local Vec = {}
Vec.__sub = function() return setmetatable({}, Vec) end
Vec.__len = function() return 0.0 end
function GetEntityCoords() return setmetatable({ x = 0, y = 0, z = 0 }, Vec) end
-- alles Übrige (Animationen, Marker, Abfragen ohne Belang): tut nichts, sagt "nein"
setmetatable(_G, { __index = function(_, name)
    if name:match('^PaperVoice') then return nil end
    if name:match('^Is') or name:match('^Does') or name:match('^Has') then return function() return false end end
    if name:match('^[A-Z]') then return function() end end
end })

json = { encode = function(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    local parts = {}
    for _, k in ipairs(keys) do parts[#parts + 1] = k .. '=' .. tostring(t[k]) end
    return table.concat(parts, ',')
end }
function RegisterNetEvent(name, fn) handlers[name] = fn end
function AddEventHandler() end
function TriggerEvent() end
function TriggerServerEvent(name, ...) toServer[#toServer + 1] = { name = name, args = { ... } } end
function SendNUIMessage(m) toUi[#toUi + 1] = m end
function RegisterCommand(name, fn) commands[name] = fn end
function RegisterKeyMapping() end
function CreateThread(fn) threads[#threads + 1] = { co = coroutine.create(fn), at = 0 } end
function Wait(ms) if coroutine.isyieldable() then coroutine.yield(ms) end end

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
        soonest.at = time + math.max(1, tonumber(wait) or 1)
    end
    time = stop
end

-- im Projekt liegt die Engine unter src/…, in der eigenständigen Ressource unter engine/
do
    local f = io.open('engine/client.lua')
    if f then f:close() end
    dofile(f and 'engine/client.lua' or 'src/RpServer.Adapters.FiveM/client/voice_engine.lua')
end
local C = PaperVoiceClient

local checks = 0
local function expect(condition, what)
    checks = checks + 1
    if not condition then error('FEHLER: ' .. what, 2) end
end
local function lastServer(name)
    for i = #toServer, 1, -1 do if toServer[i].name == name then return toServer[i].args end end
end
local function hud()
    for i = #toUi, 1, -1 do if toUi[i].action == 'voice' then return toUi[i].data end end
end
local function lastSound()
    for i = #toUi, 1, -1 do if toUi[i].action == 'voiceSound' and toUi[i].data.name ~= 'static' then return toUi[i].data.name end end
end
local function state(change)
    local s = { mode = 2, range = 8.0, radio = 0, call = false, muted = false, serverMuted = false, tx = false, listen = true, speaker = false }
    for k, v in pairs(change or {}) do s[k] = v end
    handlers['pvoice:state'](s)
end

-- Anmelden: wiederholt, bis der Server antwortet
advance(2000)
expect(lastServer('pvoice:ready') ~= nil, 'meldet sich beim Server')
expect(not C.isOn(), 'ohne Antwort aus')
handlers['pvoice:config']({ ranges = { { id = 'whisper', meters = 2.0 }, { id = 'normal', meters = 8.0 }, { id = 'shout', meters = 20.0 } },
    megaphone = 50.0, vehicleRange = 3.0, weakMode = 'whisper', underwaterMute = true, locale = 'de' })
state()
advance(400)
expect(C.isOn() and hud().on and hud().label == 'Normal' and hud().level == 2, 'Anzeige: Normal')
expect(lastServer('pvoice:flags')[1] == 0, 'Umgebung gemeldet: nichts Besonderes')

-- Sprechweite wechseln
commands['pv_weite']()
expect(lastServer('pvoice:mode')[1] == 3 and hud().label == 'Rufen', 'F11: Rufen')
commands['pv_weite']()
expect(lastServer('pvoice:mode')[1] == 1 and hud().label == 'Flüstern', 'F11: zurück zu Flüstern (kein Lautsprecher zu Fuß)')
state({ mode = 2 })

-- geschlossenes Fahrzeug, Fenster runter, Einsatzfahrzeug
world.vehicle = 9
advance(400)
expect(lastServer('pvoice:flags')[1] == 1 and hud().label == 'Im Fahrzeug', 'geschlossenes Fahrzeug erkannt')
world.windows = false
advance(400)
expect(lastServer('pvoice:flags')[1] == 0 and hud().label == 'Normal', 'Fenster unten: normale Sprechweite')
world.class = 18
advance(400)
expect(lastServer('pvoice:flags')[1] == 16, 'vorn im Einsatzfahrzeug: Lautsprecher möglich')
commands['pv_weite']()
commands['pv_weite']()
expect(lastServer('pvoice:mode')[1] == 4 and hud().label == 'Lautsprecher', 'F11 im Einsatzfahrzeug: vierte Stufe Lautsprecher')
world.vehicle, world.class, world.windows = 0, 0, true
state({ mode = 2 })

-- unter Wasser, bewusstlos, gefesselt
world.underwater = true
advance(400)
expect(lastServer('pvoice:flags')[1] == 2 and hud().muted and hud().blocked == 'Unter Wasser', 'unter Wasser: stumm mit Grund')
world.underwater = false
C.setFlag('weak', true)
C.setFlag('hands', true)
advance(400)
expect(lastServer('pvoice:flags')[1] == 12 and hud().label == 'Flüstern' and hud().level == 1, 'am Boden und gefesselt gemeldet')
C.setFlag('weak', false)
C.setFlag('hands', false)
advance(400)

-- Sprechen
world.talking = true
advance(200)
expect(hud().talking == true, 'Sprechen wird angezeigt')
C.setMuted(true)
expect(lastServer('pvoice:mute')[1] == true and hud().muted and not hud().talking, 'Mikro stumm')
C.setMuted(false)
world.talking = false

-- Funk
toServer = {}
commands['+pv_funk']()
commands['-pv_funk']()
expect(lastServer('pvoice:ptt') == nil, 'ohne Funkkanal geht nichts an den Server')
state({ radio = 5 })
expect(lastSound() == 'join' and hud().channel == 5, 'Kanal betreten: Ton und Anzeige')
commands['+pv_funk']()
expect(lastServer('pvoice:ptt')[1] == true, 'Funktaste gedrückt')
handlers['pvoice:tx'](true, '')
expect(hud().radio == true and lastSound() == 'permit', 'Freigabe: Freiton, Anzeige sendet')
commands['-pv_funk']()
expect(lastServer('pvoice:ptt')[1] == false, 'Funktaste los')
handlers['pvoice:tx'](false, '')
expect(hud().radio == false and lastSound() == 'txOff', 'Durchsage zu Ende')
handlers['pvoice:tx'](false, 'busy')
expect(lastSound() == 'busy', 'belegt: Besetztton')
handlers['pvoice:rx'](5, 7, true)
expect(hud().rx == true and lastSound() == 'rxOn' and toUi[#toUi - 1].data.on == true, 'Empfang: Rauschsperre auf, Rauschen an')
handlers['pvoice:rx'](5, 7, false)
expect(hud().rx == false and lastSound() == 'rxOff', 'Empfang zu Ende')
handlers['pvoice:rx'](9, 7, true)
expect(hud().rx == false, 'fremde Frequenz wird übergangen')
state({ radio = 0 })
expect(lastSound() == 'leave', 'Funk aus')

-- Engine auf dem Server aus (z. B. Legacy)
handlers['pvoice:config'](false)
expect(not C.isOn() and hud().on == false, 'Server ohne Voice-API: Anzeige aus')

io.write(('Sprach-Engine Client: %d Prüfungen bestanden\n'):format(checks))
