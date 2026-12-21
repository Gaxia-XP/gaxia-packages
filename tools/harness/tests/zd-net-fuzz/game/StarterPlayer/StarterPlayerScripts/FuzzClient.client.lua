-- An attacker's client: it has the codec, asks for its own session key, and fires
-- the raw remote, so packets fail deep in the gateway and not only at the envelope.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Codec = require(ReplicatedStorage.__GaxPkgs.Shared.NetCodec)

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
-- A packet is the remote call's arguments: { message, refs }.
local function encode(...): any
	local message, refs =
		Codec.Encode(table.pack(...), { key = key, nonce = rng:NextInteger(1, 0x7FFFFFFF) })
	return { message, refs }
end
-- The handler counts these (id "valid"); mutants of them carry id "mutant".
local function valid(): any
	return encode({ requestId = requestId(), payload = { id = "valid", qty = 3 } })
end
local function mutantBase(): any
	return encode({ requestId = requestId(), payload = { id = "mutant", qty = 3 } })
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

-- Broken header: version, flags, nonce, length, or refs a client must not send.
local function corruptHeader(): any
	local packet = mutantBase()
	local message = packet[1]
	local roll = rng:NextInteger(1, 6)
	if roll == 1 then
		buffer.writeu8(message, 0, pick({ 0, 1, 3, 255 }))
	elseif roll == 2 then
		buffer.writeu8(message, 1, pick({ 0, 1, 2, 4, 255 }))
	elseif roll == 3 then
		buffer.writeu32(message, 2, pick({ 0, 0x80000000, 0xFFFFFFFF }))
	elseif roll == 4 then
		local cut = buffer.create(rng:NextInteger(0, buffer.len(message) - 1))
		buffer.copy(cut, 0, message, 0, buffer.len(cut))
		packet[1] = cut
	elseif roll == 5 then
		local longer = buffer.create(buffer.len(message) + rng:NextInteger(1, 8))
		buffer.copy(longer, 0, message)
		packet[1] = longer
	else
		packet[2] = { ["1"] = workspace }
	end
	return packet
end

-- Random bytes changed after the header (the masked body).
local function corruptBody(): any
	local packet = mutantBase()
	local message = packet[1]
	for _ = 1, rng:NextInteger(1, 3) do
		buffer.writeu8(
			message,
			rng:NextInteger(6, buffer.len(message) - 1),
			rng:NextInteger(0, 255)
		)
	end
	return packet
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
		return encode({ payload = { id = "mutant", qty = 3 } })
	end,
	function()
		return encode({ requestId = "", payload = { id = "mutant", qty = 3 } })
	end,
	function()
		return encode({ requestId = "a b", payload = { id = "mutant", qty = 3 } })
	end,
	function()
		return encode({ requestId = string.rep("a", 65), payload = { id = "mutant", qty = 3 } })
	end,
	function()
		return encode({
			requestId = requestId(),
			payload = { id = "mutant", qty = 3 },
			admin = true,
		})
	end,
	function()
		return encode({ requestId = requestId(), payload = { id = "mutant", qty = 3 } }, "extra")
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
			packet = { junk(0), if rng:NextInteger(1, 4) == 1 then junk(1) else nil }
		elseif roll == 2 then
			packet = corruptHeader()
		elseif roll == 3 then
			packet = corruptBody()
		elseif roll == 4 then
			packet = encode({ requestId = requestId(), payload = pick(badPayloads)() })
		elseif roll == 5 then
			packet = pick(badRequests)()
		else
			packet = lastValid -- replay
		end
	end
	remote:FireServer(packet[1], packet[2])
	if i % 5 == 0 then
		task.wait(0.1) -- 50 a second: under the global rate limit, so every packet is decoded
	end
end
