--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   CameraController
-- Location: ReplicatedStorage/__GaxPkgs/Client/CameraController
-- Purpose:  Camera effects helper — perlin-based screen shake and
--           tweened FOV. Owns ONE RenderStepped connection that
--           applies a per-frame offset additively to the live
--           camera CFrame, so it composes with default Roblox
--           camera controllers (Classic, OrbitalCamera, etc.)
--           instead of fighting them.
--           Also a fixed-angle camera rig (StartRig): pitch and yaw,
--           pan, zoom, bounds, follow, screen-width framing, and areas
--           in the world that turn the view. Its
--           maths is in Shared/CameraRigMath. With the Pointer
--           package installed it pans on drags and zooms on pinch.
-- ─────────────────────────────────────────────────────────────

local CollectionService = game:GetService("CollectionService")
local RunService        = game:GetService("RunService")
local TweenService      = game:GetService("TweenService")
local Workspace         = game:GetService("Workspace")

-- ── Dependencies ──
local Signal        = require(script.Parent.Parent.Shared.Signal)
local CameraRigMath = require(script.Parent.Parent.Shared.CameraRigMath)

-- ── Types ──

export type RigConfig = {
	Pitch      : number, -- degrees down from horizontal (0 = side view)
	Yaw        : number, -- degrees about the Y axis
	Fov        : number?, -- default 40
	Focus      : Vector3?, -- start point (default 0,0,0)
	Follow     : (BasePart | () -> Vector3)?, -- overrides Focus each frame
	Bounds     : ({ Min: Vector3, Max: Vector3 } | (Vector3) -> Vector3)?,
	Zoom       : { Min: number, Max: number, Start: number }, -- studs, or factors with ViewWidth
	ViewWidth  : number?, -- studs across the screen at zoom 1
	Smoothing  : number?, -- 0 = none; else the rate of 1 - exp(-rate·dt)
	UsePointer : boolean?, -- default true when the Pointer package is installed
	-- Parts in the world that say how to look at what is in them: tagged Tag (default "CameraArea"), with
	-- number attributes Yaw, Pitch and Zoom (each optional; Zoom in the unit of Zoom.Start). Between two
	-- areas the view blends over Blend studs (default 10); outside all of them it stays as it was. An area
	-- with Zoom sets the zoom every frame, so SetZoom and pinching do nothing in it.
	Areas      : { Tag: string?, Blend: number? }?,
	-- With Smoothing: when the focus is this many studs away (a respawn), show it at once (default: never)
	SnapDistance : number?,
}

export type CameraControllerType = {
	Shake          : (intensity: number, duration: number) -> (), -- intensity in degrees
	SetFOV         : (fov: number, duration: number?) -> (),
	ResetFOV       : (duration: number?) -> (),
	GetCamera      : () -> Camera,
	StartRig       : (config: RigConfig) -> (),
	StopRig        : () -> (),
	IsRigRunning   : () -> boolean,
	Pan            : (screenDelta: Vector2) -> (),
	SetFocus       : (v: Vector3) -> (),
	GetFocus       : () -> Vector3,
	SetZoom        : (z: number) -> (),
	GetZoom        : () -> number,
	GetYaw         : () -> number, -- degrees
	-- (intensity, duration)
	OnShakeStarted : Signal.Signal<number, number>,
	-- () — the current shake decayed to zero
	OnShakeEnded   : Signal.Signal<()>,
	-- (focus, distance in studs) — at most once per frame, only when the rig moved
	RigChanged     : Signal.Signal<Vector3, number>,
}

-- The part of Gaxia.Pointer the rig uses (Pointer is an optional package).
type PointerLike = {
	Drag : Signal.Signal<Vector2, Vector2, string?>,
	Zoom : Signal.Signal<number, Vector2>,
}

-- Client-only: shake/FOV are meaningless on the server. Return a typed empty
-- shell so server-side typeof(require(...)) still resolves.
if not RunService:IsClient() then
	return ({} :: any) :: CameraControllerType
end

-- The Pointer package, when it is installed next to this module.
local pointerModule = script.Parent:FindFirstChild("Pointer")
local Pointer : PointerLike? = if pointerModule and pointerModule:IsA("ModuleScript") then require(pointerModule) else nil

-- ── Constants ──
local DEFAULT_FOV       : number = 70    -- matches Roblox Camera default
local RIG_FOV           : number = 40    -- rig default; a narrow FOV flattens a top-down view
local RIG_BIND_NAME     : string = "GaxiaCameraRig"
local RIG_PRIORITY      : number = Enum.RenderPriority.Camera.Value + 1 -- after Roblox's camera scripts
local DEFAULT_FOV_TIME  : number = 0.3   -- seconds; snappy but not jarring
local SHAKE_FREQUENCY   : number = 18    -- perlin sample rate; higher = jitter, lower = sway
local SHAKE_SEED_X      : number = 1009  -- decoupled prime seeds keep X/Y orthogonal
local SHAKE_SEED_Y      : number = 2087  -- (avoids "diagonal-only" shake artifacts)

