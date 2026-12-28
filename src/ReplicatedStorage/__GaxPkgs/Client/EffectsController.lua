--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   EffectsController
-- Location: ReplicatedStorage/__GaxPkgs/Client/EffectsController
-- Purpose:  Spawn-pool for ParticleEmitter / Beam / Trail bursts
--           (EmitParticle: one emitter; EmitBurst: every emitter of a template),
--           cartoon words that pop up and fade (ShowWord) and the ring that
--           marks where something will land (ShowLanding).
--           Game code typically wants to "play a hit-flash at this
--           CFrame" without thinking about cleanup. This module
--           owns a Trove of every spawned effect so a single
--           ClearAll() (e.g. on respawn / scene transition) can
--           wipe in-flight effects without leaking instances.
-- ─────────────────────────────────────────────────────────────

local RunService        = game:GetService("RunService")
local TweenService      = game:GetService("TweenService")
local Workspace         = game:GetService("Workspace")

-- ── Dependencies ──
local Trove = require(script.Parent.Parent.Shared.Trove)

-- ── Types ──

export type EffectType = "Particle" | "Beam" | "Trail"

export type WordOptions = {
	Color       : Color3?, -- letters (default white)
	StrokeColor : Color3?, -- outline (default near black)
	Font        : Font?,   -- default Kanit ExtraBold, which has Thai letters
	Size        : number?, -- height of the word in studs (default 3)
	Time        : number?, -- seconds until it is gone (default 0.9)
	Rise        : number?, -- studs it floats up in that time (default 2.5; 0 = stays in place)
	Tilt        : number?, -- turned at random by up to this many degrees (default 12; 0 = straight)
	AlwaysOnTop : boolean?, -- seen through walls and bodies (default true)
}

export type LandingOptions = {
	Radius    : number?, -- studs; the ring closes to this circle (default 2)
	Color     : Color3?, -- fill (default red)
	EdgeColor : Color3?, -- outline (default cream)
}

export type EffectsControllerType = {
	EmitParticle : (template: ParticleEmitter, atCFrame: CFrame, count: number?) -> (),
	EmitBurst    : (template: Instance, atCFrame: CFrame, count: number?) -> number,
	SpawnBeam    : (template: Beam, fromAttachment: Attachment, toAttachment: Attachment, lifetime: number?) -> Beam,
	SpawnTrail   : (template: Trail, parent: BasePart, lifetime: number?) -> Trail,
	ShowWord     : (text: string, at: Vector3 | BasePart | Attachment, options: WordOptions?) -> (),
	ShowLanding  : (at: Vector3 | CFrame, seconds: number, options: LandingOptions?) -> (() -> ()),
	ClearAll     : () -> (),
}

-- Client-only: visual effects don't replicate from a server require, and the
-- pool itself lives in the client's workspace tree.
if not RunService:IsClient() then
	return ({} :: any) :: EffectsControllerType
end

-- ── Constants ──
local FX_FOLDER_NAME      : string = "Gaxia_EffectsHost"  -- workspace folder for emitter parts
local DEFAULT_PARTICLE_LIFETIME : number = 2  -- seconds; long enough for most short emit bursts
local DEFAULT_BEAM_LIFETIME     : number = 1
local DEFAULT_TRAIL_LIFETIME    : number = 1
local DEFAULT_EMIT_COUNT        : number = 10
local WORD_FONT   : Font   = Font.new("rbxasset://fonts/families/Kanit.json", Enum.FontWeight.ExtraBold)
local WORD_POP    : number = 0.22 -- seconds a word takes to pop to full size
local WORD_WIDTH  : number = 0.7  -- box width per letter, in word heights (a wider box only stays empty)
local RING_PIXELS : number = 512  -- canvas of the landing ring, whatever its size in studs
local RING_EDGE   : number = 14   -- outline of the ring, in canvas pixels
local RING_START  : number = 0.94 -- the closing ring, as a share of the canvas: its outline just fits
local RING_END    : number = 0.6  -- the circle it closes to
local RING_STAY   : number = 0.12 -- seconds the closed ring stays, so the hit is seen inside it

