--[[
    c3r — the server's language (Config.Locale). config/locales/<code>.json turns the English text into it:
        { "meta": { "name": "Français" }, "text": { "On call": "En intervention", "Plate %s": "Plaque %s", ... } }
    The key is the English as written in the code; %s / %d stand for what's filled in, in that order. Text with no
    entry stays English. en.json lists every line there is: copy it, rename it and translate the right-hand side.
    Not in it: the callouts, what people say, and the recorded voices.
]]

local code = Config.Locale or 'en'
local raw = LoadResourceFile(GetCurrentResourceName(), ('config/locales/%s.json'):format(code))
if not raw and code ~= 'en' then print(('^3[c3r] config/locales/%s.json not found: the text stays English.^0'):format(code)) end

Lang = raw and (json.decode(raw) or {}).text or {}

-- The text in the server's language: L('Plate %s'):format(plate).
function L(s) return Lang[s] or s end

-- Add-ons follow c3r's language: exports.c3r:getLocale() -> 'en', 'fr'...
exports('getLocale', function() return code end)
