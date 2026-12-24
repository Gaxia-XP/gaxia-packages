local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.__GaxPkgs).Net
local Codec = require(ReplicatedStorage.__GaxPkgs.Shared.NetCodec)

local item = workspace:WaitForChild("Item")
local clientOnly = Instance.new("Part") -- the server cannot see it
clientOnly.Parent = workspace

local failures: { string } = {}
local function expect(what: string, result: any, code: string?)
	local good = if code then result.ok == false and result.code == code else result.ok and result.data == true
	if not good then
		table.insert(failures, `{what}: ok={tostring(result.ok)} code={tostring(result.code)} data={tostring(result.data)}`)
	end
end

-- Taken: an Instance, one inside a list, and a payload with none.
expect("instance", Net.Client.Invoke("Open", { item = item }))
expect("in a list", Net.Client.Invoke("Open", { item = { "a", item } }))
local none = Net.Client.Invoke("Open", {})
if not (none.ok and none.data == false) then
	table.insert(failures, `no instance: {tostring(none.code)}`)
end
Net.Client.Fire("OpenEvent", { item = item })

-- The server cannot see it: refused, though the schema would take nil.
expect("client-only", Net.Client.Invoke("Open", { item = clientOnly }), "SCHEMA")
expect("client-only in a list", Net.Client.Invoke("Open", { item = { "a", clientOnly } }), "SCHEMA")

-- Any other Roblox value.
expect("CFrame", Net.Client.Invoke("Open", { item = CFrame.new() }), "MALFORMED")

-- A cheat's own packet: a plain table smuggled in place of an Instance.
local hash = 5381
for i = 1, #"Open" do
	hash = bit32.band(hash * 33 + string.byte("Open", i), 0xFFFFFFFF)
end
local folder = ReplicatedStorage:WaitForChild("Events"):WaitForChild("Net")
local key = bit32.bxor(folder:WaitForChild("_gxk"):InvokeServer(), hash)
local forged = Codec.Encode(table.pack({ requestId = "forged", payload = { item = item } }), { key = key, nonce = 5 })
local reply, replyRefs = folder:WaitForChild(string.format("r%08x", hash)):InvokeServer(forged, { ["1"] = { "table" } })
expect("table as ref", Codec.Decode(reply, replyRefs, nil)[1], "MALFORMED")

expect("instance as key", Net.Client.Invoke("Open", { [item] = 1 }), "UNSUPPORTED_TYPE")
expect("validate says no", Net.Client.Invoke("Open", { item = workspace }), "FORBIDDEN")

-- An endpoint without the option refuses them all, as before.
expect("closed instance", Net.Client.Invoke("Closed", { item = item }), "MALFORMED")
expect("closed client-only", Net.Client.Invoke("Closed", { item = clientOnly }), "MALFORMED")

task.wait(1)
Net.InvokeServer("Report", failures)
