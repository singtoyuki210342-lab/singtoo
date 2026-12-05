-- ========================================================
-- 🕊️🎯 Fly & Auto Combat Controller (Zombie Castle Defense)
-- บินปรับระดับ + ล็อกมอนใกล้ฐาน/บอส/มอน + ยิงออโต้ + บินตามมอนปรับระยะ + ยิงทะลุกำแพง + Hitbox + ข้ามเวฟออโต้
-- ========================================================
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")
local CoreGui = game:GetService("CoreGui")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local player = Players.LocalPlayer

-- ล้าง UI และระบบเก่าหากเคยรันไว้
local uiNames = { "UniversalFlyGui", "FlyCombatGui" }
local function destroyExistingGui(parent)
	if not parent then return end
	for _, name in ipairs(uiNames) do
		local found = parent:FindFirstChild(name)
		if found then found:Destroy() end
	end
end

if gethui then destroyExistingGui(gethui()) end
pcall(function() destroyExistingGui(CoreGui) end)
destroyExistingGui(player:FindFirstChild("PlayerGui"))

if _G.__FlyScriptCleanup then
	pcall(_G.__FlyScriptCleanup)
	_G.__FlyScriptCleanup = nil
end
pcall(function()
	RunService:UnbindFromRenderStep("FlyAimLockStep")
end)

local guiParent
if gethui then
	guiParent = gethui()
else
	local ok = pcall(function() return CoreGui.Name end)
	guiParent = ok and CoreGui or player:WaitForChild("PlayerGui")
end

-- ==========================================
-- เชื่อมต่อโมดูลของเกม
-- ==========================================
local BlasterController = nil
local Constants = nil
local GegnerConfig = nil
local IndexConfig = nil
local canPlayerDamageHumanoid = nil
local realCastRays = nil
local realShootRemote = nil
local castRaysUvIdx = nil
local shootUvIdx = nil

_G.__OriginalBlasterRefs = _G.__OriginalBlasterRefs or {}

pcall(function()
	local blasterFolder = ReplicatedStorage:FindFirstChild("Blaster")
	if blasterFolder then
		local scriptsFolder = blasterFolder:FindFirstChild("Scripts")
		if scriptsFolder and scriptsFolder:FindFirstChild("BlasterController") then
			BlasterController = require(scriptsFolder.BlasterController)
		end
		if blasterFolder:FindFirstChild("Constants") then
			Constants = require(blasterFolder.Constants)
		end
		local util = blasterFolder:FindFirstChild("Utility")
		if util then
			if util:FindFirstChild("canPlayerDamageHumanoid") then
				canPlayerDamageHumanoid = require(util.canPlayerDamageHumanoid)
			end
			if util:FindFirstChild("castRays") and not _G.__OriginalBlasterRefs.castRays then
				_G.__OriginalBlasterRefs.castRays = require(util.castRays)
			end
		end
		local rem = blasterFolder:FindFirstChild("Remotes")
		if rem and rem:FindFirstChild("Shoot") and not _G.__OriginalBlasterRefs.shootRemote then
			_G.__OriginalBlasterRefs.shootRemote = rem.Shoot
		end
	end

	local gm = ReplicatedStorage:FindFirstChild("GameModules")
	if gm then
		if gm:FindFirstChild("GegnerConfig") then
			GegnerConfig = require(gm.GegnerConfig)
		end
		if gm:FindFirstChild("IndexConfig") then
			IndexConfig = require(gm.IndexConfig)
		end
	end

	if BlasterController and type(BlasterController.shoot) == "function" then
		local uvs = debug.getupvalues(BlasterController.shoot)
		for i, v in ipairs(uvs) do
			if v == _G.__OriginalBlasterRefs.castRays or (_G.__OriginalBlasterRefs.castRaysIdx == i) then
				castRaysUvIdx = i
				_G.__OriginalBlasterRefs.castRaysIdx = i
			elseif v == _G.__OriginalBlasterRefs.shootRemote or (_G.__OriginalBlasterRefs.shootIdx == i) then
				shootUvIdx = i
				_G.__OriginalBlasterRefs.shootIdx = i
			end
		end
		realCastRays = _G.__OriginalBlasterRefs.castRays
		realShootRemote = _G.__OriginalBlasterRefs.shootRemote
	end
end)

-- ==========================================
-- การตั้งค่าเริ่มต้น
-- ==========================================
local isFlying = false
local isNoclip = false
local isAimLock = false
local isAutoShoot = false
local isWallbang = false
local isFlyFollow = false
local isHitboxExpand = false
local autoSkipMode = "Off" -- "Off" | "Clear" | "Stack7"
local isChainAll = false
local isRapidFire = false
local isAutoReplay = false
local targetPriority = "BaseNearest" -- "BaseNearest" | "BossFirst" | "NormalFirst" | "Nearest"

local flySpeed = 60
local MIN_SPEED = 10
local MAX_SPEED = 500
local SPEED_STEP = 10
local HEIGHT_STEP = 10
local MAX_WALLBANG_OFFSET = 17

local followDist = 25
local MIN_FOLLOW_DIST = 0
local MAX_FOLLOW_DIST = 200
local FOLLOW_DIST_STEP = 5

local followHeight = 15
local MIN_FOLLOW_HEIGHT = 0
local MAX_FOLLOW_HEIGHT = 150
local FOLLOW_HEIGHT_STEP = 5

local hitboxSize = 14
local MIN_HITBOX = 4
local MAX_HITBOX = 40
local HITBOX_STEP = 4
local HITBOX_PART_NAME = "__ExpandedHitbox"

local rapidMult = 6
local MIN_RAPID = 2
local MAX_RAPID = 20
local RAPID_STEP = 2

local speedPresets = {
	{ label = "Lv.1", speed = 30 },
	{ label = "Lv.2", speed = 60 },
	{ label = "Lv.3", speed = 120 },
	{ label = "Lv.4", speed = 220 },
}

local bodyVelocity = nil
local bodyGyro = nil
local connections = {}
local originalCollide = {}
local weActivatedBlaster = false
local currentTargetModel = nil
local currentAimPart = nil
local currentTargetHasLoS = false
local hasAnyShootable = false
local lastSkipAt = 0
local lastChainAt = 0
local lastRapidAt = 0
local lastReplayAt = 0
local suppressSave = false
local CONFIG_FILE = "FlyCombatGui_ZCD_Config.json"

local function getCharParts()
	local char = player.Character
	if not char then return nil, nil, nil end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local hrp = char:FindFirstChild("HumanoidRootPart")
	return char, hum, hrp
end

local function getSpeedLevelText(spd)
	if spd <= 40 then return "ระดับ 1 (ช้า)"
	elseif spd <= 90 then return "ระดับ 2 (กลาง)"
	elseif spd <= 160 then return "ระดับ 3 (เร็ว)"
	elseif spd <= 260 then return "ระดับ 4 (ซิ่ง)"
	else return "ระดับ 5 (สูงสุด)" end
end

local function getActiveBlaster()
	if not BlasterController or type(BlasterController.equip) ~= "function" then
		return nil
	end
	local ok, uvs = pcall(debug.getupvalues, BlasterController.equip)
	if not ok or type(uvs) ~= "table" then return nil end
	for _, v in ipairs(uvs) do
		if type(v) == "table" and v.blaster and v.equipped ~= nil then
			return v
		end
	end
	return nil
end

-- ==========================================
-- หาตำแหน่งฐาน / ประตูปราสาท (Gittertor / Herz / Spawn)
-- ==========================================
local basePosCache = {}
local lastBaseRefresh = 0

local function getBasePositions()
	local now = os.clock()
	if now - lastBaseRefresh < 1.0 and #basePosCache > 0 then
		return basePosCache
	end
	lastBaseRefresh = now
	local positions = {}

	local weltName = workspace:GetAttribute("RundeWelt")
	local activeWelt = weltName and workspace:FindFirstChild(weltName)
	local torHp = tonumber(workspace:GetAttribute("TorLeben")) or 1

	-- 1) ถ้าประตูยังไม่แตก (TorLeben > 0) ใช้ตำแหน่ง Gittertor (Tag) เป็นหลัก
	if torHp > 0 then
		for _, g in ipairs(CollectionService:GetTagged("Gittertor")) do
			if g:IsDescendantOf(workspace) and (not activeWelt or g:IsDescendantOf(activeWelt)) then
				local pos = g:IsA("BasePart") and g.Position or (g:IsA("Model") and g:GetPivot().Position)
				if pos then table.insert(positions, pos) end
			end
		end
	end

	-- 2) ถ้าประตูแตกแล้ว หรือไม่พบ Tag Gittertor ให้ใช้หัวใจปราสาท / จุดเกิดผู้เล่น / Sperre
	if #positions == 0 and activeWelt then
		local burg = activeWelt:FindFirstChild("Burg")
		local priorityNames = (torHp > 0)
			and { "Gittertor", "Sperre", "Herz_Animation" }
			or { "Herz_Animation", "Sperre", "Gittertor" }
		if burg then
			for _, name in ipairs(priorityNames) do
				local obj = burg:FindFirstChild(name)
				if obj then
					local pos = obj:IsA("BasePart") and obj.Position or (obj:IsA("Model") and obj:GetPivot().Position)
					if pos then
						table.insert(positions, pos)
						break
					end
				end
			end
		end
		if #positions == 0 then
			local marker = activeWelt:FindFirstChild("Marker")
			local sp = marker and marker:FindFirstChild("Spieler_Spawn")
			if sp then
				for _, c in ipairs(sp:GetChildren()) do
					if c:IsA("BasePart") then
						table.insert(positions, c.Position)
						break
					end
				end
			end
		end
	end

	-- 3) Fallback: ตำแหน่ง Gong หรือตัวละคร
	if #positions == 0 then
		for _, g in ipairs(CollectionService:GetTagged("WellenGongModell")) do
			if g:IsA("Model") and g:IsDescendantOf(workspace) then
				table.insert(positions, g:GetPivot().Position)
				break
			end
		end
	end

	basePosCache = positions
	return positions
end

local function getDistanceToBase(pos)
	local baseList = getBasePositions()
	if #baseList == 0 then return math.huge end
	local minD = math.huge
	for _, bp in ipairs(baseList) do
		local d = (pos - bp).Magnitude
		if d < minD then minD = d end
	end
	return minD
end

