local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Advisor API",
		desc = "WG.advisor: which reminders are active, for the Advisor Voice and Advisor Panel widgets",
		author = "Backbone",
		date = "October 2026",
		license = "GNU GPL, v2 or later",
		layer = -1, -- before the widgets that read WG.advisor, so they see this frame's conditions
		enabled = true,
	}
end

-- Decides what the player is reminded of: idle builders, teching up, anti-air, an anti-nuke, a long-range plasma
-- cannon, energy storage and converting surplus energy. It only says which reminders are active; "Advisor Voice"
-- (snd_advisor.lua) speaks them and "Advisor Panel" (gui_advisor.lua) lists them with buttons to dismiss or snooze.
-- Uses only the player's own team (units and income) and gives no orders. When watching a replay it follows every
-- team except Gaia, to test it on past games.
--
-- WG.advisor, while this widget runs:
--   WG.advisor.getTeamIDs()               -> the watched teamIDs: the player's own, or all but Gaia in a replay
--   WG.advisor.getActiveReminders(teamID) -> { key, text, idleCount, activeSince }[], in a fixed order; without
--                                            dismissed and snoozed ones, empty for an unwatched team
--   WG.advisor.dismiss(teamID, key)       -- hides the reminder for the rest of the game
--   WG.advisor.snooze(teamID, key, seconds) -- hides the reminder for this much game time
-- idleCount is the number of idle builders for an idle reminder, nil for the others. activeSince is the game frame
-- since which the reminder has been active without a break.

--------------------------------------------------------------------------------
-- Configuration
--------------------------------------------------------------------------------

local IDLE_SECONDS = 30 -- guarding and assisting are orders, so they don't count as idle
local COMMANDER_MUTE_TECH2_BUILDERS = nil -- mutes the idle commander from this many tech 2 builders; nil: never

-- Reclaiming a wreck makes income spike for a moment, so income thresholds must hold this long.
local INCOME_HOLD_SECONDS = 60

-- Metal income thresholds at which a new lab costs about 90 s of income: T2 lab 2600 metal, Gantry 8000 metal.
local TECH2_METAL_PER_SECOND = 30
local TECH2_MINUTES = 14 -- nil: metal income only
local TECH3_METAL_PER_SECOND = 90 -- no time fallback: tech 3 is an option, not a must

local ANTIAIR_MINUTES = 3
local ANTIAIR_MIN_COUNT = 2

local ANTINUKE_MINUTES = 25
local ANTINUKE_METAL_PER_SECOND = 80 -- if you can afford a nuke, so can an equal opponent

-- Energy above the share level (top bar slider, default 95% of storage) goes to allies, or is lost when they are full
-- or there are none. Energy converters start below that (their slider, default 75%), so energy that stays near the
-- share level means the converters can't keep up with the surplus.
local ENERGY_SHARE_MARGIN = 0.05 -- "near": within this fraction of storage below the share level
local ENERGY_HOLD_SECONDS = 60

-- Energy storage: a team starts with 1000 (BAR's minimum; the commander's 500 is not added), one T1 energy storage adds
-- 6000. BARb Hard builds its first at about 5 min. Before that time, energy near the share level asks for storage
-- instead of converters while there is none: 175 metal is the cheaper fix.
local ENERGY_STORAGE_MINUTES = 6
local ENERGY_STORAGE_MIN = 7000

-- A long-range plasma cannon (Basilica, Basilisk, Olympus) fires only when its whole shot energy is in storage: 6000
-- for Basilisk and Olympus (one 3-shot salvo), 5000 for Basilica. The converters keep storage near their level (slider,
-- default 75%) and energy above the share level leaves, so only storage up to the lower of the two counts: at the
-- defaults 8000 storage. A cannon is due like a lab at about 90 s of income (Basilisk 4600 metal, 67000 energy), with
-- a T2 constructor to build it; then the cannon is suggested if the storage holds a shot, storage is asked for if not.
-- Storage is also asked for while a started cannon could not fire. No time fallback: a cannon is an option, not a must.
local LRPC_METAL_PER_SECOND = 50
local LRPC_ENERGY_PER_SECOND = 750
local LRPC_ENERGY_PER_SHOT = 6000
local LONG_RANGE_MIN_RANGE = 4000 -- static weapons from this range, not stockpiled: the cannons and the rapid-fire ones
local DEFAULT_CONVERSION_LEVEL = 0.75 -- game_energy_conversion.lua, if its "mmLevel" team rules param is missing

