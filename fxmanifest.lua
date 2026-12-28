fx_version 'cerulean'
games { 'gta5', 'gta5enhanced' }
lua54 'yes'

name 'dps-voice'
author 'DPS Enhanced'
description 'Spoken lines for NPCs, dispatch, transit and shops. Server-side only: it calls the voice provider, caches the audio and hands it to the players who should hear it.'
version '1.8.0'

shared_script 'config.lua'

server_scripts {
    'server/vault.lua',      -- API keys, read from the credentials vault, never stored
    'server/providers.lua',
    'server/files.lua',      -- reading and writing in cache/ and library/
    'server/cache.lua',      -- live talk and announcements: a limited store, oldest out first
    'server/library.lua',    -- lines kept for good, with labels (needs cache.lua)
    'server/main.lua',
    'server/placed.lua',     -- the library for staff and scripts, and lines on peds (needs main.lua)
}

client_scripts {
    'client/sound.lua',
    'client/main.lua',
    'client/placed.lua',
}

ui_page 'html/index.html'
files {
    'html/index.html',
    'html/voice.js',
}
