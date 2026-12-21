local Players = game:GetService("Players")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
local Party, InviteQueue = GaxiaServer.Party, GaxiaServer.InviteQueue

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

local ann = Players:WaitForChild("Ann") :: Player
local partyId = Party.Create(ann) :: string
check(partyId == "party_1", `the first party is {partyId} (test needs an update)`)
-- Another server's party_1 invited Bob while he was offline: what its Invite queued.
InviteQueue.Push(
	"party",
	7002,
	{
		partyId = "party_1",
		jobId = "other-server",
		fromUserId = 9001,
		fromName = "Zed",
		expiresAt = os.time() + 60,
	},
	60
)
-- Ann invites Cara, who is not in this server yet.
check(Party.Invite(ann, 7003) == true, "Ann could not invite Cara")

local bob = Players:WaitForChild("Bob") :: Player
task.wait(1)
local ok = Party.AcceptInvite(bob, "party_1")
check(
	not ok and Party.GetParty(bob) == nil,
	"Bob joined this server's party_1 with an invite from another server's party_1"
)
-- Ann's own invite to Bob is not hidden by the other server's.
check(
	Party.Invite(ann, 7002) == true and Party.AcceptInvite(bob, partyId) == true,
	"Ann's own invite to Bob did not work"
)

local cara = Players:WaitForChild("Cara") :: Player
task.wait(1)
check(
	Party.AcceptInvite(cara, partyId) == true and Party.GetParty(cara) == partyId,
	"Cara could not accept an invite queued on this server"
)
check(
	#Party.GetMembers(partyId) == 3,
	`the party has {#Party.GetMembers(partyId)} members, expected 3`
)

print(if #failed == 0 then "[Invite] ok" else "[Invite] FAIL: " .. table.concat(failed, " | "))