-- ==========================================
-- ระบบแยกแยะบอส / มอนสเตอร์ธรรมดา และหาจุดเล็ง
-- ==========================================
local function isBossModel(model)
	if not model then return false end
	if model.Parent and model.Parent.Name == "RaidKampf" then return true end
	if model.Name == "RaidBoss" or model:GetAttribute("RaidBoss") ~= nil then return true end
	if model:GetAttribute("LeisteMax") ~= nil or model:GetAttribute("ZielBalken") == true then return true end

	if GegnerConfig and GegnerConfig.Gegner then
		local entry = GegnerConfig.Gegner[model.Name]
		if entry and entry.Boss then return true end
	end
	if IndexConfig and IndexConfig.Gegner then
		local entry = IndexConfig.Gegner[model.Name]
		if entry and entry.Rolle == "Boss" then return true end
	end
	if string.find(string.lower(model.Name), "boss", 1, true) then
		return true
	end
	return false
end

local preferredPartNames = { "Head", "Kopf", "UpperTorso", "Koerper", "Torso", "LowerTorso" }

local function getAimPart(model)
	if not model then return nil end
	for _, partName in ipairs(preferredPartNames) do
		local part = model:FindFirstChild(partName)
		if part and part:IsA("BasePart") and part.CanQuery then
			return part
		end
	end
	for _, desc in ipairs(model:GetDescendants()) do
		if desc:IsA("BasePart") and desc.CanQuery and desc.Name ~= "HumanoidRootPart" and desc.Name ~= HITBOX_PART_NAME then
			return desc
		end
	end
	return model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
end

local rayExcludeCache = {}
local lastExcludeRefresh = 0

local function getRayExcludeList()
	local now = os.clock()
	if now - lastExcludeRefresh >= 0.4 then
		lastExcludeRefresh = now
		local list = {}
		local tagName = (Constants and Constants.RAY_EXCLUDE_TAG) or "RayExclude"
		for _, inst in ipairs(CollectionService:GetTagged(tagName)) do
			table.insert(list, inst)
		end
		for _, p in ipairs(Players:GetPlayers()) do
			if p.Character then
				table.insert(list, p.Character)
			end
		end
		rayExcludeCache = list
	end
	return rayExcludeCache
end

local function appendHitboxPartsToExclude(exclude)
	for _, folderName in ipairs({ "Zombies", "RaidKampf" }) do
		local f = workspace:FindFirstChild(folderName)
		if f then
			for _, m in ipairs(f:GetChildren()) do
				local hb = m:FindFirstChild(HITBOX_PART_NAME)
				if hb then table.insert(exclude, hb) end
			end
		end
	end
end

local function buildWallOnlyExclude()
	local exclude = {}
	for _, inst in ipairs(getRayExcludeList()) do
		table.insert(exclude, inst)
	end
	local zf = workspace:FindFirstChild("Zombies")
	if zf then table.insert(exclude, zf) end
	local rk = workspace:FindFirstChild("RaidKampf")
	if rk then table.insert(exclude, rk) end
	return exclude
end

local function buildWallOnlyParams()
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.IgnoreWater = true
	params.FilterDescendantsInstances = buildWallOnlyExclude()
	return params
end

local function buildWallOnlyOverlapParams()
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.RespectCanCollide = true
	params.FilterDescendantsInstances = buildWallOnlyExclude()
	return params
end

local function findWallbangOrigin(originPos, targetPos)
	local toTarget = targetPos - originPos
	local dist = toTarget.Magnitude
	if dist <= 1 then return originPos end
	local dir = toTarget.Unit

	local wallParams = buildWallOnlyParams()
	local wallOverlap = buildWallOnlyOverlapParams()
	local maxCheck = math.min(MAX_WALLBANG_OFFSET, dist - 1.5)
	if maxCheck <= 0.5 then return originPos end

	local firstHit = workspace:Raycast(originPos, dir * maxCheck, wallParams)
	if not firstHit then
		return originPos
	end

	local stepStart = math.max(0.5, firstHit.Distance + 0.5)
	for d = stepStart, maxCheck, 1.0 do
		local testPos = originPos + dir * d
		local insideWall = workspace:GetPartBoundsInRadius(testPos, 0.4, wallOverlap)
		if #insideWall == 0 then
			local remain = (targetPos - testPos)
			if remain.Magnitude > 0.5 then
				local afterHit = workspace:Raycast(testPos, remain.Unit * math.min(remain.Magnitude - 0.5, 6), wallParams)
				if not afterHit then
					return testPos
				end
			end
		end
	end

	return originPos
end

local function checkLineOfSight(originPos, targetModel, aimPart)
	if not aimPart then return false end
	local exclude = {}
	for _, inst in ipairs(getRayExcludeList()) do
		table.insert(exclude, inst)
	end
	appendHitboxPartsToExclude(exclude)

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.IgnoreWater = true
	params.FilterDescendantsInstances = exclude

	local dir = aimPart.Position - originPos
	local result = workspace:Raycast(originPos, dir, params)
	if result == nil then
		return true
	end
	return result.Instance:IsDescendantOf(targetModel)
end

-- ==========================================
-- ระบบขยาย Hitbox มอนสเตอร์
-- ==========================================
local function removeHitboxFromModel(model)
	if not model then return end
	local hb = model:FindFirstChild(HITBOX_PART_NAME)
	if hb then hb:Destroy() end
end

local function clearAllHitboxes()
	for _, folderName in ipairs({ "Zombies", "RaidKampf" }) do
		local f = workspace:FindFirstChild(folderName)
		if f then
			for _, m in ipairs(f:GetChildren()) do
				removeHitboxFromModel(m)
			end
		end
	end
end

local function syncMonsterHitboxes()
	if not isHitboxExpand then return end
	local targetSize = Vector3.new(hitboxSize, hitboxSize, hitboxSize)

	local function processModel(m)
		if not m or not m:IsA("Model") then return end
		local hum = m:FindFirstChildOfClass("Humanoid")
		local alive = hum and hum.Health > 0 and m:GetAttribute("Unverwundbar") ~= true
		if not alive then
			removeHitboxFromModel(m)
			return
		end

		local anchor = m:FindFirstChild("UpperTorso")
			or m:FindFirstChild("Torso")
			or m:FindFirstChild("Koerper")
			or m:FindFirstChild("Head")
			or m:FindFirstChild("Kopf")
			or m:FindFirstChild("HumanoidRootPart")
			or m.PrimaryPart
		if not anchor or not anchor:IsA("BasePart") then return end

		local hb = m:FindFirstChild(HITBOX_PART_NAME)
		if not hb then
			hb = Instance.new("Part")
			hb.Name = HITBOX_PART_NAME
			hb.Shape = Enum.PartType.Block
			hb.Anchored = false
			hb.CanCollide = false
			hb.CanTouch = false
			hb.CanQuery = true
			hb.Massless = true
			hb.CastShadow = false
			hb.Material = Enum.Material.ForceField
			hb.Color = Color3.fromRGB(255, 70, 70)
			hb.Transparency = 0.82
			hb.Size = targetSize
			hb.CFrame = anchor.CFrame
			hb.Parent = m

			local weld = Instance.new("WeldConstraint")
			weld.Part0 = anchor
			weld.Part1 = hb
			weld.Parent = hb
		else
			if hb.Size ~= targetSize then
				hb.Size = targetSize
			end
			hb.CanQuery = true
			hb.CanCollide = false
		end
	end

	local zf = workspace:FindFirstChild("Zombies")
	if zf then
		for _, m in ipairs(zf:GetChildren()) do
			processModel(m)
		end
	end
	local rk = workspace:FindFirstChild("RaidKampf")
	if rk then
		local rb = rk:FindFirstChild("RaidBoss")
		if rb then processModel(rb) end
	end
end

-- ==========================================
-- ระบบ Auto Skip Wave หลังฆ่ามอนหมดเวฟ
-- ==========================================
local function getNearestGong()
	local _, _, hrp = getCharParts()
	local refPos = (hrp and hrp.Position) or (workspace.CurrentCamera and workspace.CurrentCamera.CFrame.Position)
	local bestGong, bestDist = nil, math.huge
	for _, g in ipairs(CollectionService:GetTagged("WellenGongModell")) do
		if g:IsA("Model") and g:IsDescendantOf(workspace) then
			local d = refPos and (g:GetPivot().Position - refPos).Magnitude or 0
			if d < bestDist then
				bestDist = d
				bestGong = g
			end
		end
	end
	return bestGong
end

local function countAliveMonsters()
	local count = 0
	local zf = workspace:FindFirstChild("Zombies")
	if zf then
		for _, m in ipairs(zf:GetChildren()) do
			local h = m:FindFirstChildOfClass("Humanoid")
			if h and h.Health > 0 then
				count += 1
			end
		end
	end
	local rk = workspace:FindFirstChild("RaidKampf")
	if rk then
		local rb = rk:FindFirstChild("RaidBoss")
		if rb then
			local h = rb:FindFirstChildOfClass("Humanoid")
			if h and h.Health > 0 then
				count += 1
			end
		end
	end
	return count
end

local function tryAutoSkipWave(now)
	if autoSkipMode == "Off" then return end

	local cooldown = (autoSkipMode == "Stack7") and 0.35 or 1.5
	if now - lastSkipAt < cooldown then return end

	if workspace:GetAttribute("RundeGongStumm") ~= false then return end
	local zustand = workspace:GetAttribute("RundeZustand")
	if zustand ~= "Pause" and zustand ~= "Welle" and zustand ~= "Bosskampf" then
		return
	end

	if autoSkipMode == "Stack7" then
		local laufend = tonumber(workspace:GetAttribute("RundeWellenLaufend")) or 0
		if laufend >= 7 then return end
	else
		local isPause = (zustand == "Pause")
		local gesamt = tonumber(workspace:GetAttribute("RundeGegnerGesamt")) or 0
		local besiegt = tonumber(workspace:GetAttribute("RundeGegnerBesiegt")) or 0
		local bossOffen = tonumber(workspace:GetAttribute("RundeBossOffen")) or 0
		local aliveCount = countAliveMonsters()

		local waveCleared = isPause
			or (aliveCount == 0 and bossOffen <= 0 and gesamt > 0 and besiegt >= gesamt)
		if not waveCleared then return end
	end

	local gong = getNearestGong()
	local gameRemotes = ReplicatedStorage:FindFirstChild("GameRemotes")
	local runde = gameRemotes and gameRemotes:FindFirstChild("Runde")
	local gongRemote = runde and runde:FindFirstChild("GongTreffer")

	if gong and gongRemote then
		lastSkipAt = now
		pcall(function()
			gongRemote:FireServer(gong, "Taste")
		end)
	end
end

-- ==========================================
-- ระบบ Auto Replay หลังจบเกม / ชนะ / แพ้
-- ==========================================
local function fireReplayVote(now)
	now = now or os.clock()
	if now - lastReplayAt < 2.0 then return end

	local gameRemotes = ReplicatedStorage:FindFirstChild("GameRemotes")
	local runde = gameRemotes and gameRemotes:FindFirstChild("Runde")
	local endeRemote = runde and runde:FindFirstChild("Ende")
	if endeRemote then
		lastReplayAt = now
		pcall(function()
			endeRemote:FireServer("Stimme", "Replay")
		end)
	end
