-- noctalia encrypts its notification history at rest and the plugin API has no way to
-- read it, so noctalia-notif-history (history.py) decrypts it and prints a line per
-- change. One service runtime does this for all outputs and publishes `live` (the newest
-- notification still on screen, or false) and `unread` to the shared state store.

local function onLine(line)
	local msg = noctalia.json.decode(line)
	if type(msg) ~= "table" then
		return
	end
	noctalia.state.set("live", type(msg.live) == "table" and msg.live or false)
	noctalia.state.set("unread", msg.unread == true)
end

-- the state store outlives a service reload, don't leave the last notification stuck on screen
noctalia.state.set("live", false)

-- the helper can land on PATH after noctalia started (home-manager switch), keep looking
local started = false
noctalia.setUpdateInterval(5000)
function update()
	if started then
		return
	end
	if noctalia.commandExists("noctalia-notif-history") then
		started = noctalia.runStream("noctalia-notif-history", onLine)
	end
end
update()
if not started then
	noctalia.log("notif-inline: noctalia-notif-history missing, waiting for it")
end
