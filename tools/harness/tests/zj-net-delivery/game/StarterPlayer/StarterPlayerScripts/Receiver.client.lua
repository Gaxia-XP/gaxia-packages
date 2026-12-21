local Net = require(game:GetService("ReplicatedStorage").__GaxPkgs).Net

local early, seq, refs, fx, hit, shownInventory, bigFx = {}, {}, nil, nil, nil, 0, 0
task.wait(3)
task.spawn(Net.OnClient, "Early", function(label, data)
	table.insert(early, label .. ":" .. data.n)
end)
task.spawn(Net.OnClient, "Seq", function(i)
	table.insert(seq, i)
end)
task.spawn(Net.OnClient, "Refs", function(...)
	refs = table.pack(...)
end)
task.spawn(Net.OnClient, "Fx", function(kind, size, cframe)
	fx = kind
		.. ":"
		.. size
		.. ":"
		.. (if typeof(cframe) == "CFrame" then tostring(cframe.Position.Z) else "nil")
end)
task.spawn(Net.OnClient, "Hit", function(part)
	hit = if typeof(part) == "Instance" then part.Name else "nil"
end)
task.spawn(Net.OnClient, "BigFx", function(path)
	bigFx = #path
end)
task.spawn(Net.OnClient, "Inventory", function(count)
	shownInventory = count
end)
task.wait(0.5)
local answer = Net.Client.Invoke("Buy", {})
local inventoryAtAnswer = shownInventory

task.wait(4.5)
local problems = {}
if table.concat(early, ",") ~= "first:1,second:2" then
	table.insert(problems, "early " .. table.concat(early, ","))
end
for i = 1, 60 do
	if seq[i] ~= i then
		table.insert(problems, `seq[{i}]={tostring(seq[i])} (of {#seq})`)
		break
	end
end
if not refs then
	table.insert(problems, "no Refs message")
else
	if refs[1] ~= nil then
		table.insert(problems, "hidden part arrived")
	end
	if refs[2] ~= workspace then
		table.insert(problems, "workspace lost after a nil ref")
	end
	if refs[3] ~= Vector3.new(1.5, -2, 3) then
		table.insert(problems, "Vector3 " .. tostring(refs[3]))
	end
	if not (refs[4] and refs[4].deep.list[2] == "two" and refs[4].deep.list[3] == true) then
		table.insert(problems, "nested table")
	end
	if typeof(refs[5]) ~= "CFrame" or refs[5].Position ~= Vector3.new(1, 2, 3) then
		table.insert(problems, "CFrame " .. tostring(refs[5]))
	end
	if refs.n ~= 5 then
		table.insert(problems, "argument count " .. refs.n)
	end
end
if fx ~= "spark:12.5:6" then
	table.insert(problems, "unreliable " .. tostring(fx))
end
if bigFx ~= 100 then
	table.insert(problems, `large unreliable message lost ({bigFx} of 100 CFrames)`)
end
if hit ~= "Projectile" then
	table.insert(problems, "fired-then-destroyed part arrived as " .. tostring(hit))
end
if not (answer.ok and answer.data == 1 and inventoryAtAnswer == 1) then
	table.insert(
		problems,
		`invoke answer {answer.data} came before its message ({inventoryAtAnswer})`
	)
end
print(
	if #problems == 0 then "[Delivery] ok" else "[Delivery] FAIL: " .. table.concat(problems, " | ")
)
