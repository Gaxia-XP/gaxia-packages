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

-- The server is the boundary, not Net's client (it refuses to send most of these, see
-- net-unsupported-types): what follows are a cheat's own packets, straight to the remote.
local folder = ReplicatedStorage:WaitForChild("Events"):WaitForChild("Net")
local sessionKey = folder:WaitForChild("_gxk"):InvokeServer()
local nonce = 4
local function forge(name: string, payload: any, forgedRefs: any?): any
	local hash = 5381
	for i = 1, #name do
		hash = bit32.band(hash * 33 + string.byte(name, i), 0xFFFFFFFF)
	end
	nonce += 1
	local request = table.pack({ requestId = `forged{nonce}`, payload = payload })
	local message, refs = Codec.Encode(request, { key = bit32.bxor(sessionKey, hash), nonce = nonce })
	local remote = folder:WaitForChild(string.format("r%08x", hash))
	local reply, replyRefs = remote:InvokeServer(message, forgedRefs or Codec.WireRefs(refs))
	return Codec.Decode(reply, replyRefs, nil)[1]
end

expect("forged control", forge("Open", { item = item }))
expect("CFrame", forge("Open", { item = CFrame.new() }), "MALFORMED")
-- A plain table smuggled in place of an Instance.
expect("table as ref", forge("Open", { item = item }, { ["1"] = { "table" } }), "MALFORMED")
expect("instance as key", forge("Open", { [item] = 1 }), "UNSUPPORTED_TYPE")
expect("validate says no", Net.Client.Invoke("Open", { item = workspace }), "FORBIDDEN")

-- An endpoint without the option refuses them all, as before.
expect("closed instance", forge("Closed", { item = item }), "MALFORMED")
expect("closed client-only", forge("Closed", { item = clientOnly }), "MALFORMED")

task.wait(1)
Net.InvokeServer("Report", failures)