-- ── State ──
-- Shake is a single global event — stacking shakes would feel chaotic, so a
-- new Shake() supersedes any in-flight shake instead of compositing.
local shakeIntensity : number = 0
local shakeRemaining : number = 0
local shakeStartedAt : number = 0
local shakeDuration  : number = 0
local activeShakeFOVTween: Tween? = nil

-- Rig state. `rig` is nil while the rig is stopped.
local rig           : RigConfig? = nil
local rigFocus      : Vector3 = Vector3.zero -- target focus (after bounds)
local rigZoom       : number = 0             -- in studs, or a factor with ViewWidth
local rigShownFocus : Vector3 = Vector3.zero -- what the camera shows (smoothed)
local rigShownDist  : number = 0
local rigYaw        : number = 0             -- what the areas ask for, in degrees
local rigPitch      : number = 0
local rigShownYaw   : number = 0             -- what the camera shows
local rigShownPitch : number = 0
local rigLastFocus  : Vector3? = nil         -- last RigChanged payload
local rigLastDist   : number = 0
local rigSavedType  : Enum.CameraType = Enum.CameraType.Custom
local rigSavedFov   : number = DEFAULT_FOV
local rigConns      : { Signal.Connection } = {}

-- (intensity, duration)
local OnShakeStarted = Signal.new() :: Signal.Signal<number, number>
-- ()
local OnShakeEnded   = Signal.new() :: Signal.Signal<()>
-- (focus, distance in studs)
local RigChanged     = Signal.new() :: Signal.Signal<Vector3, number>

local CameraController = {}
CameraController.OnShakeStarted = OnShakeStarted
CameraController.OnShakeEnded   = OnShakeEnded
CameraController.RigChanged     = RigChanged

-- ── Internal helpers ──

-- Resolve workspace.CurrentCamera lazily. Camera can re-spawn on respawn /
-- workspace reset, so we don't cache the reference between calls.
local function getCamera(): Camera
	return Workspace.CurrentCamera :: Camera
end

-- ── GetCamera ──
function CameraController.GetCamera(): Camera
	return getCamera()
end

-- ── Shake ──
-- Shakes the camera for `duration` seconds. `intensity` is the largest turn of the
-- camera in DEGREES (pitch and yaw, at the start; not studs): 0.5 is a light bump,
-- 2 a hit, 5 an explosion. The shake decays LINEARLY toward zero — linear gives the
-- cleanest "punch then settle" feel. A new Shake replaces the current one.
function CameraController.Shake(intensity: number, duration: number): ()
	if intensity <= 0 or duration <= 0 then return end
	-- If already shaking, swap parameters but keep the per-frame loop running.
	-- The OnShakeEnded fires once when the *current* shake ends, so consumers
	-- get one signal per logical end-of-shake.
	shakeIntensity = intensity
	shakeRemaining = duration
	shakeDuration  = duration
	shakeStartedAt = os.clock()
	OnShakeStarted:Fire(intensity, duration)
end

-- ── SetFOV ──
-- Tween-based FOV change. Cancels any prior in-flight tween so a fast pair of
-- calls (e.g. ADS in → ADS out) doesn't blend at half-way and look mushy.
function CameraController.SetFOV(fov: number, duration: number?): ()
	local cam = getCamera()
	if activeShakeFOVTween then
		activeShakeFOVTween:Cancel()
		activeShakeFOVTween = nil
	end
	local t = TweenService:Create(
		cam,
		TweenInfo.new(duration or DEFAULT_FOV_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ FieldOfView = fov }
	)
	activeShakeFOVTween = t
	t:Play()
end

-- ── ResetFOV ──
-- Convenience wrapper; same tween path so it cancels in-flight changes cleanly.
function CameraController.ResetFOV(duration: number?): ()
	CameraController.SetFOV(DEFAULT_FOV, duration)
end

-- ── Per-frame offset ──
-- We multiply the camera's existing CFrame by a tiny rotation offset every
-- RenderStepped. This is non-destructive — when shakeRemaining hits 0 we stop
-- multiplying and the camera returns to whatever the default controller put
-- it at. We use math.noise (perlin) instead of math.random so successive
-- frames are SMOOTHLY varying (random would alias as flicker at 60Hz).
-- Advances the shake by dt and returns this frame's offset, or nil when there is none.
local function stepShake(dt: number): CFrame?
	if shakeRemaining <= 0 then
		return nil
	end
	shakeRemaining -= dt
	if shakeRemaining <= 0 then
		shakeRemaining = 0
		shakeIntensity = 0
		OnShakeEnded:Fire()
		return nil
	end

	-- Linear decay from full intensity at start to 0 at end.
	local decay  : number = shakeRemaining / shakeDuration
	local amp    : number = shakeIntensity * decay
	local now    : number = os.clock()
	-- math.noise returns [-1, 1] roughly — multiply by amp to get the offset.
	local offX   : number = math.noise(SHAKE_SEED_X, now * SHAKE_FREQUENCY) * amp
	local offY   : number = math.noise(SHAKE_SEED_Y, now * SHAKE_FREQUENCY) * amp
	-- Apply as a small rotation about local X/Y.
	return CFrame.Angles(math.rad(offY), math.rad(offX), 0)
