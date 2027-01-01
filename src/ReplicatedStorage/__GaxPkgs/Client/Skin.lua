--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   Skin
-- Location: ReplicatedStorage/__GaxPkgs/Client/Skin
-- Purpose:  Good-looking models over plain parts that do the work. The plain parts (a grey course) stay as
--           the colliders that server and client share; the models are only on this client, so give them
--           CanCollide, CanQuery and CanTouch = false. A plain part stays visible until its model has
--           loaded, so on a slow phone nobody walks on a floor they cannot see.
-- ─────────────────────────────────────────────────────────────

local ContentProvider = game:GetService("ContentProvider")
local RunService      = game:GetService("RunService")

-- ── Types ──

export type SkinType = {
	Cover: (model: Instance, parts: { BasePart }, onDone: ((loaded: boolean) -> ())?) -> () -> (),
	Follow: (model: PVInstance, part: BasePart, offset: CFrame?) -> () -> (),
}

if not RunService:IsClient() then
	return ({} :: any) :: SkinType
end

type Follower = { model: PVInstance, part: BasePart, offset: CFrame }
type Covered = {
	models: number, -- how many models cover it
	own: number, -- its own Transparency, given back when none does
	changed: RBXScriptConnection,
}

-- ── State ──
local covered    : { [BasePart]: Covered } = {}
local followers  : { [Follower]: boolean } = {}
local connection : RBXScriptConnection? = nil

local Skin = {}

local function hide(part: BasePart): ()
	local entry = covered[part]
	if entry then
		entry.models += 1
		return
	end
	local new: Covered = {
		models = 1,
		own = part.Transparency,
		-- the server's value may come back when a part streams in again
		changed = part:GetPropertyChangedSignal("Transparency"):Connect(function()
			local current = covered[part]
			if current and part.Transparency ~= 1 then
				current.own = part.Transparency
				part.Transparency = 1
			end
		end),
	}
	covered[part] = new
	part.Destroying:Once(function()
		covered[part] = nil
	end)
	part.Transparency = 1
end

local function unhide(part: BasePart): ()
	local entry = covered[part]
	if entry == nil then
		return
	end
	entry.models -= 1
	if entry.models == 0 then
		covered[part] = nil
		entry.changed:Disconnect()
		part.Transparency = entry.own
	end
end

-- Loads the meshes and pictures of `model` (and of everything in it), then hides `parts` (Transparency 1;
-- their collision stays). If one of them cannot be loaded the parts stay visible. onDone(loaded) says how
-- it went. Returns undo(), which shows the parts again as they were, also while it is still loading; then
-- onDone is not called. Destroying the model undoes it too. Several models may cover the same part.
function Skin.Cover(model: Instance, parts: { BasePart }, onDone: ((loaded: boolean) -> ())?): () -> ()
	local hidden: { [BasePart]: boolean } = {}
	local undone = false
	local destroying: RBXScriptConnection
	local function undo(): ()
		if undone then
			return
		end
		undone = true
		destroying:Disconnect()
		for part in hidden do
			unhide(part)
		end
	end
	destroying = model.Destroying:Connect(undo)
	task.spawn(function()
		local loaded = true
		ContentProvider:PreloadAsync({ model }, function(_id: string, status: Enum.AssetFetchStatus)
			loaded = loaded and status == Enum.AssetFetchStatus.Success
		end)
		if undone then
			return
		end
		if loaded then
			for _, part in parts do
				if not hidden[part] then
					hidden[part] = true
					hide(part)
				end
			end
		end
		if onDone then
			onDone(loaded)
		end
	end)
	return undo
end

local function step(): ()
	for follower in followers do
		-- a part that streamed out is only unparented, and the same one may come back
		if follower.part.Parent and follower.model.Parent then
			follower.model:PivotTo(follower.part.CFrame * follower.offset)
		end
	end
end

-- Keeps an anchored `model` on a part that moves (a weld does not move an anchored part). `offset` is its
-- place seen from the part (default: where it is now). It ends when one of the two is destroyed, or with
-- the stop() that this returns.
function Skin.Follow(model: PVInstance, part: BasePart, offset: CFrame?): () -> ()
	local follower: Follower = {
		model = model,
		part = part,
		offset = offset or part.CFrame:ToObjectSpace(model:GetPivot()),
	}
	followers[follower] = true
	if connection == nil then
		connection = RunService.RenderStepped:Connect(step)
	end
	local ends: { RBXScriptConnection } = {}
	local function stop(): ()
		followers[follower] = nil
		for _, ending in ends do
			ending:Disconnect()
		end
		if next(followers) == nil and connection then
			connection:Disconnect()
			connection = nil
		end
	end
	table.insert(ends, part.Destroying:Connect(stop))
	table.insert(ends, model.Destroying:Connect(stop))
	return stop
end

return Skin :: SkinType
