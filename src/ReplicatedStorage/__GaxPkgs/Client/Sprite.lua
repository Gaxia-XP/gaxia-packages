--!strict
-- ─────────────────────────────────────────────────────────────
-- Module:   Sprite
-- Location: ReplicatedStorage/__GaxPkgs/Client/Sprite
-- Purpose:  Pictures cut out of larger ones (sprite sheets) as ImageLabels: whole, mirrored, only
--           the upper part, or as a frame whose corners keep their size. Many pictures in one file
--           are one upload and one download.
-- ─────────────────────────────────────────────────────────────

local Sprite = {}

-- One picture of a sheet.
export type Picture = {
	Image: string, -- "rbxassetid://…" of the sheet
	-- x, y, width, height in the sheet's pixels (default: all of it). Flip and Share need it, also for
	-- a file that holds one picture only: { 0, 0, its width, its height }.
	Rect: { number }?,
	Slice: { number }?, -- left, top, right, bottom of the part that stretches, in the picture's pixels
	SliceScale: number?, -- how large the corners are drawn (default 1)
}

export type SpriteOptions = {
	Flip: boolean?, -- mirrored left to right. Needs the picture's Rect.
	Share: number?, -- only this share of its height is seen, from the top (default 1). Needs the picture's Rect. Give the label that share of the height too.
}

local warned: { [string]: boolean } = {}

-- Shows `picture` on an ImageLabel or ImageButton that is there already.
function Sprite.Set(label: ImageLabel | ImageButton, picture: Picture, options: SpriteOptions?): ()
	local image = label :: ImageLabel
	local flip = options ~= nil and options.Flip == true
	local share = if options and options.Share then options.Share else 1
	if image.Image ~= picture.Image then
		image.Image = picture.Image
	end
	local rect = picture.Rect
	if rect then
		local x, y, w, h = rect[1], rect[2], rect[3], rect[4] * share
		-- A negative width mirrors: it is counted from the right edge.
		image.ImageRectOffset = Vector2.new(if flip then x + w else x, y)
		image.ImageRectSize = Vector2.new(if flip then -w else w, h)
	else
		if (flip or share ~= 1) and not warned[picture.Image] then
			warned[picture.Image] = true
			warn(`[Sprite] {picture.Image}: Flip and Share need the picture's Rect: \{ 0, 0, width, height } for a whole file`)
		end
		image.ImageRectOffset = Vector2.zero
		image.ImageRectSize = Vector2.zero
	end
	local slice = picture.Slice
	if slice then
		image.ScaleType = Enum.ScaleType.Slice
		image.SliceCenter = Rect.new(slice[1], slice[2], slice[3], slice[4])
		image.SliceScale = picture.SliceScale or 1
	end
end

-- A new ImageLabel with `picture` on it, without a background.
function Sprite.new(parent: Instance, name: string, picture: Picture, size: UDim2, position: UDim2, options: SpriteOptions?): ImageLabel
	local label = Instance.new("ImageLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Size = size
	label.Position = position
	Sprite.Set(label, picture, options)
	label.Parent = parent
	return label
end

return Sprite