end

local function isReplayScreenOpen()
	local pg = player:FindFirstChild("PlayerGui")
	if not pg then return false end
	for _, d in ipairs(pg:GetDescendants()) do
		if d:IsA("TextButton") and d.Visible and (d.Name == "Replay" or d.Name == "Nochmal") then
			return true
		end
	end
	return false
end

local function tryAutoReplay(now)
	if not isAutoReplay then return end
	if now - lastReplayAt < 2.0 then return end

	local zustand = workspace:GetAttribute("RundeZustand")
	if zustand == "Verloren" or zustand == "Gewonnen" or isReplayScreenOpen() then
		fireReplayVote(now)
	end
end

-- ==========================================
-- Hook castRays และ Shoot (ยิงทะลุกำแพง + Hitbox Expander)
-- ==========================================
local function customCastRays(shooterPlayer, originPos, rayVecs, rayRadius, a5)
	local results
	if isWallbang then
		local includeList = {}
		local zf = workspace:FindFirstChild("Zombies")
		if zf then table.insert(includeList, zf) end
		local rk = workspace:FindFirstChild("RaidKampf")
		if rk then table.insert(includeList, rk) end

		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		params.IgnoreWater = true
		params.FilterDescendantsInstances = includeList

		results = {}
		for _, vec in ipairs(rayVecs) do
			local hit = (#includeList > 0) and workspace:Spherecast(originPos, rayRadius, vec, params) or nil
			local entry = {
				position = originPos + vec,
				normal = vec.Unit,
			}
			if hit then
				entry.position = hit.Position
				entry.normal = hit.Normal
				entry.instance = hit.Instance
				entry.material = hit.Material

				local hum = nil
				local cur = hit.Instance.Parent
				while cur and cur ~= workspace do
					hum = cur:FindFirstChildOfClass("Humanoid")
					if hum then break end
					cur = cur.Parent
				end

				if hum then
					local okDmg = canPlayerDamageHumanoid and canPlayerDamageHumanoid(shooterPlayer, hum)
						or (hum.Health > 0 and hum.Parent and hum.Parent:GetAttribute("Unverwundbar") ~= true)
					if okDmg then
						entry.taggedHumanoid = hum
					end
				end
			end
			table.insert(results, entry)
		end
	else
		results = realCastRays(shooterPlayer, originPos, rayVecs, rayRadius, a5)
	end

	if isHitboxExpand and results then
		local overlapParams = OverlapParams.new()
		overlapParams.FilterType = Enum.RaycastFilterType.Include
		local inc = {}
		local zf = workspace:FindFirstChild("Zombies")
		if zf then table.insert(inc, zf) end
		local rk = workspace:FindFirstChild("RaidKampf")
		if rk then table.insert(inc, rk) end
		if #inc > 0 then
			overlapParams.FilterDescendantsInstances = inc
			local insideParts = workspace:GetPartBoundsInRadius(originPos, 0.5, overlapParams)
			local insideHum = nil
			for _, part in ipairs(insideParts) do
				if part.Name == HITBOX_PART_NAME and part.Parent then
					local h = part.Parent:FindFirstChildOfClass("Humanoid")
					if h and h.Health > 0 and part.Parent:GetAttribute("Unverwundbar") ~= true then
						insideHum = h
						break
					end
				end
			end
			if insideHum and results[1] and not results[1].taggedHumanoid then
				local aimP = getAimPart(insideHum.Parent)
				if aimP and rayVecs[1] and rayVecs[1].Magnitude > 0 then
					local dot = rayVecs[1].Unit:Dot((aimP.Position - originPos).Unit)
					if dot > 0.2 then
						results[1].taggedHumanoid = insideHum
						results[1].position = aimP.Position
						results[1].instance = aimP
					end
				end
			end
		end
	end

	return results
end

local function drawBounceBeam(fromPos, toPos)
	local dist = (toPos - fromPos).Magnitude
	if dist < 0.5 then return end

	local part = Instance.new("Part")
	part.Name = "__BounceBeam"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	part.Color = Color3.fromRGB(115, 240, 255)
	part.Transparency = 0.25
	part.Size = Vector3.new(0.18, 0.18, dist)
	part.CFrame = CFrame.lookAt(fromPos, toPos) * CFrame.new(0, 0, -dist / 2)
	part.Parent = workspace

	local tw = TweenService:Create(part, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Transparency = 1 })
	tw.Completed:Once(function()
		if part.Parent then part:Destroy() end
	end)
	tw:Play()
end

local MAX_CHAIN_TARGETS = 330
local MAX_CHAIN_BEAMS = 15

