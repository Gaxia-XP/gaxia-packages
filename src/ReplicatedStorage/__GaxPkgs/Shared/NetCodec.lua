--!strict
--[[
	Module : NetCodec
	Location: ReplicatedStorage/__GaxPkgs/Shared/NetCodec
	Purpose : The wire format of NetService: a message's arguments packed into
	          one buffer. nil, booleans, numbers, strings, tables, Vector3 and
	          buffers are written into the buffer; any other Roblox value
	          (Instance, CFrame, Color3, EnumItem, ...) goes into a separate
	          `refs` array sent beside it, because a buffer cannot hold it.

	A message can be masked with a key and carry a nonce (client → server):
	the bytes are XORed with a key stream so a remote spy does not show them
	as plain text. That is a deterrent, never security: the client holds the
	key. Server → client messages are not masked, so one encoding serves every
	player.

	Layout: u8 version, u8 flags (1 = masked, 2 = nonce), [u32 nonce],
	then the (masked) body: count, then one tagged value per argument.
]]

local NetCodec = {}

local refAt: (list: any, index: number) -> any

-- ── Constants ──
local VERSION: number = 2
local FLAG_MASKED: number = 1
local FLAG_NONCE: number = 2

local TAG_NIL: number = 0
local TAG_FALSE: number = 1
local TAG_TRUE: number = 2
local TAG_U8: number = 3
local TAG_I32: number = 4
local TAG_F32: number = 5
local TAG_F64: number = 6
local TAG_STRING: number = 7
local TAG_ARRAY: number = 8
local TAG_MAP: number = 9
local TAG_VECTOR3: number = 10
local TAG_BUFFER: number = 11
local TAG_REF: number = 12

-- The Decode error of an `instancesOnly` message whose Instance the receiver cannot see.
NetCodec.MISSING_INSTANCE = "instance not visible to the receiver"

