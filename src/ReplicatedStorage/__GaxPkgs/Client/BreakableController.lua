--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   BreakableController
-- Location: ReplicatedStorage/__GaxPkgs/Client/BreakableController
-- Purpose:  The player's half of a repair tool for GaxiaServer.Breakable: outlines the
--           loose parts in reach and finds the one a click or tap means, also when a
--           finger lands a little beside it. It only aims: the game sends the request
--           and the server decides (structure:RepairBy).
--
-- Access  : Gaxia.Breakable  (client)
--   local aim = Gaxia.Breakable.StartAim({ Folder = workspace.Wall, OnPick = function(part) … end })
--   aim:SetActive(true) -- the repair tool is out
-- ─────────────────────────────────────────────────────────────

-- ── Services ──
local Players          = game:GetService("Players")
local RunService       = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

-- ── Dependencies ──
local Trove = require(script.Parent.Parent.Shared.Trove)

-- ── Types ──

export type AimOptions = {
	Folder: Instance, -- the parts of the structure are somewhere under it
	OnPick: (part: BasePart) -> (), -- the player clicked or tapped a loose part in reach
	Reach: number?, -- the same as on the server (default 12)
	MaxDrift: number?, -- the same as on the server (default 4)
	TapHelp: number?, -- studs beside a part that still count, for thick fingers (default 5)
	MaxOutlines: number?, -- default 8
	OutlineColor: Color3?,
}

export type Aim = {
	SetActive: (self: Aim, active: boolean) -> (),
	IsActive: (self: Aim) -> boolean,
	GetInReach: (self: Aim) -> { BasePart },
	Pick: (self: Aim, screen: Vector2) -> BasePart?,
	Destroy: (self: Aim) -> (),
}

export type BreakableControllerType = {
	StartAim : (options: AimOptions) -> Aim,
	FindLoose : (folder: Instance, from: Vector3, reach: number, maxDrift: number) -> { BasePart },
}

-- Client-only: the server's half is GaxiaServer.Breakable.
if not RunService:IsClient() then
	return ({} :: any) :: BreakableControllerType
end

local LOOK_EVERY : number = 0.1 -- s between two looks for parts in reach

local BreakableController = {}

-- The loose parts that can be put back from a position, the nearest first.
function BreakableController.FindLoose(folder: Instance, from: Vector3, reach: number, maxDrift: number): { BasePart }
	local found : { BasePart } = {}
	for _, thing in folder:GetDescendants() do
		if thing:IsA("BasePart") and thing:GetAttribute("Loose") == true then
			local home : any = thing:GetAttribute("Home")
			if typeof(home) == "CFrame" and (thing.Position - home.Position).Magnitude <= maxDrift and (thing.Position - from).Magnitude <= reach then
				table.insert(found, thing)
			end
		end
	end
	table.sort(found, function(a: BasePart, b: BasePart): boolean
		return (a.Position - from).Magnitude < (b.Position - from).Magnitude
	end)
	return found
end

-- Starts aiming, switched off: call SetActive(true) when the player takes the tool out. Destroy it
-- when the round is over.
function BreakableController.StartAim(options: AimOptions): Aim
	local reach, maxDrift = options.Reach or 12, options.MaxDrift or 4
	local tapHelp = options.TapHelp or 5
	local trove = Trove.new()
	local active = false
	local inReach : { BasePart } = {}
	local outlines : { Highlight } = {}

	local self = {}

	local function look(): ()
		local character = Players.LocalPlayer.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		inReach = if active and root and root:IsA("BasePart")
			then BreakableController.FindLoose(options.Folder, root.Position, reach, maxDrift)
			else {}
		for index, outline in outlines do
			outline.Adornee = inReach[index]
		end
	end

	-- Shows the outlines and listens for clicks and taps, or stops both.
	function self.SetActive(_self: any, value: boolean): ()
		active = value
		look()
	end

	function self.IsActive(_self: any): boolean
		return active
	end

	-- The loose parts in reach now, the nearest first (none while switched off).
	function self.GetInReach(_self: any): { BasePart }
		return table.clone(inReach)
	end

	-- The loose part in reach that a point on the screen means (in the pixels of
	-- UserInputService:GetMouseLocation), or nil. OnPick is called with it for you.
	function self.Pick(_self: any, screen: Vector2): BasePart?
		if #inReach == 0 then
			return nil
		end
		local ray = workspace.CurrentCamera:ViewportPointToRay(screen.X, screen.Y)
		local direction = ray.Direction.Unit
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		local character = Players.LocalPlayer.Character
		params.FilterDescendantsInstances = if character then { character } else {}
		local hit = workspace:Raycast(ray.Origin, direction * 1000, params)
		if hit and table.find(inReach, hit.Instance :: any) then
			return hit.Instance :: BasePart
		end
		-- Beside it: the part nearest to the line of sight, and not behind what the tap hit.
		local best : BasePart? = nil
		local bestGap = tapHelp
		for _, part in inReach do
			local along = math.max(0, (part.Position - ray.Origin):Dot(direction))
			if hit then
				along = math.min(along, hit.Distance)
			end
			local gap = (ray.Origin + direction * along - part.Position).Magnitude
			if gap < bestGap then
				best, bestGap = part, gap
			end
		end
		return best
	end

	function self.Destroy(_self: any): ()
		active = false
		inReach = {}
		trove:Destroy()
		table.clear(outlines)
	end

	for index = 1, options.MaxOutlines or 8 do
		local outline = trove:Add(Instance.new("Highlight")) :: Highlight
		outline.Name = "GaxiaRepairOutline"
		outline.FillColor = options.OutlineColor or Color3.fromRGB(80, 220, 120)
		outline.FillTransparency = 0.6
		outline.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
		outlines[index] = outline
	end
	local lookIn = 0
	trove:Connect(RunService.Heartbeat, function(dt: number)
		lookIn -= dt
		if active and lookIn <= 0 then
			lookIn = LOOK_EVERY
			look()
		end
	end)
	local function press(screen: Vector2): ()
		if not active then
			return
		end
		local part = self.Pick(self, screen)
		if part then
			options.OnPick(part)
		end
	end
	trove:Connect(UserInputService.InputBegan, function(input: InputObject, processed: boolean)
		if not processed and input.UserInputType == Enum.UserInputType.MouseButton1 then
			press(UserInputService:GetMouseLocation())
		end
	end)
	trove:Connect(UserInputService.TouchTapInWorld, function(position: Vector2, processed: boolean)
		if not processed then
			press(position)
		end
	end)
	return (self :: any) :: Aim
end

return BreakableController :: BreakableControllerType
