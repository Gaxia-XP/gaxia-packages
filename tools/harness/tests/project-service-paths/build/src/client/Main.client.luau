print("[client]", require(game:GetService("ReplicatedStorage"):WaitForChild("Shared")))
local GuiService = game:GetService("GuiService")
print("[insets]", GuiService:GetInsetArea(Enum.ScreenInsets.None).Min.Y, GuiService:GetInsetArea(Enum.ScreenInsets.CoreUISafeInsets).Min.Y)