local function fireChainBurst(timestamp, blaster, originPos, alreadyHitHums, aiming, prevBeamPos, maxAmmoBudget)
	if not isChainAll or not realShootRemote or not blaster or typeof(timestamp) ~= "number" then
		return
	end
	local now = os.clock()
	if now - lastChainAt < 0.14 then return end

	local serverAmmo = tonumber(blaster:GetAttribute("_ammo")) or 0
	local budget = maxAmmoBudget or math.max(0, serverAmmo - 1)
	local maxExtra = math.min(MAX_CHAIN_TARGETS, budget)
	if maxExtra <= 0 then return end

	local extras = {}
	local function scanChain(folder)
		if not folder then return end
		for _, m in ipairs(folder:GetChildren()) do
			if m:IsA("Model") and m:GetAttribute("Unverwundbar") ~= true then
				local h = m:FindFirstChildOfClass("Humanoid")
				if h and h.Health > 0 and not (alreadyHitHums and alreadyHitHums[h]) then
					local part = getAimPart(m)
					if part then
						local d = (part.Position - originPos).Magnitude
						if d <= 1000 then
							local los = checkLineOfSight(originPos, m, part)
							local fireOrigin = originPos
							if not los and isWallbang then
								fireOrigin = findWallbangOrigin(originPos, part.Position)
								los = (fireOrigin ~= originPos)
							end
							if los then
								table.insert(extras, {
									model = m,
									hum = h,
									part = part,
									fireOrigin = fireOrigin,
									dist = d,
									baseDist = getDistanceToBase(part.Position),
									isBoss = isBossModel(m),
								})
							end
						end
					end
				end
			end
		end
	end

	scanChain(workspace:FindFirstChild("Zombies"))
	scanChain(workspace:FindFirstChild("RaidKampf"))
	if #extras == 0 then return end

	lastChainAt = now
	table.sort(extras, function(a, b)
		if targetPriority == "BaseNearest" then
			return a.baseDist < b.baseDist
		elseif targetPriority == "BossFirst" and a.isBoss ~= b.isBoss then
			return a.isBoss
		elseif targetPriority == "NormalFirst" and a.isBoss ~= b.isBoss then
			return not a.isBoss
		end
		return a.dist < b.dist
	end)

	local beamStart = prevBeamPos or originPos
	local count = math.min(maxExtra, #extras)
	for i = 1, count do
		local item = extras[i]
		local extraCf = CFrame.lookAt(item.fireOrigin, item.part.Position)
		realShootRemote:FireServer(timestamp - i * 0.0002, blaster, extraCf, { ["1"] = item.hum }, aiming)
		if i <= MAX_CHAIN_BEAMS then
			drawBounceBeam(beamStart, item.part.Position)
			beamStart = item.part.Position
		end
	end

	task.defer(function()
		local ab = getActiveBlaster()
		if ab and ab.blaster == blaster then
			local remain = blaster:GetAttribute("_ammo")
			if typeof(remain) == "number" then
				ab.ammo = remain
				if ab.guiController and type(ab.guiController.setAmmo) == "function" then
					pcall(function() ab.guiController:setAmmo(remain) end)
				end
				if remain <= 0 and not ab.reloading and type(ab.reload) == "function" then
					pcall(function() ab:reload() end)
				end
			end
		end
	end)
end

local shootProxy = {
	FireServer = function(_, timestamp, blaster, cf, hits, aiming)
		if not realShootRemote then return end

		local primaryTargetPos = nil
		local alreadyHitHums = {}

		if typeof(cf) == "CFrame" and type(hits) == "table" then
			for _, hum in pairs(hits) do
				if typeof(hum) == "Instance" and hum.Parent then
					alreadyHitHums[hum] = true
					if not primaryTargetPos then
						local part = getAimPart(hum.Parent)
						if part then
							primaryTargetPos = part.Position
						end
					end
				end
			end

			if (isWallbang or isHitboxExpand) and primaryTargetPos then
				local originPos = cf.Position
				if isWallbang then
					originPos = findWallbangOrigin(originPos, primaryTargetPos)
				end
				if (primaryTargetPos - originPos).Magnitude > 0.2 then
					cf = CFrame.lookAt(originPos, primaryTargetPos)
				end
			end
		end

		realShootRemote:FireServer(timestamp, blaster, cf, hits, aiming)

		-- โหมดชิ่งทุกตัวในแมพ (สูงสุด 330 ตัวตามกระสุนในแม็ก)
		if isChainAll and typeof(cf) == "CFrame" then
			fireChainBurst(timestamp, blaster, cf.Position, alreadyHitHums, aiming, primaryTargetPos or cf.Position)
		end
	end
}

local function syncBlasterHooks()
	if not BlasterController or type(BlasterController.shoot) ~= "function" then return end
	if not realCastRays or not realShootRemote then return end

	local needCastHook = (isWallbang or isHitboxExpand)
	local needShootHook = (isWallbang or isHitboxExpand or isChainAll)

	if castRaysUvIdx then
		pcall(debug.setupvalue, BlasterController.shoot, castRaysUvIdx, needCastHook and customCastRays or realCastRays)
	end
	if shootUvIdx then
		pcall(debug.setupvalue, BlasterController.shoot, shootUvIdx, needShootHook and shootProxy or realShootRemote)
	end
end

local function collectCandidates(originPos)
	local list = {}
	local function scanModel(m)
		if not m or not m:IsA("Model") then return end
		if m:GetAttribute("Unverwundbar") == true then return end
		local hum = m:FindFirstChildOfClass("Humanoid")
		if not hum or hum.Health <= 0 then return end
		local aimPart = getAimPart(m)
		if not aimPart then return end

		local dist = (aimPart.Position - originPos).Magnitude
		if dist > 1200 then return end

		local hasLoS = checkLineOfSight(originPos, m, aimPart)
		local canWallbangHit = false
		if not hasLoS and isWallbang then
			local shifted = findWallbangOrigin(originPos, aimPart.Position)
			canWallbangHit = (shifted ~= originPos)
		end

		table.insert(list, {
			model = m,
			aimPart = aimPart,
			dist = dist,
			baseDist = getDistanceToBase(aimPart.Position),
			isBoss = isBossModel(m),
			hasLoS = hasLoS,
			canWallbangHit = canWallbangHit,
		})
	end

	local zf = workspace:FindFirstChild("Zombies")
	if zf then
		for _, m in ipairs(zf:GetChildren()) do
			scanModel(m)
		end
	end

	local rk = workspace:FindFirstChild("RaidKampf")
	if rk then
		local rb = rk:FindFirstChild("RaidBoss")
		if rb then scanModel(rb) end
	end

	return list
end

local function pickBestTarget(originPos)
	local candidates = collectCandidates(originPos)
	if #candidates == 0 then return nil end

	table.sort(candidates, function(a, b)
		if targetPriority == "BaseNearest" then
			if math.abs(a.baseDist - b.baseDist) > 4 then
				return a.baseDist < b.baseDist
			end
		elseif targetPriority == "BossFirst" then
			if a.isBoss ~= b.isBoss then
				return a.isBoss
			end
		elseif targetPriority == "NormalFirst" then
			if a.isBoss ~= b.isBoss then
				return not a.isBoss
			end
		end

		-- สำหรับโหมดที่ไม่ใช่ BaseNearest หรือกรณีใกล้ฐานพอๆ กัน ให้เลือกตัวที่ยิงได้/มองเห็นก่อน
		if targetPriority ~= "BaseNearest" or isFlyFollow then
			local aShootable = a.hasLoS or a.canWallbangHit
			local bShootable = b.hasLoS or b.canWallbangHit
			if targetPriority ~= "BaseNearest" and aShootable ~= bShootable then
				return aShootable
			end
		else
			if a.hasLoS ~= b.hasLoS then
				return a.hasLoS
			end
		end

		if targetPriority == "BaseNearest" then
			return a.baseDist < b.baseDist
		end
		return a.dist < b.dist
	end)

	return candidates[1]
end

-- ==========================================
-- หาตำแหน่งบินตามมอนที่ปลอดภัย (ระยะห่างปรับได้ + ไม่ติดกำแพง)
-- ==========================================
local function rotateDirY(dir, deg)
	local rad = math.rad(deg)
	local c, s = math.cos(rad), math.sin(rad)
	return Vector3.new(dir.X * c - dir.Z * s, 0, dir.X * s + dir.Z * c)
end

local function computeFollowPosition(targetModel, aimPart, currentHrpPos)
	local tPos = aimPart.Position
	local elev = followHeight
	local horiz = followDist

	local preferredDir = nil
	local toPlayer = Vector3.new(currentHrpPos.X - tPos.X, 0, currentHrpPos.Z - tPos.Z)
	if toPlayer.Magnitude > 0.5 then
		preferredDir = toPlayer.Unit
	else
		local baseList = getBasePositions()
		if #baseList > 0 then
			local toBase = Vector3.new(baseList[1].X - tPos.X, 0, baseList[1].Z - tPos.Z)
			if toBase.Magnitude > 0.5 then
				preferredDir = toBase.Unit
			end
		end
	end
	if not preferredDir then
		preferredDir = Vector3.new(0, 0, -1)
	end

	local wallParams = buildWallOnlyParams()
	local wallOverlap = buildWallOnlyOverlapParams()
	for _, deg in ipairs({ 0, 45, -45, 90, -90, 135, -135, 180 }) do
		local dir = rotateDirY(preferredDir, deg)
		local candidate = tPos + Vector3.new(0, elev, 0) + dir * horiz
		if #workspace:GetPartBoundsInRadius(candidate, 1.5, wallOverlap) == 0 then
			local rayToTarget = workspace:Raycast(candidate, tPos - candidate, wallParams)
			if not rayToTarget then
				return candidate
			end
		end
	end

	return tPos + Vector3.new(0, math.max(elev, 10), 0)
end

-- ==========================================
-- สร้าง ScreenGui (Compact + ปุ่มลอยไม่บังจอ)
-- ==========================================
local screenGui = Instance.new("ScreenGui")
screenGui.Name = "FlyCombatGui"
screenGui.ResetOnSpawn = false
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Parent = guiParent

local floatBtn = Instance.new("TextButton")
floatBtn.Name = "FloatToggle"
floatBtn.Size = UDim2.new(0, 42, 0, 42)
floatBtn.Position = UDim2.new(0, 12, 0.42, 0)
floatBtn.BackgroundColor3 = Color3.fromRGB(24, 28, 40)
floatBtn.Text = "🕊️"
floatBtn.TextSize = 20
floatBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
floatBtn.BorderSizePixel = 0
floatBtn.Active = true
floatBtn.Parent = screenGui

local floatCorner = Instance.new("UICorner")
floatCorner.CornerRadius = UDim.new(1, 0)
floatCorner.Parent = floatBtn

local floatStroke = Instance.new("UIStroke")
floatStroke.Color = Color3.fromRGB(175, 55, 55)
floatStroke.Thickness = 2
floatStroke.Parent = floatBtn

-- หน้าต่างหลักขนาดกะทัดรัด (272 x 528)
local mainFrame = Instance.new("Frame")
mainFrame.Name = "MainFrame"
mainFrame.Size = UDim2.new(0, 272, 0, 528)
mainFrame.Position = UDim2.new(0, 62, 0.12, 0)
mainFrame.BackgroundColor3 = Color3.fromRGB(20, 22, 30)
mainFrame.BorderSizePixel = 0
mainFrame.Active = true
mainFrame.ClipsDescendants = true
mainFrame.Parent = screenGui

local mainCorner = Instance.new("UICorner")
mainCorner.CornerRadius = UDim.new(0, 8)
mainCorner.Parent = mainFrame

local mainStroke = Instance.new("UIStroke")
mainStroke.Color = Color3.fromRGB(55, 65, 85)
mainStroke.Thickness = 1.5
mainStroke.Parent = mainFrame

local topBar = Instance.new("Frame")
topBar.Size = UDim2.new(1, 0, 0, 30)
topBar.BackgroundColor3 = Color3.fromRGB(15, 17, 24)
topBar.BorderSizePixel = 0
topBar.Parent = mainFrame

local titleLabel = Instance.new("TextLabel")
titleLabel.Text = "🕊️ Fly & Auto Shoot (บินยิง)"
titleLabel.Size = UDim2.new(1, -34, 1, 0)
titleLabel.Position = UDim2.new(0, 10, 0, 0)
titleLabel.BackgroundTransparency = 1
titleLabel.TextColor3 = Color3.fromRGB(240, 245, 255)
titleLabel.TextSize = 12
titleLabel.Font = Enum.Font.GothamBold
titleLabel.TextXAlignment = Enum.TextXAlignment.Left
titleLabel.Parent = topBar

local closeBtn = Instance.new("TextButton")
closeBtn.Text = "X"
closeBtn.Size = UDim2.new(0, 22, 0, 22)
closeBtn.Position = UDim2.new(1, -26, 0, 4)
closeBtn.BackgroundColor3 = Color3.fromRGB(40, 44, 56)
closeBtn.TextColor3 = Color3.fromRGB(220, 220, 220)
closeBtn.Font = Enum.Font.GothamBold
closeBtn.TextSize = 11
closeBtn.BorderSizePixel = 0
closeBtn.Parent = topBar

local closeCorner = Instance.new("UICorner")
closeCorner.CornerRadius = UDim.new(0, 4)
closeCorner.Parent = closeBtn

local function makeBtn(text, x, y, w, h, bg, textSize)
	local b = Instance.new("TextButton")
	b.Text = text
	b.Position = UDim2.new(0, x, 0, y)
	b.Size = UDim2.new(0, w, 0, h)
	b.BackgroundColor3 = bg
	b.TextColor3 = Color3.fromRGB(255, 255, 255)
	b.Font = Enum.Font.GothamBold
	b.TextSize = textSize or 11
	b.BorderSizePixel = 0
	b.Parent = mainFrame
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 5)
	c.Parent = b
	return b
end

local function makeLabel(text, x, y, w, h, bg, color, textSize)
	local l = Instance.new("TextLabel")
	l.Text = text
	l.Position = UDim2.new(0, x, 0, y)
	l.Size = UDim2.new(0, w, 0, h)
	l.BackgroundColor3 = bg
	l.TextColor3 = color
	l.Font = Enum.Font.GothamBold
	l.TextSize = textSize or 11
	l.BorderSizePixel = 0
	l.TextTruncate = Enum.TextTruncate.AtEnd
	l.Parent = mainFrame
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 5)
	c.Parent = l
	return l
end

-- แถว 1: บิน + ยิงอัตโนมัติ (123 + 6 + 123 = 252; +20 margin = 272)
local flyToggleBtn = makeBtn("✈️ บิน: ปิด [F]", 10, 35, 123, 27, Color3.fromRGB(175, 55, 55), 11)
local shootToggleBtn = makeBtn("🔫 ยิงออโต้: ปิด [G]", 139, 35, 123, 27, Color3.fromRGB(175, 55, 55), 11)

-- แถว 2: ล็อกมอน + ยิงทะลุกำแพง
local aimToggleBtn = makeBtn("🎯 ล็อกมอน: ปิด", 10, 66, 123, 25, Color3.fromRGB(48, 52, 65), 11)
local wallbangBtn = makeBtn("🧱 ยิงทะลุกำแพง: ปิด", 139, 66, 123, 25, Color3.fromRGB(48, 52, 65), 10)

-- แถว 3: บินทะลุกำแพง (Noclip) + ข้ามเวฟออโต้
local noclipBtn = makeBtn("👻 บินทะลุกำแพง: ปิด", 10, 95, 123, 25, Color3.fromRGB(48, 52, 65), 10)
local autoSkipBtn = makeBtn("⏭️ ข้ามเวฟ: ปิด", 139, 95, 123, 25, Color3.fromRGB(48, 52, 65), 10)

-- แถว 4: ยิงรัว (Rapid Fire) + ปรับความรัว (-2 / 6x / +2)
local rapidToggleBtn = makeBtn("🔥 ยิงรัว (Rapid): ปิด", 10, 124, 138, 25, Color3.fromRGB(48, 52, 65), 10)
local minusRapidBtn = makeBtn("-2", 152, 124, 34, 25, Color3.fromRGB(35, 40, 54), 11)
local rapidMultLabel = makeLabel("6x", 189, 124, 36, 25, Color3.fromRGB(28, 32, 44), Color3.fromRGB(255, 165, 95), 11)
local plusRapidBtn = makeBtn("+2", 228, 124, 34, 25, Color3.fromRGB(35, 40, 54), 11)

