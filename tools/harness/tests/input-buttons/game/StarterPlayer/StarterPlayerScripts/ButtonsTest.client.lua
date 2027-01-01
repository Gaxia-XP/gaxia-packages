local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)

local failed: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failed, what)
	end
end

local Players = game:GetService("Players")
local Input = Gaxia.Input

local heard: { string } = {}
Input.Bind("Jump", { Enum.KeyCode.Space }, function(_name: string, state: string)
	table.insert(heard, state)
end)
local gui = Instance.new("ScreenGui")
gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
local button = Instance.new("TextButton")
button.Parent = gui

local function action(): InputAction
	return (Players.LocalPlayer:FindFirstChild("GaxiaInput") :: Instance):FindFirstChild("Jump") :: InputAction
end
local function bound(): number
	local count = 0
	for _, binding in action():GetChildren() do
		if binding:IsA("InputBinding") and binding.UIButton == button then
			count += 1
		end
	end
	return count
end

local remove = Input.AddButton("Jump", button)
check(bound() == 1, "the button is not bound to the action")
Input.AddButton("Jump", button)
check(bound() == 1, "the same button is bound twice")
Input.Rebind("Jump", { Enum.KeyCode.F })
check(bound() == 1, "Rebind lost the button")
check(#Input.GetBindings().Jump == 1, "a button shows among the keys")

-- a tap shorter than a simulation step
action():Fire(true)
task.wait()
check(Input.IsHeld("Jump"), "not held")
action():Fire(false)
task.wait()
check(not Input.IsHeld("Jump"), "still held after the release")
check(Input.IsHeld("Jump", 0.5), "a short tap does not count for the minimum time")
task.wait(0.6)
check(not Input.IsHeld("Jump", 0.5), "the minimum time never ends")
check(table.concat(heard, ",") == "Begin,End", `heard {table.concat(heard, ",")}`)

remove()
check(bound() == 0, "remove left the button bound")
Input.Rebind("Jump", { Enum.KeyCode.G })
check(bound() == 0, "a removed button came back")

-- a button for an action that is bound later
Input.AddButton("Grip", button)
Input.Bind("Grip", { Enum.KeyCode.E }, function() end)
local grip = (Players.LocalPlayer:FindFirstChild("GaxiaInput") :: Instance):FindFirstChild("Grip") :: Instance
check(#grip:GetChildren() == 2, "a button added before Bind is lost")
-- a button that goes while it is held (a gui that resets) leaves nothing held
local states: { string } = {}
Input.Bind("Grip", { Enum.KeyCode.E }, function(_name: string, state: string)
	table.insert(states, state)
end)
local function gripAction(): InputAction
	return (Players.LocalPlayer:FindFirstChild("GaxiaInput") :: Instance):FindFirstChild("Grip") :: InputAction
end
gripAction():Fire(true)
task.wait()
button:Destroy()
task.wait()
check(not Input.IsHeld("Grip") and table.concat(states, ",") == "Begin,End", `after the button went: {table.concat(states, ",")}`)
check(#gripAction():GetChildren() == 1, "a destroyed button stays bound")

-- Unbind forgets a button that was added before any Bind
local early = Instance.new("TextButton")
early.Parent = gui
Input.AddButton("Later", early)
Input.Unbind("Later")
Input.Bind("Later", { Enum.KeyCode.L }, function() end)
local later = (Players.LocalPlayer:FindFirstChild("GaxiaInput") :: Instance):FindFirstChild("Later") :: InputAction
check(#later:GetChildren() == 1, "Unbind kept a button that was added before Bind")
Input.Unbind("Later")

-- a remove from before Unbind leaves the new binding alone
local again = Instance.new("TextButton")
again.Parent = gui
local old = Input.AddButton("Grip", again)
Input.Unbind("Grip")
Input.Bind("Grip", { Enum.KeyCode.E }, function() end)
Input.AddButton("Grip", again)
old()
check(#gripAction():GetChildren() == 2, "an old remove took the new button off")
Input.Unbind("Grip")
Input.Bind("Grip", { Enum.KeyCode.E }, function() end)
grip = (Players.LocalPlayer:FindFirstChild("GaxiaInput") :: Instance):FindFirstChild("Grip") :: Instance
check(#grip:GetChildren() == 1, "Unbind kept the button")

-- Roblox's own jump button
local touchGui = Instance.new("ScreenGui")
touchGui.Name = "TouchGui"
local jump = Instance.new("ImageButton")
jump.Name = "JumpButton"
jump.Parent = touchGui
touchGui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
local show = Input.HideJumpButton()
check(not jump.Visible, "the jump button still shows")
jump.Visible = true
task.wait()
check(not jump.Visible, "Roblox brought the jump button back")
local second = jump:Clone()
second.Visible = true
second.Parent = touchGui
task.wait()
check(not second.Visible, "a jump button made later shows")
local unwanted = jump:Clone()
unwanted.Visible = false
unwanted.Parent = touchGui
task.wait()
show()
check(jump.Visible, "show did not bring it back")
check(not unwanted.Visible, "show brought back a button that Roblox had hidden itself")

print(if #failed == 0 then "[ButtonsTest] ok" else "[ButtonsTest] FAIL: " .. table.concat(failed, " | "))
