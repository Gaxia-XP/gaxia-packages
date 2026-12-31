local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
Gaxia.Tips.Define({
	{ Id = "Early", Text = "x" },
	{ Id = "Later", Text = "y" },
})
Gaxia.Tips.Done("Early") -- the player did it before anything was known
_G.Tips = Gaxia.Tips
