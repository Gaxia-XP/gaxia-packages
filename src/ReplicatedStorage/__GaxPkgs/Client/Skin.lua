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

-- ── State ──
local followers  : { [Follower]: boolean } = {}
local connection : RBXScriptConnection? = nil

local Skin = {}

-- Loads the meshes and pictures of `model` (and of everything in it), then hides `parts` (Transparency 1;
-- their collision stays). If one of them cannot be loaded the parts stay visible. onDone(loaded) says how
-- it went. Returns undo(), which shows the parts again as they were, also while it is still loading.
function Skin.Cover(model: Instance, parts: { BasePart }, onDone: ((loaded: boolean) -> ())?): () -> ()
	local before: { [BasePart]: number } = {}
	local undone = false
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
				before[part] = part.Transparency
				part.Transparency = 1
			end
		end
		if onDone then
			onDone(loaded)
		end
	end)
	return function()
		undone = true
		for part, transparency in before do
			part.Transparency = transparency
		end
		table.clear(before)
	end
end

local function step(): ()
	for follower in followers do
		if follower.part.Parent == nil or follower.model.Parent == nil then
			followers[follower] = nil
		else
			follower.model:PivotTo(follower.part.CFrame * follower.offset)
		end
	end
	if next(followers) == nil and connection then
		connection:Disconnect()
		connection = nil
	end
end

-- Keeps an anchored `model` on a part that moves (a weld does not move an anchored part). `offset` is its
-- place seen from the part (default: where it is now). It ends when one of the two is removed, or with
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
	return function()
		followers[follower] = nil
	end
end

return Skin :: SkinType