---@class Reminder
---@field key string names the condition, the voice line sounds/<key>.wav and the "[reminder]" log lines
---@field text string shown in the panel and the console

-- In the order the panel lists them.
---@type Reminder[]
local REMINDERS = {
	{ key = "build_anti_nuke", text = "Build anti-nuke (none with a missile ready)" },
	{ key = "build_anti_air", text = "Build anti-air" },
	{ key = "commander_idle", text = "Commander idle" },
	{ key = "tech_one_constructor_idle", text = "Tech 1 constructor idle" },
	{ key = "tech_two_constructor_idle", text = "Tech 2 constructor idle" },
	{ key = "consider_tech_two", text = "Consider tech 2" },
	{ key = "consider_tech_three", text = "Consider tech 3" },
	{ key = "consider_long_range_plasma_cannon", text = "Consider a long-range plasma cannon" },
	{ key = "build_energy_storage", text = "Build energy storage" },
	{ key = "consider_energy_converters", text = "Consider energy converters (energy near the share level)" },
}

--------------------------------------------------------------------------------
-- Engine API and state
--------------------------------------------------------------------------------

local spGetGameFrame = Spring.GetGameFrame
local spGetGaiaTeamID = Spring.GetGaiaTeamID
local spGetMyTeamID = Spring.GetMyTeamID
local spGetSpectatingState = Spring.GetSpectatingState
local spGetTeamList = Spring.GetTeamList
local spGetTeamResources = Spring.GetTeamResources
local spGetTeamRulesParam = Spring.GetTeamRulesParam
local spGetTeamUnits = Spring.GetTeamUnits
local spGetUnitCommandCount = Spring.GetUnitCommandCount
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt
local spGetUnitIsBuilding = Spring.GetUnitIsBuilding
local spGetUnitStockpile = Spring.GetUnitStockpile
local spIsReplay = Spring.IsReplay

local GAME_SPEED = Game.gameSpeed
local CHECK_FRAMES = GAME_SPEED -- conditions are evaluated once per second
local IDLE_FRAMES = IDLE_SECONDS * GAME_SPEED
local INCOME_HOLD_FRAMES = INCOME_HOLD_SECONDS * GAME_SPEED
local ENERGY_HOLD_FRAMES = ENERGY_HOLD_SECONDS * GAME_SPEED

-- Unit def lookups, filled in Initialize.
local idleReminderKeyByDefID = {} -- key of the reminder for an idle builder of this type
local isTech2FactoryDef = {} -- tech 3 factories count too: they are past tech 2
local isTech3FactoryDef = {}
local isAntiAirDef = {}
local isAntiNukeDef = {}
local isLongRangeDef = {} -- long-range plasma cannons and the rapid-fire ones

---@class WatchedTeam
---@field teamID number
---@field builders table<number, { idleReminderKey: string, idleSince: number|false }> unitID -> builder
---@field tech2Factories table<number, true> started, finished or not
---@field tech3Factories table<number, true> started, finished or not
---@field finishedTech2Factories table<number, true>
---@field antiAirUnits table<number, true>
---@field antiNukeUnits table<number, true>
---@field longRangeUnits table<number, true> started, finished or not
---@field activeSince table<string, number> key -> frame since which the reminder has been active, while it is
---@field idleCountByKey table<string, number> idle builders per idle reminder key, from the last check
---@field dismissedKeys table<string, true> keys dismissed for the rest of the game
---@field snoozedUntil table<string, number> key -> game frame until which the reminder is snoozed
---@field incomeHeldSince table<string, number> resource and threshold -> frame since income has been at or above it
---@field energyNearShareSince number|false frame since when stored energy has been near the share level

---@type table<number, WatchedTeam>
local watchedTeams = {} -- teamID -> team; the player's own team, or every team but Gaia in a replay
local isReplay = false

--------------------------------------------------------------------------------
-- Unit tracking
--------------------------------------------------------------------------------

local function isFinished(unitID)
	return not spGetUnitIsBeingBuilt(unitID)
end

local function removeUnit(team, unitID)
	team.builders[unitID] = nil
	team.tech2Factories[unitID] = nil
	team.tech3Factories[unitID] = nil
	team.finishedTech2Factories[unitID] = nil
	team.antiAirUnits[unitID] = nil
	team.antiNukeUnits[unitID] = nil
	team.longRangeUnits[unitID] = nil
end

