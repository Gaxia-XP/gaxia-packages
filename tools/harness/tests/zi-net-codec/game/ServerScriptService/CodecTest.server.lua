local Codec = require(game:GetService("ReplicatedStorage").__GaxPkgs.Shared.NetCodec)

local failures = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failures, what)
	end
end

local function same(a: any, b: any): boolean
	if type(a) ~= "table" or type(b) ~= "table" then
		if typeof(a) == "buffer" and typeof(b) == "buffer" then
			return buffer.tostring(a) == buffer.tostring(b)
		end
		return a == b or (a ~= a and b ~= b)
	end
	for k, v in a do
		if not same(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

-- 1. Round trips, plain and masked.
local big = string.rep("x", 300)
local values = {
	nil,
	true,
	false,
	0,
	255,
	256,
	-1,
	2147483647,
	-2147483648,
	2147483648,
	0.5,
	0.1,
	1e300,
	-1e-300,
	math.huge,
	-math.huge,
	0 / 0,
	"",
	"hello",
	big,
	"\0\255bytes",
	{},
	{ 1, 2, 3 },
	{ a = 1, b = { c = "d" } },
	{ [1] = "a", [3] = "c" },
	{ [1] = "x", key = "mixed" },
	{ [123456789] = true },
	{ [-5] = 1, [0.5] = 2 },
	{ [true] = "bool key" },
	Vector3.new(1.5, -2.25, 1e6),
	buffer.fromstring("raw\0data"),
	{ nested = { deeper = { { 1 }, { "two" } } } },
	workspace,
	CFrame.new(1, 2, 3),
	Color3.new(1, 0, 0),
	Enum.KeyCode.E,
}
for i = 1, #values + 1 do
	local args = table.pack(values[i], "tail", values[i])
	for _, masked in { false, true } do
		local options = if masked then { key = 0x1234ABCD, nonce = 77 } else nil
		local message, refs = Codec.Encode(args, options)
		local ok, decoded, nonce =
			pcall(Codec.Decode, message, refs, if masked then 0x1234ABCD else nil)
		check(
			ok
				and decoded.n == 3
				and same(args[1], decoded[1])
				and decoded[2] == "tail"
				and same(args[3], decoded[3]),
			`round trip {i} masked={masked}: {if ok then "values differ" else tostring(decoded)}`
		)
		check(not masked or nonce == 77, `nonce {i}`)
	end
end

-- 1b. Tables Luau's # misreads, metatables, and -0.
local holes = { 1, 2, 3 }
holes[2] = nil
holes.x = "keep"
local holesBack = Codec.Decode(Codec.Encode(table.pack(holes)), nil, nil)[1]
check(
	holesBack.x == "keep" and holesBack[1] == 1 and holesBack[3] == 3 and holesBack[2] == nil,
	"array with a hole lost a key"
)
local sparse = { 1, 2, 3 }
sparse[2] = nil
sparse[5] = "five"
check(Codec.Decode(Codec.Encode(table.pack(sparse)), nil, nil)[1][5] == "five", "sparse key 5 lost")
local guarded = setmetatable({ a = 1 }, {
	__iter = function()
		error("__iter ran")
	end,
	__len = function()
		error("__len ran")
	end,
	__index = function()
		error("__index ran")
	end,
})
local okMeta, metaBack = pcall(function()
	return Codec.Decode(Codec.Encode(table.pack(guarded, "after")), nil, nil)
end)
check(
	okMeta and metaBack[1].a == 1 and metaBack[2] == "after",
	`metatable code ran or broke the message: {tostring(metaBack)}`
)
local negativeZero = Codec.Decode(Codec.Encode(table.pack(-0)), nil, nil)[1]
check(negativeZero == 0 and 1 / negativeZero < 0, "-0 lost its sign")

-- 2. Sizes: small values stay small.
local effect = Codec.Encode(table.pack(3, 12.5, 3.25, -40.75, "TeamA", 123456789, 25, "Perfect"))
check(buffer.len(effect) <= 48, `effect message is {buffer.len(effect)} bytes`)

-- 3. Masking: the key is required, and a wrong key never yields the original.
local secret = Codec.Encode(table.pack({ item = "sword", qty = 3 }), { key = 99, nonce = 5 })
check(not buffer.tostring(secret):find("sword", 1, true), "masked bytes contain plain text")
check(not pcall(Codec.Decode, secret, nil, nil), "masked message decoded without a key")
check(
	not pcall(Codec.Decode, Codec.Encode(table.pack(1)), nil, 99),
	"plain message decoded with a key"
)
local wrongOk, wrong = pcall(Codec.Decode, secret, nil, 98)
check(not wrongOk or not same(wrong[1], { item = "sword", qty = 3 }), "wrong key gave the original")

-- 4. Encode refuses what Net always refused.
check(not pcall(Codec.Encode, table.pack(function() end)), "function encoded")
local cyclic = {}
cyclic.self = cyclic
check(not pcall(Codec.Encode, table.pack(cyclic)), "cyclic table encoded")
local deep = {}
for _ = 1, 40 do
	deep = { deep }
end
check(not pcall(Codec.Encode, table.pack(deep)), "41 levels encoded")

-- 5. Limits and refs on decode.
local limits = {
	maxDepth = 4,
	maxNodes = 32,
	maxEntries = 24,
	maxStringBytes = 128,
	maxTotalStringBytes = 512,
	maxBufferBytes = 0,
	allowRefs = false,
}
check(
	not pcall(Codec.Decode, Codec.Encode(table.pack(workspace)), { workspace }, nil, limits),
	"refs accepted when refused"
)
check(
	not pcall(Codec.Decode, Codec.Encode(table.pack(string.rep("a", 129))), nil, nil, limits),
	"long string accepted"
)
check(
	not pcall(Codec.Decode, Codec.Encode(table.pack({ { { { { 1 } } } } })), nil, nil, limits),
	"deep table accepted"
)
check(
	not pcall(Codec.Decode, Codec.Encode(table.pack(buffer.create(1))), nil, nil, limits),
	"buffer accepted"
)
local manyKeys = {}
for i = 1, 30 do
	manyKeys["k" .. i] = i
end
check(
	not pcall(Codec.Decode, Codec.Encode(table.pack(manyKeys)), nil, nil, limits),
	"too many entries accepted"
)
-- The byte cap before decoding must leave room for several buffers, each within
-- maxBufferBytes ("small" budget: 1,024 bytes, 128 nodes).
local small = {
	maxDepth = 8,
	maxNodes = 128,
	maxEntries = 96,
	maxStringBytes = 512,
	maxTotalStringBytes = 2048,
	maxBufferBytes = 1024,
	allowRefs = false,
}
local fiveBuffers = Codec.Encode(
	table.pack({
		buffer.create(1024),
		buffer.create(1024),
		buffer.create(1024),
		buffer.create(1024),
		buffer.create(1024),
	})
)
check(
	buffer.len(fiveBuffers) <= Codec.MaxBytes(small),
	`five 1 KB buffers ({buffer.len(fiveBuffers)} B) exceed the cap ({Codec.MaxBytes(small)} B)`
)
check(pcall(Codec.Decode, fiveBuffers, nil, nil, small), "five 1 KB buffers refused by Decode")
-- A forged count of 4 billion entries must fail before allocating.
local forged = buffer.create(8)
buffer.writeu8(forged, 0, 2) -- version
buffer.writeu8(forged, 1, 0) -- flags
buffer.writeu8(forged, 2, 1) -- one argument
buffer.writeu8(forged, 3, 8) -- array
buffer.writeu8(forged, 4, 255)
buffer.writeu8(forged, 5, 0xFF)
buffer.writeu8(forged, 6, 0xFF)
buffer.writeu8(forged, 7, 0xFF)
check(not pcall(Codec.Decode, forged, nil, nil), "forged huge count accepted")
check(not pcall(Codec.Decode, "not a buffer", nil, nil), "string message accepted")
check(not pcall(Codec.Decode, buffer.create(0), nil, nil), "empty message accepted")

-- 6. Seeded corruption: every result is an error or a value within the limits, nothing hangs.
local rng = Random.new(20261221)
local samples = {
	Codec.Encode(
		table.pack({ requestId = "1042", payload = { id = "sword", qty = 3 } }),
		{ key = 7, nonce = 9 }
	),
	Codec.Encode(table.pack({ a = { 1, 2, { b = "c" } }, d = 0.5 }), { key = 7, nonce = 9 }),
	Codec.Encode(table.pack("x", 1, true, nil, -7), { key = 7, nonce = 9 }),
}
local decodedOk = 0
for i = 1, 20000 do
	local base = samples[(i % #samples) + 1]
	local length = buffer.len(base)
	local cut = if rng:NextInteger(1, 4) == 1 then rng:NextInteger(0, length) else length
	local message =
		buffer.create(cut + (if rng:NextInteger(1, 8) == 1 then rng:NextInteger(1, 6) else 0))
	buffer.copy(message, 0, base, 0, math.min(cut, buffer.len(message)))
	for _ = 1, rng:NextInteger(0, 3) do
		if buffer.len(message) > 0 then
			buffer.writeu8(
				message,
				rng:NextInteger(0, buffer.len(message) - 1),
				rng:NextInteger(0, 255)
			)
		end
	end
	local ok, result = pcall(Codec.Decode, message, nil, 7, limits)
	if ok then
		decodedOk += 1
		check(
			type(result) == "table" and type(result.n) == "number",
			`corrupt message {i} gave a bad result`
		)
	end
end

if #failures == 0 then
	print(`[NetCodec] ok ({decodedOk} of 20000 corrupt messages still decoded within limits)`)
else
	print("[NetCodec] FAIL: " .. table.concat(failures, " | "))
end
