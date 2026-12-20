local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Advisor Voice",
		desc = "Speaks the Advisor's active reminders, one every 10 seconds",
		author = "Backbone",
		date = "October 2026",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

-- Speaks the reminders that "Advisor API" (api_advisor.lua) reports as active. Every ANNOUNCEMENT_SECONDS one
-- announcement slot comes up, and the most overdue active reminder (time past its own interval) gets it; priority only
-- breaks ties, so no reminder can crowd out the others. Dismissed and snoozed reminders are not reported, so they stay
-- silent.
-- When watching a replay it logs "[reminder]" lines for every watched team instead of playing sounds, to test the
-- Advisor on past games.

--------------------------------------------------------------------------------
-- Configuration
--------------------------------------------------------------------------------

local ANNOUNCEMENT_SECONDS = 10
local VOLUME = 0.7 -- as BAR's voice notifications; at most 1.0 (OpenAL's gain limit)

---@class Announcement
---@field interval number minimum seconds between two announcements
---@field priority number breaks ties between equally overdue reminders

-- By reminder key. A reminder missing here is announced with DEFAULT_ANNOUNCEMENT.
---@type table<string, Announcement>
local ANNOUNCEMENTS = {
	build_anti_nuke = { interval = 60, priority = 5 },
	build_anti_air = { interval = 60, priority = 4 },
	commander_idle = { interval = 30, priority = 3 },
	tech_one_constructor_idle = { interval = 30, priority = 2 },
	tech_two_constructor_idle = { interval = 30, priority = 2 },
	consider_tech_two = { interval = 120, priority = 1 },
	consider_tech_three = { interval = 120, priority = 1 },
	consider_long_range_plasma_cannon = { interval = 120, priority = 1 },
	build_energy_storage = { interval = 60, priority = 1 },
	consider_energy_converters = { interval = 60, priority = 1 },
}
local DEFAULT_ANNOUNCEMENT = { interval = 60, priority = 0 }

-- Game sounds played for a missing voice line; the first one that exists is used.
local FALLBACK_SOUNDS = {
	"sounds/voice/en/winter/unused/IdleBuilders.wav",
	"sounds/ui/warning1.wav",
}

local DEFAULT_SOUND_FOLDER = "LuaUI/Widgets/bar-advisor/"

--------------------------------------------------------------------------------
-- Engine API and state
--------------------------------------------------------------------------------

local spEcho = Spring.Echo
local spGetAIInfo = Spring.GetAIInfo
local spGetPlayerInfo = Spring.GetPlayerInfo
local spGetTeamInfo = Spring.GetTeamInfo
local spIsReplay = Spring.IsReplay
local spPlaySoundFile = Spring.PlaySoundFile

local GAME_SPEED = Game.gameSpeed
local ANNOUNCEMENT_FRAMES = ANNOUNCEMENT_SECONDS * GAME_SPEED

local isReplayTest = false
local soundFolder
local fallbackSound
local soundFileByKey = {} -- key -> sound file, or false for none; looked up on first use
local lastPlayedFrameByTeam = {} -- teamID -> key -> frame

--------------------------------------------------------------------------------
-- Announcements
--------------------------------------------------------------------------------

local function findSoundFolder()
	-- The widget handler records the script's path before Initialize, so the folder may have any name.
	local widgetFolder = widget.whInfo and widget.whInfo.filename and widget.whInfo.filename:match("^(.*[/\\])")
	soundFolder = (widgetFolder or DEFAULT_SOUND_FOLDER) .. "sounds/"
	for _, file in ipairs(FALLBACK_SOUNDS) do
		if VFS.FileExists(file) then
			fallbackSound = file
			return
		end
	end
end

local function getSoundFile(key)
	if soundFileByKey[key] == nil then
		local file = soundFolder .. key .. ".wav"
		if VFS.FileExists(file) then
			soundFileByKey[key] = file
		else
			soundFileByKey[key] = fallbackSound or false
			spEcho("Advisor Voice: no voice line " .. file .. ", playing a game sound instead")
		end
	end
	return soundFileByKey[key]
end

local function getTeamName(teamID)
	local _, leaderID, _, isAI = spGetTeamInfo(teamID, false)
	if isAI then
		local _, aiName = spGetAIInfo(teamID)
		return aiName or "AI", true
	end
	return leaderID and spGetPlayerInfo(leaderID, false) or "unknown", false
end

-- The active reminder furthest past its interval; one not played since it became active counts from then.
local function pickMostOverdue(reminders, lastPlayedFrames, frame)
	local best, bestOverdue, bestPriority
	for _, reminder in ipairs(reminders) do
		local announcement = ANNOUNCEMENTS[reminder.key] or DEFAULT_ANNOUNCEMENT
		local lastPlayedFrame = lastPlayedFrames[reminder.key]
		local overdue
		if lastPlayedFrame and lastPlayedFrame >= reminder.activeSince then
			overdue = frame - lastPlayedFrame - announcement.interval * GAME_SPEED
		else
			overdue = frame - reminder.activeSince
		end
		local isBetter = not best
			or overdue > bestOverdue
			or (overdue == bestOverdue and announcement.priority > bestPriority)
		if overdue >= 0 and isBetter then
			best, bestOverdue, bestPriority = reminder, overdue, announcement.priority
		end
	end
	return best
end

local function announce(teamID, reminder, frame)
	if isReplayTest then
		local name, isAI = getTeamName(teamID)
		-- The name goes last: it may contain spaces.
		spEcho(
			string.format(
				"[reminder] f=%d team=%d ai=%d key=%s idle=%d name=%s",
				frame,
				teamID,
				isAI and 1 or 0,
				reminder.key,
				reminder.idleCount or 0,
				name
			)
		)
		return
	end
	local soundFile = getSoundFile(reminder.key)
	if soundFile then
		spPlaySoundFile(soundFile, VOLUME, "ui")
	end
	local text = reminder.text
	if reminder.idleCount and reminder.idleCount > 1 then
		text = text .. " (" .. reminder.idleCount .. ")"
	end
	spEcho("Reminder: " .. text)
end

--------------------------------------------------------------------------------
-- Call-ins
--------------------------------------------------------------------------------

function widget:Initialize()
	isReplayTest = spIsReplay()
	findSoundFolder()
end

function widget:GameFrame(frame)
	local advisor = WG.advisor
	if frame % ANNOUNCEMENT_FRAMES ~= 0 or not advisor then
		return
	end
	for _, teamID in ipairs(advisor.getTeamIDs()) do
		lastPlayedFrameByTeam[teamID] = lastPlayedFrameByTeam[teamID] or {}
		local lastPlayedFrames = lastPlayedFrameByTeam[teamID]
		local reminder = pickMostOverdue(advisor.getActiveReminders(teamID), lastPlayedFrames, frame)
		if reminder then
			lastPlayedFrames[reminder.key] = frame
			announce(teamID, reminder, frame)
		end
	end
end
