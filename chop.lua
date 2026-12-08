-- ========================================================
-- 🪓 [🎄UPD] Chop a Tree and Grow an Egg — ฟันต้นไม้ & เก็บผลไม้ (ไม่วาร์ป)
-- ========================================================
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local CollectionService = game:GetService("CollectionService")
local PathfindingService = game:GetService("PathfindingService")
local Workspace = game:GetService("Workspace")
local CoreGui = game:GetService("CoreGui")

local okVU, VirtualUser = pcall(function() return game:GetService("VirtualUser") end)
if not okVU then VirtualUser = nil end
local okVIM, VirtualInputManager = pcall(function() return game:GetService("VirtualInputManager") end)
if not okVIM then VirtualInputManager = nil end

local player = Players.LocalPlayer
local CONFIG_FILE = "chop_fruit_home_config.json"

if _G.__ChopFruitHomeCleanup then
	pcall(_G.__ChopFruitHomeCleanup)
	_G.__ChopFruitHomeCleanup = nil
end

_G.__ChopFruitHomeLastError = nil

local guiParent = player:WaitForChild("PlayerGui")

if gethui then
	pcall(function()
		local h = gethui()
		if h then
			local old = h:FindFirstChild("ChopFruitHomeGui")
			if old then old:Destroy() end
		end
	end)
end
for _, p in ipairs({ CoreGui, guiParent }) do
	pcall(function()
		local old = p and p:FindFirstChild("ChopFruitHomeGui")
		if old then old:Destroy() end
	end)
end

-- ==========================================
-- โมดูลและ Remote ของเกม
-- ==========================================
local EggGame = ReplicatedStorage:WaitForChild("EggGame")
local Remotes = EggGame:WaitForChild("Remotes")
local Travel = Remotes:WaitForChild("Travel")
local TreeChop = Remotes:WaitForChild("TreeChop")
local EquipBestPets = Remotes:FindFirstChild("EquipBestPets")
local Zones = require(EggGame:WaitForChild("Zones"))
local Config = require(EggGame:WaitForChild("Config"))
local BatHitbox = require(EggGame:WaitForChild("BatHitbox"))
local Trees = require(EggGame:WaitForChild("Trees"))

if not _G.__ChopFruitOrigBatTouching then
	_G.__ChopFruitOrigBatTouching = BatHitbox.touching
end
if _G.__ChopFruitOrigTreesReach == nil then
	_G.__ChopFruitOrigTreesReach = tonumber(Trees.Reach) or 12
end
local origBatTouching = _G.__ChopFruitOrigBatTouching
local baseTreeReach = _G.__ChopFruitOrigTreesReach

local state = _G.__ChopFruitHomeState or {}
state.speedEnabled = nil
state.walkSpeed = nil
if state.reachEnabled == nil then state.reachEnabled = false end
if state.extraReach == nil then state.extraReach = 8 end
if state.autoPickNearby == nil then state.autoPickNearby = true end
if state.autoRunLoop == nil then state.autoRunLoop = false end
if state.autoChopLoop == nil then state.autoChopLoop = false end
if state.chopMutOnly == nil then state.chopMutOnly = true end
if state.autoTrainWhenNoTree == nil then state.autoTrainWhenNoTree = true end
if state.autoFeedEgg == nil then state.autoFeedEgg = false end
if state.autoEquipBest == nil then state.autoEquipBest = false end
state.autoCollectEggs = nil
if state.autoTakeIncEgg == nil then state.autoTakeIncEgg = false end
if state.minIncEggLevel == nil then state.minIncEggLevel = 1 end
if state.antiAfkEnabled == nil then state.antiAfkEnabled = true end
if state.pickMode == nil then state.pickMode = "BestXP" end -- "BestXP" | "Nearest"
if state.minXP == nil then state.minXP = 0 end
if state.tripCount == nil then state.tripCount = 0 end
if state.lastFruitText == nil then state.lastFruitText = "-" end
if state.lastStatusText == nil then state.lastStatusText = "พร้อมทำงาน (ไม่ใช้วาร์ป)" end
_G.__ChopFruitHomeState = state

local minXPChoices = {
	{ val = 0, label = "ขั้นต่ำ XP: ทั้งหมด" },
	{ val = 10000, label = "ขั้นต่ำ XP: 10K+" },
	{ val = 100000, label = "ขั้นต่ำ XP: 100K+" },
	{ val = 1000000, label = "ขั้นต่ำ XP: 1M+" },
	{ val = 10000000, label = "ขั้นต่ำ XP: 10M+" },
}

local connections = {}
local running = true
local suppressSave = false
local isBusy = false
local lastPickAttemptAt = 0
local lastEquipBestAt = 0
local lastTakeIncAttemptAt = {}
local lastAfkPingAt = 0

local function pulseAntiAfk()
	lastAfkPingAt = os.clock()
	if VirtualUser then
		pcall(function()
			VirtualUser:CaptureController()
			VirtualUser:ClickButton2(Vector2.new())
		end)
	end
	if VirtualInputManager then
		pcall(function()
			VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.F15, false, game)
			VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.F15, false, game)
		end)
	end
end

local eggKeyToInfo = {}
local eggLevelToInfo = {}
local maxEggLevel = 22
if Config and type(Config.Eggs) == "table" then
	for idx, info in ipairs(Config.Eggs) do
		if type(info) == "table" and type(info.Key) == "string" then
			local lv = tonumber(info.Index) or idx
			local rec = { level = lv, key = info.Key, name = tostring(info.Name or info.Key) }
			eggKeyToInfo[info.Key] = rec
			eggLevelToInfo[lv] = rec
			if lv > maxEggLevel then maxEggLevel = lv end
		end
	end
end

local function getIncubatorEggLevel(inc)
	local tier = inc and inc:GetAttribute("EggTier")
	if type(tier) == "string" and eggKeyToInfo[tier] then
		return eggKeyToInfo[tier].level, eggKeyToInfo[tier].name
	end
	local panel = inc and inc:FindFirstChild("EggContentsPanel", true)
	local lbl = panel and panel:FindFirstChild("Label")
	if lbl and lbl:IsA("TextLabel") then
		local lvNum = tonumber(string.match(lbl.Text or "", "Lv%s*(%d+)"))
		if lvNum then
			local info = eggLevelToInfo[lvNum]
			return lvNum, info and info.name or tostring(tier or ("Lv " .. lvNum))
		end
	end
	return 1, tostring(tier or "Egg")
end

local function reportErr(err)
	_G.__ChopFruitHomeLastError = tostring(err)
	state.lastStatusText = "Error: " .. tostring(err)
end

local function abbr(n)
	if type(n) ~= "number" then return "0" end
	if n >= 1e9 then return string.format("%.2fB", n / 1e9)
	elseif n >= 1e6 then return string.format("%.2fM", n / 1e6)
	elseif n >= 1e3 then return string.format("%.1fK", n / 1e3)
	end
	return tostring(math.floor(n))
end

local function getCharParts()
	local ch = player.Character
	local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
	local hum = ch and ch:FindFirstChildOfClass("Humanoid")
	return ch, hrp, hum
end

local function getMyPlot()
	local plotId = player:GetAttribute("PlotId")
	if plotId == nil then return nil end
	local plots = Workspace:FindFirstChild("Plots")
	return plots and plots:FindFirstChild("Plot" .. tostring(plotId))
end

local function isInPvP()
	local _, hrp = getCharParts()
	if not hrp then return false end
	if Zones and type(Zones.isPvP) == "function" then
		return Zones.isPvP(hrp.Position) == true
	end
	return false
end

local function getSafeStartPos()
	local _, hrp = getCharParts()
	local curZ = hrp and math.clamp(hrp.Position.Z, -45, 45) or 0
	local ring = Workspace:FindFirstChild("FruitRunArrowRing")
	if ring then
		local pos = ring:IsA("BasePart") and ring.Position or ring:GetPivot().Position
		return Vector3.new(pos.X - 3, math.max(3, pos.Y + 2), curZ)
	end
	return Vector3.new(82, 3, curZ)
end

local function isNearHome()
	local _, hrp = getCharParts()
	if not hrp then return false end
	if state.autoFeedEgg then
		local plot = getMyPlot()
		local incs = plot and plot:FindFirstChild("Incubators")
		if incs then
			for _, inc in ipairs(incs:GetChildren()) do
				if inc:IsA("Model") and inc:GetAttribute("Locked") ~= true and inc:GetAttribute("EggInside") == true then
					local pos = inc:GetPivot().Position
					if (hrp.Position - pos).Magnitude <= 12 then
						return true
					end
				end
			end
		end
	end
	return (not isInPvP()) and hrp.Position.X <= 85
end

local function getHomeTargetPos()
	if state.autoFeedEgg then
		local plot = getMyPlot()
		local incs = plot and plot:FindFirstChild("Incubators")
		if incs then
			for _, inc in ipairs(incs:GetChildren()) do
				if inc:IsA("Model") and inc:GetAttribute("Locked") ~= true and inc:GetAttribute("EggInside") == true then
					local pp = inc:FindFirstChild("EggPrompt", true)
					if pp and pp.Parent then
						if pp.Parent:IsA("Attachment") then return pp.Parent.WorldPosition end
						if pp.Parent:IsA("BasePart") then return pp.Parent.Position end
					end
					return inc:GetPivot().Position
				end
			end
		end
	end
	return getSafeStartPos()
