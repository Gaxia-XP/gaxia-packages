local DataStoreService = game:GetService("DataStoreService")
local GaxiaServer = require(game:GetService("ServerStorage").__GaxPkgs_Server)

local grants: { [string]: number } = {}
local failed: { string } = {}

GaxiaServer.Monetization.RegisterProduct(1, function(player, receipt)
	grants[receipt.PurchaseId] = (grants[receipt.PurchaseId] or 0) + 1
	assert(GaxiaServer.Economy.Add(player, "Gems", 100))
	if receipt.PurchaseId == "D" then
		task.wait(3) -- gives first, then yields: the player leaves meanwhile
	end
end)

local function isStored(purchaseId: string): boolean
	local config = GaxiaServer.Config.Data
	local ok, saved = pcall(function()
		return DataStoreService:GetDataStore(config.StoreName):GetAsync(config.KeyPrefix .. 7001)
	end)
	local receipts = ok and saved and saved.Data and saved.Data.ProcessedReceipts
	return receipts and receipts[purchaseId] ~= nil
end

-- The scenario calls these.
_G.answers = {} :: { [string]: string }
_G.receipt = function(purchaseId: string, label: string)
	_G.answers[label] = "waiting"
	task.spawn(function()
		local decision = GaxiaServer.Monetization.HandleReceipt({ PlayerId = 7001, PurchaseId = purchaseId, ProductId = 1 })
		if decision == Enum.ProductPurchaseDecision.PurchaseGranted and purchaseId ~= "D" and not isStored(purchaseId) then
			table.insert(failed, label .. ": granted but not stored")
		end
		_G.answers[label] = decision.Name
	end)
end
_G.expect = function(label: string, want: string)
	if _G.answers[label] ~= want then
		table.insert(failed, `{label}: {_G.answers[label]}, expected {want}`)
	end
end
_G.finish = function()
	local gems = GaxiaServer.Economy.Get(game:GetService("Players"):GetPlayerByUserId(7001), "Gems")
	for _, id in { "A", "B", "C", "D" } do
		if grants[id] ~= 1 then
			table.insert(failed, `{id} granted {grants[id] or 0} times`)
		end
	end
	if gems ~= 400 then
		table.insert(failed, `{gems} Gems, expected 400`)
	end
	print(if #failed == 0 then "[Receipt] ok" else "[Receipt] FAIL: " .. table.concat(failed, " | "))
end
