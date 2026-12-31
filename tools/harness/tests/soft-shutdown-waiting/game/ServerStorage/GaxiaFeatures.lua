local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)
return {
	Services = if GaxiaServer.SoftShutdown.IsReservedServer() then {} else { "Data", "Player" },
}
