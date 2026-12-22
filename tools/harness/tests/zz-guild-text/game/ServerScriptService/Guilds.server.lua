local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Guild, Data = GaxiaServer.Guild, GaxiaServer.Data

local failed = false
local invited: { [string]: string } = {}
Guild.OnInvite:Connect(function(player, _, name)
	invited[player.Name] = name
end)

local function check(step: string, got: any, want: any)
	if got ~= want then
		failed = true
		warn(`[GuildText] {step}: got {tostring(got)}, want {tostring(want)}`)
	end
end
local function find(name: string): any
	return Players:FindFirstChild(name)
end
local function store(): any
	return DataStoreService:GetDataStore("GaxiaGuilds")
end

_G.create = function(who: string, name: string, tag: string, want: string)
	local ok, result = Guild.Create(find(who), name, tag)
	check(`create {name} [{tag}]`, if ok then "created" else result, want)
end
_G.disband = function(who: string)
	check("disband", (Guild.Disband(find(who))), true)
end
_G.describe = function(who: string, text: string, want: string)
	local ok, why = Guild.SetDescription(find(who), text)
	check(`describe "{text}"`, if ok then "saved" else why, want)
end
_G.shown = function(who: string, name: string, tag: string, description: string)
	local mine: any = Guild.GetGuild(find(who))
	local byId: any = Guild.GetById(mine.Id)
	for how, g in { GetGuild = mine, GetById = byId } do
		check(`{how} of {who}`, `{g.Name}|{g.Tag}|{g.Description}`, `{name}|{tag}|{description}`)
	end
end
_G.saved = function(who: string, name: string, description: string)
	local social: any = Data.Get(find(who), "Social")
	local raw = store():GetAsync("guild:" .. social.GuildId)
	check(`saved record of {who}`, `{raw.Name}|{raw.Description}`, `{name}|{description}`)
end
-- A guild saved by a version that filtered nothing, with `who` as its owner.
_G.oldGuild = function(who: string, id: string, name: string)
	local player = find(who)
	store():SetAsync("guild:" .. id, {
		Id = id, Name = name, Tag = "OLD", CreatedAt = 1, OwnerUserId = player.UserId, Description = "very rude",
		Members = { [tostring(player.UserId)] = { name = player.Name, role = "Owner", joined = 1 } },
	})
	local social: any = Data.Get(player, "Social") or {}
	social.GuildId = id
	Data.Set(player, "Social", social)
end
_G.invite = function(who: string, userId: number)
	local ok, why = Guild.Invite(find(who), userId)
	check(`invite {userId}`, if ok then true else why, true)
end
_G.queueInvite = function(userId: number, name: string)
	GaxiaServer.InviteQueue.Push("guild", userId, { kind = "guild", guildId = "far", name = name, tag = "FAR",
		fromUserId = 1, fromName = "Someone", at = os.time() }, 600)
end
_G.invitedTo = function(who: string, name: string)
	check(`OnInvite for {who}`, invited[who], name)
	local pending = Guild.GetPendingInvites(find(who))
	check(`pending invite of {who}`, pending[1] and pending[1].name, name)
end
_G.pendingName = function(who: string, name: string)
	local pending = Guild.GetPendingInvites(find(who))
	check(`pending invite of {who}`, pending[1] and pending[1].name, name)
end
_G.copyIsSafe = function(who: string)
	local g: any = Guild.GetGuild(find(who))
	table.clear(g.Members)
	check("RoleOf after clearing the copy's Members", Guild.RoleOf(find(who)), "Owner")
end
_G.nameNow = function(id: string, want: string)
	local g: any = Guild.GetById(id)
	check(`name of {id}`, g.Name, want)
end
_G.finish = function()
	if not failed then
		print("[GuildText] ok")
	end
end