-- แถว 5: บินตามมอน + ปรับระยะห่าง (-5 / 25m / +5)
local followToggleBtn = makeBtn("🚁 บินตามมอน: ปิด", 10, 153, 138, 25, Color3.fromRGB(48, 52, 65), 10)
local minusFollowBtn = makeBtn("-5", 152, 153, 34, 25, Color3.fromRGB(35, 40, 54), 11)
local followDistLabel = makeLabel("25m", 189, 153, 36, 25, Color3.fromRGB(28, 32, 44), Color3.fromRGB(110, 235, 220), 10)
local plusFollowBtn = makeBtn("+5", 228, 153, 34, 25, Color3.fromRGB(35, 40, 54), 11)

-- แถว 6: ปรับความสูงเหนือมอนเวลาบินตาม (-5 / 15m / +5)
local followHeightTag = makeLabel("☁️ สูงเหนือมอน:", 10, 182, 138, 23, Color3.fromRGB(28, 32, 44), Color3.fromRGB(165, 220, 255), 10)
local minusFollowHeightBtn = makeBtn("-5", 152, 182, 34, 23, Color3.fromRGB(35, 40, 54), 11)
local followHeightLabel = makeLabel("15m", 189, 182, 36, 23, Color3.fromRGB(28, 32, 44), Color3.fromRGB(165, 220, 255), 10)
local plusFollowHeightBtn = makeBtn("+5", 228, 182, 34, 23, Color3.fromRGB(35, 40, 54), 11)

-- แถว 7: ชิ่งทุกตัวในแมพ + Auto Replay
local chainAllBtn = makeBtn("⚡ ชิ่งทุกตัว: ปิด", 10, 209, 123, 25, Color3.fromRGB(48, 52, 65), 10)
local autoReplayBtn = makeBtn("🔁 เล่นซ้ำออโต้: ปิด", 139, 209, 123, 25, Color3.fromRGB(48, 52, 65), 10)

-- แถว 8: Save Config + Reset
local saveConfigBtn = makeBtn("💾 บันทึก Config (Auto)", 10, 238, 166, 23, Color3.fromRGB(42, 74, 115), 10)
local resetConfigBtn = makeBtn("♻️ รีเซ็ต", 182, 238, 80, 23, Color3.fromRGB(70, 48, 52), 10)

-- แถว 9: แสดงเป้าหมายที่ล็อกอยู่
local targetDisplay = makeLabel("🎯 เป้าหมาย: ยังไม่เปิดล็อก", 10, 266, 252, 21, Color3.fromRGB(28, 32, 44), Color3.fromRGB(255, 200, 110), 10)

-- แถว 10: เลือกเป้าหมาย 4 แบบ (กว้าง 60px เว้น 4px -> 10 + 60*4 + 4*3 + 10 = 272)
local prioBaseBtn = makeBtn("🏰 ใกล้ฐาน", 10, 291, 60, 24, Color3.fromRGB(50, 120, 225), 10)
local prioBossBtn = makeBtn("👑 บอส", 74, 291, 60, 24, Color3.fromRGB(32, 36, 48), 10)
local prioNormBtn = makeBtn("🧟 มอน", 138, 291, 60, 24, Color3.fromRGB(32, 36, 48), 10)
local prioNearBtn = makeBtn("📍 ใกล้ตัว", 202, 291, 60, 24, Color3.fromRGB(32, 36, 48), 10)

-- แถว 11: ขยาย Hitbox มอนสเตอร์ + ปรับขนาด (-4 / ขนาด / +4)
local hitboxToggleBtn = makeBtn("📦 Hitbox มอน: ปิด", 10, 319, 138, 25, Color3.fromRGB(48, 52, 65), 10)
local minusHitboxBtn = makeBtn("-4", 152, 319, 34, 25, Color3.fromRGB(35, 40, 54), 11)
local hitboxSizeLabel = makeLabel("14", 189, 319, 36, 25, Color3.fromRGB(28, 32, 44), Color3.fromRGB(255, 130, 130), 11)
local plusHitboxBtn = makeBtn("+4", 228, 319, 34, 25, Color3.fromRGB(35, 40, 54), 11)

-- แถว 12: ความเร็วบิน
local speedDisplay = makeLabel("⚡ ความเร็วบิน: 60 | ระดับ 2 (กลาง)", 10, 349, 252, 21, Color3.fromRGB(28, 32, 44), Color3.fromRGB(255, 215, 70), 10)

-- แถว 13: 4 ปุ่มระดับความเร็ว
local presetBtns = {}
for i, preset in ipairs(speedPresets) do
	local b = makeBtn(preset.label .. " (" .. preset.speed .. ")", 10 + (i - 1) * 64, 374, 60, 24, Color3.fromRGB(32, 36, 48), 10)
	presetBtns[preset.speed] = b
end

-- แถว 14: ปรับความเร็ว -10 / +10
local minusSpeedBtn = makeBtn("- ลดความเร็ว (10)", 10, 402, 123, 23, Color3.fromRGB(35, 40, 54), 10)
local plusSpeedBtn = makeBtn("+ เพิ่มความเร็ว (10)", 139, 402, 123, 23, Color3.fromRGB(35, 40, 54), 10)

-- แถว 15: ระดับความสูง Y
local heightDisplay = makeLabel("📐 ความสูง (Y): 0 Studs", 10, 430, 252, 21, Color3.fromRGB(28, 32, 44), Color3.fromRGB(110, 215, 255), 10)

-- แถว 16: ปรับความสูง -10 / +10
local downHeightBtn = makeBtn("⬇️ ลดระดับ (-10)", 10, 455, 123, 24, Color3.fromRGB(40, 62, 95), 10)
local upHeightBtn = makeBtn("⬆️ เพิ่มระดับ (+10)", 139, 455, 123, 24, Color3.fromRGB(40, 95, 130), 10)

-- แถวคำแนะนำ
local tipLabel = Instance.new("TextLabel")
tipLabel.Text = "F=บิน | G=ยิงออโต้ | ข้ามเวฟ | Auto Replay | Save Config"
tipLabel.Size = UDim2.new(1, 0, 0, 15)
tipLabel.Position = UDim2.new(0, 0, 0, 484)
tipLabel.BackgroundTransparency = 1
tipLabel.TextColor3 = Color3.fromRGB(130, 138, 155)
tipLabel.TextSize = 9
tipLabel.Font = Enum.Font.Gotham
tipLabel.Parent = mainFrame

local waveInfoLabel = Instance.new("TextLabel")
waveInfoLabel.Text = "🌊 เวฟ: - | มอนเหลือ: -"
waveInfoLabel.Size = UDim2.new(1, -20, 0, 21)
waveInfoLabel.Position = UDim2.new(0, 10, 0, 502)
waveInfoLabel.BackgroundColor3 = Color3.fromRGB(24, 28, 38)
waveInfoLabel.TextColor3 = Color3.fromRGB(175, 215, 255)
waveInfoLabel.TextSize = 10
waveInfoLabel.Font = Enum.Font.GothamBold
waveInfoLabel.BorderSizePixel = 0
waveInfoLabel.Parent = mainFrame
local wiCorner = Instance.new("UICorner")
wiCorner.CornerRadius = UDim.new(0, 5)
wiCorner.Parent = waveInfoLabel

-- ==========================================
-- อัปเดต UI และระบบควบคุม
-- ==========================================
-- ==========================================
-- ระบบ Save / Load Config (JSON)
-- ==========================================
local function saveConfig(showFeedback)
	if suppressSave then return end
	if type(writefile) ~= "function" then return end

	local cfg = {
		isFlying = isFlying,
		isAutoShoot = isAutoShoot,
		isAimLock = isAimLock,
		isWallbang = isWallbang,
		isNoclip = isNoclip,
		autoSkipMode = autoSkipMode,
		isRapidFire = isRapidFire,
		rapidMult = rapidMult,
		isFlyFollow = isFlyFollow,
		followDist = followDist,
		followHeight = followHeight,
		isChainAll = isChainAll,
		isAutoReplay = isAutoReplay,
		targetPriority = targetPriority,
		isHitboxExpand = isHitboxExpand,
		hitboxSize = hitboxSize,
		flySpeed = flySpeed,
		mainPos = { mainFrame.Position.X.Scale, mainFrame.Position.X.Offset, mainFrame.Position.Y.Scale, mainFrame.Position.Y.Offset },
		floatPos = { floatBtn.Position.X.Scale, floatBtn.Position.X.Offset, floatBtn.Position.Y.Scale, floatBtn.Position.Y.Offset },
	}

	local ok, encoded = pcall(function()
		return HttpService:JSONEncode(cfg)
	end)
	if ok and type(encoded) == "string" then
		pcall(writefile, CONFIG_FILE, encoded)
		if showFeedback then
			saveConfigBtn.BackgroundColor3 = Color3.fromRGB(45, 165, 95)
			saveConfigBtn.Text = "✅ บันทึกแล้ว!"
			task.delay(1.2, function()
				if saveConfigBtn and saveConfigBtn.Parent then
					saveConfigBtn.BackgroundColor3 = Color3.fromRGB(42, 74, 115)
					saveConfigBtn.Text = "💾 บันทึก Config (Auto)"
				end
			end)
		end
	end
end

local function updateFloatStroke()
	if isFlying or isAutoShoot or isWallbang or isHitboxExpand or (autoSkipMode ~= "Off") or isFlyFollow or isChainAll or isRapidFire or isAutoReplay then
		floatStroke.Color = Color3.fromRGB(45, 175, 85)
	else
		floatStroke.Color = Color3.fromRGB(175, 55, 55)
	end
end

local function updateSpeedUi()
	speedDisplay.Text = string.format("⚡ ความเร็วบิน: %d | %s", flySpeed, getSpeedLevelText(flySpeed))
	for presetVal, btn in pairs(presetBtns) do
		if presetVal == flySpeed then
			btn.BackgroundColor3 = Color3.fromRGB(50, 120, 225)
			btn.TextColor3 = Color3.fromRGB(255, 255, 255)
		else
			btn.BackgroundColor3 = Color3.fromRGB(32, 36, 48)
			btn.TextColor3 = Color3.fromRGB(180, 185, 200)
		end
	end
end

local function setFlySpeed(val)
	flySpeed = math.clamp(math.floor(val), MIN_SPEED, MAX_SPEED)
	updateSpeedUi()
	saveConfig()
end

local function updatePriorityUi()
	local map = {
		BaseNearest = prioBaseBtn,
		BossFirst = prioBossBtn,
		NormalFirst = prioNormBtn,
		Nearest = prioNearBtn,
	}
	for mode, btn in pairs(map) do
		if mode == targetPriority then
			btn.BackgroundColor3 = Color3.fromRGB(50, 120, 225)
			btn.TextColor3 = Color3.fromRGB(255, 255, 255)
		else
			btn.BackgroundColor3 = Color3.fromRGB(32, 36, 48)
			btn.TextColor3 = Color3.fromRGB(175, 180, 195)
		end
	end
