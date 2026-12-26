fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'paper_voice'
author 'Joshua-Jonathan Claes (Paper RP)'
description 'Server-authoritative proximity, radio and phone voice for FiveM for GTAV Enhanced'
version '1.0.0'

shared_script 'config.lua'

server_scripts {
    'engine/server.lua',
    'server/standalone.lua',
}

client_scripts {
    'engine/client.lua',
    'client/standalone.lua',
}

ui_page 'ui/index.html'
files {
    'ui/index.html',
    'ui/hud.css',
    'ui/hud.js',
    'ui/voice-sounds.js',
}

-- Scripts written for pma-voice find the common exports here (README: "pma-voice compatibility").
-- Remove this line if you do not want that.
provide 'pma-voice'