end

RunService.RenderStepped:Connect(function(dt: number): ()
	-- While the rig runs, it applies the shake itself after setting the camera.
	if rig ~= nil then
		return
	end
	local offset = stepShake(dt)
	if offset == nil then
		return
	end
	local cam = getCamera()
	-- Multiplying CFrames composes, so this rides on top of whatever the
	-- player / scripted camera did this frame — never replacing it.
	cam.CFrame = cam.CFrame * offset
end)

-- ── Rig ──

-- The camera distance in studs for a zoom value (studs, or a factor of the ViewWidth distance).
local function rigDistance(config: RigConfig, zoom: number): number
	local viewWidth = config.ViewWidth
	if viewWidth == nil then
		return zoom
	end
	-- Recomputed from the live viewport, so a rotation or resize keeps the factor.
	local viewport = getCamera().ViewportSize
	local aspect = if viewport.Y > 0 then viewport.X / viewport.Y else 1
	return zoom * CameraRigMath.BaseDistance(viewWidth, config.Fov or RIG_FOV, aspect)
end

local function applyBounds(config: RigConfig, focus: Vector3): Vector3
	local bounds = config.Bounds
	if bounds == nil then
		return focus
	elseif type(bounds) == "function" then
		return bounds(focus)
	end
	return CameraRigMath.Clamp(focus, bounds)
end

local function followTarget(config: RigConfig): Vector3?
	local follow = config.Follow
	if follow == nil then
		return nil
	elseif type(follow) == "function" then
		return follow()
	end
	return follow.Position
end

-- Takes the view of the areas around the shown focus as the target; without Areas, the config's own.
local function readView(config: RigConfig): ()
	local areas = config.Areas
	if areas == nil then
		rigYaw, rigPitch = config.Yaw, config.Pitch
		rigShownYaw, rigShownPitch = rigYaw, rigPitch
		return
	end
	local parts: { BasePart } = {}
	for _, instance in CollectionService:GetTagged(areas.Tag or "CameraArea") do
		if instance:IsA("BasePart") then
			table.insert(parts, instance)
		end
	end
	local view = CameraRigMath.AreaView(parts, rigShownFocus, areas.Blend or 10)
	rigYaw = view.Yaw or rigYaw
	rigPitch = view.Pitch or rigPitch
	if view.Zoom then
		rigZoom = math.clamp(view.Zoom, config.Zoom.Min, config.Zoom.Max)
	end
end

local function stepRig(dt: number): ()
	local config = rig
	if config == nil then
		return
	end
	local target = followTarget(config)
	if target then
		rigFocus = applyBounds(config, target)
	end
	local smoothing = config.Smoothing or 0
	local snap = config.SnapDistance
	local alpha = if smoothing > 0 then 1 - math.exp(-smoothing * dt) else 1
	if snap and (rigFocus - rigShownFocus).Magnitude > snap then
		alpha = 1
	end
	rigShownFocus = if alpha < 1 then rigShownFocus:Lerp(rigFocus, alpha) else rigFocus
	readView(config)
	local distance = rigDistance(config, rigZoom)
	if alpha < 1 then
		rigShownDist += (distance - rigShownDist) * alpha
		rigShownYaw += CameraRigMath.ShortTurn(rigYaw - rigShownYaw) * alpha
		rigShownPitch += (rigPitch - rigShownPitch) * alpha
	else
		rigShownDist, rigShownYaw, rigShownPitch = distance, rigYaw, rigPitch
	end

	local cam = getCamera()
	local cf = CameraRigMath.CameraCFrame(rigShownFocus, rigShownPitch, rigShownYaw, rigShownDist)
	local offset = stepShake(dt)
	cam.CFrame = if offset then cf * offset else cf

	if rigLastFocus ~= rigShownFocus or rigLastDist ~= rigShownDist then
		rigLastFocus = rigShownFocus
		rigLastDist = rigShownDist
		RigChanged:Fire(rigShownFocus, rigShownDist)
	end
end

