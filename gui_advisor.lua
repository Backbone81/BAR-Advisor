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
-- team being watched). Each row has two buttons: Snooze hides the reminder for SNOOZE_MINUTES of game time, Dismiss
-- for the rest of the game; both silence its voice line too. The panel is hidden while no reminder is active. Drag it
-- anywhere else to move it; only its position is saved.

--------------------------------------------------------------------------------
-- Configuration
--------------------------------------------------------------------------------

local SNOOZE_MINUTES = 5
local UPDATE_SECONDS = 0.5 -- the Advisor checks its conditions once per game second

-- Sizes in pixels at a widget scale of 1.
local FONT_SIZE = 14
local ROW_HEIGHT = 26
local PADDING = 8
local BUTTON_GAP = 4

local TITLE = "Advisor"
local TITLE_COLOR = "\255\190\190\190"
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
local glCreateList = gl.CreateList
local glDeleteList = gl.DeleteList

local mathFloor = math.floor
local mathIsInRect = math.isInRect
local mathMax = math.max
local mathMin = math.min

local vsx, vsy = spGetViewGeometry()
local widgetScale = 1
local font
local UiElement, UiButton

-- Top left corner of the panel, as a fraction of the screen size, so that it keeps its place when the screen size
-- changes. Saved in the widget's config.
local positionX = 0.75
local positionY = 0.8

local area -- { left, bottom, right, top } in pixels while the panel is shown, nil while hidden
local buttons = {} -- { left, bottom, right, top, key, isDismiss }[]
local displayList
local dragOffset -- { x, y } from the mouse to the panel's top left corner while it is dragged, nil otherwise
local secondsSinceUpdate = 0

--------------------------------------------------------------------------------
-- Panel
--------------------------------------------------------------------------------

local function getRowText(reminder)
	if reminder.idleCount and reminder.idleCount > 1 then
		return reminder.text .. " (" .. reminder.idleCount .. ")"
	end
	return reminder.text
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
	buttons = {}
end

-- Lays the panel out for the current reminders and records it in a display list; called whenever they may have changed.
local function update()
	local advisor = WG.advisor
	local reminders = advisor and advisor.getActiveReminders(spGetMyTeamID()) or {}
	if #reminders == 0 then
		hide()
		return
	end

	local fontSize = FONT_SIZE * widgetScale
	local rowHeight = mathFloor(ROW_HEIGHT * widgetScale)
	local padding = mathFloor(PADDING * widgetScale)
	local buttonGap = mathFloor(BUTTON_GAP * widgetScale)
	local snoozeWidth = mathFloor(font:GetTextWidth(SNOOZE_LABEL) * fontSize) + 2 * padding
	local dismissWidth = mathFloor(font:GetTextWidth(DISMISS_LABEL) * fontSize) + 2 * padding

	local textWidth = font:GetTextWidth(TITLE) * fontSize
	for _, reminder in ipairs(reminders) do
		textWidth = mathMax(textWidth, font:GetTextWidth(getRowText(reminder)) * fontSize)
	end
	local width = mathFloor(textWidth) + snoozeWidth + dismissWidth + buttonGap + 3 * padding
	local height = (#reminders + 1) * rowHeight + 2 * padding

	-- Kept on screen, also when the panel grows or the screen shrinks.
	local left = mathMax(0, mathMin(mathFloor(positionX * vsx), vsx - width))
	local top = mathMin(vsy, mathMax(mathFloor(positionY * vsy), height))
	area = { left, top - height, left + width, top }

	buttons = {}
	local dismissLeft = area[3] - padding - dismissWidth
	local snoozeLeft = dismissLeft - buttonGap - snoozeWidth
	for index, reminder in ipairs(reminders) do
		local rowTop = top - padding - index * rowHeight
		local buttonBottom = rowTop - rowHeight + buttonGap
		buttons[#buttons + 1] = { snoozeLeft, buttonBottom, snoozeLeft + snoozeWidth, rowTop, reminder.key, false }
		buttons[#buttons + 1] = { dismissLeft, buttonBottom, dismissLeft + dismissWidth, rowTop, reminder.key, true }
	end

	if displayList then
		glDeleteList(displayList)
	end
	displayList = glCreateList(function()
		UiElement(area[1], area[2], area[3], area[4], 1, 1, 1, 1)
		for _, button in ipairs(buttons) do
			UiButton(button[1], button[2], button[3], button[4], 1, 1, 1, 1)
		end
		font:Begin()
		font:Print(TITLE_COLOR .. TITLE, left + padding, top - padding - rowHeight * 0.5, fontSize, "vo")
		for index, reminder in ipairs(reminders) do
			local rowMiddle = top - padding - (index + 0.5) * rowHeight + buttonGap * 0.5
			font:Print(getRowText(reminder), left + padding, rowMiddle, fontSize, "vo")
		end
		for _, button in ipairs(buttons) do
			local label = button[6] and DISMISS_LABEL or SNOOZE_LABEL
			font:Print(label, (button[1] + button[3]) * 0.5, (button[2] + button[4]) * 0.5, fontSize, "cvo")
		end
		font:End()
	end)

	if WG.guishader then
		WG.guishader.InsertRect(area[1], area[2], area[3], area[4], "advisor")
	end
end

local function isOnPanel(x, y)
	return area ~= nil and mathIsInRect(x, y, area[1], area[2], area[3], area[4])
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
	update()
end

function widget:Initialize()
	widget:ViewResize()
end

function widget:Shutdown()
	hide()
end

function widget:Update(dt)
	secondsSinceUpdate = secondsSinceUpdate + dt
	if secondsSinceUpdate >= UPDATE_SECONDS then
		secondsSinceUpdate = 0
		update()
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
	end
end

-- Claims every click on the panel, so that it never reaches the units below.
function widget:MousePress(x, y, button)
	if not isOnPanel(x, y) then
		return false
	end
	if button ~= 1 then
		return true
	end
	local advisor = WG.advisor
	for _, panelButton in ipairs(buttons) do
		if advisor and mathIsInRect(x, y, panelButton[1], panelButton[2], panelButton[3], panelButton[4]) then
			if panelButton[6] then
				advisor.dismiss(spGetMyTeamID(), panelButton[5])
			else
				advisor.snooze(spGetMyTeamID(), panelButton[5], SNOOZE_MINUTES * 60)
			end
			update()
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
		update()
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
