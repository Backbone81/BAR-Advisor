local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Advisor Panel",
		desc = "Lists the Advisor's active reminders, with buttons to dismiss or snooze each; drag it to move it",
		author = "Backbone",
		date = "December 2026",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

-- Lists the reminders that "Advisor API" (api_advisor.lua) reports as active for the player's team (in a replay: the
-- team being watched). Each row has two icon buttons (images/, named by a tooltip): Snooze hides the reminder for
-- SNOOZE_MINUTES of game time, Dismiss for the rest of the game; both silence its voice line too. The panel is hidden while no reminder is listed. Drag it
-- anywhere else to move it; only its position is saved.
--
-- So that a click never hits a row that moved under the mouse, rows only change place in a way the player can see:
-- - a new reminder is added at the end;
-- - a reminder that is no longer active (resolved, snoozed or dismissed) stays in its place, dimmed, for at least
--   SETTLE_SECONDS, and is removed only while the mouse is off the panel;
-- - a row can be clicked only once it has been active and in the same place for SETTLE_SECONDS; until then it is
--   dimmed. A row moves when one above it is removed; a longer or shorter text, more rows and dragging don't move
--   it. Only the title row is kept on screen, so that the panel can always be dragged back.

--------------------------------------------------------------------------------
-- Configuration
--------------------------------------------------------------------------------

local SNOOZE_MINUTES = 5
local SETTLE_SECONDS = 1
local POLL_SECONDS = 0.1

-- Sizes in pixels at a widget scale of 1.
local FONT_SIZE = 14
local ROW_HEIGHT = 26
local PADDING = 8
local BUTTON_GAP = 4

local TITLE = "Advisor"
local TITLE_COLOR = "\255\190\190\190"
local TEXT_COLOR = "\255\255\255\255"
local DIMMED_TEXT_COLOR = "\255\120\120\120"
local DIMMED_BUTTON_OPACITY = 0.35
local SNOOZE_LABEL = "Snooze " .. SNOOZE_MINUTES .. " min"
local DISMISS_LABEL = "Dismiss"

--------------------------------------------------------------------------------
-- Engine API and state
--------------------------------------------------------------------------------

local spGetMouseState = Spring.GetMouseState
local spGetMyTeamID = Spring.GetMyTeamID
local spGetViewGeometry = Spring.GetViewGeometry
local spSetMouseCursor = Spring.SetMouseCursor

local glCallList = gl.CallList
local glColor = gl.Color
local glCreateList = gl.CreateList
local glDeleteList = gl.DeleteList
local glDeleteTexture = gl.DeleteTexture
local glTexRect = gl.TexRect
local glTexture = gl.Texture

local mathFloor = math.floor
local mathIsInRect = math.isInRect
local mathMax = math.max
local mathMin = math.min

local vsx, vsy = spGetViewGeometry()
local widgetScale = 1
local font
local snoozeImage, dismissImage -- paths of the button icons, set in Initialize
local UiElement, UiButton

-- Top left corner of the panel, as a fraction of the screen size, so that it keeps its place when the screen size
-- changes. Saved in the widget's config.
local positionX = 0.75
local positionY = 0.8

---@class PanelRow
---@field key string
---@field text string
---@field isActive boolean false once the Advisor no longer reports it
---@field changedAt number clock when it was added, became active or inactive, or moved
---@field top number? screen position of its top edge, from the last layout
---@field isDrawnClickable boolean? whether the display list shows it clickable

---@type PanelRow[]
local rows = {} -- in display order
local clock = 0 -- seconds of real time, so that SETTLE_SECONDS also passes while the game is paused
local secondsSincePoll = 0

-- Layout, from the last call of layOut.
local area -- { left, bottom, right, top } in pixels while the panel is shown, nil while hidden
local rowHeight, buttonBottomOffset -- a button spans from a row's top down to top - buttonBottomOffset
local snoozeLeft, snoozeRight, dismissLeft, dismissRight

local displayList
local isDirty = false -- the display list no longer matches the rows
local dragOffset -- { x, y } from the mouse to the panel's top left corner while it is dragged, nil otherwise

--------------------------------------------------------------------------------
-- Panel
--------------------------------------------------------------------------------

local function isClickable(row)
	return row.isActive and clock - row.changedAt >= SETTLE_SECONDS
end

local function isOnPanel(x, y)
	return area ~= nil and mathIsInRect(x, y, area[1], area[2], area[3], area[4])
end

local function setActive(row, isActive)
	if row.isActive ~= isActive then
		row.isActive = isActive
		row.changedAt = clock
		isDirty = true
	end
end