end

local function getTrainingPos()
	local plot = getMyPlot()
	if not plot then return nil end
	local base = plot:FindFirstChild("Base")
	local tr = base and base:FindFirstChild("Training")
	if not tr then return nil end
	local spot = tr:FindFirstChild("TrainingSpot") or tr:FindFirstChild("TrainingPad")
	if spot and spot:IsA("BasePart") then
		return spot.Position + Vector3.new(0, 1, 0)
	end
	local log = tr:FindFirstChild("TrainingLog")
	if log and log:IsA("Model") then
		return log:GetPivot().Position + Vector3.new(4, 1, 0)
	end
	return nil
end

local function isNearTraining()
	if isInPvP() then return false end
	local _, hrp = getCharParts()
	local tPos = getTrainingPos()
	if not hrp or not tPos then return false end
	return (Vector3.new(hrp.Position.X - tPos.X, 0, hrp.Position.Z - tPos.Z)).Magnitude <= 4.5
end

local function getPickableFruits(ignoreMinXP)
	local gf = Workspace:FindFirstChild("GroundFruits")
	if not gf then return {} end
	local _, hrp = getCharParts()
	local list = {}
	for _, m in ipairs(gf:GetChildren()) do
		if m:IsA("Model") then
			local onlyFor = m:GetAttribute("OnlyFor")
			local isMine = (typeof(onlyFor) ~= "number") or (onlyFor == player.UserId)
			if isMine then
				local pp = m:FindFirstChildWhichIsA("ProximityPrompt", true)
				if pp and pp.Enabled then
					local pos = (pp.Parent and pp.Parent:IsA("Attachment") and pp.Parent.WorldPosition)
						or (pp.Parent and pp.Parent:IsA("BasePart") and pp.Parent.Position)
						or m:GetPivot().Position
					local xp = tonumber(m:GetAttribute("XP")) or 0
					local mut = tostring(m:GetAttribute("Mutation") or "Normal")
					local giantVal = tonumber(m:GetAttribute("Giant")) or 0
					local isGiant = (giantVal > 0) or (m:GetAttribute("Giant") == true)
					local fruitName = tostring(m:GetAttribute("Fruit") or m.Name)
					local maxDist = (pp.MaxActivationDistance and pp.MaxActivationDistance > 0) and pp.MaxActivationDistance or 10
					local dist = hrp and (hrp.Position - pos).Magnitude or 0
					if ignoreMinXP or xp >= (state.minXP or 0) then
						table.insert(list, {
							model = m,
							prompt = pp,
							pos = pos,
							xp = xp,
							mut = mut,
							giant = giantVal,
							isGiant = isGiant,
							name = fruitName,
							dist = dist,
							maxDist = maxDist,
						})
					end
				end
			end
		end
	end
	return list
end

local function pickTargetFruit(mode)
	local list = getPickableFruits()
	if #list == 0 then return nil end
	table.sort(list, function(a, b)
		if (mode or state.pickMode) == "Nearest" then
			return a.dist < b.dist
		end
		if a.xp ~= b.xp then return a.xp > b.xp end
		return a.dist < b.dist
	end)
	return list[1]
end

local function applyAttackReachNow()
	if state.reachEnabled then
		local extra = math.clamp(tonumber(state.extraReach) or 8, 0, 30)
		Trees.Reach = baseTreeReach + extra
		BatHitbox.touching = function(prevCf, cf, size, candidates)
			if running and state.reachEnabled and typeof(size) == "Vector3" then
				size = size + Vector3.new(extra * 2, extra, extra * 2)
			end
			return origBatTouching(prevCf, cf, size, candidates)
		end
	else
		Trees.Reach = baseTreeReach
		BatHitbox.touching = origBatTouching
	end
end

local function tryPickNearbyFruit()
	if player:GetAttribute("CarriedFruit") ~= nil then return false end
	if os.clock() - lastPickAttemptAt < 0.25 then return false end
	local list = getPickableFruits()
	if #list == 0 then return false end
	table.sort(list, function(a, b) return a.dist < b.dist end)
	local best = list[1]
	if best and best.dist <= (best.maxDist - 0.5) and best.prompt.Enabled then
		lastPickAttemptAt = os.clock()
		fireproximityprompt(best.prompt)
		local mutPrefix = (best.mut ~= "Normal") and ("[" .. best.mut .. "] ") or ""
		state.lastFruitText = string.format("%s%s (%s XP)", mutPrefix, best.name, abbr(best.xp))
		state.lastStatusText = string.format("เก็บ %s แล้ว!", best.name)
		return true
	end
	return false
end

local function tryFeedIncubatorNear()
	local plot = getMyPlot()
	local incs = plot and plot:FindFirstChild("Incubators")
	local ch, hrp = getCharParts()
	if not incs or not hrp or not ch then return false end

	-- ถือ Tool ผลไม้ถ้าอยู่ใน Backpack
	local bp = player:FindFirstChildOfClass("Backpack")
	if bp then
		local eq = ch:FindFirstChildOfClass("Tool")
		if not eq or typeof(eq:GetAttribute("Fruit")) ~= "string" then
			for _, t in ipairs(bp:GetChildren()) do
				if t:IsA("Tool") and typeof(t:GetAttribute("Fruit")) == "string" then
					t.Parent = ch
					task.wait(0.1)
					break
				end
			end
		end
	end

	for _, inc in ipairs(incs:GetChildren()) do
		if inc:IsA("Model") and inc:GetAttribute("Locked") ~= true and inc:GetAttribute("EggInside") == true then
			local pp = inc:FindFirstChild("EggPrompt", true)
			if pp and pp:IsA("ProximityPrompt") and pp.Enabled and string.sub(pp.ActionText or "", 1, 4) == "Feed" then
				local pos = (pp.Parent and pp.Parent:IsA("Attachment") and pp.Parent.WorldPosition)
					or inc:GetPivot().Position
				if (hrp.Position - pos).Magnitude <= 10 then
					fireproximityprompt(pp)
					state.lastStatusText = "🥚 ป้อนผลไม้เข้าเครื่องฟักแล้ว!"
					return true
				end
			end
		end
	end
	return false
end

local function tryAutoEquipBest(force)
	if not state.autoEquipBest then return false end
	if not EquipBestPets or not EquipBestPets:IsA("RemoteEvent") then
		EquipBestPets = Remotes:FindFirstChild("EquipBestPets")
	end
	if not EquipBestPets or not EquipBestPets:IsA("RemoteEvent") then return false end
	local minInterval = force and 1.6 or 8.0
	if os.clock() - lastEquipBestAt < minInterval then return false end
	lastEquipBestAt = os.clock()
	pcall(function() EquipBestPets:FireServer() end)
	return true
end

local function equipAxeTool()
	local ch, _, hum = getCharParts()
	if not ch or not hum then return nil end
	local eq = ch:FindFirstChildOfClass("Tool")
	if eq and (CollectionService:HasTag(eq, "EggGameAxe") or eq.Name == "Axe") then
		return eq
	end
	local bp = player:FindFirstChildOfClass("Backpack")
	if bp then
		for _, t in ipairs(bp:GetChildren()) do
			if t:IsA("Tool") and (CollectionService:HasTag(t, "EggGameAxe") or t.Name == "Axe") then
				hum:EquipTool(t)
				task.wait(0.1)
				return t
			end
		end
	end
	return nil
end

local function getEligibleTrees(includeNormal)
	local tz = Workspace:FindFirstChild("Lobby") and Workspace.Lobby:FindFirstChild("TreeZones")
	if not tz then return {}, 0, 0 end
	local _, hrp = getCharParts()
	local myForce = tonumber(player:GetAttribute("Force")) or 0
	local list = {}
	local mutWithinPower = 0
	for _, zFolder in ipairs(tz:GetChildren()) do
		local zoneNum = tonumber(zFolder:GetAttribute("Zone"))
		local reqForce = (zoneNum and Trees.recommendedForce) and Trees.recommendedForce(zoneNum) or 0
		if reqForce <= myForce then
			local tf = zFolder:FindFirstChild("Trees")
			if tf then
				for _, t in ipairs(tf:GetChildren()) do
					if t:IsA("Model") and t:GetAttribute("State") == "Standing" then
						local onlyFor = t:GetAttribute("OnlyFor")
						local isMine = (typeof(onlyFor) ~= "number") or (onlyFor == player.UserId)
						if isMine then
							local mut = tostring(t:GetAttribute("Mutation") or "Normal")
							local giantVal = tonumber(t:GetAttribute("Giant")) or 0
							local isGiant = (giantVal > 0) or (t:GetAttribute("Giant") == true)
							local isMutated = (mut ~= "" and mut ~= "Normal")
							local isSpecial = isMutated or isGiant
							if isSpecial then
								mutWithinPower += 1
							end
							if includeNormal or isSpecial then
								local pos = t:GetPivot().Position
								local radius = tonumber(t:GetAttribute("TrunkRadius")) or 2.4
								local hp = tonumber(t:GetAttribute("Health")) or tonumber(t:GetAttribute("MaxHealth")) or 0
								local dist = hrp and (Vector3.new(hrp.Position.X, 0, hrp.Position.Z) - Vector3.new(pos.X, 0, pos.Z)).Magnitude or 0
								table.insert(list, {
									model = t,
									zone = zoneNum or 0,
									reqForce = reqForce,
									mut = mut,
									giant = giantVal,
									isGiant = isGiant,
									isMutated = isMutated,
									isSpecial = isSpecial,
									fruit = tostring(t:GetAttribute("Fruit") or t.Name),
									hp = hp,
									radius = radius,
									pos = pos,
									dist = dist,
								})
							end
						end
					end
				end
			end
		end
	end
	return list, mutWithinPower, myForce
