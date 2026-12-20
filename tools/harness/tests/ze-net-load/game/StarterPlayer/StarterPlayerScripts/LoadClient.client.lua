local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)
local Net = Gaxia.Net

if game:GetService("Players").LocalPlayer.Name == "Abuser" then
	task.wait(3)
	for _ = 1, 2000 do
		Net.Client.Fire("Spam", {})
	end
	task.wait(10)
	for _ = 1, 50 do
		for i = 1, 8 do
			Net.Client.Fire("Rotate" .. i, {})
		end
	end
	task.wait(10)
	for _ = 1, 15 do
		Net.Client.Fire("Slow", {})
	end
	task.wait(15.5) -- again just before the scenario makes this player leave
	for _ = 1, 15 do
		Net.Client.Fire("Slow", {})
	end
else
	local served, sent = 0, 0
	for n = 1, 160 do
		sent += 1
		local result = Net.Client.Invoke("Work", { n = n })
		if result.ok and result.data == n then
			served += 1
		end
		task.wait(0.2)
	end
	print(`[Honest] {if served == sent then "ok" else "FAIL"}: served {served}/{sent}`)
end