-- ── State ──

-- Host folder for anchored emitter parts. Lives under workspace so Roblox
-- actually renders the particles (parented elsewhere = invisible).
local function ensureHost(): Folder
	local existing = Workspace:FindFirstChild(FX_FOLDER_NAME)
	if existing and existing:IsA("Folder") then
		return existing
	end
	local f = Instance.new("Folder")
	f.Name = FX_FOLDER_NAME
	f.Parent = Workspace
	return f
end

local hostFolder : Folder = ensureHost()

-- One Trove tracks every effect we spawn — ClearAll() just calls Clean on it.
-- We swap the Trove on ClearAll (rather than reusing) because Trove errors on
-- Add() while it is cleaning.
local fxTrove = Trove.new()

local EffectsController = {}

-- ── Helpers ──

-- Track `inst` in the current Trove and destroy it after `lifetime` seconds. When
-- it expires it is also removed from the Trove, so the Trove only holds live
-- effects (it used to keep every effect ever spawned until ClearAll). If ClearAll
-- swapped the Trove meanwhile, the old Trove already destroyed it.
-- Returns the function that destroys it now; calling it again does nothing.
local function scheduleDestroy(inst: Instance, lifetime: number): () -> ()
	local trove = fxTrove
	trove:Add(inst)
	local function destroy(): ()
		if trove == fxTrove then
			trove:Remove(inst) -- destroys it and forgets it
		else
			inst:Destroy()
		end
	end
	task.delay(lifetime, destroy)
	return destroy
end

-- An invisible anchored Part at `atCFrame` that hosts emitters.
local function makeHost(name: string, atCFrame: CFrame): Part
	local host = Instance.new("Part")
	host.Name         = name
	host.Size         = Vector3.new(0.05, 0.05, 0.05)
	host.Transparency = 1
	host.Anchored     = true
	host.CanCollide   = false
	host.CanQuery     = false
	host.CanTouch     = false
	host.CFrame       = atCFrame
	host.Parent       = hostFolder
	return host
end

-- Longest particle lifetime of `emitter` (DEFAULT_PARTICLE_LIFETIME when unreadable).
local function maxLifetime(emitter: ParticleEmitter): number
	local ok, val = pcall(function()
		return emitter.Lifetime.Max
	end)
	if ok and typeof(val) == "number" then
		return math.max(val, 0.1)
	end
	return DEFAULT_PARTICLE_LIFETIME
end

-- ── EmitParticle ──
-- One burst: clones the emitter template to a tiny anchored Part at the target
-- CFrame, turns the clone's Enabled off (so a template left Enabled in Studio
-- does not keep emitting until cleanup), calls :Emit(count) (default 10), then
-- schedules destruction once the longest-lived particle has had time to die.
-- Anchored = no physics jitter; CanCollide off so it doesn't push players.
function EffectsController.EmitParticle(template: ParticleEmitter, atCFrame: CFrame, count: number?): ()
	local n = count or DEFAULT_EMIT_COUNT
	local host = makeHost(`FX_Particle_{template.Name}`, atCFrame)

	local emitter = template:Clone() :: ParticleEmitter
	emitter.Enabled = false
	emitter.Parent = host
	emitter:Emit(n)

	scheduleDestroy(host, maxLifetime(emitter) + 0.1)
end