end

local function pickTargetTree()
	local list = getEligibleTrees(not state.chopMutOnly)
	if #list == 0 then return nil end
	table.sort(list, function(a, b)
		if a.isSpecial ~= b.isSpecial then return a.isSpecial end
		local aScore = (a.isMutated and 1 or 0) + (a.isGiant and 1 or 0)
		local bScore = (b.isMutated and 1 or 0) + (b.isGiant and 1 or 0)
		if aScore ~= bScore then return aScore > bScore end
		if a.zone ~= b.zone then return a.zone > b.zone end
		if a.hp ~= b.hp then return a.hp < b.hp end
		return a.dist < b.dist
	end)
	return list[1]
end

local function computeWaypoints(startPos, targetPos, reachDist)
	local flatDiff = Vector3.new(targetPos.X - startPos.X, 0, targetPos.Z - startPos.Z)
	local dist = flatDiff.Magnitude
	local navGoal = targetPos
	if dist > math.max(reachDist or 7, 4) + 3 then
		local dir = flatDiff.Unit
		navGoal = targetPos - dir * math.max(0, (reachDist or 7) - 3)
	end
	local path = PathfindingService:CreatePath({
		AgentRadius = 4,
		AgentHeight = 6,
		AgentCanJump = true,
		WaypointSpacing = 8,
	})
	local ok = pcall(function()
		path:ComputeAsync(startPos, navGoal)
	end)
	if ok and (path.Status == Enum.PathStatus.Success or path.Status == Enum.PathStatus.ClosestNoPath) then
		local wps = path:GetWaypoints()
		if #wps >= 2 then
			return wps
		end
	end
	return nil
end

local function isAheadBlocked(ch, hrp, targetPos, dir, distToGoal, reachDist)
	local excludes = { ch }
	for _, name in ipairs({ "GroundFruits", "TreeEffects", "ForceGates", "FruitRunArrowAir", "GuideArrowAir" }) do
		local f = Workspace:FindFirstChild(name)
		if f then table.insert(excludes, f) end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = excludes
	params.IgnoreWater = true

	local function checkRay(rayDir, len)
		for _, y in ipairs({ 1.2, hrp.Position.Y }) do
			local origin = Vector3.new(hrp.Position.X, y, hrp.Position.Z)
			local res = Workspace:Raycast(origin, rayDir * len, params)
			if res and res.Instance and res.Instance.CanCollide then
				local hitFlat = Vector3.new(res.Position.X - targetPos.X, 0, res.Position.Z - targetPos.Z).Magnitude
				-- ไม่หลบต้นไม้เป้าหมายเองเวลาเดินเข้าไปใกล้ระยะตัด
				if not (hitFlat <= 10 and distToGoal <= (reachDist or 7) + 12) then
					return res.Distance
				end
			end
		end
		return nil
	end

	local frontHit = checkRay(dir, 8)
	if not frontHit then return false, 1 end

	local rightVec = Vector3.new(-dir.Z, 0, dir.X)
	local leftDir = (dir * 0.65 - rightVec * 0.76).Unit
	local rightDir = (dir * 0.65 + rightVec * 0.76).Unit
	local leftClear = checkRay(leftDir, 15) or 99
	local rightClear = checkRay(rightDir, 15) or 99
	return true, (rightClear >= leftClear) and 1 or -1
end

local function walkToPos(targetPos, reachDist, abortFn)
	local ch, hrp, hum = getCharParts()
	if not hrp or not hum or not targetPos then return false end
	local t0 = os.clock()
	local lastJump = 0
	local startDist = (Vector3.new(hrp.Position.X, 0, hrp.Position.Z) - Vector3.new(targetPos.X, 0, targetPos.Z)).Magnitude
	local maxTime = math.clamp(startDist / math.max(hum.WalkSpeed, 16) + 20, 25, 70)

	local waypoints = computeWaypoints(hrp.Position, targetPos, reachDist)
	local wpIdx = 2
	local progressPos = Vector3.new(hrp.Position.X, 0, hrp.Position.Z)
	local progressT = os.clock()
	local sideSign = 1
	local detourUntil = 0
	local detourPos = nil
	local needReplan = false

	while running do
		ch, hrp, hum = getCharParts()
		if not ch or not hrp or not hum then return false end
		if abortFn and abortFn() then return false end

		local flatCur = Vector3.new(hrp.Position.X, 0, hrp.Position.Z)
		local flatTarget = Vector3.new(targetPos.X, 0, targetPos.Z)
		local dist = (flatCur - flatTarget).Magnitude
		if dist <= (reachDist or 7) then
			return true
		end
		if os.clock() - t0 > maxTime then
			return false
		end

		local now = os.clock()
		if detourPos and now < detourUntil then
			hum:MoveTo(detourPos)
		else
			if detourPos then
				detourPos = nil
				needReplan = true
			end
			if needReplan then
				needReplan = false
				waypoints = computeWaypoints(hrp.Position, targetPos, reachDist)
				wpIdx = 2
			end

			local moveTarget = targetPos
			if waypoints and wpIdx <= #waypoints then
				while wpIdx <= #waypoints do
					local wp = waypoints[wpIdx]
					local dWp = (flatCur - Vector3.new(wp.Position.X, 0, wp.Position.Z)).Magnitude
					if dWp <= 5.5 then
						if wp.Action == Enum.PathWaypointAction.Jump and (now - lastJump > 0.5) then
							lastJump = now
							hum.Jump = true
						end
						wpIdx += 1
					else
						moveTarget = wp.Position
						break
					end
				end
			end

			local segVec = Vector3.new(moveTarget.X - hrp.Position.X, 0, moveTarget.Z - hrp.Position.Z)
			local segDir = (segVec.Magnitude > 0.1) and segVec.Unit or Vector3.new(1, 0, 0)
			local blocked, bestSide = isAheadBlocked(ch, hrp, targetPos, segDir, dist, reachDist)
			if blocked and (now - progressT >= 0.25) then
				sideSign = bestSide
				local rightVec = Vector3.new(-segDir.Z, 0, segDir.X)
				detourPos = hrp.Position + rightVec * (16 * sideSign) + segDir * 5
				detourUntil = now + 0.65
				hum:MoveTo(detourPos)
			else
				hum:MoveTo(moveTarget)
			end
		end

		if now - progressT >= 0.48 then
			local movedDist = (flatCur - progressPos).Magnitude
			progressPos = flatCur
			progressT = now
			if movedDist < 2.2 then
				if now - lastJump > 0.6 then
					lastJump = now
					hum.Jump = true
				end
				local flatVec = flatTarget - flatCur
				local fwd = (flatVec.Magnitude > 0.1) and flatVec.Unit or Vector3.new(1, 0, 0)
				local rightVec = Vector3.new(-fwd.Z, 0, fwd.X)
				sideSign = -sideSign
				detourPos = hrp.Position + rightVec * (16 * sideSign) + fwd * 4
				detourUntil = now + 0.65
			end
		end

		task.wait(0.12)
	end
	return false
end

local function snapshotGroundFruits()
	local snap = {}
	local gf = Workspace:FindFirstChild("GroundFruits")
	if gf then
		for _, m in ipairs(gf:GetChildren()) do
			snap[m] = true
		end
	end
	return snap
end

