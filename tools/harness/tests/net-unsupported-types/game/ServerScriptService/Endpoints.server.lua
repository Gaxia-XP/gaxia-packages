local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local Net = Gaxia.Net
local Protocol = require(game:GetService("ReplicatedStorage").__GaxPkgs.Shared.NetProtocol)

local flags: { string } = {}
Net.SetViolationHandler(function(_player, reason)
	table.insert(flags, reason)
end)

local got: { string } = {}
local function record(name: string): (...any) -> any
	return function(_from: any, value: any): any
		table.insert(got, name .. ":" .. typeof(value))
		return "handled"
	end
end
local function anyTable(value: any): boolean
	return type(value) == "table"
end
Net.OnServer("Dash", record("Dash"))
Net.OnServer("Grid", record("Grid"))
Net.OnInvoke("Place", record("Place"))
Net.Server.RegisterEvent("Aim", { schema = anyTable, handler = record("Aim") })
Net.Server.RegisterFunction("Open", { schema = anyTable, handler = record("Open") })

-- The sender's check and the server's must refuse the same types.
local disagreements: { string } = {}
for name, value in
	{
		["nil"] = { n = 1 },
		boolean = { true },
		number = { 1.5 },
		string = { "s" },
		buffer = { buffer.create(1) },
		table = { { a = { 1 } } },
		Vector3 = { Vector3.zero },
		Vector2 = { Vector2.zero },
		CFrame = { CFrame.identity },
		Color3 = { Color3.new() },
		UDim2 = { UDim2.new() },
		EnumItem = { Enum.KeyCode.E },
		Instance = { workspace },
		stringKey = { { a = 1 } },
		numberKey = { { [5] = 1 } },
		booleanKey = { { [true] = 1 } },
		Vector3Key = { { [Vector3.zero] = 1 } },
		InstanceKey = { { [workspace] = 1 } },
	} :: { [string]: any }
do
	for _, allowInstances in { false, true } do
		local _, code = Protocol.ValidatePayload(value, "small", allowInstances)
		local found = Protocol.FindUnsupportedType(value, allowInstances)
		if (code == "UNSUPPORTED_TYPE") ~= (found ~= nil) then
			table.insert(disagreements, `{name} (allowInstances={allowInstances}): {tostring(code)} / {tostring(found)}`)
		end
	end
end

-- The client reports what it saw; the server adds what only it can see.
Net.OnInvoke("Report", function(_player, failures: { string })
	for _, text in disagreements do
		table.insert(failures, `the two checks disagree on {text}`)
	end
	local handled = table.concat(got, ",")
	if handled ~= "Dash:number" then
		table.insert(failures, `handlers ran for {handled}`)
	end
	-- Only the two forged packets.
	local flagged = table.concat(flags, ",")
	if flagged ~= "RemoteUnsupportedType:Dash,RemoteMalformed:Dash" then
		table.insert(failures, `flags {flagged}`)
	end
	print(if #failures == 0 then "[NetTypes] ok" else `[NetTypes] FAIL: {table.concat(failures, "; ")}`)
	return nil
end)
