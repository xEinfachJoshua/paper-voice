local Voice = PaperVoiceClient
local config = PaperVoiceConfig or {}
local german = config.locale == 'de'

-- loaded?
RegisterNUICallback('hudReady', function(_, cb)
    cb({ show = config.hud ~= false })
    Voice.refresh()
end)

-- mute

local function toggleMute()
    if not Voice.isOn() then return end
    local on = not Voice.isMuted()
    Voice.setMuted(on)
    local message = on and (german and 'Mikro stumm. Die Funktaste geht weiter.' or 'Microphone muted. Radio push-to-talk still works.')
        or (german and 'Mikro wieder an.' or 'Microphone on.')
    SendNUIMessage({ action = 'notify', data = { message = message, kind = 'info' } })
end

RegisterCommand('pv_mute', toggleMute, false)
RegisterCommand('mute', toggleMute, false)
RegisterKeyMapping('pv_mute', german and 'Mikro stumm / an' or 'Mute / unmute microphone', 'keyboard', config.keyMute or '')

-- /radio

RegisterCommand('radio', function(_, args)
    if config.clientRadio == false then return end
    Voice.setRadioChannel(tonumber(args[1] or '') or 0)
end, false)

CreateThread(function()
    Wait(1500)
    if config.clientRadio ~= false then
        TriggerEvent('chat:addSuggestion', '/radio', german and 'Funkkanal wählen (0 = aus)' or 'Join a radio frequency (0 = off)',
            { { name = '0-' .. tostring(config.maxRadioChannel or 999), help = german and 'Kanal' or 'frequency' } })
    end
    TriggerEvent('chat:addSuggestion', '/mute', german and 'Mikro stumm / an' or 'Mute / unmute your microphone')
    TriggerEvent('chat:addSuggestion', '/' .. (config.sfxCommand or 'funkton'), german and 'Lautstärke der Funktöne (0 bis 100)' or 'Volume of the radio tones (0 to 100)')
end)

-- exports

exports('getState', function() return Voice.getState() end)
exports('setMuted', function(on) Voice.setMuted(on == true) end)
exports('setSpeaker', function(on) Voice.setSpeaker(on == true) end)
exports('setRadioListen', function(on) Voice.setRadioListen(on == true) end)
exports('cycleRange', function() Voice.cycleRange() end)
exports('setFlag', function(name, on) Voice.setFlag(tostring(name), on == true) end)

-- pma voice compatible
exports('setRadioChannel', function(channel) Voice.setRadioChannel(channel) end)
exports('addPlayerToRadio', function(channel) Voice.setRadioChannel(channel) end)
exports('removePlayerFromRadio', function() Voice.setRadioChannel(0) end)
exports('setCallChannel', function(channel) Voice.setCallChannel(channel) end)
exports('addPlayerToCall', function(channel) Voice.setCallChannel(channel) end)
exports('removePlayerFromCall', function() Voice.setCallChannel(0) end)
exports('setVoiceProperty', function(name, value)
    if name == 'radioEnabled' and value == false then Voice.setRadioChannel(0) end
end)

exports('setRadioVolume', function() end)
exports('setCallVolume', function() end)

AddEventHandler('pvoice:client:mode', function(mode) TriggerEvent('pma-voice:setTalkingMode', mode) end)
AddEventHandler('pvoice:client:radioActive', function(on) TriggerEvent('pma-voice:radioActive', on) end)