local function addUnit(team, unitID, unitDefID, finished)
	if isTech2FactoryDef[unitDefID] then
		team.tech2Factories[unitID] = true
	end
	if isTech3FactoryDef[unitDefID] then
		team.tech3Factories[unitID] = true
	end
	if isLongRangeDef[unitDefID] then
		team.longRangeUnits[unitID] = true
	end
	if not finished then
		return
	end
	if isTech2FactoryDef[unitDefID] then
		team.finishedTech2Factories[unitID] = true
	end
	if idleReminderKeyByDefID[unitDefID] then
		team.builders[unitID] = { idleReminderKey = idleReminderKeyByDefID[unitDefID], idleSince = false }
	end
	if isAntiAirDef[unitDefID] then
		team.antiAirUnits[unitID] = true
	end
	if isAntiNukeDef[unitDefID] then
		team.antiNukeUnits[unitID] = true
	end
end

local function watchTeam(teamID)
	local team = {
		teamID = teamID,
		builders = {},
		tech2Factories = {},
		tech3Factories = {},
		finishedTech2Factories = {},
		antiAirUnits = {},
		antiNukeUnits = {},
		longRangeUnits = {},
		activeSince = {},
		idleCountByKey = {},
		dismissedKeys = {},
		snoozedUntil = {},
		incomeHeldSince = {},
		energyNearShareSince = false,
	}
	for _, unitID in ipairs(spGetTeamUnits(teamID) or {}) do
		addUnit(team, unitID, spGetUnitDefID(unitID), isFinished(unitID))
	end
	watchedTeams[teamID] = team
end

local function watchTeams()
	watchedTeams = {}
	if not isReplay then
		watchTeam(spGetMyTeamID())
		return
	end
	local gaiaTeamID = spGetGaiaTeamID()
	for _, teamID in ipairs(spGetTeamList()) do
		if teamID ~= gaiaTeamID then
			watchTeam(teamID)
		end
	end
end

-- Constructors are the builders that can build a metal extractor. Rez bots, resurrection subs, minelayers and spies
-- build too, but aren't constructors in purpose.
local function buildsMetalExtractor(unitDef)
	for _, buildDefID in ipairs(unitDef.buildOptions) do
		if UnitDefs[buildDefID].extractsMetal > 0 then
			return true
		end
	end
	return false
end

local function classifyUnitDefs()
	for unitDefID, unitDef in pairs(UnitDefs) do
		local customParams = unitDef.customParams
		local techLevel = tonumber(customParams.techlevel) or 1
		-- Nano turrets build but can't move; they often wait as repair stations on purpose, so they're left out.
		if unitDef.isBuilder and unitDef.canMove and not unitDef.isFactory and buildsMetalExtractor(unitDef) then
			if customParams.iscommander then
				idleReminderKeyByDefID[unitDefID] = "commander_idle"
			else
				idleReminderKeyByDefID[unitDefID] = techLevel >= 2 and "tech_two_constructor_idle"
					or "tech_one_constructor_idle"
			end
		end
		if unitDef.isFactory and techLevel >= 2 then
			isTech2FactoryDef[unitDefID] = true
		end
		if unitDef.isFactory and techLevel >= 3 then
			isTech3FactoryDef[unitDefID] = true
		end
		if customParams.unitgroup == "aa" then
			isAntiAirDef[unitDefID] = true
		end
		for _, weapon in ipairs(unitDef.weapons) do
			local weaponDef = WeaponDefs[weapon.weaponDef]
			if weaponDef and weaponDef.interceptor and weaponDef.interceptor ~= 0 then
				isAntiNukeDef[unitDefID] = true
			end
			local isLongRange = weaponDef and weaponDef.range >= LONG_RANGE_MIN_RANGE and not weaponDef.stockpile
			if isLongRange and not unitDef.canMove then
				isLongRangeDef[unitDefID] = true
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Conditions
--------------------------------------------------------------------------------

local function count(set)
	local total = 0
	for _ in pairs(set) do
		total = total + 1
	end
	return total
end

-- Must be called every check for each resource and threshold, so that its hold time keeps counting.
local function isIncomeHeld(team, resource, income, threshold, frame)
	local incomeHeldSince = team.incomeHeldSince
	local key = resource .. threshold
	if income >= threshold then
		incomeHeldSince[key] = incomeHeldSince[key] or frame
	else
		incomeHeldSince[key] = nil
	end
	return incomeHeldSince[key] ~= nil and frame - incomeHeldSince[key] >= INCOME_HOLD_FRAMES
end

