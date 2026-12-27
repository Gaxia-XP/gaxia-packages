local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.__GaxPkgs).Net
local Codec = require(ReplicatedStorage.__GaxPkgs.Shared.NetCodec)

local failures: { string } = {}

-- A developer's mistakes. None stops this script; each remote says so once, not every frame.
for _ = 1, 30 do
	Net.FireServer("Dash", 1, Vector3.new(1, 2, 3))
	task.wait()
end
Net.FireServer("Grid", { [Vector3.new(1, 0, 1)] = "wall" })
Net.Client.Fire("Aim", { path = { 1, Vector3.new(1, 2, 3) } })
local placed = Net.InvokeServer("Place", { at = CFrame.new(1, 2, 3) })
if placed ~= nil then
	table.insert(failures, `InvokeServer returned {tostring(placed)}`)
end
local opened = Net.Client.Invoke("Open", { door = workspace })
if opened.ok ~= false or opened.code ~= "UNSUPPORTED_TYPE" then
	table.insert(failures, `Client.Invoke returned ok={tostring(opened.ok)} code={tostring(opened.code)}`)
end

-- Control: the numbers of the same vector arrive.
Net.FireServer("Dash", 1, 2, 3)

-- A cheat's own packets skip the check above: the server still refuses and flags them.
local hash = 5381
for i = 1, #"Dash" do
	hash = bit32.band(hash * 33 + string.byte("Dash", i), 0xFFFFFFFF)
end
local folder = ReplicatedStorage:WaitForChild("Events"):WaitForChild("Net")
local key = bit32.bxor(folder:WaitForChild("_gxk"):InvokeServer(), hash)
local remote = folder:WaitForChild(string.format("r%08x", hash))
local vector = Codec.Encode(table.pack(Vector3.new(1, 2, 3)), { key = key, nonce = 5 })
remote:FireServer(vector)
local cframe, refs = Codec.Encode(table.pack(CFrame.new(1, 2, 3)), { key = key, nonce = 6 })
remote:FireServer(cframe, Codec.WireRefs(refs))

task.wait(1)
Net.InvokeServer("Report", failures)
