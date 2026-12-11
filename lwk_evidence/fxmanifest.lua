fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'lwk_evidence'
description 'Evidence for CODE3RESPONSE: casings, blood, car debris and thrown items where it really happened; pick up, bag at your car, lab results on the MDT'
version '0.2.0'
author 'LWK DEVELOPMENT'
license 'CC-BY-NC-SA-4.0'

shared_scripts { 'config/main.lua', 'shared/config_live.lua', 'shared/evidence.lua' }
client_script 'client/main.lua'
server_script 'server/main.lua'

dependency 'c3r'