end

local function destroyBodyMovers()
	if bodyVelocity then bodyVelocity:Destroy(); bodyVelocity = nil end
	if bodyGyro then bodyGyro:Destroy(); bodyGyro = nil end
end

local function attachBodyMovers(hrp, hum)
	destroyBodyMovers()
	if not hrp or not hum then return end

	bodyGyro = Instance.new("BodyGyro")
	bodyGyro.Name = "FlyGyro"
	bodyGyro.P = 9e4
	bodyGyro.MaxTorque = Vector3.new(9e9, 9e9, 9e9)
	bodyGyro.CFrame = hrp.CFrame
	bodyGyro.Parent = hrp

	bodyVelocity = Instance.new("BodyVelocity")
	bodyVelocity.Name = "FlyVelocity"
	bodyVelocity.MaxForce = Vector3.new(9e9, 9e9, 9e9)
	bodyVelocity.Velocity = Vector3.zero
	bodyVelocity.Parent = hrp

	hum.PlatformStand = true
end

local function restoreNoclip()
	local char = player.Character
	if char then
		for _, part in ipairs(char:GetDescendants()) do
			if part:IsA("BasePart") and originalCollide[part] ~= nil then
				part.CanCollide = originalCollide[part]
			end
		end
	end
	table.clear(originalCollide)
end

local function setFlyState(enabled)
	isFlying = enabled
	local _, hum, hrp = getCharParts()

	if isFlying then
		flyToggleBtn.BackgroundColor3 = Color3.fromRGB(45, 165, 80)
		flyToggleBtn.Text = "✈️ บิน: เปิด [F]"
		if hrp and hum then
			attachBodyMovers(hrp, hum)
		end
	else
		flyToggleBtn.BackgroundColor3 = Color3.fromRGB(175, 55, 55)
		flyToggleBtn.Text = "✈️ บิน: ปิด [F]"
		destroyBodyMovers()
		if hum then
			hum.PlatformStand = false
			pcall(function() hum:ChangeState(Enum.HumanoidStateType.GettingUp) end)
		end
		if hrp then
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero
		end
	end
	updateFloatStroke()
	saveConfig()
end

local function stopAutoBlaster()
	if weActivatedBlaster then
		weActivatedBlaster = false
		local ab = getActiveBlaster()
		if ab and type(ab.deactivate) == "function" then
			pcall(function() ab:deactivate() end)
		end
	end
end

local function setAutoShootState(enabled)
	isAutoShoot = enabled
	if isAutoShoot then
		shootToggleBtn.BackgroundColor3 = Color3.fromRGB(45, 165, 80)
		shootToggleBtn.Text = "🔫 ยิงออโต้: เปิด [G]"
	else
		shootToggleBtn.BackgroundColor3 = Color3.fromRGB(175, 55, 55)
		shootToggleBtn.Text = "🔫 ยิงออโต้: ปิด [G]"
		stopAutoBlaster()
	end
	updateFloatStroke()
	saveConfig()
end

local function setAimLockState(enabled)
	isAimLock = enabled
	if isAimLock then
		aimToggleBtn.BackgroundColor3 = Color3.fromRGB(45, 115, 210)
		aimToggleBtn.Text = "🎯 ล็อกมอน: เปิด"
	else
		aimToggleBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		aimToggleBtn.Text = "🎯 ล็อกมอน: ปิด"
		currentTargetModel = nil
		currentAimPart = nil
		targetDisplay.Text = "🎯 เป้าหมาย: ยังไม่เปิดล็อก"
	end
	saveConfig()
end

local function setWallbangState(enabled)
	isWallbang = enabled
	syncBlasterHooks()
	if isWallbang then
		wallbangBtn.BackgroundColor3 = Color3.fromRGB(165, 75, 195)
		wallbangBtn.Text = "🧱 ยิงทะลุกำแพง: เปิด"
	else
		wallbangBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		wallbangBtn.Text = "🧱 ยิงทะลุกำแพง: ปิด"
	end
	updateFloatStroke()
	saveConfig()
end

local function setAutoSkipMode(mode)
	autoSkipMode = mode
	if autoSkipMode == "Clear" then
		autoSkipBtn.BackgroundColor3 = Color3.fromRGB(45, 155, 110)
		autoSkipBtn.Text = "⏭️ ข้าม: หมดมอน"
	elseif autoSkipMode == "Stack7" then
		autoSkipBtn.BackgroundColor3 = Color3.fromRGB(195, 125, 30)
		autoSkipBtn.Text = "⏭️ ข้าม: ซ้อน7เวฟ"
	else
		autoSkipBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		autoSkipBtn.Text = "⏭️ ข้ามเวฟ: ปิด"
	end
	updateFloatStroke()
	saveConfig()
end

local function cycleAutoSkipMode()
	if autoSkipMode == "Off" then
		setAutoSkipMode("Clear")
	elseif autoSkipMode == "Clear" then
		setAutoSkipMode("Stack7")
	else
		setAutoSkipMode("Off")
	end
end

local function setFlyFollowState(enabled)
	isFlyFollow = enabled
	if isFlyFollow then
		followToggleBtn.BackgroundColor3 = Color3.fromRGB(25, 145, 165)
		followToggleBtn.Text = "🚁 บินตามมอน: เปิด"
		if not isFlying then setFlyState(true) end
		if not isAimLock then setAimLockState(true) end
	else
		followToggleBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		followToggleBtn.Text = "🚁 บินตามมอน: ปิด"
	end
	updateFloatStroke()
	saveConfig()
end

local function setFollowDist(val)
	followDist = math.clamp(math.floor(val), MIN_FOLLOW_DIST, MAX_FOLLOW_DIST)
	followDistLabel.Text = tostring(followDist) .. "m"
	saveConfig()
end

local function setFollowHeight(val)
	followHeight = math.clamp(math.floor(val), MIN_FOLLOW_HEIGHT, MAX_FOLLOW_HEIGHT)
	followHeightLabel.Text = tostring(followHeight) .. "m"
	saveConfig()
end

local function setRapidFireState(enabled)
	isRapidFire = enabled
	if isRapidFire then
		rapidToggleBtn.BackgroundColor3 = Color3.fromRGB(215, 105, 30)
		rapidToggleBtn.Text = "🔥 ยิงรัว (Rapid): เปิด"
	else
		rapidToggleBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		rapidToggleBtn.Text = "🔥 ยิงรัว (Rapid): ปิด"
	end
	updateFloatStroke()
	saveConfig()
end

local function setRapidMult(val)
	rapidMult = math.clamp(math.floor(val), MIN_RAPID, MAX_RAPID)
	rapidMultLabel.Text = tostring(rapidMult) .. "x"
	saveConfig()
end

local function setChainAllState(enabled)
	isChainAll = enabled
	syncBlasterHooks()
	if isChainAll then
		chainAllBtn.BackgroundColor3 = Color3.fromRGB(30, 145, 195)
		chainAllBtn.Text = "⚡ ชิ่งทุกตัว: เปิด"
	else
		chainAllBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		chainAllBtn.Text = "⚡ ชิ่งทุกตัว: ปิด"
	end
	updateFloatStroke()
	saveConfig()
end

local function setAutoReplayState(enabled)
	isAutoReplay = enabled
	if isAutoReplay then
		autoReplayBtn.BackgroundColor3 = Color3.fromRGB(50, 155, 95)
		autoReplayBtn.Text = "🔁 เล่นซ้ำออโต้: เปิด"
	else
		autoReplayBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		autoReplayBtn.Text = "🔁 เล่นซ้ำออโต้: ปิด"
	end
	updateFloatStroke()
	saveConfig()
end

local function setHitboxState(enabled)
	isHitboxExpand = enabled
	syncBlasterHooks()
	if isHitboxExpand then
		hitboxToggleBtn.BackgroundColor3 = Color3.fromRGB(205, 65, 65)
		hitboxToggleBtn.Text = "📦 Hitbox มอน: เปิด"
		syncMonsterHitboxes()
	else
		hitboxToggleBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		hitboxToggleBtn.Text = "📦 Hitbox มอน: ปิด"
		clearAllHitboxes()
	end
	updateFloatStroke()
	saveConfig()
end

local function setHitboxSize(val)
	hitboxSize = math.clamp(math.floor(val), MIN_HITBOX, MAX_HITBOX)
	hitboxSizeLabel.Text = tostring(hitboxSize)
	if isHitboxExpand then
		syncMonsterHitboxes()
	end
	saveConfig()
end

local function adjustAltitude(deltaY)
	local _, _, hrp = getCharParts()
	if not hrp then return end
	if not isFlying then setFlyState(true) end
	hrp.CFrame = hrp.CFrame + Vector3.new(0, deltaY, 0)
	if bodyVelocity then bodyVelocity.Velocity = Vector3.zero end
end

local function updateNoclipUi()
	if isNoclip then
		noclipBtn.BackgroundColor3 = Color3.fromRGB(185, 100, 35)
		noclipBtn.Text = "👻 บินทะลุกำแพง: เปิด"
	else
		noclipBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		noclipBtn.Text = "👻 บินทะลุกำแพง: ปิด"
		restoreNoclip()
	end
	saveConfig()
end

local function applyConfigTable(cfg)
	if type(cfg) ~= "table" then return end
	suppressSave = true
	pcall(function()
		if type(cfg.flySpeed) == "number" then setFlySpeed(cfg.flySpeed) end
		if type(cfg.followDist) == "number" then setFollowDist(cfg.followDist) end
		if type(cfg.followHeight) == "number" then setFollowHeight(cfg.followHeight) end
		if type(cfg.rapidMult) == "number" then setRapidMult(cfg.rapidMult) end
		if type(cfg.hitboxSize) == "number" then setHitboxSize(cfg.hitboxSize) end
		if type(cfg.targetPriority) == "string" then
			targetPriority = cfg.targetPriority
			updatePriorityUi()
		end
		if type(cfg.autoSkipMode) == "string" then setAutoSkipMode(cfg.autoSkipMode) end
		if type(cfg.isNoclip) == "boolean" then isNoclip = cfg.isNoclip; updateNoclipUi() end
		if type(cfg.isWallbang) == "boolean" then setWallbangState(cfg.isWallbang) end
		if type(cfg.isHitboxExpand) == "boolean" then setHitboxState(cfg.isHitboxExpand) end
		if type(cfg.isChainAll) == "boolean" then setChainAllState(cfg.isChainAll) end
		if type(cfg.isRapidFire) == "boolean" then setRapidFireState(cfg.isRapidFire) end
		if type(cfg.isAutoReplay) == "boolean" then setAutoReplayState(cfg.isAutoReplay) end
		if type(cfg.isAimLock) == "boolean" then setAimLockState(cfg.isAimLock) end
		if type(cfg.isFlyFollow) == "boolean" then setFlyFollowState(cfg.isFlyFollow) end
		if type(cfg.isFlying) == "boolean" then setFlyState(cfg.isFlying) end
		if type(cfg.isAutoShoot) == "boolean" then setAutoShootState(cfg.isAutoShoot) end
		if type(cfg.mainPos) == "table" and #cfg.mainPos == 4 then
			mainFrame.Position = UDim2.new(cfg.mainPos[1], cfg.mainPos[2], cfg.mainPos[3], cfg.mainPos[4])
		end
		if type(cfg.floatPos) == "table" and #cfg.floatPos == 4 then
			floatBtn.Position = UDim2.new(cfg.floatPos[1], cfg.floatPos[2], cfg.floatPos[3], cfg.floatPos[4])
		end
	end)
	suppressSave = false