local function collectDroppedFruitNear(treePos, expectedFruit, expectedMut, expectedGiant, preFruits, timeoutSec)
	if player:GetAttribute("CarriedFruit") ~= nil then return true end
	local deadline = os.clock() + (timeoutSec or 3.2)
	local drop = nil
	while running and state.autoChopLoop and player:GetAttribute("CarriedFruit") == nil and os.clock() < deadline do
		local candidates = {}
		for _, item in ipairs(getPickableFruits(true)) do
			local isNew = (not preFruits) or (not preFruits[item.model])
			local dTree = (Vector3.new(item.pos.X, 0, item.pos.Z) - Vector3.new(treePos.X, 0, treePos.Z)).Magnitude
			if isNew and dTree <= 28 and item.name == expectedFruit then
				item.dTree = dTree
				table.insert(candidates, item)
			end
		end
		if #candidates > 0 then
			table.sort(candidates, function(a, b)
				local agExact = (expectedGiant == true and a.isGiant)
				local bgExact = (expectedGiant == true and b.isGiant)
				if agExact ~= bgExact then return agExact end
				local amExact = (expectedMut ~= "Normal" and a.mut == expectedMut)
				local bmExact = (expectedMut ~= "Normal" and b.mut == expectedMut)
				if amExact ~= bmExact then return amExact end
				local am = (a.mut ~= "Normal") or a.isGiant
				local bm = (b.mut ~= "Normal") or b.isGiant
				if am ~= bm then return am end
				if a.xp ~= b.xp then return a.xp > b.xp end
				return a.dTree < b.dTree
			end)
			drop = candidates[1]
			break
		end
		task.wait(0.15)
	end

	if player:GetAttribute("CarriedFruit") ~= nil then return true end
	if not drop or not state.autoChopLoop then return false end

	local mutTags = {}
	if drop.mut ~= "Normal" then table.insert(mutTags, drop.mut) end
	if drop.isGiant then table.insert(mutTags, "Giant") end
	local mutPrefix = (#mutTags > 0) and ("[" .. table.concat(mutTags, "+") .. "] ") or ""
	state.lastStatusText = string.format("🍎 เดินเก็บ %s%s (จากต้นที่ฟัน)...", mutPrefix, drop.name)
	local reached = walkToPos(drop.pos, math.max(4, drop.maxDist - 2.5), function()
		return (not state.autoChopLoop) or (not drop.model.Parent) or (player:GetAttribute("CarriedFruit") ~= nil)
	end)
	if player:GetAttribute("CarriedFruit") ~= nil then return true end
	if reached and drop.model.Parent and drop.prompt.Enabled then
		local _, _, hum = getCharParts()
		if hum then
			pcall(function() hum:UnequipTools() end)
		end
		for attempt = 1, 3 do
			if player:GetAttribute("CarriedFruit") ~= nil or not drop.model.Parent or not drop.prompt.Enabled then
				break
			end
			pcall(fireproximityprompt, drop.prompt)
			task.wait(0.25)
			if player:GetAttribute("CarriedFruit") == nil and attempt == 2 and drop.prompt.Enabled then
				local hold = tonumber(drop.prompt.HoldDuration) or 0.5
				pcall(function()
					drop.prompt:InputHoldBegin()
					task.wait(math.clamp(hold, 0.1, 1.5) + 0.1)
					drop.prompt:InputHoldEnd()
				end)
			end
		end
		if player:GetAttribute("CarriedFruit") ~= nil then
			state.lastFruitText = string.format("%s%s (%s XP)", mutPrefix, drop.name, abbr(drop.xp))
			state.lastStatusText = string.format("เก็บ %s แล้ว กำลังกลับจุดเริ่ม...", drop.name)
			return true
		end
	end
	return player:GetAttribute("CarriedFruit") ~= nil
end

local function getPenEggSpace()
	local penEggsRaw = player:GetAttribute("PenEggs")
	local count = 0
	if type(penEggsRaw) == "string" and #penEggsRaw > 2 then
		local okDec, list = pcall(function() return HttpService:JSONDecode(penEggsRaw) end)
		if okDec and type(list) == "table" then
			count = #list
		end
	end
	local maxEggs = tonumber(player:GetAttribute("PenEggsMax")) or (Config and tonumber(Config.PenEggsMax)) or 4
	return count < maxEggs, count, maxEggs
end

local function findBestIncubatorToTake()
	local plot = getMyPlot()
	local incs = plot and plot:FindFirstChild("Incubators")
	local _, hrp = getCharParts()
	if not incs or not hrp then return nil end
	local nowClock = os.clock()
	local list = {}
	for _, inc in ipairs(incs:GetChildren()) do
		if inc:IsA("Model")
			and inc:GetAttribute("Locked") ~= true
			and inc:GetAttribute("EggInside") == true
			and (inc:GetAttribute("OwnerUserId") == nil or inc:GetAttribute("OwnerUserId") == player.UserId)
		then
			if nowClock - (lastTakeIncAttemptAt[inc] or 0) >= 3.0 then
				local eggLv, eggName = getIncubatorEggLevel(inc)
				if eggLv >= (state.minIncEggLevel or 1) then
					local pp = inc:FindFirstChild("EggPrompt", true)
					if pp and pp:IsA("ProximityPrompt") then
						local pos = (pp.Parent and pp.Parent:IsA("Attachment") and pp.Parent.WorldPosition)
							or (pp.Parent and pp.Parent:IsA("BasePart") and pp.Parent.Position)
							or inc:GetPivot().Position
						local dist = (Vector3.new(hrp.Position.X, 0, hrp.Position.Z) - Vector3.new(pos.X, 0, pos.Z)).Magnitude
						table.insert(list, {
							inc = inc,
							prompt = pp,
							pos = pos,
							dist = dist,
							level = eggLv,
							eggName = eggName,
							xp = tonumber(inc:GetAttribute("EggXP")) or 0,
						})
					end
				end
			end
		end
	end
	if #list == 0 then return nil end
	table.sort(list, function(a, b)
		if a.level ~= b.level then return a.level > b.level end
		if a.dist ~= b.dist then return a.dist < b.dist end
		return a.xp > b.xp
	end)
	return list[1]
end

local function tryTakeIncubatorEgg(allowWalk)
	if not state.autoTakeIncEgg then return false end
	if isInPvP() or player:GetAttribute("CarriedFruit") ~= nil then return false end
	local hasSpace, curCnt, maxEggs = getPenEggSpace()
	if not hasSpace then
		if allowWalk then
			state.lastStatusText = string.format("🥚 คอกไข่เต็ม (%d/%d) รอที่ว่าง...", curCnt, maxEggs)
		end
		return false
	end

	local target = findBestIncubatorToTake()
	if not target then return false end

	if target.dist > 10.5 then
		if not allowWalk then return false end
		state.lastStatusText = string.format("🥚 กำลังเดินไปเก็บไข่ใน %s...", target.inc.Name)
		local reached = walkToPos(target.pos, 7, function()
			return (not state.autoTakeIncEgg)
				or isInPvP()
				or (player:GetAttribute("CarriedFruit") ~= nil)
				or (target.inc:GetAttribute("EggInside") ~= true)
				or (state.autoChopLoop and pickTargetTree() ~= nil)
		end)
		if not reached or not state.autoTakeIncEgg then return false end
	end

	local ch, hrp, hum = getCharParts()
	if not ch or not hrp or target.inc:GetAttribute("EggInside") ~= true then return false end
	local curDist = (Vector3.new(hrp.Position.X, 0, hrp.Position.Z) - Vector3.new(target.pos.X, 0, target.pos.Z)).Magnitude
	if curDist > 11.5 then return false end

	local eq = ch:FindFirstChildOfClass("Tool")
	if eq and typeof(eq:GetAttribute("Fruit")) == "string" and hum then
		pcall(function() hum:UnequipTools() end)
		task.wait(0.2)
	end

	local pp = target.prompt
	local waitEnd = os.clock() + 1.5
	while running and state.autoTakeIncEgg and os.clock() < waitEnd do
		if target.inc:GetAttribute("EggInside") ~= true then break end
		if pp.Enabled and string.sub(pp.ActionText or "", 1, 4) == "Take" then
			break
		end
		task.wait(0.1)
	end

	if target.inc:GetAttribute("EggInside") ~= true or not pp.Enabled or string.sub(pp.ActionText or "", 1, 4) ~= "Take" then
		return false
	end

	lastTakeIncAttemptAt[target.inc] = os.clock()
	state.lastStatusText = string.format("🥚 กำลังเก็บไข่จาก %s...", target.inc.Name)
	local holdDur = math.clamp(tonumber(pp.HoldDuration) or 1.5, 0.2, 3.0)
	pcall(function() pp:InputHoldBegin() end)
	local holdEndAt = os.clock() + holdDur + 0.25
	while running and state.autoTakeIncEgg and target.inc:GetAttribute("EggInside") == true and os.clock() < holdEndAt do
		task.wait(0.1)
	end
	pcall(function() pp:InputHoldEnd() end)

	if target.inc:GetAttribute("EggInside") == true and pp.Enabled and string.sub(pp.ActionText or "", 1, 4) == "Take" then
		pcall(fireproximityprompt, pp)
		task.wait(0.2)
	end

	if target.inc:GetAttribute("EggInside") ~= true then
		state.lastStatusText = string.format("🥚 เก็บไข่จาก %s เข้าคอกแล้ว!", target.inc.Name)
		return true
	end
	return false
end

-- ==========================================
-- สร้าง GUI (Parent ใน PlayerGui)
-- ==========================================
local ui = {}
do
	local sg = Instance.new("ScreenGui")
	sg.Name = "ChopFruitHomeGui"
	sg.ResetOnSpawn = false
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	sg.DisplayOrder = 60
	sg.Parent = guiParent
	ui.sg = sg

	local floatBtn = Instance.new("TextButton")
	floatBtn.Name = "FloatBtn"
	floatBtn.Text = "🪓"
	floatBtn.Size = UDim2.fromOffset(44, 44)
	floatBtn.Position = UDim2.new(0, 16, 0.5, -22)
	floatBtn.BackgroundColor3 = Color3.fromRGB(24, 28, 38)
	floatBtn.TextSize = 20
	floatBtn.Font = Enum.Font.GothamBold
	floatBtn.BorderSizePixel = 0
	floatBtn.Parent = sg
	local fc = Instance.new("UICorner")
	fc.CornerRadius = UDim.new(1, 0)
	fc.Parent = floatBtn
	local fs = Instance.new("UIStroke")
	fs.Thickness = 2
	fs.Color = Color3.fromRGB(110, 215, 255)
	fs.Parent = floatBtn
	ui.floatBtn = floatBtn
	ui.floatStroke = fs

	local main = Instance.new("Frame")
	main.Name = "MainFrame"
	main.Size = UDim2.fromOffset(296, 486)
	main.Position = UDim2.new(0, 70, 0.5, -243)
	main.BackgroundColor3 = Color3.fromRGB(18, 21, 30)
	main.BorderSizePixel = 0
	main.Parent = sg
	local mc = Instance.new("UICorner")
	mc.CornerRadius = UDim.new(0, 9)
	mc.Parent = main
	local ms = Instance.new("UIStroke")
	ms.Thickness = 1.5
	ms.Color = Color3.fromRGB(78, 86, 114)
	ms.Parent = main
	ui.main = main

	local topBar = Instance.new("Frame")
	topBar.Size = UDim2.new(1, 0, 0, 30)
	topBar.BackgroundColor3 = Color3.fromRGB(28, 32, 46)
	topBar.BorderSizePixel = 0
	topBar.Parent = main
	local tc = Instance.new("UICorner")
	tc.CornerRadius = UDim.new(0, 9)
	tc.Parent = topBar
	ui.topBar = topBar

	local title = Instance.new("TextLabel")
	title.Text = "🪓 ฟันต้นไม้ & เก็บผลไม้ (ไม่วาร์ป)"
	title.Size = UDim2.new(1, -36, 1, 0)
	title.Position = UDim2.new(0, 10, 0, 0)
	title.BackgroundTransparency = 1
	title.TextColor3 = Color3.fromRGB(245, 244, 255)
	title.Font = Enum.Font.GothamBold
	title.TextSize = 12
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Parent = topBar

	local closeBtn = Instance.new("TextButton")
	closeBtn.Name = "CloseBtn"
	closeBtn.Text = "—"
	closeBtn.Size = UDim2.fromOffset(24, 22)
	closeBtn.Position = UDim2.new(1, -28, 0, 4)
	closeBtn.BackgroundColor3 = Color3.fromRGB(48, 55, 72)
	closeBtn.TextColor3 = Color3.fromRGB(220, 228, 245)
	closeBtn.Font = Enum.Font.GothamBold
	closeBtn.TextSize = 12
	closeBtn.BorderSizePixel = 0
	closeBtn.Parent = topBar
	local cc = Instance.new("UICorner")
	cc.CornerRadius = UDim.new(0, 5)
	cc.Parent = closeBtn
	ui.closeBtn = closeBtn

	local function makeBtn(name, text, x, y, w, h, bg, textSize)
		local b = Instance.new("TextButton")
		b.Name = name
		b.Text = text
		b.Position = UDim2.fromOffset(x, y)
		b.Size = UDim2.fromOffset(w, h)
		b.BackgroundColor3 = bg
		b.TextColor3 = Color3.new(1, 1, 1)
		b.Font = Enum.Font.GothamBold
		b.TextSize = textSize or 11
		b.BorderSizePixel = 0
		b.Parent = main
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 5)
		c.Parent = b
		return b
	end

	local function makeLabel(text, x, y, w, h, color, textSize, align)
		local l = Instance.new("TextLabel")
		l.Text = text
		l.Position = UDim2.fromOffset(x, y)
		l.Size = UDim2.fromOffset(w, h)
		l.BackgroundTransparency = 1
		l.TextColor3 = color or Color3.fromRGB(215, 220, 238)
		l.Font = Enum.Font.GothamSemibold
		l.TextSize = textSize or 11
		l.TextXAlignment = align or Enum.TextXAlignment.Left
		l.TextTruncate = Enum.TextTruncate.AtEnd
		l.Parent = main
		return l
	end

	-- กล่องข้อมูล
	local infoBox = Instance.new("Frame")
	infoBox.Position = UDim2.fromOffset(10, 36)
	infoBox.Size = UDim2.fromOffset(276, 58)
	infoBox.BackgroundColor3 = Color3.fromRGB(26, 31, 44)
	infoBox.BorderSizePixel = 0
	infoBox.Parent = main
	local ic = Instance.new("UICorner")
	ic.CornerRadius = UDim.new(0, 6)
	ic.Parent = infoBox

	ui.groundLbl = makeLabel("ผลไม้บนพื้น: -", 18, 40, 260, 17, Color3.fromRGB(255, 225, 135), 11)
	ui.carryLbl = makeLabel("ถืออยู่: ว่าง | รอบ: 0", 18, 57, 260, 17, Color3.fromRGB(165, 235, 200), 10)
	ui.lastLbl = makeLabel("ล่าสุด: -", 18, 74, 260, 17, Color3.fromRGB(175, 215, 255), 10)

	-- โหมดเก็บผลไม้อัตโนมัติ (ใกล้ตัว) + โหมดวิ่งไปเก็บ/วิ่งกลับจุดเริ่ม (MoveTo)
	ui.autoPickNearbyBtn = makeBtn("AutoPickNearbyBtn", "🍎 Auto เก็บเมื่อวิ่งผ่าน (<=10m): เปิด", 10, 102, 276, 26, Color3.fromRGB(46, 132, 82), 10)
	ui.autoRunBtn = makeBtn("AutoRunBtn", "🏃 Auto วิ่งเก็บ + กลับจุดเริ่ม (ไม่วาร์ป): ปิด", 10, 134, 276, 28, Color3.fromRGB(62, 68, 86), 10)

	-- ตัวเลือกย่อย
	ui.pickModeBtn = makeBtn("PickModeBtn", "โหมด: XP สูงสุด", 10, 168, 135, 24, Color3.fromRGB(52, 60, 82), 10)
	ui.minXpBtn = makeBtn("MinXpBtn", "ขั้นต่ำ XP: ทั้งหมด", 151, 168, 135, 24, Color3.fromRGB(52, 60, 82), 10)
	ui.autoFeedBtn = makeBtn("AutoFeedBtn", "🥚 ป้อนไข่เมื่อถึงหน้าเครื่องฟัก: ปิด", 10, 196, 276, 22, Color3.fromRGB(52, 60, 82), 9)

	-- เพิ่มระยะโจมตี Bat & ระยะตัดต้นไม้ Axe
	ui.reachToggleBtn = makeBtn("ReachToggleBtn", "⚔️ ระยะตี/ตัด: ปิดอยู่", 10, 224, 156, 24, Color3.fromRGB(130, 56, 56), 10)
	ui.minusReachBtn = makeBtn("MinusReachBtn", "-2", 172, 224, 32, 24, Color3.fromRGB(48, 56, 76), 10)
	ui.reachValLbl = makeLabel("+8m", 206, 224, 44, 24, Color3.fromRGB(255, 215, 130), 11, Enum.TextXAlignment.Center)
	ui.plusReachBtn = makeBtn("PlusReachBtn", "+2", 254, 224, 32, 24, Color3.fromRGB(48, 56, 76), 10)
	ui.reachInfoLbl = makeLabel("ไม้ตี Bat: ปกติ | ขวานตัดไม้: 12m", 10, 251, 276, 17, Color3.fromRGB(165, 185, 215), 9)

	-- Auto ฟันต้นไม้ (เลือกติดสถานะ / Giant & ไม่เกินพลังเรา)
	ui.autoChopBtn = makeBtn("AutoChopBtn", "🪓 Auto ฟันต้นไม้: ปิด", 10, 274, 178, 24, Color3.fromRGB(62, 68, 86), 10)
	ui.chopMutBtn = makeBtn("ChopMutBtn", "สถานะ+Giant", 194, 274, 92, 24, Color3.fromRGB(72, 62, 118), 9)
	ui.chopInfoLbl = makeLabel("พลังเรา: - | สถานะ/Giant (<=พลัง): 0", 10, 301, 276, 17, Color3.fromRGB(190, 230, 175), 9)
	ui.autoTrainIdleBtn = makeBtn("AutoTrainIdleBtn", "💪 ไม่มีต้นไม้ให้กลับไป Train: เปิด", 10, 322, 276, 24, Color3.fromRGB(48, 120, 132), 10)
	ui.autoEquipBestBtn = makeBtn("AutoEquipBestBtn", "🐾 Equip Best: ปิด", 10, 350, 135, 24, Color3.fromRGB(62, 68, 86), 9)
	ui.autoTakeIncEggBtn = makeBtn("AutoTakeIncEggBtn", "🥚 เก็บไข่เครื่องฟัก: ปิด", 151, 350, 135, 24, Color3.fromRGB(62, 68, 86), 9)

	makeLabel("ระดับไข่ >=:", 10, 378, 66, 22, Color3.fromRGB(255, 225, 165), 10)
	ui.minusEggLvBtn = makeBtn("MinusEggLvBtn", "-", 80, 378, 28, 22, Color3.fromRGB(48, 56, 76), 12)
	ui.eggLvLbl = makeLabel("Lv.1+ (Moss Egg)", 110, 378, 144, 22, Color3.fromRGB(165, 235, 200), 10, Enum.TextXAlignment.Center)
	ui.plusEggLvBtn = makeBtn("PlusEggLvBtn", "+", 258, 378, 28, 22, Color3.fromRGB(48, 56, 76), 12)
	ui.antiAfkBtn = makeBtn("AntiAfkBtn", "🛡️ Anti AFK (กันเตะ + กันเด้งเซิร์ฟ): เปิด", 10, 405, 276, 22, Color3.fromRGB(46, 128, 98), 9)

	-- ปุ่มวาร์ปเฉพาะในโซนปลอดภัย (เหมือนเกมปกติ)
	ui.goBaseBtn = makeBtn("GoBaseBtn", "🏠 กลับฐาน (นอก PvP)", 10, 433, 135, 22, Color3.fromRGB(135, 88, 46), 9)
	ui.goTreesBtn = makeBtn("GoTreesBtn", "🌲 ไปป่า (นอก PvP)", 151, 433, 135, 22, Color3.fromRGB(48, 102, 74), 9)

	ui.statusLabel = makeLabel("สถานะ: พร้อมทำงาน", 10, 461, 276, 15, Color3.fromRGB(170, 220, 255), 10)
