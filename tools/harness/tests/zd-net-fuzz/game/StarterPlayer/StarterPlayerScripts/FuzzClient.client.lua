-- An attacker's client: it has the codec, asks for its own session key, and fires
-- the raw remote, so packets fail deep in the gateway and not only at the envelope.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Codec = require(ReplicatedStorage.__GaxPkgs.Shared.RemoteObfuscator)

local NAME, SEED, TOTAL, VALID_EVERY = "FuzzTarget", 20261219, 10000, 50
local rng = Random.new(SEED)

local hash = 5381
for i = 1, #NAME do
	hash = bit32.band(hash * 33 + string.byte(NAME, i), 0xFFFFFFFF)
end
local folder = ReplicatedStorage:WaitForChild("Events"):WaitForChild("Net")
local remote = folder:WaitForChild(string.format("r%08x", hash))
local key = bit32.bxor(folder:WaitForChild("_gxk"):InvokeServer(), hash)

local sequence = 0
local function requestId(): string
	sequence += 1
	return "fuzz-" .. sequence
end
local function encode(...): any
	return Codec.Encode(key, table.pack(...))
end
local function valid(): any
	return encode({ requestId = requestId(), payload = { id = "sword", qty = 3 } })
end
local function pick(list: { any }): any
	return list[rng:NextInteger(1, #list)]
end

local function junk(depth: number): any
	local roll = rng:NextInteger(1, if depth > 4 then 6 else 8)
	if roll == 1 then
		return rng:NextInteger(-2 ^ 31, 2 ^ 31 - 1)
	end
	if roll == 2 then
		return pick({ 0 / 0, math.huge, -math.huge, -0, 2 ^ 53, 1e308, 0.5 })
	end
	if roll == 3 then
		return string.rep(string.char(rng:NextInteger(0, 127)), rng:NextInteger(0, 600))
	end
	if roll == 4 then
		return rng:NextInteger(0, 1) == 1
	end
	if roll == 5 then
		return Vector3.new(0 / 0, 1, 2)
	end
	if roll == 6 then
		return workspace
	end
	local out = {}
	local asArray = rng:NextInteger(0, 1) == 1
	for i = 1, rng:NextInteger(0, 6) do
		out[if asArray then i else "k" .. i] = junk(depth + 1)
	end
	return out
end

-- Every encoded node of an envelope ({ tag, value }).
local function nodesOf(node: any, out: { any }): { any }
	table.insert(out, node)
	if node[1] == 4 then
		for _, entry in node[2] do
			nodesOf(entry[1], out)
			nodesOf(entry[2], out)
		end
	end
	return out
end

local function corruptEnvelope(): any
	local envelope = valid()
	local roll = rng:NextInteger(1, 4)
	if roll == 1 then
		envelope[1] = pick({ 0, 2, -1, "1", 0 / 0, true })
	elseif roll == 2 then
		envelope[2] = pick({ 0, -1, 1.5, 0 / 0, math.huge, 2 ^ 31, "7", true })
	elseif roll == 3 then
		envelope[4] = junk(3) or 1 -- (past slot 4 Roblox drops it: an array ends at its first nil)
	else
		envelope[3] = { junk(1) }
	end
	return envelope
end

local function corruptNode(): any
	local envelope = valid()
	local node = pick(nodesOf(envelope[3], {}))
	local roll = rng:NextInteger(1, 4)
	if roll == 1 then
		node[1] = (node[1] + rng:NextInteger(1, 9)) % 10
	elseif roll == 2 then
		node[2] = nil
	elseif roll == 3 then
		node[3] = 1
	else
		node[2] = if type(node[2]) == "table" then "x" else {}
	end
	return envelope
end

local function deep(levels: number): any
	local out: any = {}
	for _ = 1, levels do
		out = { out }
	end
	return out
end
local function wide(count: number): any
	local out = {}
	for i = 1, count do
		out["f" .. i] = i
	end
	return out
end

-- Correctly encoded, wrong content.
local badPayloads: { () -> any } = {
	function()
		return {}
	end,
	function()
		return nil
	end,
	function()
		return "sword"
	end,
	function()
		return { id = "sword" }
	end,
	function()
		return { id = "sword", qty = 0 / 0 }
	end,
	function()
		return { id = "sword", qty = math.huge }
	end,
	function()
		return { id = "sword", qty = -math.huge }
	end,
	function()
		return { id = "sword", qty = 1.5 }
	end,
	function()
		return { id = "sword", qty = "3" }
	end,
	function()
		return { id = 7, qty = 3 }
	end,
	function()
		return { id = { "sword" }, qty = 3 }
	end,
	function()
		return { id = "sword", qty = 3, price = 0 }
	end,
	function()
		return { id = string.rep("a", rng:NextInteger(513, 4000)), qty = 3 }
	end,
	function()
		return { id = "sword", qty = 3, [1] = true }
	end,
	function()
		return { id = "sword", qty = Vector3.new(1, 2, 3) }
	end,
	function()
		return { id = workspace, qty = 3 }
	end,
	function()
		return deep(rng:NextInteger(9, 25))
	end,
	function()
		return wide(rng:NextInteger(97, 400))
	end,
}
local badRequests: { () -> any } = {
	function()
		return encode()
	end,
	function()
		return encode({ payload = { id = "sword", qty = 3 } })
	end,
	function()
		return encode({ requestId = "", payload = { id = "sword", qty = 3 } })
	end,
	function()
		return encode({ requestId = "a b", payload = { id = "sword", qty = 3 } })
	end,
	function()
		return encode({ requestId = string.rep("a", 65), payload = { id = "sword", qty = 3 } })
	end,
	function()
		return encode({ requestId = requestId(), payload = { id = "sword", qty = 3 }, admin = true })
	end,
	function()
		return encode({ requestId = requestId(), payload = { id = "sword", qty = 3 } }, "extra")
	end,
}

local lastValid: any = nil
for i = 1, TOTAL do
	local packet: any
	if i % VALID_EVERY == 1 then
		packet = valid()
		lastValid = packet
	else
		local roll = rng:NextInteger(1, 6)
		if roll == 1 then
			packet = junk(0)
		elseif roll == 2 then
			packet = corruptEnvelope()
		elseif roll == 3 then
			packet = corruptNode()
		elseif roll == 4 then
			packet = encode({ requestId = requestId(), payload = pick(badPayloads)() })
		elseif roll == 5 then
			packet = pick(badRequests)()
		else
			packet = lastValid -- replay
		end
	end
	remote:FireServer(packet)
	if i % 5 == 0 then
		task.wait(0.1) -- 50 a second: under the global rate limit, so every packet is decoded
	end
end
