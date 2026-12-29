--!strict
-- ─────────────────────────────────────────────────────────────
-- HitboxService.lua
-- Location: ServerStorage/__GaxPkgs_Server/Lib/HitboxService
-- Purpose : Hits judged by what the player saw, for players, NPCs and moving traps.
--
-- Access  : GaxiaServer.Hitbox  (server)
-- ─────────────────────────────────────────────────────────────
local Lifecycle = require(script.Parent.ServiceLifecycle)

local HitboxService = {}

Lifecycle.Define(HitboxService, {
	Name = "Hitbox",
	Needs = {},
})

return HitboxService