end

-- ==========================================
-- อัปเดต UI & Config
-- ==========================================
local function getMinXPLabel()
	for _, ch in ipairs(minXPChoices) do
		if ch.val == state.minXP then
			return ch.label
		end
	end
	return "ขั้นต่ำ XP: ทั้งหมด"
end

local function refreshUi()
	local ok, err = xpcall(function()
		local fruits = getPickableFruits()
		local best = pickTargetFruit("BestXP")
		if best then
			ui.groundLbl.Text = string.format("ผลไม้บนพื้น: %d ชิ้น (สูงสุด: %s %s XP)", #fruits, best.name, abbr(best.xp))
		else
			ui.groundLbl.Text = string.format("ผลไม้บนพื้น: %d ชิ้น", #fruits)
		end

		local carried = player:GetAttribute("CarriedFruit")
		ui.carryLbl.Text = string.format("ถือ: %s | รอบ: %d",
			carried and tostring(carried) or "ว่าง", state.tripCount)
		ui.lastLbl.Text = "ล่าสุด: " .. tostring(state.lastFruitText)

		if state.autoPickNearby then
			ui.autoPickNearbyBtn.Text = "🍎 Auto เก็บเมื่อวิ่งผ่าน (<=10m): เปิด"
			ui.autoPickNearbyBtn.BackgroundColor3 = Color3.fromRGB(46, 132, 82)
		else
			ui.autoPickNearbyBtn.Text = "🍎 Auto เก็บเมื่อวิ่งผ่าน (<=10m): ปิด"
			ui.autoPickNearbyBtn.BackgroundColor3 = Color3.fromRGB(62, 68, 86)
		end

		if state.autoRunLoop then
			ui.autoRunBtn.Text = "🏃 Auto วิ่งเก็บ + กลับจุดเริ่ม: เปิด"
			ui.autoRunBtn.BackgroundColor3 = Color3.fromRGB(46, 128, 148)
		else
			ui.autoRunBtn.Text = "🏃 Auto วิ่งเก็บ + กลับจุดเริ่ม: ปิด"
			ui.autoRunBtn.BackgroundColor3 = Color3.fromRGB(62, 68, 86)
		end

		if state.autoRunLoop or state.autoChopLoop then
			ui.floatStroke.Color = Color3.fromRGB(80, 240, 150)
		else
			ui.floatStroke.Color = Color3.fromRGB(110, 215, 255)
		end

		ui.pickModeBtn.Text = (state.pickMode == "Nearest") and "โหมด: ใกล้สุด" or "โหมด: XP สูงสุด"
		ui.minXpBtn.Text = getMinXPLabel()

		if state.autoFeedEgg then
			ui.autoFeedBtn.Text = "🥚 ป้อนไข่เมื่อถึงหน้าเครื่องฟัก: เปิด"
			ui.autoFeedBtn.BackgroundColor3 = Color3.fromRGB(46, 120, 145)
		else
			ui.autoFeedBtn.Text = "🥚 ป้อนไข่เมื่อถึงหน้าเครื่องฟัก: ปิด"
			ui.autoFeedBtn.BackgroundColor3 = Color3.fromRGB(52, 60, 82)
		end

		local extra = math.clamp(tonumber(state.extraReach) or 8, 0, 30)
		ui.reachValLbl.Text = string.format("+%dm", extra)
		if state.reachEnabled then
			ui.reachToggleBtn.Text = string.format("⚔️ ระยะตี/ตัด: เปิด (+%dm)", extra)
			ui.reachToggleBtn.BackgroundColor3 = Color3.fromRGB(142, 92, 42)
			ui.reachInfoLbl.Text = string.format("ไม้ตี Bat: +%dm Hitbox | ขวาน: %dm (ปกติ %dm)", extra, baseTreeReach + extra, baseTreeReach)
		else
			ui.reachToggleBtn.Text = "⚔️ ระยะตี/ตัด: ปิดอยู่"
			ui.reachToggleBtn.BackgroundColor3 = Color3.fromRGB(130, 56, 56)
			ui.reachInfoLbl.Text = string.format("ไม้ตี Bat: ปกติ | ขวานตัดไม้: %dm", baseTreeReach)
		end

		if state.autoChopLoop then
			ui.autoChopBtn.Text = "🪓 Auto ฟันต้นไม้: เปิด"
			ui.autoChopBtn.BackgroundColor3 = Color3.fromRGB(46, 138, 92)
		else
			ui.autoChopBtn.Text = "🪓 Auto ฟันต้นไม้: ปิด"
			ui.autoChopBtn.BackgroundColor3 = Color3.fromRGB(62, 68, 86)
		end
		ui.chopMutBtn.Text = state.chopMutOnly and "สถานะ+Giant" or "ทุกต้น(<=พลัง)"
		ui.chopMutBtn.BackgroundColor3 = state.chopMutOnly and Color3.fromRGB(98, 66, 156) or Color3.fromRGB(58, 74, 102)
		local _, mutCount, myForce = getEligibleTrees(false)
		ui.chopInfoLbl.Text = string.format("พลังเรา: %s | สถานะ/Giant (<=พลัง): %d", abbr(myForce), mutCount)

		if state.autoTrainWhenNoTree then
			ui.autoTrainIdleBtn.Text = "💪 ไม่มีต้นไม้ให้กลับไป Train: เปิด"
			ui.autoTrainIdleBtn.BackgroundColor3 = Color3.fromRGB(48, 120, 132)
		else
			ui.autoTrainIdleBtn.Text = "💪 ไม่มีต้นไม้ให้กลับไป Train: ปิด"
			ui.autoTrainIdleBtn.BackgroundColor3 = Color3.fromRGB(62, 68, 86)
		end

		if state.autoEquipBest then
			ui.autoEquipBestBtn.Text = "🐾 Equip Best: เปิด"
			ui.autoEquipBestBtn.BackgroundColor3 = Color3.fromRGB(46, 138, 92)
		else
			ui.autoEquipBestBtn.Text = "🐾 Equip Best: ปิด"
			ui.autoEquipBestBtn.BackgroundColor3 = Color3.fromRGB(62, 68, 86)
		end

		if state.autoTakeIncEgg then
			ui.autoTakeIncEggBtn.Text = "🥚 เก็บไข่เครื่องฟัก: เปิด"
			ui.autoTakeIncEggBtn.BackgroundColor3 = Color3.fromRGB(46, 138, 92)
		else
			ui.autoTakeIncEggBtn.Text = "🥚 เก็บไข่เครื่องฟัก: ปิด"
			ui.autoTakeIncEggBtn.BackgroundColor3 = Color3.fromRGB(62, 68, 86)
		end

		local reqLv = math.clamp(math.floor(tonumber(state.minIncEggLevel) or 1), 1, maxEggLevel)
		local lvInfo = eggLevelToInfo[reqLv]
		local lvName = lvInfo and lvInfo.name or ("Lv " .. reqLv)
		ui.eggLvLbl.Text = string.format("Lv.%d+ (%s)", reqLv, lvName)

		if state.antiAfkEnabled then
			ui.antiAfkBtn.Text = "🛡️ Anti AFK (กันเตะ + กันเด้งเซิร์ฟ): เปิด"
			ui.antiAfkBtn.BackgroundColor3 = Color3.fromRGB(46, 128, 98)
		else
			ui.antiAfkBtn.Text = "🛡️ Anti AFK (กันเตะ + กันเด้งเซิร์ฟ): ปิด"
			ui.antiAfkBtn.BackgroundColor3 = Color3.fromRGB(62, 68, 86)
		end

		ui.statusLabel.Text = "สถานะ: " .. tostring(state.lastStatusText)
	end, debug.traceback)
	if not ok then
		reportErr(err)
	end
end

local function saveConfig()
	if suppressSave or not writefile then return end
	pcall(function()
		local mPos = ui.main.Position
		local fPos = ui.floatBtn.Position
		writefile(CONFIG_FILE, HttpService:JSONEncode({
			reachEnabled = state.reachEnabled,
			extraReach = state.extraReach,
			autoPickNearby = state.autoPickNearby,
			autoRunLoop = state.autoRunLoop,
			autoChopLoop = state.autoChopLoop,
			chopMutOnly = state.chopMutOnly,
			autoTrainWhenNoTree = state.autoTrainWhenNoTree,
			autoFeedEgg = state.autoFeedEgg,
			autoEquipBest = state.autoEquipBest,
			autoTakeIncEgg = state.autoTakeIncEgg,
			minIncEggLevel = state.minIncEggLevel,
			antiAfkEnabled = state.antiAfkEnabled,
			pickMode = state.pickMode,
			minXP = state.minXP,
			mainPos = { mPos.X.Scale, mPos.X.Offset, mPos.Y.Scale, mPos.Y.Offset },
			floatPos = { fPos.X.Scale, fPos.X.Offset, fPos.Y.Scale, fPos.Y.Offset },
		}))
	end)
end

local function loadConfig()
	if not isfile or not readfile or not isfile(CONFIG_FILE) then return end
	local ok, raw = pcall(readfile, CONFIG_FILE)
	if not ok or not raw then return end
	local okDec, cfg = pcall(function() return HttpService:JSONDecode(raw) end)
	if not okDec or type(cfg) ~= "table" then return end
	suppressSave = true
	if type(cfg.reachEnabled) == "boolean" then state.reachEnabled = cfg.reachEnabled end
	if type(cfg.extraReach) == "number" then state.extraReach = math.clamp(math.floor(cfg.extraReach), 0, 30) end
	if type(cfg.autoPickNearby) == "boolean" then state.autoPickNearby = cfg.autoPickNearby end
	if type(cfg.autoRunLoop) == "boolean" then state.autoRunLoop = cfg.autoRunLoop end
	if type(cfg.autoChopLoop) == "boolean" then state.autoChopLoop = cfg.autoChopLoop end
	if type(cfg.chopMutOnly) == "boolean" then state.chopMutOnly = cfg.chopMutOnly end
	if type(cfg.autoTrainWhenNoTree) == "boolean" then state.autoTrainWhenNoTree = cfg.autoTrainWhenNoTree end
	if type(cfg.autoFeedEgg) == "boolean" then state.autoFeedEgg = cfg.autoFeedEgg end
	if type(cfg.autoEquipBest) == "boolean" then state.autoEquipBest = cfg.autoEquipBest end
	if type(cfg.autoTakeIncEgg) == "boolean" then state.autoTakeIncEgg = cfg.autoTakeIncEgg end
	if type(cfg.minIncEggLevel) == "number" then state.minIncEggLevel = math.clamp(math.floor(cfg.minIncEggLevel), 1, maxEggLevel) end
	if type(cfg.antiAfkEnabled) == "boolean" then state.antiAfkEnabled = cfg.antiAfkEnabled end
	if cfg.pickMode == "BestXP" or cfg.pickMode == "Nearest" then state.pickMode = cfg.pickMode end
	if type(cfg.minXP) == "number" then state.minXP = cfg.minXP end
	if type(cfg.mainPos) == "table" and #cfg.mainPos == 4 then
		ui.main.Position = UDim2.new(cfg.mainPos[1], cfg.mainPos[2], cfg.mainPos[3], cfg.mainPos[4])
	end
	if type(cfg.floatPos) == "table" and #cfg.floatPos == 4 then
		ui.floatBtn.Position = UDim2.new(cfg.floatPos[1], cfg.floatPos[2], cfg.floatPos[3], cfg.floatPos[4])
	end
	suppressSave = false
end

-- ==========================================
-- ปุ่มควบคุม & Event
-- ==========================================
ui.autoPickNearbyBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.autoPickNearby = not state.autoPickNearby
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.autoRunBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.autoRunLoop = not state.autoRunLoop
		state.lastStatusText = state.autoRunLoop and "เปิด Auto วิ่งเก็บ + กลับจุดเริ่มแล้ว" or "ปิด Auto วิ่งเก็บแล้ว"
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.pickModeBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.pickMode = (state.pickMode == "BestXP") and "Nearest" or "BestXP"
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.minXpBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		local cur = 1
		for idx, ch in ipairs(minXPChoices) do
			if ch.val == state.minXP then cur = idx; break end
		end
		local nxt = (cur % #minXPChoices) + 1
		state.minXP = minXPChoices[nxt].val
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.autoFeedBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.autoFeedEgg = not state.autoFeedEgg
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.reachToggleBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.reachEnabled = not state.reachEnabled
		applyAttackReachNow()
		state.lastStatusText = state.reachEnabled
			and string.format("เปิดเพิ่มระยะตี/ตัด +%dm แล้ว", state.extraReach)
			or "คืนค่าระยะโจมตีปกติแล้ว"
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.minusReachBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.extraReach = math.clamp((tonumber(state.extraReach) or 8) - 2, 0, 30)
		applyAttackReachNow()
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.plusReachBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.extraReach = math.clamp((tonumber(state.extraReach) or 8) + 2, 0, 30)
		applyAttackReachNow()
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.autoChopBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.autoChopLoop = not state.autoChopLoop
		state.lastStatusText = state.autoChopLoop and "เปิด Auto ฟันต้นไม้ (<=พลัง) แล้ว" or "ปิด Auto ฟันต้นไม้แล้ว"
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.chopMutBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.chopMutOnly = not state.chopMutOnly
		state.lastStatusText = state.chopMutOnly and "เลือกฟัน: ต้นติดสถานะหรือ Giant" or "เลือกฟัน: สถานะ/Giant ก่อน (รองลงมาปกติ)"
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.autoTrainIdleBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.autoTrainWhenNoTree = not state.autoTrainWhenNoTree
		state.lastStatusText = state.autoTrainWhenNoTree and "เปิด: ไม่มีต้นไม้ให้เดินกลับไป Train" or "ปิด: ไม่มีต้นไม้ให้รออยู่เฉยๆ"
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.autoEquipBestBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.autoEquipBest = not state.autoEquipBest
		if state.autoEquipBest then
			tryAutoEquipBest(true)
			state.lastStatusText = "เปิด Auto Equip Best Pets แล้ว"
		else
			state.lastStatusText = "ปิด Auto Equip Best Pets แล้ว"
		end
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.autoTakeIncEggBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.autoTakeIncEgg = not state.autoTakeIncEgg
		state.lastStatusText = state.autoTakeIncEgg and "เปิดเก็บไข่ในเครื่องฟักแล้ว" or "ปิดเก็บไข่ในเครื่องฟักแล้ว"
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.minusEggLvBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.minIncEggLevel = math.clamp((math.floor(tonumber(state.minIncEggLevel) or 1)) - 1, 1, maxEggLevel)
		local info = eggLevelToInfo[state.minIncEggLevel]
		state.lastStatusText = string.format("ตั้งเก็บไข่เครื่องฟัก: Lv.%d+ (%s)", state.minIncEggLevel, info and info.name or "")
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.plusEggLvBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.minIncEggLevel = math.clamp((math.floor(tonumber(state.minIncEggLevel) or 1)) + 1, 1, maxEggLevel)
		local info = eggLevelToInfo[state.minIncEggLevel]
		state.lastStatusText = string.format("ตั้งเก็บไข่เครื่องฟัก: Lv.%d+ (%s)", state.minIncEggLevel, info and info.name or "")
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.antiAfkBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.antiAfkEnabled = not state.antiAfkEnabled
		if state.antiAfkEnabled then
			pulseAntiAfk()
			state.lastStatusText = "เปิด Anti AFK แล้ว"
		else
			state.lastStatusText = "ปิด Anti AFK แล้ว"
		end
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

table.insert(connections, player.Idled:Connect(function()
	if running and state.antiAfkEnabled then
		pulseAntiAfk()
	end
end))

table.insert(connections, player:GetAttributeChangedSignal("Hatched"):Connect(function()
	if state.autoEquipBest then
		task.delay(0.35, function()
			if running and state.autoEquipBest then
				tryAutoEquipBest(true)
			end
		end)
	end
end))

table.insert(connections, player:GetAttributeChangedSignal("PenLimit"):Connect(function()
	if state.autoEquipBest then
		task.delay(0.35, function()
			if running and state.autoEquipBest then
				tryAutoEquipBest(true)
			end
		end)
	end
end))

-- ใช้ปุ่ม Travel ได้เฉพาะนอกโซน PvP เหมือนปุ่มเกมจริงเท่านั้น เพื่อความปลอดภัย
ui.goBaseBtn.MouseButton1Click:Connect(function()
	if isInPvP() then
		state.lastStatusText = "⚠️ อยู่ในป่า PvP — ปิดการยิง Travel เพื่อกันแบน"
		refreshUi()
		return
	end
	pcall(function() Travel:FireServer("Base") end)
	state.lastStatusText = "เดินทางกลับฐาน (นอก PvP)"
	refreshUi()
end)

ui.goTreesBtn.MouseButton1Click:Connect(function()
	if isInPvP() then
		state.lastStatusText = "⚠️ อยู่ในป่าอยู่แล้ว"
		refreshUi()
		return
	end
	pcall(function() Travel:FireServer("Trees") end)
	state.lastStatusText = "เดินทางไปป่า"
	refreshUi()
end)

local function toggleMain()
	ui.main.Visible = not ui.main.Visible
end
ui.closeBtn.MouseButton1Click:Connect(toggleMain)

local function enableDrag(handle, target, onClickOnly)
	local dragging, moved, dragStart, startPos = false, false, nil, nil
	table.insert(connections, handle.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			moved = false
			dragStart = input.Position
			startPos = target.Position
			input.Changed:Connect(function()
				if input.UserInputState == Enum.UserInputState.End then
					if dragging then
						if not moved and onClickOnly then
							onClickOnly()
						elseif moved then
							saveConfig()
						end
					end
					dragging = false
				end
			end)
		end
	end))
	table.insert(connections, UserInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local d = input.Position - dragStart
			if d.Magnitude > 5 then moved = true end
			target.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
		end
	end))
end

enableDrag(ui.topBar, ui.main)
enableDrag(ui.floatBtn, ui.floatBtn, toggleMain)

-- ลูป Auto เก็บใกล้ตัว + Auto วิ่งเดิน (MoveTo)
task.spawn(function()
	while running do
		local okLoop, errLoop = xpcall(function()
			if state.antiAfkEnabled and (os.clock() - lastAfkPingAt >= 55) then
				pulseAntiAfk()
			end
			if state.autoPickNearby and (not state.autoChopLoop) then
				tryPickNearbyFruit()
			end
			if state.autoFeedEgg then
				tryFeedIncubatorNear()
			end
			if state.autoEquipBest then
				tryAutoEquipBest(false)
			end
			if state.autoTakeIncEgg and not isBusy then
				tryTakeIncubatorEgg(false)
			end

			if (state.autoRunLoop or state.autoChopLoop or state.autoTakeIncEgg) and not isBusy then
				isBusy = true
				local okR, errR = xpcall(function()
					if player:GetAttribute("CarriedFruit") == nil then
						local handledTree = false
						if state.autoChopLoop then
							local tTarget = pickTargetTree()
							if tTarget then
								handledTree = true
								equipAxeTool()
								local tTags = {}
								if tTarget.isMutated then table.insert(tTags, tTarget.mut) end
								if tTarget.isGiant then table.insert(tTags, "Giant") end
								local mutTag = (#tTags > 0) and ("[" .. table.concat(tTags, "+") .. "] ") or ""
								state.lastStatusText = string.format("🪓 วิ่งไปตัด %s%s (Z%d, พลัง %s)...", mutTag, tTarget.fruit, tTarget.zone, abbr(tTarget.reqForce))
								local chopReach = math.max(5, (Trees.Reach or 12) + tTarget.radius - 1.5)
								local reached = walkToPos(tTarget.pos, chopReach, function()
									return (not state.autoChopLoop) or (not tTarget.model.Parent) or (tTarget.model:GetAttribute("State") ~= "Standing") or (player:GetAttribute("CarriedFruit") ~= nil)
								end)
								if reached and state.autoChopLoop and tTarget.model.Parent and tTarget.model:GetAttribute("State") == "Standing" and player:GetAttribute("CarriedFruit") == nil then
									local preFruits = snapshotGroundFruits()
									while running and state.autoChopLoop and tTarget.model.Parent and tTarget.model:GetAttribute("State") == "Standing" and player:GetAttribute("CarriedFruit") == nil do
										local _, hrp = getCharParts()
										if not hrp then break end
										local dist = (Vector3.new(hrp.Position.X, 0, hrp.Position.Z) - Vector3.new(tTarget.pos.X, 0, tTarget.pos.Z)).Magnitude
										if dist > ((Trees.Reach or 12) + tTarget.radius + 1) then
											break
										end
										equipAxeTool()
										local curHp = tonumber(tTarget.model:GetAttribute("Health")) or 0
										state.lastStatusText = string.format("🪓 กำลังฟัน %s%s (HP %s)", mutTag, tTarget.fruit, abbr(curHp))
										TreeChop:FireServer(tTarget.model)
										task.wait(math.max(0.35, tonumber(Trees.HitCooldown) or 0.35))
									end
									if state.autoChopLoop and ((not tTarget.model.Parent) or (tTarget.model:GetAttribute("State") ~= "Standing")) and player:GetAttribute("CarriedFruit") == nil then
										state.lastStatusText = "⏳ รอผลไม้หล่นจากต้นที่ฟัน..."
										collectDroppedFruitNear(tTarget.pos, tTarget.fruit, tTarget.mut, tTarget.isGiant, preFruits, 3.2)
									end
								end
							elseif not state.autoRunLoop then
								local myF = tonumber(player:GetAttribute("Force")) or 0
								state.lastStatusText = state.chopMutOnly
									and string.format("รอต้นติดสถานะ/Giant (พลัง <= %s)...", abbr(myF))
									or string.format("รอต้นไม้เกิด (พลัง <= %s)...", abbr(myF))
							end
						end

						if (not handledTree) and state.autoRunLoop and player:GetAttribute("CarriedFruit") == nil then
							local target = pickTargetFruit(state.pickMode)
							if target then
								handledTree = true
								state.lastStatusText = string.format("🏃 วิ่งไปหา %s (%s XP)...", target.name, abbr(target.xp))
								local reached = walkToPos(target.pos, math.max(5, target.maxDist - 1.5), function()
									return (not state.autoRunLoop) or (not target.model.Parent) or (player:GetAttribute("CarriedFruit") ~= nil)
								end)
								if reached and target.model.Parent and target.prompt.Enabled and player:GetAttribute("CarriedFruit") == nil then
									fireproximityprompt(target.prompt)
									task.wait(0.25)
								end
							end
						end

						if (not handledTree) and state.autoTakeIncEgg and (not isInPvP()) and player:GetAttribute("CarriedFruit") == nil then
							if tryTakeIncubatorEgg(true) then
								handledTree = true
							end
						end

						if (not handledTree) and player:GetAttribute("CarriedFruit") == nil then
							if state.autoChopLoop and state.autoTrainWhenNoTree then
								if isInPvP() then
									state.lastStatusText = "🏃 ไม่มีต้นไม้ กำลังเดินออกจากป่าไป Train..."
									walkToPos(getSafeStartPos(), 5, function()
										return (not state.autoChopLoop) or (not state.autoTrainWhenNoTree) or (player:GetAttribute("CarriedFruit") ~= nil) or (pickTargetTree() ~= nil)
									end)
								end
								if running and state.autoChopLoop and state.autoTrainWhenNoTree and (not isInPvP()) and player:GetAttribute("CarriedFruit") == nil and pickTargetTree() == nil then
									local trainPos = getTrainingPos()
									if trainPos and not isNearTraining() then
										state.lastStatusText = "💪 กำลังเดินไปจุด Train (รอต้นไม้เกิด)..."
										walkToPos(trainPos, 4, function()
											return (not state.autoChopLoop) or (not state.autoTrainWhenNoTree) or (player:GetAttribute("CarriedFruit") ~= nil) or (pickTargetTree() ~= nil)
										end)
									end
									if isNearTraining() and pickTargetTree() == nil then
										equipAxeTool()
										state.lastStatusText = "💪 กำลัง Train รอต้นไม้เกิด..."
									end
								end
							elseif state.autoChopLoop then
								local myF = tonumber(player:GetAttribute("Force")) or 0
								state.lastStatusText = state.chopMutOnly
									and string.format("รอต้นติดสถานะ/Giant (พลัง <= %s)...", abbr(myF))
									or string.format("รอต้นไม้เกิด (พลัง <= %s)...", abbr(myF))
							elseif state.autoRunLoop then
								state.lastStatusText = "รอผลไม้เกิดบนพื้น..."
							end
						end
					else
						local homePos = getHomeTargetPos()
						if homePos and not isNearHome() then
							local fruitName = tostring(player:GetAttribute("CarriedFruit") or "ผลไม้")
							local destLabel = state.autoFeedEgg and "เครื่องฟักไข่" or "จุดเริ่มปลอดภัย"
							state.lastStatusText = string.format("🏁 กำลังวิ่งเอา %s กลับ%s...", fruitName, destLabel)
							local homeOk = walkToPos(homePos, 4, function()
								return (not state.autoRunLoop and not state.autoChopLoop) or (player:GetAttribute("CarriedFruit") == nil)
							end)
							if (state.autoRunLoop or state.autoChopLoop) and (homeOk or ((not isInPvP()) and player:GetAttribute("CarriedFruit") == nil)) then
								state.tripCount += 1
								state.lastStatusText = state.autoFeedEgg and "✅ ถึงเครื่องฟักไข่แล้ว!" or "✅ ผลไม้เข้าตัวที่จุดเริ่มแล้ว!"
								if state.autoFeedEgg then
									task.wait(0.2)
									tryFeedIncubatorNear()
								end
							end
						end
					end
				end, debug.traceback)
				isBusy = false
				if not okR then reportErr(errR) end
			end

			if ui.main and ui.main.Visible then
				refreshUi()
			end
		end, debug.traceback)
		if not okLoop then reportErr(errLoop) end
		task.wait(0.25)
	end
end)

_G.__ChopFruitHomeCleanup = function()
	running = false
	Trees.Reach = baseTreeReach
	BatHitbox.touching = origBatTouching
	for _, c in ipairs(connections) do
		pcall(function() c:Disconnect() end)
	end
	table.clear(connections)
end

loadConfig()
applyAttackReachNow()
refreshUi()
print(string.format("[ChopFruitHome] Loaded (Normal Speed + No-Warp Mode)! reachEnabled=%s extraReach=%d",
	tostring(state.reachEnabled), state.extraReach))