-- Starts the fixed-angle camera rig: saves the camera's CameraType and FieldOfView, sets Scriptable
-- and drives the camera every frame. Zoom is in studs, or factors of the ViewWidth distance when
-- ViewWidth is set. With the Pointer package (UsePointer, default on) drags with no owner pan and
-- pinch/wheel zooms. A rig already running is stopped first. Errors (camera unchanged) when Zoom.Min > Zoom.Max.
function CameraController.StartRig(config: RigConfig): ()
	if config.Zoom.Min > config.Zoom.Max then
		error(`[CameraController] StartRig: Zoom.Min ({config.Zoom.Min}) is more than Zoom.Max ({config.Zoom.Max})`, 2)
	end
	if rig ~= nil then
		CameraController.StopRig()
	end
	local cam = getCamera()
	rigSavedType = cam.CameraType
	rigSavedFov = cam.FieldOfView
	if activeShakeFOVTween then
		activeShakeFOVTween:Cancel()
		activeShakeFOVTween = nil
	end
	cam.CameraType = Enum.CameraType.Scriptable
	cam.FieldOfView = config.Fov or RIG_FOV

	rig = config
	rigZoom = math.clamp(config.Zoom.Start, config.Zoom.Min, config.Zoom.Max)
	rigFocus = applyBounds(config, followTarget(config) or config.Focus or Vector3.zero)
	rigShownFocus = rigFocus
	rigYaw, rigPitch = config.Yaw, config.Pitch
	readView(config)
	rigShownYaw, rigShownPitch = rigYaw, rigPitch
	rigShownDist = rigDistance(config, rigZoom)
	rigLastFocus = nil

	local pointer = Pointer
	if pointer and config.UsePointer ~= false then
		table.insert(rigConns, pointer.Drag:Connect(function(_pos: Vector2, delta: Vector2, owner: string?): ()
			if owner == nil then
				CameraController.Pan(delta)
			end
		end))
		table.insert(rigConns, pointer.Zoom:Connect(function(factor: number, _pos: Vector2): ()
			CameraController.SetZoom(rigZoom * factor)
		end))
	end
	RunService:BindToRenderStep(RIG_BIND_NAME, RIG_PRIORITY, stepRig)
end

-- Stops the rig, disconnects it from the Pointer and restores the saved CameraType and FieldOfView.
function CameraController.StopRig(): ()
	if rig == nil then
		return
	end
	rig = nil
	RunService:UnbindFromRenderStep(RIG_BIND_NAME)
	for _, conn in rigConns do
		conn:Disconnect()
	end
	table.clear(rigConns)
	-- A SetFOV tween started during the rig would overwrite the restored FOV.
	if activeShakeFOVTween then
		activeShakeFOVTween:Cancel()
		activeShakeFOVTween = nil
	end
	local cam = getCamera()
	cam.CameraType = rigSavedType
	cam.FieldOfView = rigSavedFov
end

-- True while the rig runs.
function CameraController.IsRigRunning(): boolean
	return rig ~= nil
end

-- Moves the focus by a screen drag in pixels, along the yawed ground axes, so the ground follows
-- the finger; then clamps it to Bounds. Does nothing while the rig is stopped or the viewport has no height.
function CameraController.Pan(screenDelta: Vector2): ()
	local config = rig
	if config == nil then
		return
	end
	local cam = getCamera()
	if cam.ViewportSize.Y <= 0 then
		return
	end
	local distance = rigDistance(config, rigZoom)
	local studs = CameraRigMath.PanStuds(screenDelta, distance, config.Fov or RIG_FOV, cam.ViewportSize.Y, rigShownPitch)
	local yaw = CFrame.Angles(0, math.rad(rigShownYaw), 0)
	rigFocus = applyBounds(config, rigFocus + yaw.RightVector * studs.X + yaw.LookVector * studs.Y)
end

-- Sets the focus (clamped to Bounds). With Follow set, the next frame overrides it.
function CameraController.SetFocus(v: Vector3): ()
	local config = rig
	rigFocus = if config then applyBounds(config, v) else v
end

-- The focus the rig moves to (before smoothing).
function CameraController.GetFocus(): Vector3
	return rigFocus
end

-- Sets the zoom, clamped to Zoom.Min..Max: studs, or a factor with ViewWidth. Does nothing while
-- the rig is stopped.
function CameraController.SetZoom(z: number): ()
	local config = rig
	if config == nil then
		return
	end
	rigZoom = math.clamp(z, config.Zoom.Min, config.Zoom.Max)
end

-- The zoom in its own unit: studs, or a factor with ViewWidth.
function CameraController.GetZoom(): number
	return rigZoom
end

-- The way the rig looks now, in degrees about the Y axis: with Areas it changes on the way. To move
-- something towards the stick as the player sees it: CFrame.Angles(0, math.rad(yaw), 0) * Vector3.new(x, 0, z).
function CameraController.GetYaw(): number
	return rigShownYaw
end

return CameraController :: CameraControllerType
