local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

local client = game:GetService("ReplicatedStorage").__GaxPkgs.Client
local failed = {}

for _, key in
	{
		"Input",
		"Camera",
		"Sound",
		"Effects",
		"AntiCheat",
		"ChatFeedback",
		"DebugConsole",
		"Dialog",
		"Tooltip",
		"Cutscene",
		"Prompt",
	}
do
	if (Gaxia :: any)[key] == nil then
		table.insert(failed, key)
	end
end
for _, module in client.UI:GetChildren() do
	if module:IsA("ModuleScript") and (Gaxia.UI :: any)[module.Name] == nil then
		table.insert(failed, "UI." .. module.Name)
	end
end

print(
	"client modules loaded: "
		.. (if #failed == 0 then "all" else "NOT " .. table.concat(failed, ", "))
)
