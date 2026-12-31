fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'gem_vehicles'
author 'GoPostal / GEM Dev'
description 'GTA 6-inspired vehicle system: bonnet stats inspection UI, 3-tier security (alarms + 150 kph GPS tracker), Pay & Spray tracker removal, Slim Jim silent entry, SQL ownership & ewe-core/ewe-inventory sync'
version '1.2.0'

dependency 'gem_interaction'

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/style.css',
    'html/app.js',
}

shared_scripts {
    'config.lua',
    'shared/stats.lua',
}

server_scripts {
    'server/main.lua',
    'server/ownership.lua',
}

client_scripts {
    'client/doors.lua',
    'client/main.lua',
}