-- Energy storage left for a big shot while the converters run and energy above the share level goes to allies.
local function getUsableEnergyStorage(team, storage, share)
	local conversionLevel = spGetTeamRulesParam(team.teamID, "mmLevel") or DEFAULT_CONVERSION_LEVEL
	return storage * math.min(conversionLevel, share or 1)
end

-- Must be called every check, so that the hold time keeps counting.
local function isEnergyNearShareHeld(team, frame)
	local current, storage, _, _, _, share = spGetTeamResources(team.teamID, "energy")
	if current and storage > 0 and current >= storage * (share - ENERGY_SHARE_MARGIN) then
		team.energyNearShareSince = team.energyNearShareSince or frame
	else
		team.energyNearShareSince = false
	end
	return team.energyNearShareSince and frame - team.energyNearShareSince >= ENERGY_HOLD_FRAMES
end

local function hasReadyAntiNuke(team)
	for unitID in pairs(team.antiNukeUnits) do
		if (spGetUnitStockpile(unitID) or 0) >= 1 then
			return true
		end
	end
	return false
end

-- Returns the set of active reminder keys, and the number of idle builders per idle reminder key.
-- Returns the set of active reminder keys, and the number of idle builders per idle reminder key.
local function evaluateConditions(team, frame)
	local idleCountByKey = {}
	local tech2BuilderCount = 0
	for unitID, builder in pairs(team.builders) do
		if (spGetUnitCommandCount(unitID) or 0) > 0 or spGetUnitIsBuilding(unitID) then
			builder.idleSince = false
		elseif not builder.idleSince then
			builder.idleSince = frame
		end
		if builder.idleSince and frame - builder.idleSince >= IDLE_FRAMES then
			idleCountByKey[builder.idleReminderKey] = (idleCountByKey[builder.idleReminderKey] or 0) + 1
		end
		if builder.idleReminderKey == "tech_two_constructor_idle" then
			tech2BuilderCount = tech2BuilderCount + 1
		end
	end

	local _, _, _, metalIncome = spGetTeamResources(team.teamID, "metal")
	metalIncome = metalIncome or 0
	local _, energyStorage, _, energyIncome, _, energyShare = spGetTeamResources(team.teamID, "energy")
	energyStorage = energyStorage or 0
	energyIncome = energyIncome or 0
	local minutes = frame / GAME_SPEED / 60
	local tech2IncomeHeld = isIncomeHeld(team, "metal", metalIncome, TECH2_METAL_PER_SECOND, frame)
	local tech3IncomeHeld = isIncomeHeld(team, "metal", metalIncome, TECH3_METAL_PER_SECOND, frame)
	local antiNukeIncomeHeld = isIncomeHeld(team, "metal", metalIncome, ANTINUKE_METAL_PER_SECOND, frame)
	local lrpcMetalHeld = isIncomeHeld(team, "metal", metalIncome, LRPC_METAL_PER_SECOND, frame)
	local lrpcEnergyHeld = isIncomeHeld(team, "energy", energyIncome, LRPC_ENERGY_PER_SECOND, frame)
	local energyNearShareHeld = isEnergyNearShareHeld(team, frame)

	local hasLongRange = next(team.longRangeUnits) ~= nil
	local lrpcDue = tech2BuilderCount > 0 and not hasLongRange and lrpcMetalHeld and lrpcEnergyHeld
	local storageHoldsShot = getUsableEnergyStorage(team, energyStorage, energyShare) >= LRPC_ENERGY_PER_SHOT
	local noEnergyStorage = energyStorage < ENERGY_STORAGE_MIN

	local commanderMuted = COMMANDER_MUTE_TECH2_BUILDERS ~= nil and tech2BuilderCount >= COMMANDER_MUTE_TECH2_BUILDERS

	local active = {
		tech_one_constructor_idle = idleCountByKey.tech_one_constructor_idle ~= nil,
		tech_two_constructor_idle = idleCountByKey.tech_two_constructor_idle ~= nil,
		commander_idle = idleCountByKey.commander_idle ~= nil and not commanderMuted,
		consider_tech_two = next(team.tech2Factories) == nil
			and (tech2IncomeHeld or (TECH2_MINUTES ~= nil and minutes >= TECH2_MINUTES)),
		consider_tech_three = next(team.finishedTech2Factories) ~= nil
			and next(team.tech3Factories) == nil
			and tech3IncomeHeld,
		build_anti_air = minutes >= ANTIAIR_MINUTES and count(team.antiAirUnits) < ANTIAIR_MIN_COUNT,
		build_anti_nuke = not hasReadyAntiNuke(team) and (minutes >= ANTINUKE_MINUTES or antiNukeIncomeHeld),
		consider_long_range_plasma_cannon = lrpcDue and storageHoldsShot,
		build_energy_storage = (noEnergyStorage and (minutes >= ENERGY_STORAGE_MINUTES or energyNearShareHeld))
			or ((lrpcDue or hasLongRange) and not storageHoldsShot),
		consider_energy_converters = energyNearShareHeld and not noEnergyStorage,
	}
	return active, idleCountByKey