-- ── EmitBurst ──
-- A burst of a whole effect: `template` is a ParticleEmitter, or any Instance
-- (Attachment, Part, Model, Folder) holding several emitters (sparks + smoke +
-- flash). Every ParticleEmitter in the clone is turned off and emits once: its
-- "EmitCount" attribute when it has one, else `count` (default 10); an
-- "EmitDelay" attribute (seconds) delays that emitter. Returns the number of
-- emitters that fired. Cleaned up once the slowest particle has died.
function EffectsController.EmitBurst(template: Instance, atCFrame: CFrame, count: number?): number
	if template:IsA("ParticleEmitter") then
		EffectsController.EmitParticle(template, atCFrame, count)
		return 1
	end
	local n = count or DEFAULT_EMIT_COUNT
	local host = makeHost(`FX_Burst_{template.Name}`, atCFrame)
	local clone = template:Clone()
	if clone:IsA("BasePart") then
		clone.Anchored = true
		clone.CanCollide = false
		clone.CanQuery = false
		clone.CanTouch = false
		clone.Transparency = 1
		clone.CFrame = atCFrame
	elseif clone:IsA("Model") then
		clone:PivotTo(atCFrame)
	end
	clone.Parent = host

	local life = 0.1
	local fired = 0
	for _, d in clone:GetDescendants() do
		if d:IsA("ParticleEmitter") then
			d.Enabled = false
			local amount = tonumber(d:GetAttribute("EmitCount")) or n
			local delay = tonumber(d:GetAttribute("EmitDelay")) or 0
			if delay > 0 then
				task.delay(delay, function()
					if d.Parent ~= nil then
						d:Emit(amount)
					end
				end)
			else
				d:Emit(amount)
			end
			fired += 1
			life = math.max(life, delay + maxLifetime(d))
		end
	end
	scheduleDestroy(host, life + 0.1)
	return fired
end

-- ── SpawnBeam ──
-- Clone a beam template between two attachments. We re-parent the clone to
-- the FROM attachment's parent so the Beam shows under a sensible owner; the
-- Attachment0/1 properties point at the user-supplied endpoints. Returns the
-- live Beam so callers can tween or mutate it before it auto-destroys.
function EffectsController.SpawnBeam(
	template       : Beam,
	fromAttachment : Attachment,
	toAttachment   : Attachment,
	lifetime       : number?
): Beam
	local life = lifetime or DEFAULT_BEAM_LIFETIME
	local beam = template:Clone() :: Beam
	beam.Attachment0 = fromAttachment
	beam.Attachment1 = toAttachment
	beam.Enabled     = true
	-- Beams render off any Instance; we host under the from-attachment so the
	-- beam follows that part naturally.
	beam.Parent      = fromAttachment.Parent or hostFolder
	scheduleDestroy(beam, life)
	return beam
end

-- ── SpawnTrail ──
-- Trails need two attachments on a part to render. We assume the template
-- already has them as children (typical authoring); we just parent the clone
-- to the requested host part. If the template has no attachments the trail
-- silently won't render — that's a template config issue, not our problem.
function EffectsController.SpawnTrail(
	template : Trail,
	parent   : BasePart,
	lifetime : number?
): Trail
	local life = lifetime or DEFAULT_TRAIL_LIFETIME
	local trail = template:Clone() :: Trail
	trail.Enabled = true
	trail.Parent  = parent
	scheduleDestroy(trail, life)
	return trail
end