end

local function loadConfig()
	if type(isfile) ~= "function" or type(readfile) ~= "function" then return false end
	local okExists, exists = pcall(isfile, CONFIG_FILE)
	if not okExists or not exists then return false end
	local okRead, raw = pcall(readfile, CONFIG_FILE)
	if not okRead or type(raw) ~= "string" then return false end
	local okDec, decoded = pcall(function() return HttpService:JSONDecode(raw) end)
	if okDec and type(decoded) == "table" then
		applyConfigTable(decoded)
		return true
	end
	return false
end

local function resetConfig()
	applyConfigTable({
		isFlying = false,
		isAutoShoot = false,
		isAimLock = false,
		isWallbang = false,
		isNoclip = false,
		autoSkipMode = "Off",
		isRapidFire = false,
		rapidMult = 6,
		isFlyFollow = false,
		followDist = 25,
		followHeight = 15,
		isChainAll = false,
		isAutoReplay = false,
		targetPriority = "BaseNearest",
		isHitboxExpand = false,
		hitboxSize = 14,
		flySpeed = 60,
	})
	saveConfig(true)
end

-- เชื่อมต่อปุ่ม UI
flyToggleBtn.MouseButton1Click:Connect(function() setFlyState(not isFlying) end)
shootToggleBtn.MouseButton1Click:Connect(function() setAutoShootState(not isAutoShoot) end)
aimToggleBtn.MouseButton1Click:Connect(function() setAimLockState(not isAimLock) end)
wallbangBtn.MouseButton1Click:Connect(function() setWallbangState(not isWallbang) end)
noclipBtn.MouseButton1Click:Connect(function() isNoclip = not isNoclip; updateNoclipUi() end)
autoSkipBtn.MouseButton1Click:Connect(cycleAutoSkipMode)

rapidToggleBtn.MouseButton1Click:Connect(function() setRapidFireState(not isRapidFire) end)
minusRapidBtn.MouseButton1Click:Connect(function() setRapidMult(rapidMult - RAPID_STEP) end)
plusRapidBtn.MouseButton1Click:Connect(function() setRapidMult(rapidMult + RAPID_STEP) end)
followToggleBtn.MouseButton1Click:Connect(function() setFlyFollowState(not isFlyFollow) end)
minusFollowBtn.MouseButton1Click:Connect(function() setFollowDist(followDist - FOLLOW_DIST_STEP) end)
plusFollowBtn.MouseButton1Click:Connect(function() setFollowDist(followDist + FOLLOW_DIST_STEP) end)
minusFollowHeightBtn.MouseButton1Click:Connect(function() setFollowHeight(followHeight - FOLLOW_HEIGHT_STEP) end)
plusFollowHeightBtn.MouseButton1Click:Connect(function() setFollowHeight(followHeight + FOLLOW_HEIGHT_STEP) end)
chainAllBtn.MouseButton1Click:Connect(function() setChainAllState(not isChainAll) end)
autoReplayBtn.MouseButton1Click:Connect(function() setAutoReplayState(not isAutoReplay) end)
saveConfigBtn.MouseButton1Click:Connect(function() saveConfig(true) end)
resetConfigBtn.MouseButton1Click:Connect(resetConfig)

hitboxToggleBtn.MouseButton1Click:Connect(function() setHitboxState(not isHitboxExpand) end)
minusHitboxBtn.MouseButton1Click:Connect(function() setHitboxSize(hitboxSize - HITBOX_STEP) end)
plusHitboxBtn.MouseButton1Click:Connect(function() setHitboxSize(hitboxSize + HITBOX_STEP) end)

prioBaseBtn.MouseButton1Click:Connect(function() targetPriority = "BaseNearest"; updatePriorityUi(); saveConfig() end)
prioBossBtn.MouseButton1Click:Connect(function() targetPriority = "BossFirst"; updatePriorityUi(); saveConfig() end)
prioNormBtn.MouseButton1Click:Connect(function() targetPriority = "NormalFirst"; updatePriorityUi(); saveConfig() end)
prioNearBtn.MouseButton1Click:Connect(function() targetPriority = "Nearest"; updatePriorityUi(); saveConfig() end)

for presetVal, btn in pairs(presetBtns) do
	btn.MouseButton1Click:Connect(function() setFlySpeed(presetVal) end)
end
minusSpeedBtn.MouseButton1Click:Connect(function() setFlySpeed(flySpeed - SPEED_STEP) end)
plusSpeedBtn.MouseButton1Click:Connect(function() setFlySpeed(flySpeed + SPEED_STEP) end)
downHeightBtn.MouseButton1Click:Connect(function() adjustAltitude(-HEIGHT_STEP) end)
upHeightBtn.MouseButton1Click:Connect(function() adjustAltitude(HEIGHT_STEP) end)

-- ระบบลากหน้าต่างและปุ่มลอย
local function enableDrag(handle, target, onClickOnly)
	local dragging = false
	local moved = false
	local dragStart, startPos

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
			local delta = input.Position - dragStart
			if delta.Magnitude > 5 then moved = true end
			target.Position = UDim2.new(
				startPos.X.Scale, startPos.X.Offset + delta.X,
				startPos.Y.Scale, startPos.Y.Offset + delta.Y
			)
		end
	end))
end

local function toggleMenu()
	mainFrame.Visible = not mainFrame.Visible
end

closeBtn.MouseButton1Click:Connect(toggleMenu)
enableDrag(topBar, mainFrame)
enableDrag(floatBtn, floatBtn, toggleMenu)

-- คีย์ลัด F (บิน) และ G (ยิงอัตโนมัติ)
table.insert(connections, UserInputService.InputBegan:Connect(function(input, gp)
	if gp or UserInputService:GetFocusedTextBox() then return end
	if input.KeyCode == Enum.KeyCode.F then
		setFlyState(not isFlying)
	elseif input.KeyCode == Enum.KeyCode.G then
		setAutoShootState(not isAutoShoot)
	end
end))

-- รองรับการเกิดใหม่
table.insert(connections, player.CharacterAdded:Connect(function(newChar)
	table.clear(originalCollide)
	local hum = newChar:WaitForChild("Humanoid", 5)
	local hrp = newChar:WaitForChild("HumanoidRootPart", 5)
	if isFlying and hum and hrp then
		task.wait(0.15)
		if isFlying then attachBodyMovers(hrp, hum) end
	end
end))

-- ฟัง Event จบรอบเพื่อกด Replay อัตโนมัติทันทีที่หน้าสรุปเปิด
pcall(function()
	local gr = ReplicatedStorage:FindFirstChild("GameRemotes")
	local runde = gr and gr:FindFirstChild("Runde")
	local ende = runde and runde:FindFirstChild("Ende")
	if ende and ende:IsA("RemoteEvent") then
		table.insert(connections, ende.OnClientEvent:Connect(function(ev)
			if ev == "Start" and isAutoReplay then
				task.delay(0.85, function()
					if isAutoReplay then
						fireReplayVote(os.clock())
					end
				end)
			end
		end))
	end
end)

-- ==========================================
-- Loop 1: เป้าหมาย + Hitbox + Auto Skip + Auto Replay + ยิงอัตโนมัติ (Heartbeat)
-- ==========================================
local lastUiUpdate = 0
local lastHitboxSync = 0
local lastSkipCheck = 0
local lastReplayCheck = 0