end

local function updateTeam(team, frame)
	local active, idleCountByKey = evaluateConditions(team, frame)
	for _, reminder in ipairs(REMINDERS) do
		if active[reminder.key] then
			team.activeSince[reminder.key] = team.activeSince[reminder.key] or frame
		else
			team.activeSince[reminder.key] = nil -- resolved: starts fresh when it comes back
		end
	end
	team.idleCountByKey = idleCountByKey
end

--------------------------------------------------------------------------------
-- WG.advisor
--------------------------------------------------------------------------------

local function getTeamIDs()
	local teamIDs = {}
	for teamID in pairs(watchedTeams) do
		teamIDs[#teamIDs + 1] = teamID
	end
	table.sort(teamIDs)
	return teamIDs
end

local function isHidden(team, key, frame)
	return team.dismissedKeys[key] or (team.snoozedUntil[key] or 0) > frame
end

local function getActiveReminders(teamID)
	local reminders = {}
	local team = watchedTeams[teamID]
	if not team then
		return reminders
	end
	local frame = spGetGameFrame()
	for _, reminder in ipairs(REMINDERS) do
		local key = reminder.key
		local activeSince = team.activeSince[key]
		if activeSince and not isHidden(team, key, frame) then
			reminders[#reminders + 1] = {
				key = key,
				text = reminder.text,
				idleCount = team.idleCountByKey[key],
				activeSince = activeSince,
			}
		end
	end
	return reminders
end

-- Dismissing and snoozing last whether the condition stays or resolves, and are kept only for this game.
local function dismiss(teamID, key)
	local team = watchedTeams[teamID]
	if team then
		team.dismissedKeys[key] = true
	end
end

local function snooze(teamID, key, seconds)
	local team = watchedTeams[teamID]
	if team then
		team.snoozedUntil[key] = spGetGameFrame() + seconds * GAME_SPEED
	end
end

--------------------------------------------------------------------------------
-- Call-ins
--------------------------------------------------------------------------------

function widget:Initialize()
	isReplay = spIsReplay()
	-- A spectator of a live game has no team of their own to watch.
	if spGetSpectatingState() and not isReplay then
		widgetHandler:RemoveWidget()
		return
	end
	classifyUnitDefs()
	watchTeams()
	WG.advisor = {
		getTeamIDs = getTeamIDs,
		getActiveReminders = getActiveReminders,
		dismiss = dismiss,
		snooze = snooze,
	}
end

function widget:Shutdown()
	WG.advisor = nil
end

function widget:PlayerChanged()
	if isReplay then
		return
	end
	if spGetSpectatingState() then
		widgetHandler:RemoveWidget()
		return
	end
	if not watchedTeams[spGetMyTeamID()] then
		watchTeams()
	end
end

function widget:UnitCreated(unitID, unitDefID, teamID)
	local team = watchedTeams[teamID]
	if team then
		addUnit(team, unitID, unitDefID, false)
	end
end

function widget:UnitFinished(unitID, unitDefID, teamID)
	local team = watchedTeams[teamID]
	if team then
		addUnit(team, unitID, unitDefID, true)
	end
end

function widget:UnitGiven(unitID, unitDefID, newTeamID)
	local team = watchedTeams[newTeamID]
	if team then
		addUnit(team, unitID, unitDefID, isFinished(unitID))
	end
end

function widget:UnitTaken(unitID, _, oldTeamID)
	local team = watchedTeams[oldTeamID]
	if team then
		removeUnit(team, unitID)
	end
end

function widget:UnitDestroyed(unitID, _, teamID)
	local team = watchedTeams[teamID]
	if team then
		removeUnit(team, unitID)
	end
end

function widget:GameFrame(frame)
	if frame % CHECK_FRAMES ~= 0 then
		return
	end
	for _, team in pairs(watchedTeams) do
		updateTeam(team, frame)
	end
end
