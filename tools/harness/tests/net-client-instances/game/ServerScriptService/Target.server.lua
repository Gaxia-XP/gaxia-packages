local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local Guard = Gaxia.Guard
local Net = Gaxia.Net

local item = Instance.new("Part")
item.Name = "Item"
item.Parent = workspace

local flags: { string } = {}
Net.SetViolationHandler(function(_player, reason)
	table.insert(flags, reason)
end)

local handled = 0
local function endpoint(allow: boolean?): any
	return {
		schema = Guard.interface({ item = Guard.optional(Guard.any) }),
		allowInstances = allow,
		validate = function(_context, payload)
			return payload.item ~= workspace -- an Instance the client may not use
		end,
		handler = function(_context, payload)
			handled += 1
			local got = payload.item
			if typeof(got) == "table" then
				got = got[2]
			end
			return got == item
		end,
	}
end
Net.Server.RegisterFunction("Open", endpoint(true))
Net.Server.RegisterFunction("Closed", endpoint(nil))

local eventItem: any = nil
local eventDefinition = endpoint(true)
eventDefinition.handler = function(_context, payload)
	eventItem = payload.item
end
Net.Server.RegisterEvent("OpenEvent", eventDefinition)

local unvalidated = endpoint(true)
unvalidated.validate = nil
local registered, message = pcall(Net.Server.RegisterFunction, "NoValidate", unvalidated)

-- The client reports what it saw; the server adds what only it can see.
Net.OnInvoke("Report", function(_player, failures: { string })
	if registered or not string.find(tostring(message), "allowInstances", 1, true) then
		table.insert(failures, `registered without validate: {tostring(message)}`)
	end
	if eventItem ~= item then
		table.insert(failures, `event got {tostring(eventItem)}`)
	end
	if handled ~= 3 then
		table.insert(failures, `handler ran {handled} times, expected 3`)
	end
	-- One flag per refused message, except the two whose Instance was not visible.
	local got = table.concat(flags, ",")
	local expected = "RemoteMalformed:Open,RemoteMalformed:Open,RemoteUnsupportedType:Open,"
		.. "RemoteForbidden:Open,RemoteMalformed:Closed,RemoteMalformed:Closed"
	if got ~= expected then
		table.insert(failures, `flags {got}`)
	end
	print(if #failures == 0 then "[NetInstances] ok" else `[NetInstances] FAIL: {table.concat(failures, "; ")}`)
	return nil
end)
