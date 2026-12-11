--[[
    lwk_mdt — its language: c3r's (Config.Locale in c3r/config/main.lua). locales/<code>.json turns the English text
    into it, the same way as c3r's: { "meta": {...}, "text": { "My Drafts": "Mes brouillons", "Call #%s": "Appel n°%s" } }.
    en.json lists every line (python tools/make_locale.py writes it). Text with no entry stays English.
    Records, report narratives and the charges keep the words they were written in.
]]

local ok, code = pcall(function() return exports.c3r:getLocale() end)
code = ok and type(code) == 'string' and code or 'en'
local raw = LoadResourceFile(GetCurrentResourceName(), ('locales/%s.json'):format(code))
if not raw and code ~= 'en' then print(('^3[lwk_mdt] locales/%s.json not found: the text stays English.^0'):format(code)) end

Lang = raw and (json.decode(raw) or {}).text or {}

function L(s) return Lang[s] or s end

-- Marks text kept in English in the records but shown translated by the page (for en.json).
function N(s) return s end