-- Brings the rows in line with the Advisor's active reminders, under the rules at the top of this file.
local function updateRows()
	local advisor = WG.advisor
	local reminders = advisor and advisor.getActiveReminders(spGetMyTeamID()) or {}
	local reminderByKey = {}
	for _, reminder in ipairs(reminders) do
		reminderByKey[reminder.key] = reminder
	end
	local mouseX, mouseY = spGetMouseState()
	local mayRemove = not dragOffset and not isOnPanel(mouseX, mouseY)

	local keptRows = {}
	local isListed = {}
	for _, row in ipairs(rows) do
		local reminder = reminderByKey[row.key]
		setActive(row, reminder ~= nil)
		if reminder and row.text ~= reminder.text then
			row.text = reminder.text
			isDirty = true
		end
		if mayRemove and not row.isActive and clock - row.changedAt >= SETTLE_SECONDS then
			isDirty = true
		else
			keptRows[#keptRows + 1] = row
			isListed[row.key] = true
		end
	end
	for _, reminder in ipairs(reminders) do
		if not isListed[reminder.key] then
			keptRows[#keptRows + 1] = {
				key = reminder.key,
				text = reminder.text,
				isActive = true,
				changedAt = clock,
			}
			isDirty = true
		end
	end
	rows = keptRows

	for _, row in ipairs(rows) do
		if isClickable(row) ~= row.isDrawnClickable then
			isDirty = true
		end
	end
end

-- Places the panel and its rows. A row that moves counts as changed, unless the player drags the panel. A row whose
-- text gets longer or shorter doesn't move.
local function layOut(isDragged)
	local fontSize = FONT_SIZE * widgetScale
	local padding = mathFloor(PADDING * widgetScale)
	local buttonGap = mathFloor(BUTTON_GAP * widgetScale)
	rowHeight = mathFloor(ROW_HEIGHT * widgetScale)
	buttonBottomOffset = rowHeight - buttonGap
	local snoozeWidth = buttonBottomOffset -- square icon buttons
	local dismissWidth = buttonBottomOffset

	local textWidth = font:GetTextWidth(TITLE) * fontSize
	for _, row in ipairs(rows) do
		textWidth = mathMax(textWidth, font:GetTextWidth(row.text) * fontSize)
	end
	local width = mathFloor(textWidth) + snoozeWidth + dismissWidth + buttonGap + 3 * padding
	local height = (#rows + 1) * rowHeight + 2 * padding

	-- Only the title row, by which the panel is dragged, is kept on screen, as wide as the buttons below it: then the
	-- panel's place never depends on its rows. Long texts and rows past the screen edge are the player's to move.
	local titleWidth = snoozeWidth + buttonGap + dismissWidth + 2 * padding
	local titleHeight = padding + rowHeight
	local left = mathMax(0, mathMin(mathFloor(positionX * vsx), vsx - titleWidth))
	local top = mathMin(vsy, mathMax(mathFloor(positionY * vsy), titleHeight))
	-- The buttons come first, so a longer text only widens the panel; they move only when the panel's left edge does.
	local hasButtonsMoved = not isDragged and area ~= nil and left + padding ~= snoozeLeft
	area = { left, top - height, left + width, top }
	snoozeLeft = left + padding
	snoozeRight = snoozeLeft + snoozeWidth
	dismissLeft = snoozeRight + buttonGap
	dismissRight = dismissLeft + dismissWidth

	for index, row in ipairs(rows) do
		local rowTop = top - padding - index * rowHeight
		if not isDragged and row.top and (row.top ~= rowTop or hasButtonsMoved) then
			row.changedAt = clock
		end
		row.top = rowTop
	end
end

local function hide()
	if displayList then
		glDeleteList(displayList)
		displayList = nil
	end
	if area and WG.guishader then
		WG.guishader.RemoveRect("advisor")
	end
	area = nil
end

-- Records the panel in a display list.
local function draw()
	if displayList then
		glDeleteList(displayList)
	end
	local fontSize = FONT_SIZE * widgetScale
	local padding = mathFloor(PADDING * widgetScale)
	displayList = glCreateList(function()
		UiElement(area[1], area[2], area[3], area[4], 1, 1, 1, 1)
		for _, row in ipairs(rows) do
			local opacity = isClickable(row) and 1 or DIMMED_BUTTON_OPACITY
			local bottom = row.top - buttonBottomOffset
			UiButton(snoozeLeft, bottom, snoozeRight, row.top, 1, 1, 1, 1, nil, nil, nil, nil, opacity)
			UiButton(dismissLeft, bottom, dismissRight, row.top, 1, 1, 1, 1, nil, nil, nil, nil, opacity)
		end
		for _, row in ipairs(rows) do
			glColor(1, 1, 1, isClickable(row) and 1 or DIMMED_BUTTON_OPACITY)
			local bottom = row.top - buttonBottomOffset
			glTexture(snoozeImage)
			glTexRect(snoozeLeft, bottom, snoozeRight, row.top)
			glTexture(dismissImage)
			glTexRect(dismissLeft, bottom, dismissRight, row.top)
		end
		glTexture(false)
		glColor(1, 1, 1, 1)
		font:Begin()
		-- The font object is shared with other widgets, and Begin keeps whatever colors the last of them set.
		font:SetTextColor(1, 1, 1, 1)
		font:SetOutlineColor(0, 0, 0, 1)
		font:Print(TITLE_COLOR .. TITLE, area[1] + padding, area[4] - padding - rowHeight * 0.5, fontSize, "vo")
		for _, row in ipairs(rows) do
			local color = isClickable(row) and TEXT_COLOR or DIMMED_TEXT_COLOR
			local middle = row.top - buttonBottomOffset * 0.5
			font:Print(color .. row.text, dismissRight + padding, middle, fontSize, "vo")
		end
		font:End()
	end)
	for _, row in ipairs(rows) do
		row.isDrawnClickable = isClickable(row)
	end
	if WG.guishader then
		WG.guishader.InsertRect(area[1], area[2], area[3], area[4], "advisor")
	end
	isDirty = false
end

local function refresh(isDragged)
	if #rows == 0 then
		hide()
		return
	end
	layOut(isDragged)
	draw()
end

--------------------------------------------------------------------------------
-- Call-ins
--------------------------------------------------------------------------------

function widget:ViewResize()
	vsx, vsy = spGetViewGeometry()
	widgetScale = (0.75 + (vsx * vsy / 6000000)) * WG.FlowUI.scale
	font = WG.fonts.getFont()
	UiElement = WG.FlowUI.Draw.Element
	UiButton = WG.FlowUI.Draw.Button
	refresh(false)
end

function widget:Initialize()
	-- The widget handler records the script's path before Initialize, so the folder may have any name.
	local imageFolder = widget.whInfo.filename:match("^(.*[/\\])") .. "images/"
	snoozeImage = imageFolder .. "snooze.png"
	dismissImage = imageFolder .. "dismiss.png"
	widget:ViewResize()
end

function widget:Shutdown()
	hide()
	-- So that edited icons show after a reload of the widget.
	glDeleteTexture(snoozeImage)
	glDeleteTexture(dismissImage)
end

function widget:Update(dt)
	clock = clock + dt
	secondsSincePoll = secondsSincePoll + dt
	if secondsSincePoll < POLL_SECONDS then
		return
	end
	secondsSincePoll = 0
	updateRows()
	if isDirty then
		refresh(false)
	end
end

function widget:DrawScreen()
	if not displayList then
		return
	end
	glCallList(displayList)
	local x, y = spGetMouseState()
	if isOnPanel(x, y) then
		spSetMouseCursor("cursornormal")
		-- ShowTooltip shows the text for this frame only.
		for _, row in ipairs(rows) do
			local bottom = row.top - buttonBottomOffset
			if WG.tooltip and mathIsInRect(x, y, snoozeLeft, bottom, snoozeRight, row.top) then
				WG.tooltip.ShowTooltip("advisor", SNOOZE_LABEL)
			elseif WG.tooltip and mathIsInRect(x, y, dismissLeft, bottom, dismissRight, row.top) then
				WG.tooltip.ShowTooltip("advisor", DISMISS_LABEL)
			end
		end
	end
end

-- Claims every click on the panel, so that it never reaches the units below. A click on a dimmed button does nothing.
function widget:MousePress(x, y, button)
	if not isOnPanel(x, y) then
		return false
	end
	if button ~= 1 then
		return true
	end
	for _, row in ipairs(rows) do
		local bottom = row.top - buttonBottomOffset
		local isOnSnooze = mathIsInRect(x, y, snoozeLeft, bottom, snoozeRight, row.top)
		local isOnDismiss = mathIsInRect(x, y, dismissLeft, bottom, dismissRight, row.top)
		if isOnSnooze or isOnDismiss then
			local advisor = WG.advisor
			if advisor and isClickable(row) then
				if isOnDismiss then
					advisor.dismiss(spGetMyTeamID(), row.key)
				else
					advisor.snooze(spGetMyTeamID(), row.key, SNOOZE_MINUTES * 60)
				end
				setActive(row, false)
				refresh(false)
			end
			return true
		end
	end
	dragOffset = { area[1] - x, area[4] - y }
	return true
end

function widget:MouseMove(x, y, dx, dy, button)
	if dragOffset then
		positionX = mathMin(1, mathMax(0, (x + dragOffset[1]) / vsx))
		positionY = mathMin(1, mathMax(0, (y + dragOffset[2]) / vsy))
		refresh(true)
	end
end

function widget:MouseRelease(x, y, button)
	dragOffset = nil
end

function widget:GetConfigData()
	return { positionX = positionX, positionY = positionY }
end

function widget:SetConfigData(data)
	positionX = data.positionX or positionX
	positionY = data.positionY or positionY
end
