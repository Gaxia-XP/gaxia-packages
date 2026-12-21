--!strict
-- ─────────────────────────────────────────────────────────────
-- Serializer.lua
-- Location: ReplicatedStorage/__GaxPkgs/Shared/Serializer
-- Purpose : Encode/decode nested tables to a JSON string, round-tripping the
--           common Roblox value types (Vector3/Vector2/CFrame/Color3) that
--           plain JSON drops. JSON also has no table with number keys (a UserId), with
--           both list items and named keys, or with gaps: those are stored as their
--           keys and values. Closes ReplicatedState's "scalars only" gap —
--           store a nested table as one Attribute/DataStore string and rebuild
--           it with the Roblox types intact.
--
-- Access  : Gaxia.Serializer  (shared)
--   local s = Gaxia.Serializer.Encode({ pos = Vector3.new(1,2,3), tint = Color3.new(1,0,0) })
--   local t = Gaxia.Serializer.Decode(s)   -- t.pos is a real Vector3 again
-- ─────────────────────────────────────────────────────────────
local HttpService = game:GetService("HttpService")

local Serializer = {}

-- True when JSON keeps every key: only strings, or exactly 1..n. (A table with its own
-- "__t" goes the other way too, so that unpack() does not take it for a tag.)
local function isJsonTable(t: { [any]: any }): boolean
	if t.__t ~= nil then
		return false
	end
	local strings, numbers, last = 0, 0, 0
	for k in pairs(t) do
		if typeof(k) == "string" then
			strings += 1
		elseif typeof(k) == "number" and k >= 1 and k % 1 == 0 then
			numbers += 1
			last = math.max(last, k)
		else
			return false
		end
	end
	return numbers == 0 or (strings == 0 and last == numbers)
end

-- Keys that come back equal. JSON writes null for the others (an Instance, an EnumItem, inf).
local KEY_TYPES: { [string]: boolean } = {
	string = true, number = true, boolean = true, Vector3 = true, Vector2 = true, Color3 = true, CFrame = true,
}
local function isStorableKey(k: any): boolean
	return KEY_TYPES[typeof(k)] == true and k ~= math.huge and k ~= -math.huge
end

-- Replace Roblox value types with tagged plain tables (recursively).
local function pack(v: any): any
	local tv = typeof(v)
	if tv == "Vector3" then
		return { __t = "Vector3", x = v.X, y = v.Y, z = v.Z }
	elseif tv == "Vector2" then
		return { __t = "Vector2", x = v.X, y = v.Y }
	elseif tv == "Color3" then
		return { __t = "Color3", r = v.R, g = v.G, b = v.B }
	elseif tv == "CFrame" then
		return { __t = "CFrame", c = { v:GetComponents() } }
	elseif tv == "table" then
		if not isJsonTable(v) then
			local keys, values = {}, {}
			for k, val in pairs(v) do
				if isStorableKey(k) then
					table.insert(keys, pack(k))
					table.insert(values, pack(val))
				else
					warn(`[Serializer] the key {tostring(k)} ({typeof(k)}) cannot be stored: its entry is left out`)
				end
			end
			return { __t = "Map", k = keys, v = values }
		end
		local out = {}
		for k, val in pairs(v) do
			out[k] = pack(val)
		end
		return out
	end
	-- number / string / boolean pass through unchanged.
	return v
end

-- Inverse of pack(): rebuild Roblox value types from their tagged tables.
local function unpack(v: any): any
	if typeof(v) == "table" then
		local tag = v.__t
		if tag == "Vector3" then
			return Vector3.new(v.x, v.y, v.z)
		elseif tag == "Vector2" then
			return Vector2.new(v.x, v.y)
		elseif tag == "Color3" then
			return Color3.new(v.r, v.g, v.b)
		elseif tag == "CFrame" then
			return CFrame.new(table.unpack(v.c))
		elseif tag == "Map" then
			local map = {}
			for i, k in ipairs(v.k) do
				map[unpack(k)] = unpack(v.v[i])
			end
			return map
		end
		local out = {}
		for k, val in pairs(v) do
			out[k] = unpack(val)
		end
		return out
	end
	return v
end

-- ── Public API ──

function Serializer.Encode(value: any): string
	return HttpService:JSONEncode(pack(value))
end

function Serializer.Decode(str: string): any
	return unpack(HttpService:JSONDecode(str))
end

-- Table form (no JSON string) — useful for an Attribute round-trip or when the
-- caller wants to do its own JSON step.
function Serializer.Pack(value: any): any
	return pack(value)
end

function Serializer.Unpack(value: any): any
	return unpack(value)
end

return Serializer