-- ── ShowWord ──
-- A cartoon word that pops up, floats and fades ("POW!", "+10", "แป้ก!"). Only this player sees it.
-- `at` = a point in the world, or a BasePart / Attachment to follow: over a part (a character's
-- Head) the word stands just above it. For a "!" that stays over a head, use { Rise = 0, Tilt = 0 }.
-- Text a player wrote must be filtered by the server first (TextService).
function EffectsController.ShowWord(text: string, at: Vector3 | BasePart | Attachment, options: WordOptions?): ()
	local o : WordOptions = options or {}
	local size = o.Size or 3
	local life = math.max(o.Time or 0.9, 0.1)
	local tilt = o.Tilt or 12

	local gui = Instance.new("BillboardGui")
	gui.Name = "FX_Word"
	gui.AlwaysOnTop = o.AlwaysOnTop ~= false
	gui.LightInfluence = 0
	gui.Size = UDim2.fromScale(size * math.max(3, (utf8.len(text) or #text) * WORD_WIDTH), size)
	local base = Vector3.zero
	local holder : Instance = gui -- what is destroyed at the end
	if typeof(at) == "Vector3" then
		local host = makeHost("FX_Word", CFrame.new(at))
		gui.Adornee = host
		gui.Parent = host
		holder = host
	else
		if at:IsA("BasePart") then
			base = Vector3.new(0, at.Size.Y / 2 + size / 2, 0)
		end
		gui.Adornee = at
		gui.Parent = hostFolder
	end
	gui.StudsOffsetWorldSpace = base

	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.5)
	label.Size = UDim2.fromScale(0.3, 0.3)
	label.Rotation = (math.random() * 2 - 1) * tilt
	label.FontFace = o.Font or WORD_FONT
	label.TextScaled = true
	label.Text = text
	label.TextColor3 = o.Color or Color3.new(1, 1, 1)
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 3
	stroke.Color = o.StrokeColor or Color3.fromRGB(43, 24, 32)
	stroke.Parent = label
	label.Parent = gui

	local fade = TweenInfo.new(life / 3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, life * 2 / 3)
	TweenService:Create(label, TweenInfo.new(math.min(WORD_POP, life / 3), Enum.EasingStyle.Back), { Size = UDim2.fromScale(1, 1) }):Play()
	TweenService:Create(gui, TweenInfo.new(life), { StudsOffsetWorldSpace = base + Vector3.new(0, o.Rise or 2.5, 0) }):Play()
	TweenService:Create(label, fade, { TextTransparency = 1 }):Play()
	TweenService:Create(stroke, fade, { Transparency = 1 }):Play()
	scheduleDestroy(holder, life + 0.05)
end

-- A round frame in the middle of the ring's canvas.
local function ringCircle(gui: SurfaceGui, scale: number, fill: Color3, transparency: number, edge: Color3): Frame
	local circle = Instance.new("Frame")
	circle.AnchorPoint = Vector2.new(0.5, 0.5)
	circle.Position = UDim2.fromScale(0.5, 0.5)
	circle.Size = UDim2.fromScale(scale, scale)
	circle.BackgroundColor3 = fill
	circle.BackgroundTransparency = transparency
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = circle
	local line = Instance.new("UIStroke")
	line.Thickness = RING_EDGE
	line.Color = edge
	line.Parent = circle
	circle.Parent = gui
	return circle
end

-- ── ShowLanding ──
-- A ring on the ground where something will land in `seconds`: an outer ring closes onto the
-- circle and meets it at the moment of landing. Only this player sees it, and it hits nobody.
-- `at` = the point on the ground, or a CFrame whose up axis points out of a slope.
-- Returns a function that takes the ring away early (the attack was cancelled).
function EffectsController.ShowLanding(at: Vector3 | CFrame, seconds: number, options: LandingOptions?): () -> ()
	local o : LandingOptions = options or {}
	local fill = o.Color or Color3.fromRGB(235, 60, 50)
	local edge = o.EdgeColor or Color3.fromRGB(255, 236, 214)
	local time = math.max(seconds, 0)
	local width = (o.Radius or 2) * 2 / RING_END

	local ground = if typeof(at) == "CFrame" then at else CFrame.new(at)
	local host = makeHost("FX_Landing", ground * CFrame.new(0, 0.1, 0)) -- just above the ground: no flicker
	host.Size = Vector3.new(width, 0.05, width)
	host.CastShadow = false
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Top
	gui.LightInfluence = 0
	gui.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	gui.CanvasSize = Vector2.new(RING_PIXELS, RING_PIXELS)
	ringCircle(gui, RING_END, fill, 0.45, edge)
	local closing = ringCircle(gui, RING_START, fill, 1, edge)
	gui.Parent = host
	TweenService:Create(closing, TweenInfo.new(time, Enum.EasingStyle.Linear), { Size = UDim2.fromScale(RING_END, RING_END) }):Play()
	return scheduleDestroy(host, time + RING_STAY)
end

-- ── ClearAll ──
-- Wipe every effect we've spawned. We swap the Trove before calling Clean so
-- new spawns triggered from within cleanup callbacks attach to the FRESH
-- trove instead of erroring on the one being cleaned.
function EffectsController.ClearAll(): ()
	local old = fxTrove
	fxTrove = Trove.new()
	old:Clean()
end

return EffectsController :: EffectsControllerType