table.insert(connections, RunService.Heartbeat:Connect(function()
	local _, hum, hrp = getCharParts()
	local cam = workspace.CurrentCamera
	local now = os.clock()

	if isHitboxExpand and (now - lastHitboxSync >= 0.25) then
		lastHitboxSync = now
		syncMonsterHitboxes()
	end

	if autoSkipMode ~= "Off" and (now - lastSkipCheck >= 0.2) then
		lastSkipCheck = now
		tryAutoSkipWave(now)
	end

	if isAutoReplay and (now - lastReplayCheck >= 1.0) then
		lastReplayCheck = now
		tryAutoReplay(now)
	end

	local shouldUpdateUi = (now - lastUiUpdate >= 0.1)
	if shouldUpdateUi then
		lastUiUpdate = now
		if hrp then
			heightDisplay.Text = string.format("📐 ความสูง (Y): %d Studs", math.floor(hrp.Position.Y + 0.5))
		else
			heightDisplay.Text = "📐 ความสูง (Y): - Studs"
		end
		local wNum = workspace:GetAttribute("RundeWelle") or "-"
		local wState = workspace:GetAttribute("RundeZustand") or "Lobby"
		local alive = countAliveMonsters()
		local gongReady = (workspace:GetAttribute("RundeGongStumm") == false) and " | กดฆ้องได้" or ""
		waveInfoLabel.Text = string.format("🌊 เวฟ %s (%s) | มอนในฉาก: %d%s", tostring(wNum), tostring(wState), alive, gongReady)
	end

	local canWallbangTarget = false
	hasAnyShootable = false
	if isAimLock or isFlyFollow or (isAutoShoot and isChainAll) then
		local originPos = (cam and cam.CFrame.Position) or (hrp and hrp.Position)
		if originPos then
			local picked = pickBestTarget(originPos)
			if picked then
				currentTargetModel = picked.model
				currentAimPart = picked.aimPart
				currentTargetHasLoS = picked.hasLoS
				canWallbangTarget = picked.canWallbangHit
				hasAnyShootable = picked.hasLoS or picked.canWallbangHit

				if not hasAnyShootable and isChainAll then
					for _, c in ipairs(collectCandidates(originPos)) do
						if c.hasLoS or c.canWallbangHit then
							hasAnyShootable = true
							break
						end
					end
				end

				if shouldUpdateUi then
					local tag = picked.isBoss and "👑" or "🧟"
					local statusTag = ""
					if not picked.hasLoS then
						statusTag = picked.canWallbangHit and " [ทะลุ]" or " [บัง]"
					end
					local baseTxt = picked.baseDist < 1e6 and string.format(" | ฐาน:%dm", math.floor(picked.baseDist)) or ""
					targetDisplay.Text = string.format("🎯 %s %s (%dm%s)%s", tag, picked.model.Name, math.floor(picked.dist), baseTxt, statusTag)
				end
			else
				currentTargetModel = nil
				currentAimPart = nil
				currentTargetHasLoS = false
				if shouldUpdateUi then
					targetDisplay.Text = "🎯 เป้าหมาย: ไม่พบมอนสเตอร์"
				end
			end
		end
	end

	-- ระบบยิงอัตโนมัติ
	if isAutoShoot then
		local ab = getActiveBlaster()
		local canFireNow = hum and hum.Health > 0 and ab and ab.equipped

		local targetReady = true
		if isAimLock then
			if isChainAll then
				targetReady = hasAnyShootable
			elseif isWallbang then
				targetReady = (currentAimPart ~= nil and (currentTargetHasLoS or canWallbangTarget))
			else
				targetReady = (currentAimPart ~= nil and currentTargetHasLoS)
			end
		end

		if canFireNow and targetReady then
			if ab.ammo == 0 and not ab.reloading and type(ab.reload) == "function" then
				pcall(function() ab:reload() end)
			elseif not ab.activated and type(ab.activate) == "function" then
				weActivatedBlaster = true
				pcall(function() ab:activate() end)
			end
		else
			stopAutoBlaster()
		end
	end

	-- โหมดยิงรัว (Rapid Fire): ทำงานเมื่อเปิด AutoShoot ที่พร้อมยิง หรือเมื่อกดคลิกยิงเองค้างไว้
	if isRapidFire and (now - lastRapidAt >= 0.10) and realShootRemote then
		local ab = getActiveBlaster()
		if hum and hum.Health > 0 and ab and ab.equipped and ab.blaster and (ab.activated or isAutoShoot) then
			local wantFire = ab.activated
			if isAutoShoot and isAimLock then
				if isChainAll then
					wantFire = hasAnyShootable
				elseif isWallbang then
					wantFire = (currentAimPart ~= nil and (currentTargetHasLoS or canWallbangTarget))
				else
					wantFire = (currentAimPart ~= nil and currentTargetHasLoS)
				end
			elseif isAutoShoot then
				wantFire = true
			end

			if wantFire then
				local serverAmmo = tonumber(ab.blaster:GetAttribute("_ammo"))
				if serverAmmo == nil then serverAmmo = ab.ammo or 0 end

				if serverAmmo <= 0 then
					if not ab.reloading and type(ab.reload) == "function" then
						pcall(function() ab:reload() end)
					end
				elseif not ab.reloading and cam then
					local targetHum, fireCf = nil, cam.CFrame
					if isAimLock and currentTargetModel and currentAimPart then
						local originPos = cam.CFrame.Position
						local fireOrigin = originPos
						local canHit = currentTargetHasLoS
						if not canHit and isWallbang then
							fireOrigin = findWallbangOrigin(originPos, currentAimPart.Position)
							canHit = (fireOrigin ~= originPos)
						end
						if canHit then
							targetHum = currentTargetModel:FindFirstChildOfClass("Humanoid")
							fireCf = CFrame.lookAt(fireOrigin, currentAimPart.Position)
						end
					else
						local caster = (isWallbang or isHitboxExpand) and customCastRays or realCastRays
						if caster then
							local r = caster(player, cam.CFrame.Position, { cam.CFrame.LookVector * 1000 }, 0.4)
							local first = r and r[1]
							if first and first.taggedHumanoid then
								targetHum = first.taggedHumanoid
								local originPos = cam.CFrame.Position
								local tPart = targetHum.Parent and getAimPart(targetHum.Parent)
								if tPart and (isWallbang or isHitboxExpand) then
									local fireOrigin = isWallbang and findWallbangOrigin(originPos, tPart.Position) or originPos
									if (tPart.Position - fireOrigin).Magnitude > 0.2 then
										fireCf = CFrame.lookAt(fireOrigin, tPart.Position)
									end
								end
							end
						end
					end

					if targetHum then
						lastRapidAt = now
						local burstCount = math.min(rapidMult, serverAmmo)
						local baseT = workspace:GetServerTimeNow() - 0.005
						local aimingNow = (ab.aiming == true)
						for i = 1, burstCount do
							realShootRemote:FireServer(baseT - (i - 1) * 0.002, ab.blaster, fireCf, { ["1"] = targetHum }, aimingNow)
						end
						if isChainAll then
							local remainBudget = math.max(0, serverAmmo - burstCount)
							if remainBudget > 0 then
								local hitMap = { [targetHum] = true }
								local pPos = targetHum.Parent and getAimPart(targetHum.Parent)
								fireChainBurst(baseT - burstCount * 0.002, ab.blaster, fireCf.Position, hitMap, aimingNow, pPos and pPos.Position or fireCf.Position, remainBudget)
							end
						end
						pcall(function() ab.viewModelController:playShootAnimation() end)
						pcall(function() ab.guiController:showHitmarker() end)

						task.defer(function()
							if ab and ab.blaster then
								local remain = ab.blaster:GetAttribute("_ammo")
								if typeof(remain) == "number" then
									ab.ammo = remain
									if ab.guiController and type(ab.guiController.setAmmo) == "function" then
										pcall(function() ab.guiController:setAmmo(remain) end)
									end
									if remain <= 0 and not ab.reloading and type(ab.reload) == "function" then
										pcall(function() ab:reload() end)
									end
								end
							end
						end)
					elseif isChainAll and hasAnyShootable then
						lastRapidAt = now
						fireChainBurst(workspace:GetServerTimeNow() - 0.005, ab.blaster, cam.CFrame.Position, nil, ab.aiming == true, cam.CFrame.Position, serverAmmo)
					end
				end
			end
		end
	end
end))

-- ==========================================
-- Loop 2: ควบคุมการบิน + บินตามมอน (RenderStepped)
-- ==========================================
table.insert(connections, RunService.RenderStepped:Connect(function()
	if not isFlying then return end
	local _, hum, hrp = getCharParts()
	if not hum or not hrp or hum.Health <= 0 then return end

	if not bodyVelocity or not bodyGyro or bodyVelocity.Parent ~= hrp then
		attachBodyMovers(hrp, hum)
	end

	hum.PlatformStand = true

	local cam = workspace.CurrentCamera
	local moveVec = Vector3.zero
	local typing = UserInputService:GetFocusedTextBox() ~= nil

	if cam and not typing then
		if UserInputService:IsKeyDown(Enum.KeyCode.W) then moveVec += cam.CFrame.LookVector end
		if UserInputService:IsKeyDown(Enum.KeyCode.S) then moveVec -= cam.CFrame.LookVector end
		if UserInputService:IsKeyDown(Enum.KeyCode.D) then moveVec += cam.CFrame.RightVector end
		if UserInputService:IsKeyDown(Enum.KeyCode.A) then moveVec -= cam.CFrame.RightVector end
		if UserInputService:IsKeyDown(Enum.KeyCode.Space) or UserInputService:IsKeyDown(Enum.KeyCode.E) then
			moveVec += Vector3.new(0, 1, 0)
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) or UserInputService:IsKeyDown(Enum.KeyCode.Q) then
			moveVec -= Vector3.new(0, 1, 0)
		end
	end

	if moveVec.Magnitude == 0 and hum.MoveDirection.Magnitude > 0.05 then
		moveVec = hum.MoveDirection
	end

	if cam then
		local lookFlat = Vector3.new(cam.CFrame.LookVector.X, 0, cam.CFrame.LookVector.Z)
		if lookFlat.Magnitude > 0.001 then
			bodyGyro.CFrame = CFrame.lookAt(hrp.Position, hrp.Position + lookFlat)
		end
	end

	-- ถ้าไม่ได้กดบังคับเอง และเปิดโหมดบินตามมอนอยู่ ให้บินไปลอยตามมอนที่ระยะที่กำหนด
	if moveVec.Magnitude == 0 and isFlyFollow and currentTargetModel and currentAimPart and currentAimPart.Parent then
		local desiredPos = computeFollowPosition(currentTargetModel, currentAimPart, hrp.Position)
		local toTarget = desiredPos - hrp.Position
		if toTarget.Magnitude > 2.5 then
			local moveSpeed = math.min(flySpeed, toTarget.Magnitude * 6)
			bodyVelocity.Velocity = toTarget.Unit * moveSpeed
		else
			bodyVelocity.Velocity = Vector3.zero
		end
	elseif moveVec.Magnitude > 0 then
		bodyVelocity.Velocity = moveVec.Unit * flySpeed
	else
		bodyVelocity.Velocity = Vector3.zero
	end
end))

-- ==========================================
-- Loop 3: ล็อกมุมกล้องหลังกล้องหลักอัปเดต (Priority 210)
-- ==========================================
RunService:BindToRenderStep("FlyAimLockStep", Enum.RenderPriority.Camera.Value + 10, function()
	if not isAimLock then return end
	if not currentAimPart or not currentAimPart.Parent then return end
	local _, hum = getCharParts()
	if not hum or hum.Health <= 0 then return end

	local cam = workspace.CurrentCamera
	if not cam then return end

	local camPos = cam.CFrame.Position
	local aimPos = currentAimPart.Position
	if (aimPos - camPos).Magnitude > 0.5 then
		cam.CFrame = CFrame.lookAt(camPos, aimPos)
	end
end)

-- ==========================================
-- Loop 4: Noclip (Stepped)
-- ==========================================
table.insert(connections, RunService.Stepped:Connect(function()
	if not isNoclip then return end
	local char = player.Character
	if not char then return end
	for _, part in ipairs(char:GetDescendants()) do
		if part:IsA("BasePart") then
			if originalCollide[part] == nil then
				originalCollide[part] = part.CanCollide
			end
			part.CanCollide = false
		end
	end
end))

-- ฟังก์ชันล้างระบบเมื่อรันใหม่
_G.__FlyScriptCleanup = function()
	suppressSave = true
	isWallbang = false
	isHitboxExpand = false
	isFlyFollow = false
	autoSkipMode = "Off"
	isChainAll = false
	isRapidFire = false
	isAutoReplay = false
	syncBlasterHooks()
	clearAllHitboxes()
	setAutoShootState(false)
	setFlyState(false)
	isNoclip = false
	restoreNoclip()
	pcall(function() RunService:UnbindFromRenderStep("FlyAimLockStep") end)
	for _, conn in ipairs(connections) do
		pcall(function() conn:Disconnect() end)
	end
	table.clear(connections)
	suppressSave = false
end

updateSpeedUi()
updatePriorityUi()
local loadedCfg = loadConfig()
print("[FlyCombatGui] Loaded! SaveConfig=" .. tostring(loadedCfg) .. " | AutoReplay ready")