-- Encode limits (the old obfuscator's): deeper or larger values error.
local MAX_DEPTH: number = 32
local MAX_NODES: number = 4096

-- ── Types ──

-- Bounds a decode applies before it builds anything (server inbound uses the
-- endpoint's NetProtocol budget). Omitted fields use the encode limits.
export type DecodeLimits = {
	maxDepth: number?,
	maxNodes: number?,
	maxEntries: number?,
	maxStringBytes: number?,
	maxTotalStringBytes: number?,
	maxBufferBytes: number?,
	allowRefs: boolean?, -- false: a message with refs is malformed (client → server)
	-- Every ref a value uses must be an Instance; one that arrived nil errors with MISSING_INSTANCE.
	instancesOnly: boolean?,
}

export type EncodeOptions = {
	key: number?, -- mask with this key (requires `nonce`)
	nonce: number?, -- 1..0x7FFFFFFF, written into the message
}

-- ── Writer ──

local out: buffer = buffer.create(256)
local cursor: number = 0
local refs: { any } = {}
local nodes: number = 0

local function reserve(bytes: number): ()
	local size = buffer.len(out)
	if cursor + bytes <= size then
		return
	end
	while size < cursor + bytes do
		size *= 2
	end
	local grown = buffer.create(size)
	buffer.copy(grown, 0, out, 0, cursor)
	out = grown
end

local function writeU8(value: number): ()
	reserve(1)
	buffer.writeu8(out, cursor, value)
	cursor += 1
end

-- Lengths and counts: one byte below 255, else 255 then a u32.
local function writeLength(value: number): ()
	if value < 255 then
		writeU8(value)
	else
		reserve(5)
		buffer.writeu8(out, cursor, 255)
		buffer.writeu32(out, cursor + 1, value)
		cursor += 5
	end
end

local function writeNumber(value: number): ()
	-- -0 skips the integer forms, which would lose its sign; f32 keeps it.
	local integer = value % 1 == 0 and not (value == 0 and 1 / value < 0)
	if integer and value >= 0 and value <= 255 then
		reserve(2)
		buffer.writeu8(out, cursor, TAG_U8)
		buffer.writeu8(out, cursor + 1, value)
		cursor += 2
	elseif integer and value >= -2147483648 and value <= 2147483647 then
		reserve(5)
		buffer.writeu8(out, cursor, TAG_I32)
		buffer.writei32(out, cursor + 1, value)
		cursor += 5
	else
		reserve(9)
		buffer.writef32(out, cursor + 1, value)
		-- f32 only when it gives the same number back (NaN never compares equal).
		if buffer.readf32(out, cursor + 1) == value then
			buffer.writeu8(out, cursor, TAG_F32)
			cursor += 5
		else
			buffer.writeu8(out, cursor, TAG_F64)
			buffer.writef64(out, cursor + 1, value)
			cursor += 9
		end
	end
end

local function writeValue(value: any, depth: number, seen: { [any]: boolean }): ()
	if depth > MAX_DEPTH then
		error("payload exceeds maximum nesting depth", 0)
	end
	nodes += 1
	if nodes > MAX_NODES then
		error("payload exceeds maximum node count", 0)
	end
	local valueType = typeof(value)
	if valueType == "nil" then
		writeU8(TAG_NIL)
	elseif valueType == "boolean" then
		writeU8(if value then TAG_TRUE else TAG_FALSE)
	elseif valueType == "number" then
		writeNumber(value)
	elseif valueType == "string" then
		writeU8(TAG_STRING)
		writeLength(#value)
		reserve(#value)
		buffer.writestring(out, cursor, value)
		cursor += #value
	elseif valueType == "Vector3" then
		reserve(13)
		buffer.writeu8(out, cursor, TAG_VECTOR3)
		buffer.writef32(out, cursor + 1, value.X)
		buffer.writef32(out, cursor + 5, value.Y)
		buffer.writef32(out, cursor + 9, value.Z)
		cursor += 13
	elseif valueType == "buffer" then
		local length = buffer.len(value)
		writeU8(TAG_BUFFER)
		writeLength(length)
		reserve(length)
		buffer.copy(out, cursor, value, 0, length)
		cursor += length
	elseif valueType == "table" then
		if seen[value] then
			error("cyclic tables cannot be sent through NetService", 0)
		end
		seen[value] = true
		-- Raw access only (next, rawlen, rawget): no __iter / __len / __index code
		-- runs while the shared writer is in use. An array is a table whose keys
		-- are exactly 1..n; anything else (holes, other keys) is written as a map.
		local length = rawlen(value)
		local count = 0
		local isArray = true
		for key in next, value do
			count += 1
			if
				isArray
				and not (type(key) == "number" and key % 1 == 0 and key >= 1 and key <= length)
			then
				isArray = false
			end
		end
		if isArray and count == length then
			writeU8(TAG_ARRAY)
			writeLength(length)
			for index = 1, length do
				writeValue(rawget(value, index), depth + 1, seen)
			end
		else
			writeU8(TAG_MAP)
			writeLength(count)
			for key, child in next, value do
				writeValue(key, depth + 1, seen)
				writeValue(child, depth + 1, seen)
			end
		end
		seen[value] = nil
	elseif valueType == "function" or valueType == "thread" then
		error(`values of type '{valueType}' cannot be sent through NetService`, 0)
	else
		-- A Roblox value the buffer cannot hold: Roblox sends it beside the buffer.
		table.insert(refs, value)
		writeU8(TAG_REF)
		writeLength(#refs)
	end
end

-- ── Mask ──

-- XOR `length` bytes of `target` from `offset` with a stream made from key and
-- nonce (xorshift32). Applying it twice gives the original bytes back.
local function mask(target: buffer, offset: number, length: number, key: number, nonce: number): ()
	local state = bit32.bxor(bit32.bxor(key, nonce), 0x6D2B79F5)
	if state == 0 then
		state = 0xA341316C
	end
	for index = offset, offset + length - 1 do
		state = bit32.bxor(state, bit32.lshift(state, 13))
		state = bit32.bxor(state, bit32.rshift(state, 17))
		state = bit32.bxor(state, bit32.lshift(state, 5))
		buffer.writeu8(
			target,
			index,
			bit32.bxor(buffer.readu8(target, index), bit32.band(state, 0xFF))
		)
	end
end

-- ── Public API ──

-- Packs `args` (a table.pack result) into a buffer, plus the Roblox values it
-- cannot hold (nil when there are none). Errors on a function or thread, a
-- cyclic table, more than 32 levels or 4096 values.
function NetCodec.Encode(args: { [any]: any }, options: EncodeOptions?): (buffer, { any }?)
	local key = options and options.key
	local nonce = options and options.nonce
	assert(key == nil or nonce ~= nil, "NetCodec.Encode: a masked message needs a nonce")
	cursor, nodes = 0, 0
	refs = {}
	local count = args.n or #args
	writeU8(VERSION)
	writeU8((if key then FLAG_MASKED else 0) + (if nonce then FLAG_NONCE else 0))
	if nonce then
		reserve(4)
		buffer.writeu32(out, cursor, nonce)
		cursor += 4
	end
	local bodyStart = cursor
	local ok, err = pcall(function()
		writeLength(count)
		local seen = {}
		for index = 1, count do
			writeValue(args[index], 1, seen)
		end
	end)
	if not ok then
		error(err, 2)
	end
	local message = buffer.create(cursor)
	buffer.copy(message, 0, out, 0, cursor)
	if key then
		mask(message, bodyStart, cursor - bodyStart, key, nonce :: number)
	end
	local found = if #refs > 0 then refs else nil
	refs = {}
	return message, found
end

-- Most bytes a message of budget `limits` can take; a longer buffer is
-- refused before any decoding. maxBufferBytes is a limit per buffer, so every
-- node may be a buffer that size (Decode still checks each one).
function NetCodec.MaxBytes(limits: DecodeLimits): number
	local nodes = limits.maxNodes or MAX_NODES
	return 32
		+ nodes * 13
		+ (limits.maxTotalStringBytes or 0)
		+ nodes * (limits.maxBufferBytes or 0)
end

-- Bytes a refs list may add on the wire, estimated on the large side (a CFrame
-- is up to 48 bytes, plus its string key).
function NetCodec.RefsBytes(list: { any }?): number
	return if list then #list * 56 else 0
end

-- A refs array as it crosses a remote: string keys, because Roblox can drop the
-- rest of an array after a nil (an Instance the receiver cannot see).
function NetCodec.WireRefs(list: { any }?): { [string]: any }?
	if list == nil then
		return nil
	end
	local wire = {}
	for index = 1, #list do
		wire[tostring(index)] = list[index]
	end
	return wire
end

-- Element `index` of refs in either form (a WireRefs table or a plain array).
function refAt(list: any, index: number): any
	local value = list[tostring(index)]
	if value == nil then
		value = list[index]
	end
	return value
end

-- Unpacks a message from Encode. Returns (args with `n`, nonce or nil). Errors
-- on anything malformed or over `limits`; call it in pcall on hostile input.
-- `key` must be given for a masked message and refused for a plain one.
function NetCodec.Decode(
	message: any,
	messageRefs: any,
	key: number?,
	limits: DecodeLimits?
): ({ [any]: any }, number?)
	if typeof(message) ~= "buffer" then
		error("message is not a buffer", 0)
	end
	local maxDepth = (limits and limits.maxDepth) or MAX_DEPTH
	local maxNodes = (limits and limits.maxNodes) or MAX_NODES
	local maxEntries = (limits and limits.maxEntries) or MAX_NODES
	local maxString = (limits and limits.maxStringBytes) or math.huge
	local maxTotalString = (limits and limits.maxTotalStringBytes) or math.huge
	local maxBuffer = (limits and limits.maxBufferBytes) or math.huge
	if
		messageRefs ~= nil
		and (typeof(messageRefs) ~= "table" or (limits and limits.allowRefs == false))
	then
		error("unexpected refs", 0)
	end
	local length = buffer.len(message)
	if length < 2 or buffer.readu8(message, 0) ~= VERSION then
		error("unknown message version", 0)
	end
	local flags = buffer.readu8(message, 1)
	if flags > FLAG_MASKED + FLAG_NONCE then
		error("unknown message flags", 0)
	end
	local masked = bit32.band(flags, FLAG_MASKED) ~= 0
	local hasNonce = bit32.band(flags, FLAG_NONCE) ~= 0
	if masked ~= (key ~= nil) or (masked and not hasNonce) then
		error("message masking does not match", 0)
	end
	local at = 2
	local nonce: number? = nil
	if hasNonce then
		if length < 6 then
			error("truncated message", 0)
		end
		nonce = buffer.readu32(message, 2)
		at = 6
	end
	local body = message
	if masked then
		body = buffer.create(length)
		buffer.copy(body, 0, message, 0, length)
		mask(body, at, length - at, key :: number, nonce :: number)
	end

	local decodedNodes, entries, stringBytes = 0, 0, 0

	local function need(bytes: number): ()
		if at + bytes > length then
			error("truncated message", 0)
		end
	end
	local function readU8(): number
		need(1)
		local value = buffer.readu8(body, at)
		at += 1
		return value
	end
	local function readLength(): number
		local value = readU8()
		if value == 255 then
			need(4)
			value = buffer.readu32(body, at)
			at += 4
			if value < 255 then
				error("non-canonical length", 0)
			end
		end
		return value
	end
	local function readValue(depth: number): any
		if depth > maxDepth then
			error("message exceeds maximum nesting depth", 0)
		end
		decodedNodes += 1
		if decodedNodes > maxNodes then
			error("message exceeds maximum node count", 0)
		end
		local tag = readU8()
		if tag == TAG_NIL then
			return nil
		elseif tag == TAG_FALSE then
			return false
		elseif tag == TAG_TRUE then
			return true
		elseif tag == TAG_U8 then
			return readU8()
		elseif tag == TAG_I32 then
			need(4)
			local value = buffer.readi32(body, at)
			at += 4
			return value
		elseif tag == TAG_F32 then
			need(4)
			local value = buffer.readf32(body, at)
			at += 4
			return value
		elseif tag == TAG_F64 then
			need(8)
			local value = buffer.readf64(body, at)
			at += 8
			return value
		elseif tag == TAG_STRING then
			local size = readLength()
			if size > maxString then
				error("string exceeds maximum size", 0)
			end
			stringBytes += size
			if stringBytes > maxTotalString then
				error("message exceeds total string budget", 0)
			end
			need(size)
			local value = buffer.readstring(body, at, size)
			at += size
			return value
		elseif tag == TAG_ARRAY or tag == TAG_MAP then
			local count = readLength()
			-- Every entry needs at least one byte (two for a map): checked before
			-- any table is created, so a forged count cannot allocate.
			need(if tag == TAG_MAP then count * 2 else count)
			entries += count
			if entries > maxEntries then
				error("message exceeds maximum table entries", 0)
			end
			local result = {}
			if tag == TAG_ARRAY then
				for index = 1, count do
					result[index] = readValue(depth + 1)
				end
			else
				for _ = 1, count do
					local entryKey = readValue(depth + 1)
					if entryKey == nil then
						error("table key cannot be nil", 0)
					end
					result[entryKey] = readValue(depth + 1)
				end
			end
			return result
		elseif tag == TAG_VECTOR3 then
			need(12)
			local value = Vector3.new(
				buffer.readf32(body, at),
				buffer.readf32(body, at + 4),
				buffer.readf32(body, at + 8)
			)
			at += 12
			return value
		elseif tag == TAG_BUFFER then
			local size = readLength()
			if size > maxBuffer then
				error("buffer exceeds maximum size", 0)
			end
			need(size)
			local value = buffer.create(size)
			buffer.copy(value, 0, body, at, size)
			at += size
			return value
		elseif tag == TAG_REF then
			local index = readLength()
			if messageRefs == nil or index < 1 then
				error("invalid ref", 0)
			end
			-- An Instance the receiver cannot see arrives as nil.
			local value = refAt(messageRefs, index)
			if limits and limits.instancesOnly then
				if value == nil then
					error(NetCodec.MISSING_INSTANCE, 0)
				elseif typeof(value) ~= "Instance" then
					error("ref is not an Instance", 0)
				end
			end
			return value
		end
		error("unknown value tag", 0)
	end

	local count = readLength()
	need(count)
	local args: { [any]: any } = { n = count }
	for index = 1, count do
		args[index] = readValue(1)
	end
	if at ~= length then
		error("trailing bytes after message", 0)
	end
	return args, nonce
end

-- ── Batches (server → client) ──

-- One message of a batch: the RPC's id (NetService's name hash), its encoded
-- message and the refs that message needs.
export type BatchRecord = {
	id: number,
	message: buffer,
	refs: { any }?,
}

-- Joins records into one buffer and one refs array, sent with one remote call.
-- Each record: u32 id, length, ref count, then the message bytes.
function NetCodec.PackBatch(records: { BatchRecord }): (buffer, { [string]: any }?)
	local total = 0
	for _, record in records do
		total += 4 + 10 + buffer.len(record.message)
	end
	local packed = buffer.create(total)
	local at = 0
	local allRefs: { any } = {}
	local function length(value: number): ()
		if value < 255 then
			buffer.writeu8(packed, at, value)
			at += 1
		else
			buffer.writeu8(packed, at, 255)
			buffer.writeu32(packed, at + 1, value)
			at += 5
		end
	end
	for _, record in records do
		local size = buffer.len(record.message)
		local recordRefs = record.refs
		buffer.writeu32(packed, at, record.id)
		at += 4
		length(size)
		length(if recordRefs then #recordRefs else 0)
		buffer.copy(packed, at, record.message, 0, size)
		at += size
		if recordRefs then
			table.move(recordRefs, 1, #recordRefs, #allRefs + 1, allRefs)
		end
	end
	local result = buffer.create(at)
	buffer.copy(result, 0, packed, 0, at)
	return result, if #allRefs > 0 then NetCodec.WireRefs(allRefs) else nil
end

-- Splits a batch from PackBatch back into records, in order. Errors on a
-- malformed batch (the server built it, so that means a bug or tampering).
function NetCodec.UnpackBatch(packed: any, packedRefs: any): { BatchRecord }
	if typeof(packed) ~= "buffer" then
		error("batch is not a buffer", 0)
	end
	local refsTable: { any }? = if typeof(packedRefs) == "table" then packedRefs else nil
	local length = buffer.len(packed)
	local at = 0
	local refIndex = 0
	local records: { BatchRecord } = {}
	local function readLength(): number
		if at + 1 > length then
			error("truncated batch", 0)
		end
		local value = buffer.readu8(packed, at)
		at += 1
		if value == 255 then
			if at + 4 > length then
				error("truncated batch", 0)
			end
			value = buffer.readu32(packed, at)
			at += 4
		end
		return value
	end
	while at < length do
		if at + 4 > length then
			error("truncated batch", 0)
		end
		local id = buffer.readu32(packed, at)
		at += 4
		local size = readLength()
		local refCount = readLength()
		if at + size > length then
			error("truncated batch", 0)
		end
		local message = buffer.create(size)
		buffer.copy(message, 0, packed, at, size)
		at += size
		local recordRefs: { any }? = nil
		if refCount > 0 then
			-- Instances the client cannot see arrive as nil, so index, never use #.
			local slice = table.create(refCount)
			for index = 1, refCount do
				slice[index] = if refsTable then refAt(refsTable, refIndex + index) else nil
			end
			refIndex += refCount
			recordRefs = slice
		end
		table.insert(records, { id = id, message = message, refs = recordRefs })
	end
	return records
end

return NetCodec
