-- ========================================================
-- 🕊️🎯 Fly & Auto Combat Hub (Zombie Castle Defense)
-- แบ่งหมวดหมู่ 3 หน้า (ยิง&เป้า / บิน&ตาม / ระบบ&เซฟ) + รีโหลดทันที + Save Config + Auto Replay + Anti-AFK
-- ========================================================
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")
local CoreGui = game:GetService("CoreGui")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local VirtualUser = game:GetService("VirtualUser")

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
local CameraRecoiler = nil
local Constants = nil
local GegnerConfig = nil
local IndexConfig = nil
local canPlayerDamageHumanoid = nil
local realCastRays = nil
local realShootRemote = nil
local castRaysUvIdx = nil
local shootUvIdx = nil

_G.__OriginalBlasterRefs = _G.__OriginalBlasterRefs or {}
_G.__OrigReloadTimes = _G.__OrigReloadTimes or {}
_G.__OrigRateOfFires = _G.__OrigRateOfFires or {}
_G.__OrigSpreads = _G.__OrigSpreads or {}
_G.__OrigRecoilMins = _G.__OrigRecoilMins or {}
_G.__OrigRecoilMaxs = _G.__OrigRecoilMaxs or {}
_G.__OrigRaysPerShots = _G.__OrigRaysPerShots or {}

pcall(function()
	local blasterFolder = ReplicatedStorage:FindFirstChild("Blaster")
	if blasterFolder then
		local scriptsFolder = blasterFolder:FindFirstChild("Scripts")
		if scriptsFolder then
			if scriptsFolder:FindFirstChild("BlasterController") then
				BlasterController = require(scriptsFolder.BlasterController)
			end
			if scriptsFolder:FindFirstChild("CameraRecoiler") then
				CameraRecoiler = require(scriptsFolder.CameraRecoiler)
			end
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

	if BlasterController and type(BlasterController.reload) == "function" and not _G.__OriginalBlasterRefs.reload then
		_G.__OriginalBlasterRefs.reload = BlasterController.reload
	end
	if BlasterController and type(BlasterController.recoil) == "function" and not _G.__OriginalBlasterRefs.recoil then
		_G.__OriginalBlasterRefs.recoil = BlasterController.recoil
	end
	if CameraRecoiler and type(CameraRecoiler.recoil) == "function" and not _G.__OriginalBlasterRefs.cameraRecoil then
		_G.__OriginalBlasterRefs.cameraRecoil = CameraRecoiler.recoil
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
local skipLimitCfg = { enabled = true, maxMonsters = 100, min = 1, max = 9999, step = 10, stackCount = 7, targetReplay = { enabled = false, targetWave = 30, min = 1, max = 9999, step = 5, lettingDie = false, sawRoundEnd = false, lastTriggeredWave = 0, lastGongSkipAt = 0, lastCheckAt = 0 } }
local isChainAll = false
local isRapidFire = false
local isInstantReload = false
local isNoSpread = true
local isNoRecoil = true
local isMultishot = true
local multishotCount = 8
local MULTISHOT_CFG = { min = 2, max = 30, step = 2 }
local isAutoReplay = false
local isAntiAfk = true
local targetPriority = "BaseNearest" -- "BaseNearest" | "BossFirst" | "NormalFirst" | "Nearest"
local activeTab = "Combat" -- "Combat" | "Fly" | "System"
local raidDodge = {
	enabled = false,
	autoReplay = false,
	lastReplayAt = 0,
	votedThisRound = false,
	height = 24,
	coreMerge = {
		enabled = false,
		maxTier = 8,
		selectedTiers = { ["1"] = true, ["2"] = true, ["3"] = true, ["4"] = true, ["5"] = true, ["6"] = true, ["7"] = true },
		busy = false,
		cancelRequested = false,
		lastAutoCheck = 0,
		lastStand = nil,
		statusText = "พร้อมใช้งาน (เลือก Tier แล้วกด ออโต้ หรือ รวมทันที)",
	},
	minHeight = 5,
	maxHeight = 80,
	heightStep = 5,
	minBossDist = 20,
	arenaRadius = 64,
	safetyBuffer = 5,
	groundY = nil,
	zones = {},
	effects = {},
	targetPos = nil,
	activeLabel = "พร้อมหลบ (รอเข้า Raid)",
	inDanger = false,
}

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

local rapidMult = 20
local MIN_RAPID = 2
local MAX_RAPID = 200
local RAPID_STEP = 10

local MAX_CHAIN_TARGETS = 330
local MAX_CHAIN_BEAMS = 15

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
-- ระบบรีโหลดกระสุนทันที (Instant Reload) + Boost RateOfFire
-- ==========================================
local function applyBlasterAttrOverride(cacheTbl, blaster, attrName, overrideVal, enabled)
	if not blaster or typeof(blaster) ~= "Instance" then return end
	if enabled then
		if cacheTbl[blaster] == nil then
			local cur = blaster:GetAttribute(attrName)
			cacheTbl[blaster] = (cur == nil) and "__NIL__" or cur
		end
		if blaster:GetAttribute(attrName) ~= overrideVal then
			blaster:SetAttribute(attrName, overrideVal)
		end
	else
		local saved = cacheTbl[blaster]
		if saved ~= nil then
			blaster:SetAttribute(attrName, (saved == "__NIL__") and nil or saved)
			cacheTbl[blaster] = nil
		end
	end
end

local function restoreAllBlasterAttrOverrides(cacheTbl, attrName)
	for blaster, saved in pairs(cacheTbl) do
		if typeof(blaster) == "Instance" and blaster.Parent then
			pcall(function()
				blaster:SetAttribute(attrName, (saved == "__NIL__") and nil or saved)
			end)
		end
	end
	table.clear(cacheTbl)
end

local function applyInstantReloadToBlaster(blaster, enabled)
	applyBlasterAttrOverride(_G.__OrigReloadTimes, blaster, "Rolled_ReloadTime", 0.01, enabled)
end

local function restoreAllReloadTimes()
	restoreAllBlasterAttrOverrides(_G.__OrigReloadTimes, "Rolled_ReloadTime")
end

local function applyRapidRofToBlaster(blaster, enabled)
	applyBlasterAttrOverride(_G.__OrigRateOfFires, blaster, "Rolled_RateOfFire", 2400, enabled)
end

local function restoreAllRateOfFire()
	restoreAllBlasterAttrOverrides(_G.__OrigRateOfFires, "Rolled_RateOfFire")
end

local function applyNoSpreadToBlaster(blaster, enabled)
	applyBlasterAttrOverride(_G.__OrigSpreads, blaster, "Rolled_Spread", 0, enabled)
end

local function restoreAllSpreads()
	restoreAllBlasterAttrOverrides(_G.__OrigSpreads, "Rolled_Spread")
end

local function applyNoRecoilToBlaster(blaster, enabled)
	applyBlasterAttrOverride(_G.__OrigRecoilMins, blaster, "Rolled_RecoilMin", Vector2.zero, enabled)
	applyBlasterAttrOverride(_G.__OrigRecoilMaxs, blaster, "Rolled_RecoilMax", Vector2.zero, enabled)
end

local function restoreAllRecoils()
	restoreAllBlasterAttrOverrides(_G.__OrigRecoilMins, "Rolled_RecoilMin")
	restoreAllBlasterAttrOverrides(_G.__OrigRecoilMaxs, "Rolled_RecoilMax")
end

local function applyMultishotToBlaster(blaster, enabled)
	applyBlasterAttrOverride(_G.__OrigRaysPerShots, blaster, "Rolled_RaysPerShot", multishotCount, enabled)
end

local function restoreAllMultishots()
	restoreAllBlasterAttrOverrides(_G.__OrigRaysPerShots, "Rolled_RaysPerShot")
end

local lastSentServerTs = 0
local function nextMonotonicServerTs(hintTs)
	local nowTs = workspace:GetServerTimeNow()
	local maxAllowed = nowTs - 0.0001
	if lastSentServerTs >= maxAllowed then
		lastSentServerTs = maxAllowed - 0.02
	end
	local base = typeof(hintTs) == "number" and math.min(hintTs, maxAllowed) or maxAllowed
	if base <= lastSentServerTs then
		base = math.min(lastSentServerTs + 0.00005, maxAllowed)
	end
	lastSentServerTs = base
	return base
end

local function getBurstStepParams(count, hintTs)
	local nowTs = workspace:GetServerTimeNow()
	local maxAllowed = (typeof(hintTs) == "number" and math.min(hintTs, nowTs) or nowTs) - 0.0001
	if lastSentServerTs >= maxAllowed then
		lastSentServerTs = maxAllowed - 0.025
	end
	local startTs = math.max(lastSentServerTs + 0.00001, maxAllowed - 0.025)
	local endTs = math.max(startTs, maxAllowed)
	local stepTs = (count > 1 and endTs > startTs) and ((endTs - startTs) / (count - 1)) or 0
	return startTs, stepTs
end

local lastReloadSentAt = 0
local lastReloadBlaster = nil
local waitingServerReload = false

local function safeTriggerReload(ab, now)
	if not ab or not ab.equipped or not ab.blaster then return false end
	now = now or os.clock()
	if ab.blaster:GetAttribute("_reloading") == true then
		waitingServerReload = true
		return false
	end
	if (now - lastReloadSentAt) < 0.45 and lastReloadBlaster == ab.blaster then
		return false
	end
	local serverAmmo = tonumber(ab.blaster:GetAttribute("_ammo"))
	if typeof(serverAmmo) == "number" and serverAmmo <= 0 then
		ab.ammo = 0
	end
	ab.reloading = false
	lastReloadSentAt = now
	lastReloadBlaster = ab.blaster
	waitingServerReload = true
	if type(ab.reload) == "function" then
		pcall(function() ab:reload() end)
		return true
	end
	return false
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

	if torHp > 0 then
		for _, g in ipairs(CollectionService:GetTagged("Gittertor")) do
			if g:IsDescendantOf(workspace) and (not activeWelt or g:IsDescendantOf(activeWelt)) then
				local pos = g:IsA("BasePart") and g.Position or (g:IsA("Model") and g:GetPivot().Position)
				if pos then table.insert(positions, pos) end
			end
		end
	end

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
		for _, m in ipairs(rk:GetChildren()) do
			processModel(m)
		end
	end
end

-- ==========================================
-- ระบบ Auto Skip Wave & Auto Replay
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
			if h and h.Health > 0 then count += 1 end
		end
	end
	local rk = workspace:FindFirstChild("RaidKampf")
	if rk then
		local rb = rk:FindFirstChild("RaidBoss")
		if rb then
			local h = rb:FindFirstChildOfClass("Humanoid")
			if h and h.Health > 0 then count += 1 end
		end
	end
	return count
end

local function tryAutoSkipWave(now)
	if autoSkipMode == "Off" then return end
	local tr = skipLimitCfg.targetReplay
	if tr.enabled then
		if tr.lettingDie then return end
		local curWave = tonumber(workspace:GetAttribute("RundeWelle")) or 0
		if curWave >= tr.targetWave then return end
	end

	local cooldown = (autoSkipMode == "Stack7") and 0.35 or 1.5
	if now - lastSkipAt < cooldown then return end

	if workspace:GetAttribute("RundeGongStumm") ~= false then return end
	local zustand = workspace:GetAttribute("RundeZustand")
	if zustand ~= "Pause" and zustand ~= "Welle" and zustand ~= "Bosskampf" then
		return
	end

	local aliveCount = countAliveMonsters()
	if skipLimitCfg.enabled and aliveCount > skipLimitCfg.maxMonsters then
		return
	end

	if autoSkipMode == "Stack7" then
		local laufend = tonumber(workspace:GetAttribute("RundeWellenLaufend")) or 0
		if laufend >= skipLimitCfg.stackCount then return end
	else
		local isPause = (zustand == "Pause")
		local gesamt = tonumber(workspace:GetAttribute("RundeGegnerGesamt")) or 0
		local besiegt = tonumber(workspace:GetAttribute("RundeGegnerBesiegt")) or 0
		local bossOffen = tonumber(workspace:GetAttribute("RundeBossOffen")) or 0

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
			local sg = d:FindFirstAncestorOfClass("ScreenGui")
			if not sg or sg.Name ~= "RaidEnde" then
				return true
			end
		end
	end
	return false
end

local function tryAutoReplay(now)
	local tr = skipLimitCfg.targetReplay
	if not isAutoReplay and not (tr.enabled and tr.lettingDie) then return end
	if now - lastReplayAt < 2.0 then return end

	local zustand = workspace:GetAttribute("RundeZustand")
	if zustand == "Verloren" or zustand == "Gewonnen" or isReplayScreenOpen() then
		fireReplayVote(now)
	end
end

-- ==========================================
-- Hook castRays และ Shoot (ยิงทะลุกำแพง + Hitbox + ชิ่งทุกตัว)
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

local function fireChainBurst(timestamp, blaster, originPos, alreadyHitHums, aiming, prevBeamPos, maxAmmoBudget)
	if not isChainAll or not realShootRemote or not blaster or typeof(timestamp) ~= "number" then
		return
	end
	local now = os.clock()
	local chainCd = isRapidFire and 0.03 or 0.14
	if now - lastChainAt < chainCd then return end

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
	local startTs, stepTs = getBurstStepParams(count, timestamp)
	for i = 1, count do
		local item = extras[i]
		local extraCf = CFrame.lookAt(item.fireOrigin, item.part.Position)
		local shotTs = nextMonotonicServerTs(startTs + (i - 1) * stepTs)
		realShootRemote:FireServer(shotTs, blaster, extraCf, { ["1"] = item.hum }, aiming)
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
				if remain <= 0 then
					safeTriggerReload(ab, os.clock())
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

		local monoTs = nextMonotonicServerTs(timestamp)
		realShootRemote:FireServer(monoTs, blaster, cf, hits, aiming)

		if isChainAll and typeof(cf) == "CFrame" then
			fireChainBurst(monoTs, blaster, cf.Position, alreadyHitHums, aiming, primaryTargetPos or cf.Position)
		end
	end
}

local function syncBlasterHooks()
	if CameraRecoiler and _G.__OriginalBlasterRefs.cameraRecoil then
		CameraRecoiler.recoil = isNoRecoil and function() end or _G.__OriginalBlasterRefs.cameraRecoil
	end

	if not BlasterController then return end

	if _G.__OriginalBlasterRefs.recoil then
		BlasterController.recoil = isNoRecoil and function() end or _G.__OriginalBlasterRefs.recoil
	end

	if type(BlasterController.reload) == "function" and _G.__OriginalBlasterRefs.reload then
		local origReload = _G.__OriginalBlasterRefs.reload
		if isRapidFire or isInstantReload then
			BlasterController.reload = function(self, ...)
				if self and self.blaster then
					local sAmmo = tonumber(self.blaster:GetAttribute("_ammo"))
					local sRel = (self.blaster:GetAttribute("_reloading") == true)
					if typeof(sAmmo) == "number" and sAmmo > 0 and not sRel and not UserInputService:IsKeyDown(Enum.KeyCode.R) then
						self.ammo = sAmmo
						self.reloading = false
						if self.guiController and type(self.guiController.setAmmo) == "function" then
							pcall(function()
								self.guiController:setReloading(false)
								self.guiController:setAmmo(sAmmo)
							end)
						end
						if self.activated and self.equipped and not self.shooting and type(self.startShooting) == "function" then
							task.spawn(function() pcall(function() self:startShooting() end) end)
						end
						return
					end
				end
				return origReload(self, ...)
			end
		else
			BlasterController.reload = origReload
		end
	end

	if type(BlasterController.shoot) ~= "function" then return end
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
		for _, m in ipairs(rk:GetChildren()) do
			scanModel(m)
		end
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
-- หาตำแหน่งบินตามมอนที่ปลอดภัย (ระยะห่าง & ความสูงปรับได้)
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
-- สร้าง ScreenGui (แบ่ง 3 หมวดหมู่ ดูง่าย กะทัดรัด)
-- ==========================================
local ui = {}
do
	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "FlyCombatGui"
	screenGui.ResetOnSpawn = false
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screenGui.Parent = guiParent
	ui.screenGui = screenGui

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
	ui.floatBtn = floatBtn

	local floatCorner = Instance.new("UICorner")
	floatCorner.CornerRadius = UDim.new(1, 0)
	floatCorner.Parent = floatBtn

	local floatStroke = Instance.new("UIStroke")
	floatStroke.Color = Color3.fromRGB(175, 55, 55)
	floatStroke.Thickness = 2
	floatStroke.Parent = floatBtn
	ui.floatStroke = floatStroke

	-- หน้าต่างหลักขนาดกะทัดรัด (276 x 434)
	local mainFrame = Instance.new("Frame")
	mainFrame.Name = "MainFrame"
	mainFrame.Size = UDim2.new(0, 276, 0, 434)
	mainFrame.Position = UDim2.new(0, 62, 0.22, 0)
	mainFrame.BackgroundColor3 = Color3.fromRGB(20, 22, 30)
	mainFrame.BorderSizePixel = 0
	mainFrame.Active = true
	mainFrame.ClipsDescendants = true
	mainFrame.Parent = screenGui
	ui.mainFrame = mainFrame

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
	ui.topBar = topBar

	local titleLabel = Instance.new("TextLabel")
	titleLabel.Text = "🕊️ Fly & Combat Hub"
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
	ui.closeBtn = closeBtn

	local closeCorner = Instance.new("UICorner")
	closeCorner.CornerRadius = UDim.new(0, 4)
	closeCorner.Parent = closeBtn

	local function makeBtn(parent, text, x, y, w, h, bg, textSize)
		local b = Instance.new("TextButton")
		b.Text = text
		b.Position = UDim2.new(0, x, 0, y)
		b.Size = UDim2.new(0, w, 0, h)
		b.BackgroundColor3 = bg
		b.TextColor3 = Color3.fromRGB(255, 255, 255)
		b.Font = Enum.Font.GothamBold
		b.TextSize = textSize or 11
		b.BorderSizePixel = 0
		b.Parent = parent
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 5)
		c.Parent = b
		return b
	end

	local function makeLabel(parent, text, x, y, w, h, bg, color, textSize)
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
		l.Parent = parent
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 5)
		c.Parent = l
		return l
	end

	local function makeInput(parent, text, x, y, w, h, bg, color, textSize)
		local tb = Instance.new("TextBox")
		tb.Text = text
		tb.Position = UDim2.new(0, x, 0, y)
		tb.Size = UDim2.new(0, w, 0, h)
		tb.BackgroundColor3 = bg
		tb.TextColor3 = color
		tb.Font = Enum.Font.GothamBold
		tb.TextSize = textSize or 10
		tb.ClearTextOnFocus = false
		tb.BorderSizePixel = 0
		tb.Parent = parent
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 5)
		c.Parent = tb
		return tb
	end

	-- แถวปุ่มลัดหลัก (แสดงทุกหน้า)
	ui.flyToggleBtn = makeBtn(mainFrame, "✈️ บิน: ปิด [F]", 10, 34, 125, 27, Color3.fromRGB(175, 55, 55), 11)
	ui.shootToggleBtn = makeBtn(mainFrame, "🔫 ยิงออโต้: ปิด [G]", 141, 34, 125, 27, Color3.fromRGB(175, 55, 55), 11)

	-- แถบเลือกหมวดหมู่ 3 หน้า
	ui.tabCombatBtn = makeBtn(mainFrame, "⚔️ ยิง & เป้า", 10, 66, 82, 25, Color3.fromRGB(50, 120, 225), 10)
	ui.tabFlyBtn = makeBtn(mainFrame, "🕊️ บิน & ตาม", 97, 66, 82, 25, Color3.fromRGB(32, 36, 48), 10)
	ui.tabSystemBtn = makeBtn(mainFrame, "⚙️ ระบบ/เซฟ", 184, 66, 82, 25, Color3.fromRGB(32, 36, 48), 10)

	-- พื้นที่แสดงเนื้อหาแต่ละหน้า
	local contentFrame = Instance.new("Frame")
	contentFrame.Name = "ContentArea"
	contentFrame.Position = UDim2.new(0, 0, 0, 96)
	contentFrame.Size = UDim2.new(1, 0, 0, 290)
	contentFrame.BackgroundTransparency = 1
	contentFrame.BorderSizePixel = 0
	contentFrame.Parent = mainFrame

	local combatPage = Instance.new("Frame")
	combatPage.Name = "CombatPage"
	combatPage.Size = UDim2.new(1, 0, 1, 0)
	combatPage.BackgroundTransparency = 1
	combatPage.Parent = contentFrame
	ui.combatPage = combatPage

	local flyPage = Instance.new("Frame")
	flyPage.Name = "FlyPage"
	flyPage.Size = UDim2.new(1, 0, 1, 0)
	flyPage.BackgroundTransparency = 1
	flyPage.Visible = false
	flyPage.Parent = contentFrame
	ui.flyPage = flyPage

	local systemPage = Instance.new("Frame")
	systemPage.Name = "SystemPage"
	systemPage.Size = UDim2.new(1, 0, 1, 0)
	systemPage.BackgroundTransparency = 1
	systemPage.Visible = false
	systemPage.Parent = contentFrame
	ui.systemPage = systemPage

	-- หน้า 1: ⚔️ ยิง & เป้าหมาย
	ui.aimToggleBtn = makeBtn(combatPage, "🎯 ล็อกมอน: ปิด", 10, 2, 125, 26, Color3.fromRGB(48, 52, 65), 11)
	ui.wallbangBtn = makeBtn(combatPage, "🧱 ยิงทะลุกำแพง: ปิด", 141, 2, 125, 26, Color3.fromRGB(48, 52, 65), 10)

	ui.rapidToggleBtn = makeBtn(combatPage, "🔥 ยิงรัว (Rapid): ปิด", 10, 33, 142, 26, Color3.fromRGB(48, 52, 65), 10)
	ui.minusRapidBtn = makeBtn(combatPage, "-10", 156, 33, 34, 26, Color3.fromRGB(35, 40, 54), 10)
	ui.rapidMultLabel = makeBtn(combatPage, "20x", 193, 33, 36, 26, Color3.fromRGB(28, 32, 44), 10)
	ui.rapidMultLabel.TextColor3 = Color3.fromRGB(255, 165, 95)
	ui.plusRapidBtn = makeBtn(combatPage, "+10", 232, 33, 34, 26, Color3.fromRGB(35, 40, 54), 10)

	ui.chainAllBtn = makeBtn(combatPage, "⚡ ชิ่งทุกตัว (330): ปิด", 10, 64, 125, 26, Color3.fromRGB(48, 52, 65), 10)
	ui.instantReloadBtn = makeBtn(combatPage, "⚡ รีโหลดทันที: ปิด", 141, 64, 125, 26, Color3.fromRGB(48, 52, 65), 10)

	ui.noSpreadBtn = makeBtn(combatPage, "🎯 ไม่กระจาย: เปิด", 10, 95, 125, 26, Color3.fromRGB(45, 155, 125), 10)
	ui.noRecoilBtn = makeBtn(combatPage, "🔫 ลดแรงดีด: เปิด", 141, 95, 125, 26, Color3.fromRGB(45, 155, 125), 10)

	ui.multishotBtn = makeBtn(combatPage, "💥 ยิงหลายนัด: เปิด", 10, 126, 142, 26, Color3.fromRGB(185, 95, 45), 10)
	ui.minusMultishotBtn = makeBtn(combatPage, "-2", 156, 126, 34, 26, Color3.fromRGB(35, 40, 54), 10)
	ui.multishotCountLabel = makeLabel(combatPage, "8 นัด", 193, 126, 36, 26, Color3.fromRGB(28, 32, 44), Color3.fromRGB(255, 195, 110), 10)
	ui.plusMultishotBtn = makeBtn(combatPage, "+2", 232, 126, 34, 26, Color3.fromRGB(35, 40, 54), 10)

	ui.hitboxToggleBtn = makeBtn(combatPage, "📦 Hitbox มอน: ปิด", 10, 157, 142, 26, Color3.fromRGB(48, 52, 65), 10)
	ui.minusHitboxBtn = makeBtn(combatPage, "-4", 156, 157, 34, 26, Color3.fromRGB(35, 40, 54), 11)
	ui.hitboxSizeLabel = makeLabel(combatPage, "14", 193, 157, 36, 26, Color3.fromRGB(28, 32, 44), Color3.fromRGB(255, 130, 130), 11)
	ui.plusHitboxBtn = makeBtn(combatPage, "+4", 232, 157, 34, 26, Color3.fromRGB(35, 40, 54), 11)

	ui.prioBaseBtn = makeBtn(combatPage, "🏰 ใกล้ฐาน", 10, 189, 61, 26, Color3.fromRGB(50, 120, 225), 10)
	ui.prioBossBtn = makeBtn(combatPage, "👑 บอส", 75, 189, 61, 26, Color3.fromRGB(32, 36, 48), 10)
	ui.prioNormBtn = makeBtn(combatPage, "🧟 มอน", 140, 189, 61, 26, Color3.fromRGB(32, 36, 48), 10)
	ui.prioNearBtn = makeBtn(combatPage, "📍 ใกล้ตัว", 205, 189, 61, 26, Color3.fromRGB(32, 36, 48), 10)

	ui.targetDisplay = makeLabel(combatPage, "🎯 เป้าหมาย: ยังไม่เปิดล็อก", 10, 221, 256, 26, Color3.fromRGB(28, 32, 44), Color3.fromRGB(255, 200, 110), 10)

	makeLabel(combatPage, "💡 ปิด 'ไม่กระจาย' เพื่อดูกระสุนหลายนัดบานออกชัดเจน", 10, 253, 256, 24, Color3.fromRGB(24, 28, 38), Color3.fromRGB(150, 165, 185), 9)

	-- หน้า 2: 🕊️ บิน & บินตามมอน + หลบสกิล Raid
	ui.noclipBtn = makeBtn(flyPage, "👻 บินทะลุกำแพง (Noclip): ปิด", 10, 2, 256, 24, Color3.fromRGB(48, 52, 65), 10)

	ui.followToggleBtn = makeBtn(flyPage, "🚁 บินตามมอน: ปิด", 10, 30, 142, 24, Color3.fromRGB(48, 52, 65), 10)
	ui.minusFollowBtn = makeBtn(flyPage, "-5", 156, 30, 34, 24, Color3.fromRGB(35, 40, 54), 10)
	ui.followDistLabel = makeLabel(flyPage, "25m", 193, 30, 36, 24, Color3.fromRGB(28, 32, 44), Color3.fromRGB(110, 235, 220), 10)
	ui.plusFollowBtn = makeBtn(flyPage, "+5", 232, 30, 34, 24, Color3.fromRGB(35, 40, 54), 10)

	makeLabel(flyPage, "☁️ สูงเหนือมอน:", 10, 58, 142, 22, Color3.fromRGB(28, 32, 44), Color3.fromRGB(165, 220, 255), 10)
	ui.minusFollowHeightBtn = makeBtn(flyPage, "-5", 156, 58, 34, 22, Color3.fromRGB(35, 40, 54), 10)
	ui.followHeightLabel = makeLabel(flyPage, "15m", 193, 58, 36, 22, Color3.fromRGB(28, 32, 44), Color3.fromRGB(165, 220, 255), 10)
	ui.plusFollowHeightBtn = makeBtn(flyPage, "+5", 232, 58, 34, 22, Color3.fromRGB(35, 40, 54), 10)

	ui.raidDodgeBtn = makeBtn(flyPage, "🛡️ หลบสกิล Raid: ปิด", 10, 84, 142, 26, Color3.fromRGB(48, 52, 65), 10)
	ui.minusRaidHeightBtn = makeBtn(flyPage, "-5", 156, 84, 34, 26, Color3.fromRGB(35, 40, 54), 10)
	ui.raidHeightLabel = makeLabel(flyPage, "24m", 193, 84, 36, 26, Color3.fromRGB(28, 32, 44), Color3.fromRGB(130, 245, 165), 10)
	ui.plusRaidHeightBtn = makeBtn(flyPage, "+5", 232, 84, 34, 26, Color3.fromRGB(35, 40, 54), 10)

	ui.raidDodgeStatus = makeLabel(flyPage, "🛡️ Raid: ปิดอยู่ (ปรับความสูงบินหลบด้านบนได้)", 10, 114, 256, 22, Color3.fromRGB(24, 28, 38), Color3.fromRGB(170, 215, 200), 9)

	ui.speedDisplay = makeLabel(flyPage, "⚡ ความเร็วบิน: 60 | ระดับ 2 (กลาง)", 10, 140, 256, 20, Color3.fromRGB(28, 32, 44), Color3.fromRGB(255, 215, 70), 10)

	ui.presetBtns = {}
	for i, preset in ipairs(speedPresets) do
		ui.presetBtns[preset.speed] = makeBtn(flyPage, preset.label .. " (" .. preset.speed .. ")", 10 + (i - 1) * 65, 163, 61, 24, Color3.fromRGB(32, 36, 48), 10)
	end

	ui.minusSpeedBtn = makeBtn(flyPage, "- ลดความเร็ว (10)", 10, 191, 125, 24, Color3.fromRGB(35, 40, 54), 10)
	ui.plusSpeedBtn = makeBtn(flyPage, "+ เพิ่มความเร็ว (10)", 141, 191, 125, 24, Color3.fromRGB(35, 40, 54), 10)

	ui.heightDisplay = makeLabel(flyPage, "📐 ความสูง (Y): 0 Studs", 10, 220, 256, 20, Color3.fromRGB(28, 32, 44), Color3.fromRGB(110, 215, 255), 10)

	ui.downHeightBtn = makeBtn(flyPage, "⬇️ ลดระดับ (-10)", 10, 244, 125, 25, Color3.fromRGB(40, 62, 95), 10)
	ui.upHeightBtn = makeBtn(flyPage, "⬆️ เพิ่มระดับ (+10)", 141, 244, 125, 25, Color3.fromRGB(40, 95, 130), 10)

	-- หน้า 3: ⚙️ ระบบอัตโนมัติ & Save Config
	ui.autoSkipBtn = makeBtn(systemPage, "⏭️ ข้ามเวฟ: ปิด", 10, 2, 142, 26, Color3.fromRGB(48, 52, 65), 10)
	ui.minusStackBtn = makeBtn(systemPage, "-1", 156, 2, 34, 26, Color3.fromRGB(35, 40, 54), 10)
	ui.stackCountLabel = makeLabel(systemPage, "7 เวฟ", 193, 2, 36, 26, Color3.fromRGB(28, 32, 44), Color3.fromRGB(255, 195, 110), 10)
	ui.plusStackBtn = makeBtn(systemPage, "+1", 232, 2, 34, 26, Color3.fromRGB(35, 40, 54), 10)

	ui.skipLimitBtn = makeBtn(systemPage, "⛔ เกินมอนไม่ข้าม: เปิด", 10, 31, 142, 26, Color3.fromRGB(190, 95, 45), 10)
	ui.minusSkipLimitBtn = makeBtn(systemPage, "-10", 156, 31, 34, 26, Color3.fromRGB(35, 40, 54), 10)
	ui.skipLimitInput = makeInput(systemPage, "100", 193, 31, 36, 26, Color3.fromRGB(28, 32, 44), Color3.fromRGB(255, 200, 110), 10)
	ui.plusSkipLimitBtn = makeBtn(systemPage, "+10", 232, 31, 34, 26, Color3.fromRGB(35, 40, 54), 10)

	ui.autoReplayBtn = makeBtn(systemPage, "🔁 เล่นซ้ำ เวฟ: ปิด", 10, 60, 125, 26, Color3.fromRGB(48, 52, 65), 10)
	ui.raidReplayBtn = makeBtn(systemPage, "👑 เล่นซ้ำ Raid: ปิด", 141, 60, 125, 26, Color3.fromRGB(48, 52, 65), 10)

	ui.targetReplayBtn = makeBtn(systemPage, "🎯 จบเวฟเล่นซ้ำ: ปิด", 10, 89, 142, 26, Color3.fromRGB(48, 52, 65), 10)
	ui.minusTargetWaveBtn = makeBtn(systemPage, "-5", 156, 89, 34, 26, Color3.fromRGB(35, 40, 54), 10)
	ui.targetWaveInput = makeInput(systemPage, "30", 193, 89, 36, 26, Color3.fromRGB(28, 32, 44), Color3.fromRGB(255, 200, 110), 10)
	ui.plusTargetWaveBtn = makeBtn(systemPage, "+5", 232, 89, 34, 26, Color3.fromRGB(35, 40, 54), 10)

	ui.antiAfkBtn = makeBtn(systemPage, "🛡️ Anti-AFK (กันหลุด): เปิด", 10, 118, 256, 26, Color3.fromRGB(45, 165, 120), 11)

	ui.saveConfigBtn = makeBtn(systemPage, "💾 บันทึก Config (Auto)", 10, 147, 170, 25, Color3.fromRGB(42, 74, 115), 10)
	ui.resetConfigBtn = makeBtn(systemPage, "♻️ รีเซ็ต", 186, 147, 80, 25, Color3.fromRGB(70, 48, 52), 10)
	ui.bagBtn = makeBtn(systemPage, "🎒 กระเป๋าของแต่งปืน (ทุกที่)", 10, 175, 256, 25, Color3.fromRGB(36, 118, 140), 11)
	ui.coreMergeToggleBtn = makeBtn(systemPage, "🔮 รวม Core: ปิด", 10, 203, 125, 25, Color3.fromRGB(48, 52, 65), 10)
	ui.coreMergePanelBtn = makeBtn(systemPage, "⚙️ เลือก Tier Core", 141, 203, 125, 25, Color3.fromRGB(88, 62, 145), 10)

	local sysInfoBox = Instance.new("TextLabel")
	sysInfoBox.Text = "📌 [F]=บิน | [G]=ยิงออโต้ | 🕊️=ซ่อน/แสดง\n• 🎯 จบเวฟเล่นซ้ำ: เคลียร์เวฟเป้าแล้วหยุดยิงปล่อยฐานแตก->Replay"
	sysInfoBox.Position = UDim2.new(0, 10, 0, 231)
	sysInfoBox.Size = UDim2.new(0, 256, 0, 54)
	sysInfoBox.BackgroundColor3 = Color3.fromRGB(24, 28, 38)
	sysInfoBox.TextColor3 = Color3.fromRGB(180, 195, 215)
	sysInfoBox.Font = Enum.Font.Gotham
	sysInfoBox.TextSize = 9
	sysInfoBox.TextWrapped = true
	sysInfoBox.TextXAlignment = Enum.TextXAlignment.Left
	sysInfoBox.TextYAlignment = Enum.TextYAlignment.Top
	sysInfoBox.BorderSizePixel = 0
	sysInfoBox.Parent = systemPage
	local siPad = Instance.new("UIPadding")
	siPad.PaddingLeft = UDim.new(0, 8)
	siPad.PaddingRight = UDim.new(0, 8)
	siPad.PaddingTop = UDim.new(0, 5)
	siPad.Parent = sysInfoBox
	local siCorner = Instance.new("UICorner")
	siCorner.CornerRadius = UDim.new(0, 6)
	siCorner.Parent = sysInfoBox

	-- แถบสถานะล่างสุด (แสดงทุกหน้า)
	ui.waveInfoLabel = makeLabel(mainFrame, "🌊 เวฟ: - | มอนในฉาก: -", 10, 390, 256, 22, Color3.fromRGB(24, 28, 38), Color3.fromRGB(175, 215, 255), 10)

	local tipLabel = Instance.new("TextLabel")
	tipLabel.Text = "F=บิน | G=ยิงออโต้ | กด 🕊️ ซ่อนเมนู | Auto Save"
	tipLabel.Size = UDim2.new(1, 0, 0, 15)
	tipLabel.Position = UDim2.new(0, 0, 0, 415)
	tipLabel.BackgroundTransparency = 1
	tipLabel.TextColor3 = Color3.fromRGB(130, 138, 155)
	tipLabel.TextSize = 9
	tipLabel.Font = Enum.Font.Gotham
	tipLabel.Parent = mainFrame

	-- ==========================================
	-- หน้าต่างกระเป๋าของแต่งปืน (เปิดดูได้จากทุกที่)
	-- ==========================================
	local bagFrame = Instance.new("Frame")
	bagFrame.Name = "AttachmentBagFrame"
	bagFrame.Size = UDim2.new(0, 340, 0, 380)
	bagFrame.Position = UDim2.new(0, 348, 0.22, 0)
	bagFrame.BackgroundColor3 = Color3.fromRGB(20, 22, 30)
	bagFrame.BorderSizePixel = 0
	bagFrame.Active = true
	bagFrame.Visible = false
	bagFrame.ClipsDescendants = true
	bagFrame.Parent = screenGui
	ui.bagFrame = bagFrame

	local bagCorner = Instance.new("UICorner")
	bagCorner.CornerRadius = UDim.new(0, 8)
	bagCorner.Parent = bagFrame

	local bagStroke = Instance.new("UIStroke")
	bagStroke.Color = Color3.fromRGB(60, 130, 165)
	bagStroke.Thickness = 1.5
	bagStroke.Parent = bagFrame

	local bagTopBar = Instance.new("Frame")
	bagTopBar.Size = UDim2.new(1, 0, 0, 30)
	bagTopBar.BackgroundColor3 = Color3.fromRGB(15, 17, 24)
	bagTopBar.BorderSizePixel = 0
	bagTopBar.Parent = bagFrame
	ui.bagTopBar = bagTopBar

	local bagTitle = Instance.new("TextLabel")
	bagTitle.Text = "🎒 กระเป๋าของแต่งปืน (ทุกที่)"
	bagTitle.Size = UDim2.new(1, -64, 1, 0)
	bagTitle.Position = UDim2.new(0, 10, 0, 0)
	bagTitle.BackgroundTransparency = 1
	bagTitle.TextColor3 = Color3.fromRGB(240, 245, 255)
	bagTitle.TextSize = 12
	bagTitle.Font = Enum.Font.GothamBold
	bagTitle.TextXAlignment = Enum.TextXAlignment.Left
	bagTitle.Parent = bagTopBar

	local bagRefreshBtn = makeBtn(bagTopBar, "🔄", 282, 4, 24, 22, Color3.fromRGB(40, 75, 110), 11)
	local bagCloseBtn = makeBtn(bagTopBar, "X", 312, 4, 22, 22, Color3.fromRGB(55, 42, 48), 11)

	local bagFilterAll = makeBtn(bagFrame, "ทั้งหมด", 10, 34, 104, 24, Color3.fromRGB(50, 120, 225), 10)
	local bagFilterLoose = makeBtn(bagFrame, "ว่างในกระเป๋า", 118, 34, 104, 24, Color3.fromRGB(32, 36, 48), 10)
	local bagFilterMounted = makeBtn(bagFrame, "ติดปืนอยู่", 226, 34, 104, 24, Color3.fromRGB(32, 36, 48), 10)

	local bagSummary = makeLabel(bagFrame, "กำลังโหลดข้อมูล...", 10, 62, 320, 20, Color3.fromRGB(26, 30, 40), Color3.fromRGB(170, 215, 245), 10)

	local bagScroll = Instance.new("ScrollingFrame")
	bagScroll.Position = UDim2.new(0, 10, 0, 86)
	bagScroll.Size = UDim2.new(0, 320, 0, 286)
	bagScroll.BackgroundColor3 = Color3.fromRGB(16, 18, 25)
	bagScroll.BorderSizePixel = 0
	bagScroll.ScrollBarThickness = 5
	bagScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	bagScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	bagScroll.Parent = bagFrame

	local bsCorner = Instance.new("UICorner")
	bsCorner.CornerRadius = UDim.new(0, 6)
	bsCorner.Parent = bagScroll

	local bsLayout = Instance.new("UIListLayout")
	bsLayout.Padding = UDim.new(0, 5)
	bsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	bsLayout.Parent = bagScroll

	local bsPad = Instance.new("UIPadding")
	bsPad.PaddingTop = UDim.new(0, 6)
	bsPad.PaddingBottom = UDim.new(0, 6)
	bsPad.PaddingLeft = UDim.new(0, 6)
	bsPad.PaddingRight = UDim.new(0, 8)
	bsPad.Parent = bagScroll

	local bagFilter = "All"
	local cachedInventarCfg = nil
	local slotLabelMap = {
		Visier = "Sight (กล้องเล็ง)",
		Muendung = "Silencer (ปลายปืน)",
		Laser = "Laser (เลเซอร์)",
		Magazin = "Magazine (แม็ก)",
		Vordergriff = "Foregrip (กริปหน้า)",
		Hintergriff = "Rear Grip (ด้าม)",
		Schulterstuetze = "Stock (พานท้าย)",
	}

	local function updateFilterBtns()
		local map = {
			All = bagFilterAll,
			Loose = bagFilterLoose,
			Mounted = bagFilterMounted,
		}
		for k, b in pairs(map) do
			if k == bagFilter then
				b.BackgroundColor3 = Color3.fromRGB(50, 120, 225)
				b.TextColor3 = Color3.fromRGB(255, 255, 255)
			else
				b.BackgroundColor3 = Color3.fromRGB(32, 36, 48)
				b.TextColor3 = Color3.fromRGB(175, 182, 198)
			end
		end
	end

	local function renderAttachmentBag()
		for _, child in ipairs(bagScroll:GetChildren()) do
			if child:IsA("Frame") or child:IsA("TextLabel") then
				child:Destroy()
			end
		end

		local gr = ReplicatedStorage:FindFirstChild("GameRemotes")
		local weaponsRem = gr and gr:FindFirstChild("Weapons")
		local getInv = weaponsRem and weaponsRem:FindFirstChild("GetInventory")
		if not getInv or not getInv:IsA("RemoteFunction") then
			bagSummary.Text = "ไม่พบรีโมต GetInventory"
			return
		end

		bagSummary.Text = "กำลังโหลดข้อมูลจากเซิร์ฟเวอร์..."
		local ok, inv = pcall(function()
			return getInv:InvokeServer()
		end)
		if not ok or type(inv) ~= "table" then
			bagSummary.Text = "โหลดข้อมูลไม่สำเร็จ ลองกด 🔄 อีกครั้ง"
			return
		end

		if not cachedInventarCfg then
			pcall(function()
				local gm = ReplicatedStorage:FindFirstChild("GameModules")
				if gm and gm:FindFirstChild("InventarConfig") then
					cachedInventarCfg = require(gm.InventarConfig)
				end
			end)
		end
		local raritiesTbl = cachedInventarCfg and cachedInventarCfg.Rarities or {}

		local weaponMap = {}
		if type(inv.Weapons) == "table" then
			for wUid, w in pairs(inv.Weapons) do
				weaponMap[wUid] = string.format("%s (%s)", tostring(w.WeaponId or "?"), tostring(w.Rarity or "?"))
			end
		end

		local items = {}
		local looseCount, mountedCount = 0, 0
		if type(inv.Attachments) == "table" then
			for uid, a in pairs(inv.Attachments) do
				local isMounted = (a.MountedOn ~= nil)
				if isMounted then mountedCount += 1 else looseCount += 1 end

				local include = (bagFilter == "All")
					or (bagFilter == "Loose" and not isMounted)
					or (bagFilter == "Mounted" and isMounted)
				if include then
					local rInfo = raritiesTbl[a.Rarity]
					table.insert(items, {
						uid = uid,
						att = a,
						rank = rInfo and rInfo.Rank or 0,
						color = (rInfo and typeof(rInfo.Color) == "Color3") and rInfo.Color or Color3.fromRGB(190, 195, 210),
						mountedName = isMounted and (weaponMap[a.MountedOn] or "ติดปืนอื่น") or nil,
						isOnEquipped = (isMounted and a.MountedOn == inv.EquippedWeaponUID),
					})
				end
			end
		end

		table.sort(items, function(x, y)
			if x.rank ~= y.rank then return x.rank > y.rank end
			local xm = x.mountedName and 1 or 0
			local ym = y.mountedName and 1 or 0
			if xm ~= ym then return xm < ym end
			return tostring(x.att.Type or "") < tostring(y.att.Type or "")
		end)

		local eqName = (inv.EquippedWeaponUID and weaponMap[inv.EquippedWeaponUID]) or "-"
		local totalCount = looseCount + mountedCount
		local cap = tonumber(inv.AttachmentLimit) or 0
		bagTitle.Text = string.format("🎒 ของแต่งปืน (%d/%d) | ว่าง:%d", totalCount, cap, looseCount)
		bagSummary.Text = string.format("ถือ: %s | แสดง %d ชิ้น", eqName, #items)

		if #items == 0 then
			local emptyLbl = Instance.new("TextLabel")
			emptyLbl.Size = UDim2.new(1, 0, 0, 48)
			emptyLbl.BackgroundTransparency = 1
			emptyLbl.Text = "ไม่มีของแต่งปืนในหมวดนี้"
			emptyLbl.TextColor3 = Color3.fromRGB(150, 160, 180)
			emptyLbl.Font = Enum.Font.GothamBold
			emptyLbl.TextSize = 11
			emptyLbl.Parent = bagScroll
			return
		end

		for idx, entry in ipairs(items) do
			local a = entry.att
			local card = Instance.new("Frame")
			card.Size = UDim2.new(1, 0, 0, 0)
			card.AutomaticSize = Enum.AutomaticSize.Y
			card.BackgroundColor3 = Color3.fromRGB(27, 31, 42)
			card.BorderSizePixel = 0
			card.LayoutOrder = idx
			card.Parent = bagScroll

			local cCorner = Instance.new("UICorner")
			cCorner.CornerRadius = UDim.new(0, 6)
			cCorner.Parent = card

			local bar = Instance.new("Frame")
			bar.Size = UDim2.new(0, 4, 1, -8)
			bar.Position = UDim2.new(0, 3, 0, 4)
			bar.BackgroundColor3 = entry.color
			bar.BorderSizePixel = 0
			bar.Parent = card

			local barCorner = Instance.new("UICorner")
			barCorner.CornerRadius = UDim.new(0, 2)
			barCorner.Parent = bar

			local inner = Instance.new("Frame")
			inner.Size = UDim2.new(1, -12, 0, 0)
			inner.Position = UDim2.new(0, 11, 0, 0)
			inner.BackgroundTransparency = 1
			inner.AutomaticSize = Enum.AutomaticSize.Y
			inner.Parent = card

			local cPad = Instance.new("UIPadding")
			cPad.PaddingTop = UDim.new(0, 5)
			cPad.PaddingBottom = UDim.new(0, 5)
			cPad.PaddingRight = UDim.new(0, 6)
			cPad.Parent = inner

			local cList = Instance.new("UIListLayout")
			cList.Padding = UDim.new(0, 2)
			cList.SortOrder = Enum.SortOrder.LayoutOrder
			cList.Parent = inner

			local slotTxt = slotLabelMap[a.Type] or tostring(a.Type or "?")
			local lockTxt = a.Locked and " 🔒" or ""
			local statusTxt = entry.mountedName
				and ((entry.isOnEquipped and " [ถืออยู่: " or " [ติด: ") .. entry.mountedName .. "]")
				or " [ว่างในกระเป๋า]"

			local headerLbl = Instance.new("TextLabel")
			headerLbl.Size = UDim2.new(1, 0, 0, 0)
			headerLbl.AutomaticSize = Enum.AutomaticSize.Y
			headerLbl.BackgroundTransparency = 1
			headerLbl.TextWrapped = true
			headerLbl.TextXAlignment = Enum.TextXAlignment.Left
			headerLbl.Font = Enum.Font.GothamBold
			headerLbl.TextSize = 10
			headerLbl.TextColor3 = entry.color
			headerLbl.Text = string.format("%s • %s%s%s", slotTxt, tostring(a.Rarity or "?"), statusTxt, lockTxt)
			headerLbl.LayoutOrder = 1
			headerLbl.Parent = inner

			local statParts = {}
			if type(a.Stats) == "table" then
				for _, st in ipairs(a.Stats) do
					table.insert(statParts, string.format("%s: %s", tostring(st.Stat or "?"), tostring(st.Grade or "?")))
				end
			end
			local statsLbl = Instance.new("TextLabel")
			statsLbl.Size = UDim2.new(1, 0, 0, 0)
			statsLbl.AutomaticSize = Enum.AutomaticSize.Y
			statsLbl.BackgroundTransparency = 1
			statsLbl.TextWrapped = true
			statsLbl.TextXAlignment = Enum.TextXAlignment.Left
			statsLbl.Font = Enum.Font.Gotham
			statsLbl.TextSize = 9
			statsLbl.TextColor3 = Color3.fromRGB(205, 215, 230)
			statsLbl.Text = (#statParts > 0) and table.concat(statParts, " | ") or "ไม่มีสเตตัส"
			statsLbl.LayoutOrder = 2
			statsLbl.Parent = inner

			if type(a.Kern) == "table" and a.Kern.Stat then
				local kernLbl = Instance.new("TextLabel")
				kernLbl.Size = UDim2.new(1, 0, 0, 0)
				kernLbl.AutomaticSize = Enum.AutomaticSize.Y
				kernLbl.BackgroundTransparency = 1
				kernLbl.TextWrapped = true
				kernLbl.TextXAlignment = Enum.TextXAlignment.Left
				kernLbl.Font = Enum.Font.GothamBold
				kernLbl.TextSize = 9
				kernLbl.TextColor3 = Color3.fromRGB(115, 235, 255)
				kernLbl.Text = string.format("💠 Trait: %s (Lv.%s)", tostring(a.Kern.Stat), tostring(a.Kern.Tier or "?"))
				kernLbl.LayoutOrder = 3
				kernLbl.Parent = inner
			end
		end
	end

	ui.refreshAttachmentBag = function()
		task.spawn(renderAttachmentBag)
	end

	bagRefreshBtn.MouseButton1Click:Connect(function()
		ui.refreshAttachmentBag()
	end)
	bagCloseBtn.MouseButton1Click:Connect(function()
		bagFrame.Visible = false
	end)
	bagFilterAll.MouseButton1Click:Connect(function()
		bagFilter = "All"; updateFilterBtns(); ui.refreshAttachmentBag()
	end)
	bagFilterLoose.MouseButton1Click:Connect(function()
		bagFilter = "Loose"; updateFilterBtns(); ui.refreshAttachmentBag()
	end)
	bagFilterMounted.MouseButton1Click:Connect(function()
		bagFilter = "Mounted"; updateFilterBtns(); ui.refreshAttachmentBag()
	end)

	-- ==========================================
	-- หน้าต่าง Auto Merge Core (เลือก Tier ได้)
	-- ==========================================
	local coreFrame = Instance.new("Frame")
	coreFrame.Name = "CoreMergeFrame"
	coreFrame.Size = UDim2.new(0, 316, 0, 338)
	coreFrame.Position = UDim2.new(0, 348, 0.22, 0)
	coreFrame.BackgroundColor3 = Color3.fromRGB(20, 22, 30)
	coreFrame.BorderSizePixel = 0
	coreFrame.Active = true
	coreFrame.Visible = false
	coreFrame.ClipsDescendants = true
	coreFrame.Parent = screenGui
	ui.coreFrame = coreFrame

	local cfCorner = Instance.new("UICorner")
	cfCorner.CornerRadius = UDim.new(0, 8)
	cfCorner.Parent = coreFrame

	local cfStroke = Instance.new("UIStroke")
	cfStroke.Color = Color3.fromRGB(130, 92, 210)
	cfStroke.Thickness = 1.5
	cfStroke.Parent = coreFrame

	local coreTopBar = Instance.new("Frame")
	coreTopBar.Size = UDim2.new(1, 0, 0, 30)
	coreTopBar.BackgroundColor3 = Color3.fromRGB(15, 17, 24)
	coreTopBar.BorderSizePixel = 0
	coreTopBar.Parent = coreFrame
	ui.coreTopBar = coreTopBar

	local coreTitle = Instance.new("TextLabel")
	coreTitle.Text = "🔮 Auto Merge Core (เลือก Tier)"
	coreTitle.Size = UDim2.new(1, -64, 1, 0)
	coreTitle.Position = UDim2.new(0, 10, 0, 0)
	coreTitle.BackgroundTransparency = 1
	coreTitle.TextColor3 = Color3.fromRGB(240, 245, 255)
	coreTitle.TextSize = 12
	coreTitle.Font = Enum.Font.GothamBold
	coreTitle.TextXAlignment = Enum.TextXAlignment.Left
	coreTitle.Parent = coreTopBar

	ui.coreRefreshBtn = makeBtn(coreTopBar, "🔄", 258, 4, 24, 22, Color3.fromRGB(40, 75, 110), 11)
	ui.coreCloseBtn = makeBtn(coreTopBar, "X", 288, 4, 22, 22, Color3.fromRGB(55, 42, 48), 11)

	ui.coreSummaryLabel = makeLabel(coreFrame, "💎 Marks: - | 🔮 Core: -", 10, 35, 296, 22, Color3.fromRGB(26, 30, 42), Color3.fromRGB(255, 220, 130), 10)

	makeLabel(coreFrame, "รวมถึง:", 10, 62, 54, 24, Color3.fromRGB(26, 30, 40), Color3.fromRGB(185, 200, 225), 10)
	ui.coreTargetMinusBtn = makeBtn(coreFrame, "-", 68, 62, 26, 24, Color3.fromRGB(35, 40, 54), 12)
	ui.coreTargetLabel = makeLabel(coreFrame, "T8", 98, 62, 34, 24, Color3.fromRGB(30, 34, 48), Color3.fromRGB(175, 145, 255), 11)
	ui.coreTargetPlusBtn = makeBtn(coreFrame, "+", 136, 62, 26, 24, Color3.fromRGB(35, 40, 54), 12)
	ui.coreSelectMaxBtn = makeBtn(coreFrame, "เลือกตามนี้", 168, 62, 76, 24, Color3.fromRGB(64, 52, 110), 9)
	ui.coreClearBtn = makeBtn(coreFrame, "ล้าง", 248, 62, 58, 24, Color3.fromRGB(65, 42, 50), 10)

	ui.coreTierBtns = {}
	for t = 1, 7 do
		local col = (t - 1) % 4
		local row = math.floor((t - 1) / 4)
		local bx = 10 + col * 75
		local by = 92 + row * 60
		local tb = makeBtn(coreFrame, string.format("✓ T%d→T%d\nมี: -\n%d💎", t, t + 1, 4 + 2 * t), bx, by, 71, 56, Color3.fromRGB(72, 55, 128), 9)
		tb.TextYAlignment = Enum.TextYAlignment.Center
		ui.coreTierBtns[t] = tb
	end
	ui.coreTier8Badge = makeLabel(coreFrame, "👑 T8 (ตัน)\nมี: -", 10 + 3 * 75, 92 + 60, 71, 56, Color3.fromRGB(28, 32, 44), Color3.fromRGB(255, 210, 110), 9)

	ui.coreAutoBtn = makeBtn(coreFrame, "🔄 ออโต้รวม: ปิด", 10, 218, 145, 28, Color3.fromRGB(48, 52, 65), 10)
	ui.coreMergeNowBtn = makeBtn(coreFrame, "⚡ รวมทันที", 161, 218, 145, 28, Color3.fromRGB(45, 145, 105), 10)

	local coreStatusBox = makeLabel(coreFrame, "พร้อมใช้งาน", 10, 252, 296, 76, Color3.fromRGB(18, 20, 28), Color3.fromRGB(185, 225, 205), 9)
	coreStatusBox.TextWrapped = true
	coreStatusBox.TextTruncate = Enum.TextTruncate.None
	coreStatusBox.TextXAlignment = Enum.TextXAlignment.Left
	coreStatusBox.TextYAlignment = Enum.TextYAlignment.Top
	local csPad = Instance.new("UIPadding")
	csPad.PaddingLeft = UDim.new(0, 8)
	csPad.PaddingRight = UDim.new(0, 8)
	csPad.PaddingTop = UDim.new(0, 6)
	csPad.Parent = coreStatusBox
	ui.coreStatusBox = coreStatusBox
end

-- ==========================================
-- ระบบ Save / Load Config (JSON)
-- ==========================================
local function saveConfig(showFeedback)
	if suppressSave then return end
	if type(writefile) ~= "function" then return end

	local cfg = {
		activeTab = activeTab,
		isFlying = isFlying,
		isAutoShoot = isAutoShoot,
		isAimLock = isAimLock,
		isWallbang = isWallbang,
		isNoclip = isNoclip,
		autoSkipMode = autoSkipMode,
		skipStackCount = skipLimitCfg.stackCount,
		isSkipLimit = skipLimitCfg.enabled,
		skipMonsterLimit = skipLimitCfg.maxMonsters,
		isRapidFire = isRapidFire,
		rapidMult = rapidMult,
		isInstantReload = isInstantReload,
		isNoSpread = isNoSpread,
		isNoRecoil = isNoRecoil,
		isMultishot = isMultishot,
		multishotCount = multishotCount,
		isFlyFollow = isFlyFollow,
		followDist = followDist,
		followHeight = followHeight,
		isRaidDodge = raidDodge.enabled,
		raidDodgeHeight = raidDodge.height,
		isChainAll = isChainAll,
		isAutoReplay = isAutoReplay,
		isTargetWaveReplay = skipLimitCfg.targetReplay.enabled,
		targetReplayWave = skipLimitCfg.targetReplay.targetWave,
		isRaidReplay = raidDodge.autoReplay,
		isAutoMergeCore = raidDodge.coreMerge.enabled,
		mergeMaxTier = raidDodge.coreMerge.maxTier,
		mergeCoreTiers = raidDodge.coreMerge.selectedTiers,
		isAntiAfk = isAntiAfk,
		targetPriority = targetPriority,
		isHitboxExpand = isHitboxExpand,
		hitboxSize = hitboxSize,
		flySpeed = flySpeed,
		mainPos = { ui.mainFrame.Position.X.Scale, ui.mainFrame.Position.X.Offset, ui.mainFrame.Position.Y.Scale, ui.mainFrame.Position.Y.Offset },
		floatPos = { ui.floatBtn.Position.X.Scale, ui.floatBtn.Position.X.Offset, ui.floatBtn.Position.Y.Scale, ui.floatBtn.Position.Y.Offset },
	}

	local ok, encoded = pcall(function()
		return HttpService:JSONEncode(cfg)
	end)
	if ok and type(encoded) == "string" then
		pcall(writefile, CONFIG_FILE, encoded)
		if showFeedback then
			ui.saveConfigBtn.BackgroundColor3 = Color3.fromRGB(45, 165, 95)
			ui.saveConfigBtn.Text = "✅ บันทึกแล้ว!"
			task.delay(1.2, function()
				if ui.saveConfigBtn and ui.saveConfigBtn.Parent then
					ui.saveConfigBtn.BackgroundColor3 = Color3.fromRGB(42, 74, 115)
					ui.saveConfigBtn.Text = "💾 บันทึก Config (Auto)"
				end
			end)
		end
	end
end

local function selectTab(tabName)
	activeTab = tabName
	ui.combatPage.Visible = (tabName == "Combat")
	ui.flyPage.Visible = (tabName == "Fly")
	ui.systemPage.Visible = (tabName == "System")

	local tabs = {
		Combat = ui.tabCombatBtn,
		Fly = ui.tabFlyBtn,
		System = ui.tabSystemBtn,
	}
	for name, btn in pairs(tabs) do
		if name == tabName then
			btn.BackgroundColor3 = Color3.fromRGB(50, 120, 225)
			btn.TextColor3 = Color3.fromRGB(255, 255, 255)
		else
			btn.BackgroundColor3 = Color3.fromRGB(32, 36, 48)
			btn.TextColor3 = Color3.fromRGB(175, 182, 198)
		end
	end
	saveConfig()
end

-- ==========================================
-- อัปเดต UI และระบบควบคุม
-- ==========================================
local function updateFloatStroke()
	if isFlying or isAutoShoot or isWallbang or isHitboxExpand or (autoSkipMode ~= "Off") or isFlyFollow or raidDodge.enabled or raidDodge.autoReplay or raidDodge.coreMerge.enabled or isChainAll or isRapidFire or isInstantReload or isAutoReplay then
		ui.floatStroke.Color = Color3.fromRGB(45, 175, 85)
	else
		ui.floatStroke.Color = Color3.fromRGB(175, 55, 55)
	end
end

local function updateSpeedUi()
	ui.speedDisplay.Text = string.format("⚡ ความเร็วบิน: %d | %s", flySpeed, getSpeedLevelText(flySpeed))
	for presetVal, btn in pairs(ui.presetBtns) do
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
		BaseNearest = ui.prioBaseBtn,
		BossFirst = ui.prioBossBtn,
		NormalFirst = ui.prioNormBtn,
		Nearest = ui.prioNearBtn,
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
		ui.flyToggleBtn.BackgroundColor3 = Color3.fromRGB(45, 165, 80)
		ui.flyToggleBtn.Text = "✈️ บิน: เปิด [F]"
		if hrp and hum then
			attachBodyMovers(hrp, hum)
		end
	else
		ui.flyToggleBtn.BackgroundColor3 = Color3.fromRGB(175, 55, 55)
		ui.flyToggleBtn.Text = "✈️ บิน: ปิด [F]"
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
		ui.shootToggleBtn.BackgroundColor3 = Color3.fromRGB(45, 165, 80)
		ui.shootToggleBtn.Text = "🔫 ยิงออโต้: เปิด [G]"
	else
		ui.shootToggleBtn.BackgroundColor3 = Color3.fromRGB(175, 55, 55)
		ui.shootToggleBtn.Text = "🔫 ยิงออโต้: ปิด [G]"
		stopAutoBlaster()
	end
	updateFloatStroke()
	saveConfig()
end

local function setAimLockState(enabled)
	isAimLock = enabled
	if isAimLock then
		ui.aimToggleBtn.BackgroundColor3 = Color3.fromRGB(45, 115, 210)
		ui.aimToggleBtn.Text = "🎯 ล็อกมอน: เปิด"
	else
		ui.aimToggleBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		ui.aimToggleBtn.Text = "🎯 ล็อกมอน: ปิด"
		currentTargetModel = nil
		currentAimPart = nil
		ui.targetDisplay.Text = "🎯 เป้าหมาย: ยังไม่เปิดล็อก"
	end
	saveConfig()
end

local function setWallbangState(enabled)
	isWallbang = enabled
	syncBlasterHooks()
	if isWallbang then
		ui.wallbangBtn.BackgroundColor3 = Color3.fromRGB(165, 75, 195)
		ui.wallbangBtn.Text = "🧱 ยิงทะลุกำแพง: เปิด"
	else
		ui.wallbangBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		ui.wallbangBtn.Text = "🧱 ยิงทะลุกำแพง: ปิด"
	end
	updateFloatStroke()
	saveConfig()
end

local function setAutoSkipMode(mode)
	autoSkipMode = mode
	if autoSkipMode == "Clear" then
		ui.autoSkipBtn.BackgroundColor3 = Color3.fromRGB(45, 155, 110)
		ui.autoSkipBtn.Text = "⏭️ ข้ามเวฟ: หมดมอน"
	elseif autoSkipMode == "Stack7" then
		ui.autoSkipBtn.BackgroundColor3 = Color3.fromRGB(195, 125, 30)
		ui.autoSkipBtn.Text = string.format("⏭️ ข้าม: ซ้อน %d เวฟ", skipLimitCfg.stackCount)
	else
		ui.autoSkipBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		ui.autoSkipBtn.Text = "⏭️ ข้ามเวฟ: ปิด"
	end
	updateFloatStroke()
	saveConfig()
end

local function setSkipStackCount(val)
	skipLimitCfg.stackCount = math.clamp(math.floor(val), 1, 7)
	ui.stackCountLabel.Text = tostring(skipLimitCfg.stackCount) .. " เวฟ"
	if autoSkipMode == "Stack7" then
		ui.autoSkipBtn.Text = string.format("⏭️ ข้าม: ซ้อน %d เวฟ", skipLimitCfg.stackCount)
	end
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

local function setSkipLimitState(enabled)
	skipLimitCfg.enabled = enabled
	if skipLimitCfg.enabled then
		ui.skipLimitBtn.BackgroundColor3 = Color3.fromRGB(190, 95, 45)
		ui.skipLimitBtn.Text = "⛔ เกินมอนไม่ข้าม: เปิด"
	else
		ui.skipLimitBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		ui.skipLimitBtn.Text = "⛔ เกินมอนไม่ข้าม: ปิด"
	end
	saveConfig()
end

local function setSkipMonsterLimit(val)
	skipLimitCfg.maxMonsters = math.clamp(math.floor(val), skipLimitCfg.min, skipLimitCfg.max)
	ui.skipLimitInput.Text = tostring(skipLimitCfg.maxMonsters)
	saveConfig()
end

local function setFlyFollowState(enabled)
	isFlyFollow = enabled
	if isFlyFollow then
		ui.followToggleBtn.BackgroundColor3 = Color3.fromRGB(25, 145, 165)
		ui.followToggleBtn.Text = "🚁 บินตามมอน: เปิด"
		if not isFlying then setFlyState(true) end
		if not isAimLock then setAimLockState(true) end
	else
		ui.followToggleBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		ui.followToggleBtn.Text = "🚁 บินตามมอน: ปิด"
	end
	updateFloatStroke()
	saveConfig()
end

do
	local function setRaidDodgeUi()
		if raidDodge.enabled then
			ui.raidDodgeBtn.BackgroundColor3 = Color3.fromRGB(38, 155, 110)
			ui.raidDodgeBtn.Text = "🛡️ หลบสกิล Raid: เปิด"
		else
			ui.raidDodgeBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
			ui.raidDodgeBtn.Text = "🛡️ หลบสกิล Raid: ปิด"
			ui.raidDodgeStatus.Text = "🛡️ Raid: ปิดอยู่ (ปรับความสูงบินหลบด้านบนได้)"
			ui.raidDodgeStatus.TextColor3 = Color3.fromRGB(170, 215, 200)
		end
		ui.raidHeightLabel.Text = tostring(raidDodge.height) .. "m"
	end

	function raidDodge.setState(enabled)
		raidDodge.enabled = enabled
		if raidDodge.enabled then
			if raidDodge.isInRaid() and not isFlying then
				setFlyState(true)
			end
		else
			raidDodge.targetPos = nil
			raidDodge.inDanger = false
		end
		setRaidDodgeUi()
		updateFloatStroke()
		saveConfig()
	end

	function raidDodge.setHeight(val)
		raidDodge.height = math.clamp(math.floor(val), raidDodge.minHeight, raidDodge.maxHeight)
		setRaidDodgeUi()
		saveConfig()
	end

	function raidDodge.setAutoReplayState(enabled)
		raidDodge.autoReplay = enabled
		if raidDodge.autoReplay then
			ui.raidReplayBtn.BackgroundColor3 = Color3.fromRGB(50, 155, 95)
			ui.raidReplayBtn.Text = "👑 เล่นซ้ำ Raid: เปิด"
		else
			ui.raidReplayBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
			ui.raidReplayBtn.Text = "👑 เล่นซ้ำ Raid: ปิด"
		end
		updateFloatStroke()
		saveConfig()
	end

	function raidDodge.firePlayAgain(now)
		now = now or os.clock()
		if raidDodge.votedThisRound and (now - raidDodge.lastReplayAt < 8.0) then
			return
		end
		if now - raidDodge.lastReplayAt < 2.0 then
			return
		end
		local gr = ReplicatedStorage:FindFirstChild("GameRemotes")
		local raidFolder = gr and gr:FindFirstChild("Raid")
		local wahl = raidFolder and raidFolder:FindFirstChild("Wahl")
		if wahl and wahl:IsA("RemoteEvent") then
			raidDodge.lastReplayAt = now
			raidDodge.votedThisRound = true
			pcall(function()
				wahl:FireServer("Nochmal")
			end)
		end
	end

	function raidDodge.tryAutoReplay(now)
		if not raidDodge.autoReplay then return end
		local rz = workspace:GetAttribute("RaidZustand")
		if rz == "Kampf" then
			raidDodge.votedThisRound = false
			return
		end
		if raidDodge.votedThisRound then return end
		local pg = player:FindFirstChild("PlayerGui")
		local raidEnde = pg and pg:FindFirstChild("RaidEnde")
		local endOpen = raidEnde and raidEnde:IsA("ScreenGui") and raidEnde.Enabled == true
		local wahlBis = workspace:GetAttribute("RaidWahlBis")
		local voteOpen = (type(wahlBis) == "number" and wahlBis > workspace:GetServerTimeNow())
		if endOpen or voteOpen then
			raidDodge.firePlayAgain(now)
		end
	end

	function raidDodge.clearAll()
		table.clear(raidDodge.zones)
		table.clear(raidDodge.effects)
		raidDodge.targetPos = nil
		raidDodge.inDanger = false
		raidDodge.groundY = nil
	end

	function raidDodge.isInRaid()
		if workspace:GetAttribute("RaidZustand") == "Kampf" then
			return true
		end
		local rk = workspace:FindFirstChild("RaidKampf")
		if rk and (#rk:GetChildren() > 0 or workspace:GetAttribute("RaidBoss") ~= nil) then
			return true
		end
		if next(raidDodge.zones) ~= nil or next(raidDodge.effects) ~= nil then
			return true
		end
		return false
	end

	local function getBossRootAndLook()
		local rk = workspace:FindFirstChild("RaidKampf")
		local rb = rk and rk:FindFirstChild("RaidBoss")
		if not rb then return nil, nil end
		local bHrp = rb:FindFirstChild("HumanoidRootPart") or rb.PrimaryPart
		if not bHrp or not bHrp:IsA("BasePart") then return nil, nil end
		local lv = bHrp.CFrame.LookVector
		local flatLook = Vector3.new(lv.X, 0, lv.Z)
		if flatLook.Magnitude > 0.01 then
			flatLook = flatLook.Unit
		else
			flatLook = Vector3.new(0, 0, 1)
		end
		return bHrp.Position, flatLook
	end

	function raidDodge.getArenaCenter()
		local attr = workspace:GetAttribute("RaidMitte")
		if typeof(attr) == "Vector3" then
			return attr
		end
		local bossPos = getBossRootAndLook()
		if bossPos then
			return bossPos
		end
		return Vector3.new(50000, 0, 0)
	end

	local function findActiveArena()
		for _, c in ipairs(workspace:GetChildren()) do
			if string.sub(c.Name, 1, 9) == "RaidArena" then
				return c
			end
		end
		return nil
	end

	function raidDodge.getCeilingY()
		local arena = findActiveArena()
		local beg = arena and arena:FindFirstChild("Begrenzung")
		local deckel = beg and beg:FindFirstChild("Deckel")
		if deckel and deckel:IsA("BasePart") then
			return deckel.Position.Y - deckel.Size.Y * 0.5 - 5
		end
		return nil
	end

	function raidDodge.getGroundY(centerXZ)
		if type(raidDodge.groundY) == "number" then
			return raidDodge.groundY
		end
		local c = centerXZ or raidDodge.getArenaCenter()
		local arena = findActiveArena()
		local floorModel = arena and arena:FindFirstChild("Arena")
		if floorModel then
			local fParams = RaycastParams.new()
			fParams.FilterType = Enum.RaycastFilterType.Include
			fParams.IgnoreWater = true
			fParams.FilterDescendantsInstances = { floorModel }
			local fHit = workspace:Raycast(Vector3.new(c.X, c.Y + 45, c.Z), Vector3.new(0, -140, 0), fParams)
			if fHit then
				return fHit.Position.Y
			end
		end

		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.IgnoreWater = true
		local ex = getRayExcludeList()
		local list = {}
		for _, inst in ipairs(ex) do table.insert(list, inst) end
		for _, fn in ipairs({ "Zombies", "RaidKampf", "RaidEffekte", "GeschosseLokal" }) do
			local f = workspace:FindFirstChild(fn)
			if f then table.insert(list, f) end
		end
		if arena then
			for _, exclName in ipairs({ "Begrenzung", "Kulisse" }) do
				local ef = arena:FindFirstChild(exclName)
				if ef then table.insert(list, ef) end
			end
		end
		params.FilterDescendantsInstances = list
		local hit = workspace:Raycast(Vector3.new(c.X, c.Y + 45, c.Z), Vector3.new(0, -140, 0), params)
		if hit then
			return hit.Position.Y
		end
		return c.Y
	end

	local function dirFromDeg(deg)
		local r = math.rad(deg)
		return math.cos(r), -math.sin(r)
	end

	local function degFromXZ(dx, dz)
		return math.deg(math.atan2(-dz, dx))
	end

	local function angDiffDeg(a, b)
		local d = (a - b) % 360
		if d > 180 then d -= 360 end
		return math.abs(d)
	end

	local function isInSectorAngle(ang, a0, a1, padDeg)
		local diff = a1 - a0
		if math.abs(diff) >= 359.9 then
			return true
		end
		if diff >= 0 then
			local rel = (ang - a0) % 360
			return rel <= (diff + padDeg) or rel >= (360 - padDeg)
		else
			local rel = (ang - a1) % 360
			return rel <= (-diff + padDeg) or rel >= (360 - padDeg)
		end
	end

	local function checkFormXZ(px, pz, form, margin)
		if type(form) ~= "table" then return false, 0 end
		local art = form.Art
		if art == "Kreis" and typeof(form.Mitte) == "Vector3" then
			local dx, dz = px - form.Mitte.X, pz - form.Mitte.Z
			local r = (tonumber(form.R) or 10) + margin
			local d = math.sqrt(dx * dx + dz * dz)
			if d <= r then
				return true, (r - d)
			end
		elseif art == "Ring" and typeof(form.Mitte) == "Vector3" then
			local dx, dz = px - form.Mitte.X, pz - form.Mitte.Z
			local d = math.sqrt(dx * dx + dz * dz)
			local r0 = tonumber(form.R0) or 0
			local r1 = tonumber(form.R1) or 80
			if d <= r1 + margin and (r0 <= 0.01 or d >= math.max(0, r0 - margin)) then
				local pen = math.min((r1 + margin) - d, (r0 <= 0.01) and (r1 + margin - d) or (d - (r0 - margin)))
				return true, math.max(0, pen)
			end
		elseif art == "Sektor" and typeof(form.Mitte) == "Vector3" then
			local dx, dz = px - form.Mitte.X, pz - form.Mitte.Z
			local d = math.sqrt(dx * dx + dz * dz)
			local r0 = tonumber(form.R0) or 0
			local r1 = tonumber(form.R1) or 80
			if d <= r1 + margin and d >= math.max(0, r0 - margin) then
				if r0 <= 0.01 and d <= margin then
					return true, margin - d
				end
				local ang = degFromXZ(dx, dz)
				local padDeg = math.deg(margin / math.max(d, 4))
				if isInSectorAngle(ang, tonumber(form.A0) or 0, tonumber(form.A1) or 360, padDeg) then
					return true, math.min(r1 + margin - d, math.max(1, d - (r0 - margin)))
				end
			end
		elseif art == "Streifen" and typeof(form.Start) == "Vector3" then
			local ux, uz = dirFromDeg(tonumber(form.Winkel) or 0)
			local dx, dz = px - form.Start.X, pz - form.Start.Z
			local proj = dx * ux + dz * uz
			local side = math.abs(dx * (-uz) + dz * ux)
			local laenge = tonumber(form.Laenge) or 80
			local halfW = (tonumber(form.Breite) or 10) * 0.5 + margin
			if proj >= -margin and proj <= laenge + margin and side <= halfW then
				return true, (halfW - side)
			end
		end
		return false, 0
	end

	local function pruneExpired(now, serverNow)
		for id, z in pairs(raidDodge.zones) do
			if now > z.expiresAt then
				raidDodge.zones[id] = nil
			end
		end
		for id, eff in pairs(raidDodge.effects) do
			if eff.expiresAt and now > eff.expiresAt then
				raidDodge.effects[id] = nil
			elseif eff.kind == "Strahl" and (serverNow - eff.start) > eff.dauer then
				raidDodge.effects[id] = nil
			elseif eff.kind == "Spirale" and (serverNow - eff.start) > (eff.vor + eff.dauer) then
				raidDodge.effects[id] = nil
			elseif eff.kind == "Kuppel" and (serverNow - eff.start) > (eff.dauer + 0.35) then
				raidDodge.effects[id] = nil
			elseif eff.kind == "Welle" and (eff.r0 + eff.geschw * (serverNow - eff.start)) > eff.r1 + 5 then
				raidDodge.effects[id] = nil
			end
		end
	end

	local function collectUntrackedEffekteParts()
		local folder = workspace:FindFirstChild("RaidEffekte")
		if not folder then return nil, nil end
		local reds, greens = nil, nil
		for _, child in ipairs(folder:GetChildren()) do
			local zId = string.match(child.Name, "^Zone(.+)$")
			if zId and not raidDodge.zones[tonumber(zId) or zId] then
				for _, p in ipairs(child:GetDescendants()) do
					if p:IsA("BasePart") then
						local c = p.Color
						if c.G > 0.7 and c.R < 0.45 then
							greens = greens or {}
							table.insert(greens, p)
						elseif c.R > 0.7 and c.G < 0.45 and (p.Size.X >= 1.5 or p.Size.Y >= 1.5 or p.Size.Z >= 1.5) then
							reds = reds or {}
							table.insert(reds, p)
						end
					end
				end
			end
		end
		return reds, greens
	end

	local function scorePoint(px, pz, checkY, now, serverNow, arenaCenter, groundY, bossPos, bossLook, wallOverlap, untrackedReds, untrackedGreens)
		local penalty = 0
		local hardDanger = false
		local reason = nil
		local buf = raidDodge.safetyBuffer

		local adx, adz = px - arenaCenter.X, pz - arenaCenter.Z
		local arenaDist = math.sqrt(adx * adx + adz * adz)
		if arenaDist > raidDodge.arenaRadius then
			penalty += 50000 + (arenaDist - raidDodge.arenaRadius) * 200
			hardDanger = true
			reason = "ขอบสนาม"
		end

		local greenZones = {}
		local hasAlles = false
		for _, z in pairs(raidDodge.zones) do
			if z.stil == "Gruen" and type(z.form) == "table" and typeof(z.form.Mitte) == "Vector3" then
				table.insert(greenZones, z)
			elseif type(z.form) == "table" then
				if z.form.Art == "Alles" then
					hasAlles = true
				else
					local hit, depth = checkFormXZ(px, pz, z.form, buf)
					if hit then
						penalty += 12000 + depth * 120
						hardDanger = true
						reason = reason or ("โซน " .. tostring(z.form.Art or "อันตราย"))
					end
				end
			end
		end

		if untrackedGreens and #greenZones == 0 then
			local insideAny = false
			for _, gp in ipairs(untrackedGreens) do
				local lp = gp.CFrame:PointToObjectSpace(Vector3.new(px, gp.Position.Y, pz))
				if gp.Shape == Enum.PartType.Cylinder then
					local r = math.max(0.5, (gp.Size.Y * 0.5) - 1.5)
					if (lp.Y * lp.Y + lp.Z * lp.Z) <= r * r then
						insideAny = true
						break
					end
				elseif math.abs(lp.X) <= gp.Size.X * 0.5 - 1 and math.abs(lp.Z) <= gp.Size.Z * 0.5 - 1 then
					insideAny = true
					break
				end
			end
			if not insideAny and hasAlles then
				penalty += 25000
				hardDanger = true
				reason = "ต้องเข้าวงเขียว"
			end
		end

		if #greenZones > 0 and hasAlles then
			local insideGreen = false
			local minOutDist = math.huge
			for _, gz in ipairs(greenZones) do
				local m = gz.form.Mitte
				local r = math.max(1, (tonumber(gz.form.R) or 10) - 1.5)
				local d = math.sqrt((px - m.X)^2 + (pz - m.Z)^2)
				if d <= r then
					insideGreen = true
					break
				end
				if (d - r) < minOutDist then
					minOutDist = d - r
				end
			end
			if not insideGreen then
				penalty += 28000 + minOutDist * 200
				hardDanger = true
				reason = "เข้าวงเขียว!"
			end
		elseif hasAlles and #greenZones == 0 then
			reason = reason or "สกิลทั้งสนาม"
		end

		if untrackedReds then
			for _, rp in ipairs(untrackedReds) do
				local lp = rp.CFrame:PointToObjectSpace(Vector3.new(px, rp.Position.Y, pz))
				if rp.Shape == Enum.PartType.Cylinder then
					local r = (rp.Size.Y * 0.5) + buf
					local d = math.sqrt(lp.Y * lp.Y + lp.Z * lp.Z)
					if d <= r then
						penalty += 11000 + (r - d) * 100
						hardDanger = true
						reason = reason or "โซนแดง"
					end
				else
					local hx, hz = rp.Size.X * 0.5 + buf, rp.Size.Z * 0.5 + buf
					if math.abs(lp.X) <= hx and math.abs(lp.Z) <= hz then
						penalty += 11000 + math.min(hx - math.abs(lp.X), hz - math.abs(lp.Z)) * 80
						hardDanger = true
						reason = reason or "โซนแดง"
					end
				end
			end
		end

		for _, eff in pairs(raidDodge.effects) do
			if eff.kind == "Strahl" and bossPos then
				local baseT = serverNow - eff.start
				local halfW = eff.breite * 0.5 + buf
				for _, lt in ipairs({ 0, 0.16 }) do
					local t = baseT + lt
					if t <= eff.dauer then
						for i = 0, math.max(0, eff.anzahl - 1) do
							local ang = eff.winkel + i * 360 / math.max(1, eff.anzahl) + eff.geschw * t
							local ux, uz = dirFromDeg(ang)
							local dx, dz = px - bossPos.X, pz - bossPos.Z
							local proj = dx * ux + dz * uz
							local side = math.abs(dx * (-uz) + dz * ux)
							if proj >= eff.r0 - buf and proj <= eff.r1 + buf and side <= halfW then
								penalty += 14000 + (halfW - side) * 120
								hardDanger = true
								reason = reason or "เลเซอร์หมุน"
								break
							end
						end
					end
				end
			elseif eff.kind == "Welle" then
				local baseT = serverNow - eff.start
				local lowY = (not checkY) or (checkY < groundY + 13)
				if lowY then
					local dx, dz = px - eff.center.X, pz - eff.center.Z
					local d = math.sqrt(dx * dx + dz * dz)
					for _, lt in ipairs({ 0, 0.12 }) do
						local r = eff.r0 + eff.geschw * (baseT + lt)
						if r <= eff.r1 + 4 and math.abs(d - r) <= eff.breite * 0.5 + 3.5 then
							penalty += 10500
							hardDanger = true
							reason = reason or "คลื่นพื้น"
							break
						end
					end
				end
			elseif eff.kind == "Spirale" then
				local baseT = serverNow - eff.start
				local dx, dz = px - eff.center.X, pz - eff.center.Z
				local d = math.sqrt(dx * dx + dz * dz)
				if d >= eff.r0 - buf and d <= eff.r1 + buf then
					local ang = degFromXZ(dx, dz)
					local padDeg = math.deg(buf / math.max(d, 5))
					for _, lt in ipairs({ 0, 0.15 }) do
						local t = baseT + lt
						if t <= eff.vor + eff.dauer then
							for i = 0, math.max(0, eff.arme - 1) do
								local armAng = eff.basis + eff.geschw * t + i * 120 + (d - 20) * 2.4
								if angDiffDeg(ang, armAng) <= eff.halb + padDeg then
									penalty += 12000
									hardDanger = true
									reason = reason or "พายุหมุน"
									break
								end
							end
						end
					end
				end
			elseif eff.kind == "Kuppel" and eff.rot then
				local t = math.max(0, serverNow - eff.start)
				local curR = eff.r1 * math.clamp(t / math.max(0.1, eff.dauer), 0.2, 1) + 4
				local dx, dz = px - eff.center.X, pz - eff.center.Z
				local d = math.sqrt(dx * dx + dz * dz)
				if d <= curR then
					penalty += 15000 + (curR - d) * 150
					hardDanger = true
					reason = reason or "โดมแดง"
				end
			elseif eff.kind == "Folgen" then
				local targetPlr = Players:GetPlayerByUserId(eff.userId)
				local tHrp = targetPlr and targetPlr.Character and targetPlr.Character:FindFirstChild("HumanoidRootPart")
				if tHrp then
					if eff.userId ~= player.UserId then
						local d = math.sqrt((px - tHrp.Position.X)^2 + (pz - tHrp.Position.Z)^2)
						if d <= eff.r + 4 then
							penalty += 9500 + (eff.r + 4 - d) * 80
							hardDanger = true
							reason = reason or "วงไล่เพื่อน"
						end
					else
						local d = math.sqrt((px - tHrp.Position.X)^2 + (pz - tHrp.Position.Z)^2)
						if d < 8 then
							penalty += 1200
							reason = reason or "หนีวงตามตัว"
						end
					end
				end
			elseif eff.kind == "Kernstrahl" and typeof(eff.pos) == "Vector3" then
				local d = math.sqrt((px - eff.pos.X)^2 + (pz - eff.pos.Z)^2)
				if d <= (eff.r or 9) + 3 then
					penalty += 11000
					hardDanger = true
					reason = reason or "ลำแสงเจาะ"
				end
			end
		end

		if bossPos and not (hasAlles and #greenZones > 0) then
			local dx, dz = px - bossPos.X, pz - bossPos.Z
			local bDist = math.sqrt(dx * dx + dz * dz)
			if bDist < raidDodge.minBossDist then
				penalty += 4500 + (raidDodge.minBossDist - bDist) * 100
				hardDanger = true
				reason = reason or "บอสประชิด"
			else
				penalty += math.abs(bDist - 34) * 1.5
			end
			if bossLook and bDist > 1 then
				local dotFront = (dx / bDist) * bossLook.X + (dz / bDist) * bossLook.Z
				if dotFront > 0 then
					penalty += dotFront * 45
				else
					penalty -= (-dotFront) * 35
				end
			end
		end

		if not isNoclip and wallOverlap and checkY then
			if #workspace:GetPartBoundsInRadius(Vector3.new(px, checkY, pz), 1.6, wallOverlap) > 0 then
				penalty += 9000
				hardDanger = true
			end
		end

		return penalty, hardDanger, reason
	end

	function raidDodge.computeDesiredPosition(hrpPos)
		local now = os.clock()
		local serverNow = workspace:GetServerTimeNow()
		pruneExpired(now, serverNow)

		local arenaCenter = raidDodge.getArenaCenter()
		local groundY = raidDodge.getGroundY(arenaCenter)
		local bossPos, bossLook = getBossRootAndLook()
		local untrackedReds, untrackedGreens = collectUntrackedEffekteParts()
		local wallOverlap = (not isNoclip) and buildWallOnlyOverlapParams() or nil

		local hasAlles = false
		local hasGreen = false
		for _, z in pairs(raidDodge.zones) do
			if z.stil == "Gruen" then hasGreen = true end
			if type(z.form) == "table" and z.form.Art == "Alles" then hasAlles = true end
		end
		if untrackedGreens and #untrackedGreens > 0 then hasGreen = true end

		local desiredY = groundY + raidDodge.height
		if hasAlles and hasGreen then
			desiredY = groundY + 6
		elseif hasAlles and not hasGreen then
			desiredY = groundY + math.max(raidDodge.height, 42)
		end
		local ceilingY = raidDodge.getCeilingY()
		if ceilingY then
			desiredY = math.min(desiredY, ceilingY)
		end

		local curPenalty, curDanger, curReason = scorePoint(
			hrpPos.X, hrpPos.Z, desiredY, now, serverNow,
			arenaCenter, groundY, bossPos, bossLook, wallOverlap,
			untrackedReds, untrackedGreens
		)

		raidDodge.inDanger = curDanger
		if curDanger then
			raidDodge.activeLabel = "⚠️ หลบ: " .. (curReason or "สกิลบอส")
		elseif hasAlles and hasGreen then
			raidDodge.activeLabel = "🟩 ปลอดภัยในวงเขียว (" .. tostring(math.floor(desiredY - groundY + 0.5)) .. "m)"
		else
			raidDodge.activeLabel = "🟢 ปลอดภัย | สูง " .. tostring(math.floor(desiredY - groundY + 0.5)) .. "m"
		end

		-- ถ้าเปิดบินตามมอนด้วย และจุดบินตามมอนปลอดภัยดี ให้ใช้จุดบินตามมอนได้ (เว้นแต่ต้องเข้าวงเขียวหรือมีอันตราย)
		if isFlyFollow and not curDanger and not (hasAlles and hasGreen) and currentTargetModel and currentAimPart and currentAimPart.Parent then
			local followPos = computeFollowPosition(currentTargetModel, currentAimPart, hrpPos)
			local followY = math.max(followPos.Y, desiredY)
			if ceilingY then followY = math.min(followY, ceilingY) end
			local fPen, fDanger = scorePoint(
				followPos.X, followPos.Z, followY, now, serverNow,
				arenaCenter, groundY, bossPos, bossLook, wallOverlap,
				untrackedReds, untrackedGreens
			)
			if not fDanger and fPen < 500 then
				raidDodge.targetPos = Vector3.new(followPos.X, followY, followPos.Z)
				return raidDodge.targetPos, flySpeed, 2.0
			end
		end

		local needRepick = curDanger
		if not needRepick and raidDodge.targetPos then
			local tPen, tDanger = scorePoint(
				raidDodge.targetPos.X, raidDodge.targetPos.Z, desiredY, now, serverNow,
				arenaCenter, groundY, bossPos, bossLook, wallOverlap,
				untrackedReds, untrackedGreens
			)
			if tDanger or tPen > curPenalty + 200 then
				needRepick = true
			end
		elseif not needRepick then
			-- ถ้าปัจจุบันปลอดภัยแล้ว แค่ปรับระดับความสูงให้ตรง desiredY (หากต่างเกิน 3.5m)
			if math.abs(hrpPos.Y - desiredY) > 3.5 then
				return Vector3.new(hrpPos.X, desiredY, hrpPos.Z), flySpeed, 1.2
			end
			return nil, flySpeed, 1.2
		end

		if needRepick then
			local bestX, bestZ, bestCost = hrpPos.X, hrpPos.Z, math.huge
			local function tryCand(cx, cz)
				local pen = scorePoint(
					cx, cz, desiredY, now, serverNow,
					arenaCenter, groundY, bossPos, bossLook, wallOverlap,
					untrackedReds, untrackedGreens
				)
				local travel = math.sqrt((cx - hrpPos.X)^2 + (cz - hrpPos.Z)^2)
				local cost = pen + travel * 2.2
				if cost < bestCost then
					bestCost = cost
					bestX = cx
					bestZ = cz
				end
			end

			tryCand(hrpPos.X, hrpPos.Z)
			for _, gz in pairs(raidDodge.zones) do
				if gz.stil == "Gruen" and type(gz.form) == "table" and typeof(gz.form.Mitte) == "Vector3" then
					tryCand(gz.form.Mitte.X, gz.form.Mitte.Z)
				end
			end
			if untrackedGreens then
				for _, gp in ipairs(untrackedGreens) do
					tryCand(gp.Position.X, gp.Position.Z)
				end
			end
			if bossPos and bossLook then
				tryCand(bossPos.X - bossLook.X * 32, bossPos.Z - bossLook.Z * 32)
			end
			for _, rad in ipairs({ 12, 22, 34, 48 }) do
				for deg = 0, 330, 30 do
					local ux, uz = dirFromDeg(deg)
					tryCand(hrpPos.X + ux * rad, hrpPos.Z + uz * rad)
				end
			end
			for _, rad in ipairs({ 18, 36, 52, 60 }) do
				for deg = 15, 345, 30 do
					local ux, uz = dirFromDeg(deg)
					tryCand(arenaCenter.X + ux * rad, arenaCenter.Z + uz * rad)
				end
			end

			raidDodge.targetPos = Vector3.new(bestX, desiredY, bestZ)
		end

		local speedBoost = curDanger and math.max(flySpeed, 125) or flySpeed
		return Vector3.new(raidDodge.targetPos.X, desiredY, raidDodge.targetPos.Z), speedBoost, 1.5
	end

	-- ฟัง Event จากเซิร์ฟเวอร์โหมด Raid (GameRemotes.Raid.Ereignis)
	pcall(function()
		local gr = ReplicatedStorage:FindFirstChild("GameRemotes")
		local raidFolder = gr and gr:FindFirstChild("Raid")
		local ereignis = raidFolder and raidFolder:FindFirstChild("Ereignis")
		if ereignis and ereignis:IsA("RemoteEvent") then
			table.insert(connections, ereignis.OnClientEvent:Connect(function(evName, data)
				if type(evName) ~= "string" then return end
				if evName == "Start" then
					raidDodge.clearAll()
					raidDodge.votedThisRound = false
					if type(data) == "table" and type(data.BodenY) == "number" then
						raidDodge.groundY = data.BodenY
					end
				elseif evName == "Aufraeumen" then
					raidDodge.clearAll()
				elseif evName == "Ende" then
					raidDodge.clearAll()
					if raidDodge.autoReplay then
						local waitSec = (type(data) == "table" and data.Ergebnis == "Sieg") and 4.3 or 0.9
						task.delay(waitSec, function()
							if raidDodge.autoReplay then
								raidDodge.firePlayAgain(os.clock())
							end
						end)
					end
				elseif type(data) ~= "table" then
					return
				elseif evName == "Warnung" and data.Id ~= nil then
					raidDodge.zones[data.Id] = {
						id = data.Id,
						stil = data.Stil,
						form = data.Form,
						startAt = os.clock(),
						expiresAt = os.clock() + (tonumber(data.Dauer) or 2.5) + 0.6,
					}
				elseif evName == "Einschlag" and data.Id ~= nil then
					local z = raidDodge.zones[data.Id]
					if z then
						z.expiresAt = math.min(z.expiresAt, os.clock() + 0.28)
					end
				elseif evName == "Weg" and data.Id ~= nil then
					raidDodge.zones[data.Id] = nil
					raidDodge.effects[data.Id] = nil
				elseif evName == "Strahl" and data.Id ~= nil then
					local d = tonumber(data.Dauer) or 6
					raidDodge.effects[data.Id] = {
						kind = "Strahl",
						start = tonumber(data.Start) or workspace:GetServerTimeNow(),
						dauer = d,
						anzahl = tonumber(data.Anzahl) or 1,
						winkel = tonumber(data.Winkel) or 0,
						geschw = tonumber(data.Geschw) or 0,
						r0 = tonumber(data.R0) or 0,
						r1 = tonumber(data.R1) or 80,
						breite = tonumber(data.Breite) or 6,
						expiresAt = os.clock() + d + 0.35,
					}
				elseif evName == "Welle" and data.Id ~= nil then
					local bossPos = getBossRootAndLook()
					local center = bossPos or raidDodge.getArenaCenter()
					local r0 = tonumber(data.R0) or 0
					local r1 = tonumber(data.R1) or 80
					local geschw = math.max(1, tonumber(data.Geschw) or 25)
					local dur = math.abs(r1 - r0) / geschw + 0.5
					raidDodge.effects[data.Id] = {
						kind = "Welle",
						center = center,
						start = tonumber(data.Start) or workspace:GetServerTimeNow(),
						r0 = r0,
						r1 = r1,
						geschw = geschw,
						breite = tonumber(data.Breite) or 5,
						expiresAt = os.clock() + dur,
					}
				elseif evName == "Spirale" and data.Id ~= nil then
					local bossPos = getBossRootAndLook()
					local center = bossPos or raidDodge.getArenaCenter()
					local vor = tonumber(data.Vor) or 0
					local dur = tonumber(data.Dauer) or 6
					raidDodge.effects[data.Id] = {
						kind = "Spirale",
						center = center,
						start = tonumber(data.Start) or workspace:GetServerTimeNow(),
						vor = vor,
						dauer = dur,
						arme = tonumber(data.Arme) or 3,
						r0 = tonumber(data.R0) or 0,
						r1 = tonumber(data.R1) or 80,
						basis = tonumber(data.Basis) or 0,
						geschw = tonumber(data.Geschw) or 0,
						halb = tonumber(data.Halb) or 15,
						expiresAt = os.clock() + vor + dur + 0.35,
					}
				elseif evName == "Kuppel" and data.Id ~= nil then
					local bossPos = getBossRootAndLook()
					local center = bossPos or raidDodge.getArenaCenter()
					local dur = tonumber(data.Dauer) or 6
					raidDodge.effects[data.Id] = {
						kind = "Kuppel",
						center = center,
						start = tonumber(data.Start) or workspace:GetServerTimeNow(),
						dauer = dur,
						r0 = tonumber(data.R0) or 0,
						r1 = tonumber(data.R1) or 60,
						rot = (data.Rot == true),
						expiresAt = os.clock() + dur + 0.4,
					}
				elseif (evName == "KuppelPlatzt" or evName == "KuppelExplosion") and data.Id ~= nil then
					raidDodge.effects[data.Id] = nil
				elseif evName == "Folgen" and data.Id ~= nil then
					local dur = tonumber(data.Dauer) or 4
					raidDodge.effects[data.Id] = {
						kind = "Folgen",
						userId = data.UserId,
						r = tonumber(data.R) or 10,
						expiresAt = os.clock() + dur + 0.35,
					}
				elseif evName == "Kernstrahl" and data.Id ~= nil then
					raidDodge.effects[data.Id] = {
						kind = "Kernstrahl",
						pos = data.Pos,
						r = 9,
						expiresAt = os.clock() + 12,
					}
				elseif evName == "KernstrahlPunkt" and data.Id ~= nil then
					local eff = raidDodge.effects[data.Id]
					if eff then
						eff.pos = data.Pos
					end
				end
			end))
		end

		table.insert(connections, workspace:GetAttributeChangedSignal("RaidZustand"):Connect(function()
			if workspace:GetAttribute("RaidZustand") ~= "Kampf" then
				raidDodge.clearAll()
			end
		end))

		local belohnung = raidFolder and raidFolder:FindFirstChild("Belohnung")
		if belohnung and belohnung:IsA("RemoteEvent") then
			table.insert(connections, belohnung.OnClientEvent:Connect(function()
				if raidDodge.coreMerge and raidDodge.coreMerge.enabled and raidDodge.coreMerge.runOnce then
					task.delay(1.2, function()
						if raidDodge.coreMerge.enabled then
							raidDodge.coreMerge.runOnce(true)
						end
					end)
				end
			end))
		end
	end)
end

do
	local cm = raidDodge.coreMerge

	local function getRaidRemotes()
		local gr = ReplicatedStorage:FindFirstChild("GameRemotes")
		local rf = gr and gr:FindFirstChild("Raid")
		if not rf then return nil, nil end
		return rf:FindFirstChild("Holen"), rf:FindFirstChild("Shop")
	end

	local function countByTier(stand)
		local counts = {}
		for t = 1, 8 do counts[t] = 0 end
		local total = 0
		if type(stand) == "table" and type(stand.Kerne) == "table" then
			for _, k in ipairs(stand.Kerne) do
				local t = tonumber(k.Tier) or 1
				counts[t] = (counts[t] or 0) + 1
				total += 1
			end
		end
		return counts, total
	end

	function cm.updateUi()
		local stand = cm.lastStand
		local counts, total = countByTier(stand)
		local marken = stand and tonumber(stand.Marken) or nil

		if ui.coreSummaryLabel then
			if stand then
				ui.coreSummaryLabel.Text = string.format("💎 Marks: %s | 🔮 Core: %d ชิ้น", tostring(marken or 0), total)
			else
				ui.coreSummaryLabel.Text = "💎 Marks: - | 🔮 Core: - (กด 🔄 เพื่อโหลด)"
			end
		end
		if ui.coreTargetLabel then
			ui.coreTargetLabel.Text = "T" .. tostring(cm.maxTier)
		end

		for t = 1, 7 do
			local btn = ui.coreTierBtns and ui.coreTierBtns[t]
			if btn then
				local on = (cm.selectedTiers[tostring(t)] == true)
				local cnt = counts[t] or 0
				local merges = math.floor(cnt / 3)
				local cntStr = stand and string.format("%d (%dคู่3)", cnt, merges) or "-"
				btn.Text = string.format("%s T%d→T%d\n%s\n%d💎", on and "✓" or "✕", t, t + 1, cntStr, 4 + 2 * t)
				btn.BackgroundColor3 = on and Color3.fromRGB(76, 56, 138) or Color3.fromRGB(34, 38, 50)
				btn.TextColor3 = on and Color3.fromRGB(245, 240, 255) or Color3.fromRGB(145, 152, 170)
			end
		end
		if ui.coreTier8Badge then
			ui.coreTier8Badge.Text = stand and string.format("👑 T8 (ตัน)\nมี: %d ชิ้น", counts[8] or 0) or "👑 T8 (ตัน)\nมี: -"
		end

		if ui.coreMergeToggleBtn then
			ui.coreMergeToggleBtn.BackgroundColor3 = cm.enabled and Color3.fromRGB(95, 58, 170) or Color3.fromRGB(48, 52, 65)
			ui.coreMergeToggleBtn.Text = cm.enabled and "🔮 รวม Core: เปิด" or "🔮 รวม Core: ปิด"
		end
		if ui.coreAutoBtn then
			ui.coreAutoBtn.BackgroundColor3 = cm.enabled and Color3.fromRGB(95, 58, 170) or Color3.fromRGB(48, 52, 65)
			ui.coreAutoBtn.Text = cm.enabled and "🔄 ออโต้รวม: เปิด" or "🔄 ออโต้รวม: ปิด"
		end
		if ui.coreMergeNowBtn then
			if cm.busy then
				ui.coreMergeNowBtn.BackgroundColor3 = Color3.fromRGB(185, 65, 65)
				ui.coreMergeNowBtn.Text = "⏹️ หยุดรวม"
			else
				ui.coreMergeNowBtn.BackgroundColor3 = Color3.fromRGB(45, 145, 105)
				ui.coreMergeNowBtn.Text = "⚡ รวมทันที"
			end
		end
		if ui.coreStatusBox then
			ui.coreStatusBox.Text = cm.statusText
		end
	end

	function cm.setStatus(msg, color)
		cm.statusText = msg
		if ui.coreStatusBox then
			ui.coreStatusBox.Text = msg
			if color then ui.coreStatusBox.TextColor3 = color end
		end
	end

	function cm.refreshAsync()
		task.spawn(function()
			local holen = getRaidRemotes()
			if not holen then
				cm.setStatus("⚠️ ไม่พบรีโมต GameRemotes.Raid.Holen", Color3.fromRGB(255, 165, 110))
				return
			end
			local ok, res = pcall(holen.InvokeServer, holen)
			if ok and type(res) == "table" and res.Stand then
				cm.lastStand = res.Stand
				cm.updateUi()
			else
				cm.setStatus("⚠️ โหลดข้อมูล Core ไม่สำเร็จ", Color3.fromRGB(255, 150, 120))
			end
		end)
	end

	function cm.setMaxTier(val)
		cm.maxTier = math.clamp(math.floor(val), 2, 8)
		for t = 1, 7 do
			cm.selectedTiers[tostring(t)] = (t < cm.maxTier)
		end
		cm.updateUi()
		saveConfig()
	end

	function cm.toggleTier(t)
		local key = tostring(t)
		cm.selectedTiers[key] = not (cm.selectedTiers[key] == true)
		cm.updateUi()
		saveConfig()
	end

	function cm.clearTiers()
		for t = 1, 7 do
			cm.selectedTiers[tostring(t)] = false
		end
		cm.updateUi()
		saveConfig()
	end

	function cm.setAutoState(enabled)
		cm.enabled = enabled
		cm.updateUi()
		updateFloatStroke()
		saveConfig()
		if cm.enabled and not cm.busy then
			cm.runOnce(true)
		end
	end

	function cm.runOnce(isAuto)
		if cm.busy then return end
		cm.busy = true
		cm.cancelRequested = false
		cm.updateUi()

		task.spawn(function()
			local holen, shop = getRaidRemotes()
			if not holen or not shop then
				cm.setStatus("⚠️ ไม่พบรีโมต Raid.Holen / Raid.Shop", Color3.fromRGB(255, 150, 120))
				cm.busy = false
				cm.updateUi()
				return
			end

			local okH, resH = pcall(holen.InvokeServer, holen)
			if not okH or type(resH) ~= "table" or type(resH.Stand) ~= "table" then
				if not isAuto then
					cm.setStatus("⚠️ ดึงรายการ Core จากเซิร์ฟเวอร์ไม่ได้", Color3.fromRGB(255, 150, 120))
				end
				cm.busy = false
				cm.updateUi()
				return
			end

			local stand = resH.Stand
			cm.lastStand = stand
			cm.updateUi()

			local mergedTotal = 0
			local lastGot = "-"
			local stopErr = nil

			for tier = 1, 7 do
				if cm.cancelRequested then
					stopErr = "หยุดโดยผู้ใช้"
					break
				end
				if isAuto and not cm.enabled then
					break
				end
				if cm.selectedTiers[tostring(tier)] == true then
					local cost = 4 + 2 * tier
					while true do
						if cm.cancelRequested or (isAuto and not cm.enabled) then
							break
						end
						local marken = tonumber(stand.Marken) or 0
						local ids = {}
						if type(stand.Kerne) == "table" then
							for _, k in ipairs(stand.Kerne) do
								if tonumber(k.Tier) == tier and k.Id ~= nil then
									table.insert(ids, k.Id)
									if #ids == 3 then break end
								end
							end
						end
						if #ids < 3 then
							break
						end
						if marken < cost then
							stopErr = string.format("Raid Marks ไม่พอสำหรับ T%d (ต้องใช้ %d, มี %d)", tier, cost, marken)
							break
						end

						cm.setStatus(string.format("🔮 กำลังรวม T%d→T%d (ครั้งที่ %d)...", tier, tier + 1, mergedTotal + 1), Color3.fromRGB(185, 165, 255))
						local mOk, mRes = pcall(shop.InvokeServer, shop, { Aktion = "Mergen", Ids = ids })
						if not mOk or type(mRes) ~= "table" then
							stopErr = "ส่งคำสั่งรวม Core ไม่สำเร็จ"
							break
						end
						if mRes.Stand then
							stand = mRes.Stand
							cm.lastStand = stand
						end
						if not mRes.Kern then
							stopErr = tostring(mRes.Fehler or "เซิร์ฟเวอร์ปฏิเสธการรวม")
							break
						end

						mergedTotal += 1
						lastGot = string.format("T%d %s", tonumber(mRes.Kern.Tier) or (tier + 1), tostring(mRes.Kern.Stat or "?"))
						cm.setStatus(string.format("✅ รวมแล้ว %d ครั้ง | ล่าสุด: %s", mergedTotal, lastGot), Color3.fromRGB(130, 245, 170))
						cm.updateUi()
						task.wait(0.08)
					end
					if stopErr then break end
				end
			end

			if stopErr then
				cm.setStatus(string.format("⚠️ %s (รวมไป %d ครั้ง)", stopErr, mergedTotal), Color3.fromRGB(255, 195, 105))
			elseif mergedTotal > 0 then
				cm.setStatus(string.format("✅ เสร็จสิ้น: รวม %d ครั้ง | ล่าสุด: %s | Marks เหลือ %s", mergedTotal, lastGot, tostring(stand.Marken or 0)), Color3.fromRGB(130, 245, 170))
			elseif not isAuto then
				cm.setStatus("ℹ️ ไม่มี Tier ที่เลือกที่มีครบ 3 ชิ้น", Color3.fromRGB(175, 210, 245))
			else
				cm.setStatus("🔄 ออโต้เปิดอยู่: รอ Core ครบ 3 ชิ้นใน Tier ที่เลือก", Color3.fromRGB(165, 215, 235))
			end

			cm.busy = false
			cm.cancelRequested = false
			cm.updateUi()
		end)
	end
end

local function setFollowDist(val)
	followDist = math.clamp(math.floor(val), MIN_FOLLOW_DIST, MAX_FOLLOW_DIST)
	ui.followDistLabel.Text = tostring(followDist) .. "m"
	saveConfig()
end

local function setFollowHeight(val)
	followHeight = math.clamp(math.floor(val), MIN_FOLLOW_HEIGHT, MAX_FOLLOW_HEIGHT)
	ui.followHeightLabel.Text = tostring(followHeight) .. "m"
	saveConfig()
end

local function setRapidFireState(enabled)
	isRapidFire = enabled
	syncBlasterHooks()
	local ab = getActiveBlaster()
	if isRapidFire then
		ui.rapidToggleBtn.BackgroundColor3 = Color3.fromRGB(215, 105, 30)
		ui.rapidToggleBtn.Text = "🔥 ยิงรัว (Rapid): เปิด"
		if ab and ab.blaster then
			applyRapidRofToBlaster(ab.blaster, true)
		end
	else
		ui.rapidToggleBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		ui.rapidToggleBtn.Text = "🔥 ยิงรัว (Rapid): ปิด"
		restoreAllRateOfFire()
	end
	updateFloatStroke()
	saveConfig()
end

local function setRapidMult(val)
	rapidMult = math.clamp(math.floor(val), MIN_RAPID, MAX_RAPID)
	ui.rapidMultLabel.Text = tostring(rapidMult) .. "x"
	saveConfig()
end

local function setInstantReloadState(enabled)
	isInstantReload = enabled
	syncBlasterHooks()
	local ab = getActiveBlaster()
	if isInstantReload then
		ui.instantReloadBtn.BackgroundColor3 = Color3.fromRGB(220, 150, 35)
		ui.instantReloadBtn.Text = "⚡ รีโหลดทันที: เปิด"
		if ab and ab.blaster then
			applyInstantReloadToBlaster(ab.blaster, true)
		end
	else
		ui.instantReloadBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		ui.instantReloadBtn.Text = "⚡ รีโหลดทันที: ปิด"
		restoreAllReloadTimes()
	end
	updateFloatStroke()
	saveConfig()
end

local function setNoSpreadState(enabled)
	isNoSpread = enabled
	local ab = getActiveBlaster()
	if isNoSpread then
		ui.noSpreadBtn.BackgroundColor3 = Color3.fromRGB(45, 155, 125)
		ui.noSpreadBtn.Text = "🎯 ไม่กระจาย: เปิด"
		if ab and ab.blaster then
			applyNoSpreadToBlaster(ab.blaster, true)
		end
	else
		ui.noSpreadBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		ui.noSpreadBtn.Text = "🎯 ไม่กระจาย: ปิด"
		restoreAllSpreads()
	end
	saveConfig()
end

local function setNoRecoilState(enabled)
	isNoRecoil = enabled
	syncBlasterHooks()
	local ab = getActiveBlaster()
	if isNoRecoil then
		ui.noRecoilBtn.BackgroundColor3 = Color3.fromRGB(45, 155, 125)
		ui.noRecoilBtn.Text = "🔫 ลดแรงดีด: เปิด"
		if ab and ab.blaster then
			applyNoRecoilToBlaster(ab.blaster, true)
		end
	else
		ui.noRecoilBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		ui.noRecoilBtn.Text = "🔫 ลดแรงดีด: ปิด"
		restoreAllRecoils()
	end
	saveConfig()
end

local function setMultishotState(enabled)
	isMultishot = enabled
	local ab = getActiveBlaster()
	if isMultishot then
		ui.multishotBtn.BackgroundColor3 = Color3.fromRGB(185, 95, 45)
		ui.multishotBtn.Text = "💥 ยิงหลายนัด: เปิด"
		if ab and ab.blaster then
			applyMultishotToBlaster(ab.blaster, true)
		end
	else
		ui.multishotBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		ui.multishotBtn.Text = "💥 ยิงหลายนัด: ปิด"
		restoreAllMultishots()
	end
	saveConfig()
end

local function setMultishotCount(val)
	multishotCount = math.clamp(math.floor(val), MULTISHOT_CFG.min, MULTISHOT_CFG.max)
	ui.multishotCountLabel.Text = tostring(multishotCount) .. " นัด"
	if isMultishot then
		local ab = getActiveBlaster()
		if ab and ab.blaster then
			applyMultishotToBlaster(ab.blaster, true)
		end
	end
	saveConfig()
end

local function setChainAllState(enabled)
	isChainAll = enabled
	syncBlasterHooks()
	if isChainAll then
		ui.chainAllBtn.BackgroundColor3 = Color3.fromRGB(30, 145, 195)
		ui.chainAllBtn.Text = "⚡ ชิ่งทุกตัว (330): เปิด"
	else
		ui.chainAllBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		ui.chainAllBtn.Text = "⚡ ชิ่งทุกตัว (330): ปิด"
	end
	updateFloatStroke()
	saveConfig()
end

local function setAutoReplayState(enabled)
	isAutoReplay = enabled
	if isAutoReplay then
		ui.autoReplayBtn.BackgroundColor3 = Color3.fromRGB(50, 155, 95)
		ui.autoReplayBtn.Text = "🔁 เล่นซ้ำ เวฟ: เปิด"
	else
		ui.autoReplayBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		ui.autoReplayBtn.Text = "🔁 เล่นซ้ำ เวฟ: ปิด"
	end
	updateFloatStroke()
	saveConfig()
end

do
	local tr = skipLimitCfg.targetReplay
	function tr.setState(enabled)
		tr.enabled = enabled
		if not enabled then
			tr.lettingDie = false
			tr.sawRoundEnd = false
			tr.lastTriggeredWave = 0
		end
		if tr.enabled then
			ui.targetReplayBtn.BackgroundColor3 = Color3.fromRGB(190, 75, 95)
			ui.targetReplayBtn.Text = "🎯 จบเวฟเล่นซ้ำ: เปิด"
		else
			ui.targetReplayBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
			ui.targetReplayBtn.Text = "🎯 จบเวฟเล่นซ้ำ: ปิด"
		end
		saveConfig()
	end

	function tr.setWave(val)
		tr.targetWave = math.clamp(math.floor(val), tr.min, tr.max)
		if ui.targetWaveInput then
			ui.targetWaveInput.Text = tostring(tr.targetWave)
		end
		saveConfig()
	end

	function tr.step(now)
		if not tr.enabled then
			if tr.lettingDie then
				tr.lettingDie = false
				tr.sawRoundEnd = false
				tr.lastTriggeredWave = 0
			end
			return
		end

		local zustand = workspace:GetAttribute("RundeZustand")
		if zustand == nil then
			tr.lettingDie = false
			tr.sawRoundEnd = false
			tr.lastTriggeredWave = 0
			return
		end

		local wNow = tonumber(workspace:GetAttribute("RundeWelle")) or 0
		if tr.lettingDie then
			if zustand == "Verloren" or zustand == "Gewonnen" or isReplayScreenOpen() then
				tr.sawRoundEnd = true
				return
			end
			if (tr.sawRoundEnd and zustand ~= "Verloren" and zustand ~= "Gewonnen")
				or (wNow > 0 and wNow < tr.targetWave and wNow < tr.lastTriggeredWave) then
				tr.lettingDie = false
				tr.sawRoundEnd = false
				tr.lastTriggeredWave = 0
				return
			end
			stopAutoBlaster()
			if zustand == "Pause" and workspace:GetAttribute("RundeGongStumm") == false and (now - tr.lastGongSkipAt >= 1.2) then
				local gong = getNearestGong()
				local gr = ReplicatedStorage:FindFirstChild("GameRemotes")
				local runde = gr and gr:FindFirstChild("Runde")
				local gongRemote = runde and runde:FindFirstChild("GongTreffer")
				if gong and gongRemote then
					tr.lastGongSkipAt = now
					lastSkipAt = now
					pcall(function() gongRemote:FireServer(gong, "Taste") end)
				end
			end
			return
		end

		if zustand == "Verloren" or zustand == "Gewonnen" or isReplayScreenOpen() then
			return
		end
		if wNow < tr.targetWave then
			return
		end

		local wFrom = tonumber(workspace:GetAttribute("RundeWelleVon"))
		local gesamt = tonumber(workspace:GetAttribute("RundeGegnerGesamt")) or 0
		local besiegt = tonumber(workspace:GetAttribute("RundeGegnerBesiegt")) or 0
		local bossOffen = tonumber(workspace:GetAttribute("RundeBossOffen")) or 0
		local waveCleared = (zustand == "Pause")
			or (wFrom ~= nil and wFrom > tr.targetWave)
			or (wNow > tr.targetWave and wFrom == nil)
			or (wNow == tr.targetWave and countAliveMonsters() == 0 and bossOffen <= 0 and gesamt > 0 and besiegt >= gesamt)

		if waveCleared then
			tr.lettingDie = true
			tr.sawRoundEnd = false
			tr.lastTriggeredWave = wNow
			stopAutoBlaster()
		end
	end
end

local antiAfkConn = nil
local disabledIdleConns = {}
local lastAntiAfkPulse = 0

local function pulseAntiAfk()
	lastAntiAfkPulse = os.clock()
	pcall(function()
		local vu = VirtualUser or game:GetService("VirtualUser")
		if vu then
			vu:CaptureController()
			vu:ClickButton2(Vector2.new())
		end
	end)
end

local function restoreIdleConnections()
	for _, conn in ipairs(disabledIdleConns) do
		pcall(function()
			conn:Enable()
		end)
	end
	table.clear(disabledIdleConns)
end

local function setAntiAfkState(enabled)
	isAntiAfk = enabled
	if isAntiAfk then
		ui.antiAfkBtn.BackgroundColor3 = Color3.fromRGB(45, 165, 120)
		ui.antiAfkBtn.Text = "🛡️ Anti-AFK (กันหลุด): เปิด"
		if not antiAfkConn and player and player.Idled then
			antiAfkConn = player.Idled:Connect(pulseAntiAfk)
		end
		if type(getconnections) == "function" and player and player.Idled then
			pcall(function()
				for _, conn in ipairs(getconnections(player.Idled)) do
					if conn.Enabled and conn.Function ~= pulseAntiAfk then
						pcall(function() conn:Disable() end)
						table.insert(disabledIdleConns, conn)
					end
				end
			end)
		end
		pulseAntiAfk()
	else
		ui.antiAfkBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		ui.antiAfkBtn.Text = "🛡️ Anti-AFK (กันหลุด): ปิด"
		if antiAfkConn then
			pcall(function() antiAfkConn:Disconnect() end)
			antiAfkConn = nil
		end
		restoreIdleConnections()
	end
	saveConfig()
end

local function setHitboxState(enabled)
	isHitboxExpand = enabled
	syncBlasterHooks()
	if isHitboxExpand then
		ui.hitboxToggleBtn.BackgroundColor3 = Color3.fromRGB(205, 65, 65)
		ui.hitboxToggleBtn.Text = "📦 Hitbox มอน: เปิด"
		syncMonsterHitboxes()
	else
		ui.hitboxToggleBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		ui.hitboxToggleBtn.Text = "📦 Hitbox มอน: ปิด"
		clearAllHitboxes()
	end
	updateFloatStroke()
	saveConfig()
end

local function setHitboxSize(val)
	hitboxSize = math.clamp(math.floor(val), MIN_HITBOX, MAX_HITBOX)
	ui.hitboxSizeLabel.Text = tostring(hitboxSize)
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
		ui.noclipBtn.BackgroundColor3 = Color3.fromRGB(185, 100, 35)
		ui.noclipBtn.Text = "👻 บินทะลุกำแพง (Noclip): เปิด"
	else
		ui.noclipBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		ui.noclipBtn.Text = "👻 บินทะลุกำแพง (Noclip): ปิด"
		restoreNoclip()
	end
	saveConfig()
end

local function applyConfigTable(cfg)
	if type(cfg) ~= "table" then return end
	suppressSave = true
	pcall(function()
		if type(cfg.activeTab) == "string" then selectTab(cfg.activeTab) end
		if type(cfg.flySpeed) == "number" then setFlySpeed(cfg.flySpeed) end
		if type(cfg.followDist) == "number" then setFollowDist(cfg.followDist) end
		if type(cfg.followHeight) == "number" then setFollowHeight(cfg.followHeight) end
		if type(cfg.rapidMult) == "number" then setRapidMult(cfg.rapidMult) end
		if type(cfg.multishotCount) == "number" then setMultishotCount(cfg.multishotCount) end
		if type(cfg.hitboxSize) == "number" then setHitboxSize(cfg.hitboxSize) end
		if type(cfg.targetPriority) == "string" then
			targetPriority = cfg.targetPriority
			updatePriorityUi()
		end
		if type(cfg.autoSkipMode) == "string" then setAutoSkipMode(cfg.autoSkipMode) end
		if type(cfg.skipStackCount) == "number" then setSkipStackCount(cfg.skipStackCount) end
		if type(cfg.isSkipLimit) == "boolean" then setSkipLimitState(cfg.isSkipLimit) end
		if type(cfg.skipMonsterLimit) == "number" then setSkipMonsterLimit(cfg.skipMonsterLimit) end
		if type(cfg.isNoclip) == "boolean" then isNoclip = cfg.isNoclip; updateNoclipUi() end
		if type(cfg.isWallbang) == "boolean" then setWallbangState(cfg.isWallbang) end
		if type(cfg.isHitboxExpand) == "boolean" then setHitboxState(cfg.isHitboxExpand) end
		if type(cfg.isChainAll) == "boolean" then setChainAllState(cfg.isChainAll) end
		if type(cfg.isRapidFire) == "boolean" then setRapidFireState(cfg.isRapidFire) end
		if type(cfg.isInstantReload) == "boolean" then setInstantReloadState(cfg.isInstantReload) end
		if type(cfg.isNoSpread) == "boolean" then setNoSpreadState(cfg.isNoSpread) end
		if type(cfg.isNoRecoil) == "boolean" then setNoRecoilState(cfg.isNoRecoil) end
		if type(cfg.isMultishot) == "boolean" then setMultishotState(cfg.isMultishot) end
		if type(cfg.isAutoReplay) == "boolean" then setAutoReplayState(cfg.isAutoReplay) end
		if type(cfg.targetReplayWave) == "number" then skipLimitCfg.targetReplay.setWave(cfg.targetReplayWave) end
		if type(cfg.isTargetWaveReplay) == "boolean" then skipLimitCfg.targetReplay.setState(cfg.isTargetWaveReplay) end
		if type(cfg.isRaidReplay) == "boolean" then raidDodge.setAutoReplayState(cfg.isRaidReplay) end
		if type(cfg.mergeMaxTier) == "number" then raidDodge.coreMerge.maxTier = math.clamp(math.floor(cfg.mergeMaxTier), 2, 8) end
		if type(cfg.mergeCoreTiers) == "table" then
			for t = 1, 7 do
				local k = tostring(t)
				if type(cfg.mergeCoreTiers[k]) == "boolean" then
					raidDodge.coreMerge.selectedTiers[k] = cfg.mergeCoreTiers[k]
				end
			end
		end
		if type(cfg.isAutoMergeCore) == "boolean" then
			raidDodge.coreMerge.setAutoState(cfg.isAutoMergeCore)
		else
			raidDodge.coreMerge.updateUi()
		end
		if type(cfg.isAntiAfk) == "boolean" then setAntiAfkState(cfg.isAntiAfk) end
		if type(cfg.isAimLock) == "boolean" then setAimLockState(cfg.isAimLock) end
		if type(cfg.isFlyFollow) == "boolean" then setFlyFollowState(cfg.isFlyFollow) end
		if type(cfg.raidDodgeHeight) == "number" then raidDodge.setHeight(cfg.raidDodgeHeight) end
		if type(cfg.isRaidDodge) == "boolean" then raidDodge.setState(cfg.isRaidDodge) end
		if type(cfg.isFlying) == "boolean" then setFlyState(cfg.isFlying) end
		if type(cfg.isAutoShoot) == "boolean" then setAutoShootState(cfg.isAutoShoot) end
		if type(cfg.mainPos) == "table" and #cfg.mainPos == 4 then
			ui.mainFrame.Position = UDim2.new(cfg.mainPos[1], cfg.mainPos[2], cfg.mainPos[3], cfg.mainPos[4])
		end
		if type(cfg.floatPos) == "table" and #cfg.floatPos == 4 then
			ui.floatBtn.Position = UDim2.new(cfg.floatPos[1], cfg.floatPos[2], cfg.floatPos[3], cfg.floatPos[4])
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
		activeTab = "Combat",
		isFlying = false,
		isAutoShoot = false,
		isAimLock = false,
		isWallbang = false,
		isNoclip = false,
		autoSkipMode = "Off",
		skipStackCount = 7,
		isSkipLimit = false,
		skipMonsterLimit = 100,
		isRapidFire = false,
		rapidMult = 20,
		isInstantReload = false,
		isNoSpread = false,
		isNoRecoil = false,
		isMultishot = false,
		multishotCount = 8,
		isFlyFollow = false,
		followDist = 25,
		followHeight = 15,
		isRaidDodge = false,
		raidDodgeHeight = 24,
		isChainAll = false,
		isAutoReplay = false,
		isTargetWaveReplay = false,
		targetReplayWave = 30,
		isRaidReplay = false,
		isAutoMergeCore = false,
		mergeMaxTier = 8,
		mergeCoreTiers = { ["1"] = true, ["2"] = true, ["3"] = true, ["4"] = true, ["5"] = true, ["6"] = true, ["7"] = true },
		isAntiAfk = true,
		targetPriority = "BaseNearest",
		isHitboxExpand = false,
		hitboxSize = 14,
		flySpeed = 60,
	})
	saveConfig(true)
end

-- เชื่อมต่อปุ่มแท็บและปุ่มควบคุม
ui.tabCombatBtn.MouseButton1Click:Connect(function() selectTab("Combat") end)
ui.tabFlyBtn.MouseButton1Click:Connect(function() selectTab("Fly") end)
ui.tabSystemBtn.MouseButton1Click:Connect(function() selectTab("System") end)

ui.flyToggleBtn.MouseButton1Click:Connect(function() setFlyState(not isFlying) end)
ui.shootToggleBtn.MouseButton1Click:Connect(function() setAutoShootState(not isAutoShoot) end)

ui.aimToggleBtn.MouseButton1Click:Connect(function() setAimLockState(not isAimLock) end)
ui.wallbangBtn.MouseButton1Click:Connect(function() setWallbangState(not isWallbang) end)
ui.rapidToggleBtn.MouseButton1Click:Connect(function() setRapidFireState(not isRapidFire) end)
ui.minusRapidBtn.MouseButton1Click:Connect(function() setRapidMult(rapidMult - RAPID_STEP) end)
ui.rapidMultLabel.MouseButton1Click:Connect(function() setRapidMult(rapidMult >= MAX_RAPID and 20 or MAX_RAPID) end)
ui.plusRapidBtn.MouseButton1Click:Connect(function() setRapidMult(rapidMult + RAPID_STEP) end)
ui.chainAllBtn.MouseButton1Click:Connect(function() setChainAllState(not isChainAll) end)
ui.instantReloadBtn.MouseButton1Click:Connect(function() setInstantReloadState(not isInstantReload) end)
ui.noSpreadBtn.MouseButton1Click:Connect(function() setNoSpreadState(not isNoSpread) end)
ui.noRecoilBtn.MouseButton1Click:Connect(function() setNoRecoilState(not isNoRecoil) end)
ui.multishotBtn.MouseButton1Click:Connect(function() setMultishotState(not isMultishot) end)
ui.minusMultishotBtn.MouseButton1Click:Connect(function() setMultishotCount(multishotCount - MULTISHOT_CFG.step) end)
ui.plusMultishotBtn.MouseButton1Click:Connect(function() setMultishotCount(multishotCount + MULTISHOT_CFG.step) end)
ui.hitboxToggleBtn.MouseButton1Click:Connect(function() setHitboxState(not isHitboxExpand) end)
ui.minusHitboxBtn.MouseButton1Click:Connect(function() setHitboxSize(hitboxSize - HITBOX_STEP) end)
ui.plusHitboxBtn.MouseButton1Click:Connect(function() setHitboxSize(hitboxSize + HITBOX_STEP) end)
ui.prioBaseBtn.MouseButton1Click:Connect(function() targetPriority = "BaseNearest"; updatePriorityUi(); saveConfig() end)
ui.prioBossBtn.MouseButton1Click:Connect(function() targetPriority = "BossFirst"; updatePriorityUi(); saveConfig() end)
ui.prioNormBtn.MouseButton1Click:Connect(function() targetPriority = "NormalFirst"; updatePriorityUi(); saveConfig() end)
ui.prioNearBtn.MouseButton1Click:Connect(function() targetPriority = "Nearest"; updatePriorityUi(); saveConfig() end)

ui.noclipBtn.MouseButton1Click:Connect(function() isNoclip = not isNoclip; updateNoclipUi() end)
ui.followToggleBtn.MouseButton1Click:Connect(function() setFlyFollowState(not isFlyFollow) end)
ui.minusFollowBtn.MouseButton1Click:Connect(function() setFollowDist(followDist - FOLLOW_DIST_STEP) end)
ui.plusFollowBtn.MouseButton1Click:Connect(function() setFollowDist(followDist + FOLLOW_DIST_STEP) end)
ui.minusFollowHeightBtn.MouseButton1Click:Connect(function() setFollowHeight(followHeight - FOLLOW_HEIGHT_STEP) end)
ui.plusFollowHeightBtn.MouseButton1Click:Connect(function() setFollowHeight(followHeight + FOLLOW_HEIGHT_STEP) end)
ui.raidDodgeBtn.MouseButton1Click:Connect(function() raidDodge.setState(not raidDodge.enabled) end)
ui.minusRaidHeightBtn.MouseButton1Click:Connect(function() raidDodge.setHeight(raidDodge.height - raidDodge.heightStep) end)
ui.plusRaidHeightBtn.MouseButton1Click:Connect(function() raidDodge.setHeight(raidDodge.height + raidDodge.heightStep) end)
for presetVal, btn in pairs(ui.presetBtns) do
	btn.MouseButton1Click:Connect(function() setFlySpeed(presetVal) end)
end
ui.minusSpeedBtn.MouseButton1Click:Connect(function() setFlySpeed(flySpeed - SPEED_STEP) end)
ui.plusSpeedBtn.MouseButton1Click:Connect(function() setFlySpeed(flySpeed + SPEED_STEP) end)
ui.downHeightBtn.MouseButton1Click:Connect(function() adjustAltitude(-HEIGHT_STEP) end)
ui.upHeightBtn.MouseButton1Click:Connect(function() adjustAltitude(HEIGHT_STEP) end)

ui.autoSkipBtn.MouseButton1Click:Connect(cycleAutoSkipMode)
ui.minusStackBtn.MouseButton1Click:Connect(function() setSkipStackCount(skipLimitCfg.stackCount - 1) end)
ui.plusStackBtn.MouseButton1Click:Connect(function() setSkipStackCount(skipLimitCfg.stackCount + 1) end)
ui.skipLimitBtn.MouseButton1Click:Connect(function() setSkipLimitState(not skipLimitCfg.enabled) end)
ui.minusSkipLimitBtn.MouseButton1Click:Connect(function() setSkipMonsterLimit(skipLimitCfg.maxMonsters - skipLimitCfg.step) end)
ui.plusSkipLimitBtn.MouseButton1Click:Connect(function() setSkipMonsterLimit(skipLimitCfg.maxMonsters + skipLimitCfg.step) end)
ui.skipLimitInput.FocusLost:Connect(function()
	local n = tonumber(ui.skipLimitInput.Text)
	if n then
		setSkipMonsterLimit(n)
	else
		ui.skipLimitInput.Text = tostring(skipLimitCfg.maxMonsters)
	end
end)
ui.autoReplayBtn.MouseButton1Click:Connect(function() setAutoReplayState(not isAutoReplay) end)
ui.raidReplayBtn.MouseButton1Click:Connect(function() raidDodge.setAutoReplayState(not raidDodge.autoReplay) end)
ui.targetReplayBtn.MouseButton1Click:Connect(function() skipLimitCfg.targetReplay.setState(not skipLimitCfg.targetReplay.enabled) end)
ui.minusTargetWaveBtn.MouseButton1Click:Connect(function() skipLimitCfg.targetReplay.setWave(skipLimitCfg.targetReplay.targetWave - skipLimitCfg.targetReplay.step) end)
ui.plusTargetWaveBtn.MouseButton1Click:Connect(function() skipLimitCfg.targetReplay.setWave(skipLimitCfg.targetReplay.targetWave + skipLimitCfg.targetReplay.step) end)
ui.targetWaveInput.FocusLost:Connect(function()
	local n = tonumber(ui.targetWaveInput.Text)
	if n then
		skipLimitCfg.targetReplay.setWave(n)
	else
		ui.targetWaveInput.Text = tostring(skipLimitCfg.targetReplay.targetWave)
	end
end)
ui.antiAfkBtn.MouseButton1Click:Connect(function() setAntiAfkState(not isAntiAfk) end)
ui.saveConfigBtn.MouseButton1Click:Connect(function() saveConfig(true) end)
ui.resetConfigBtn.MouseButton1Click:Connect(resetConfig)
ui.bagBtn.MouseButton1Click:Connect(function()
	ui.bagFrame.Visible = not ui.bagFrame.Visible
	if ui.bagFrame.Visible then
		ui.refreshAttachmentBag()
	end
end)
ui.coreMergeToggleBtn.MouseButton1Click:Connect(function()
	raidDodge.coreMerge.setAutoState(not raidDodge.coreMerge.enabled)
end)
ui.coreMergePanelBtn.MouseButton1Click:Connect(function()
	ui.coreFrame.Visible = not ui.coreFrame.Visible
	if ui.coreFrame.Visible then
		raidDodge.coreMerge.updateUi()
		raidDodge.coreMerge.refreshAsync()
	end
end)
ui.coreRefreshBtn.MouseButton1Click:Connect(function() raidDodge.coreMerge.refreshAsync() end)
ui.coreCloseBtn.MouseButton1Click:Connect(function() ui.coreFrame.Visible = false end)
ui.coreTargetMinusBtn.MouseButton1Click:Connect(function() raidDodge.coreMerge.setMaxTier(raidDodge.coreMerge.maxTier - 1) end)
ui.coreTargetPlusBtn.MouseButton1Click:Connect(function() raidDodge.coreMerge.setMaxTier(raidDodge.coreMerge.maxTier + 1) end)
ui.coreSelectMaxBtn.MouseButton1Click:Connect(function() raidDodge.coreMerge.setMaxTier(raidDodge.coreMerge.maxTier) end)
ui.coreClearBtn.MouseButton1Click:Connect(function() raidDodge.coreMerge.clearTiers() end)
for t = 1, 7 do
	ui.coreTierBtns[t].MouseButton1Click:Connect(function() raidDodge.coreMerge.toggleTier(t) end)
end
ui.coreAutoBtn.MouseButton1Click:Connect(function()
	raidDodge.coreMerge.setAutoState(not raidDodge.coreMerge.enabled)
end)
ui.coreMergeNowBtn.MouseButton1Click:Connect(function()
	if raidDodge.coreMerge.busy then
		raidDodge.coreMerge.cancelRequested = true
	else
		raidDodge.coreMerge.runOnce(false)
	end
end)

pcall(function()
	local gr = ReplicatedStorage:FindFirstChild("GameRemotes")
	local wr = gr and gr:FindFirstChild("Weapons")
	local upd = wr and wr:FindFirstChild("InventoryUpdated")
	if upd and upd:IsA("RemoteEvent") then
		table.insert(connections, upd.OnClientEvent:Connect(function()
			if ui.bagFrame and ui.bagFrame.Visible and ui.refreshAttachmentBag then
				ui.refreshAttachmentBag()
			end
		end))
	end
end)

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
	ui.mainFrame.Visible = not ui.mainFrame.Visible
end

ui.closeBtn.MouseButton1Click:Connect(toggleMenu)
enableDrag(ui.topBar, ui.mainFrame)
enableDrag(ui.bagTopBar, ui.bagFrame)
enableDrag(ui.coreTopBar, ui.coreFrame)
enableDrag(ui.floatBtn, ui.floatBtn, toggleMenu)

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
			if ev == "Start" then
				local tr = skipLimitCfg.targetReplay
				if tr.lettingDie then
					tr.sawRoundEnd = true
				end
				if isAutoReplay or (tr.enabled and tr.lettingDie) then
					task.delay(0.85, function()
						if isAutoReplay or (tr.enabled and tr.lettingDie) then
							fireReplayVote(os.clock())
						end
					end)
				end
			end
		end))
	end
end)

-- ==========================================
-- Loop 1: เป้าหมาย + Hitbox + Auto Skip + Auto Replay + Instant Reload + ยิงอัตโนมัติ (Heartbeat)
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

	if skipLimitCfg.targetReplay.enabled and (now - skipLimitCfg.targetReplay.lastCheckAt >= 0.15) then
		skipLimitCfg.targetReplay.lastCheckAt = now
		skipLimitCfg.targetReplay.step(now)
	end

	if autoSkipMode ~= "Off" and (now - lastSkipCheck >= 0.2) then
		lastSkipCheck = now
		tryAutoSkipWave(now)
	end

	if (isAutoReplay or (skipLimitCfg.targetReplay.enabled and skipLimitCfg.targetReplay.lettingDie) or raidDodge.autoReplay) and (now - lastReplayCheck >= 0.8) then
		lastReplayCheck = now
		tryAutoReplay(now)
		raidDodge.tryAutoReplay(now)
	end

	if isAntiAfk and (now - lastAntiAfkPulse >= 60) then
		pulseAntiAfk()
	end

	if raidDodge.coreMerge.enabled and not raidDodge.coreMerge.busy and (now - raidDodge.coreMerge.lastAutoCheck >= 5.0) then
		raidDodge.coreMerge.lastAutoCheck = now
		raidDodge.coreMerge.runOnce(true)
	end

	if raidDodge.enabled and raidDodge.isInRaid() and not isFlying and hum and hum.Health > 0 then
		setFlyState(true)
	end

	-- รีโหลดกระสุนทันที + Boost RateOfFire + ซิงก์สถานะหลังรีโหลดให้ยิงได้ทันที
	local activeAb = getActiveBlaster()
	if activeAb and activeAb.equipped and activeAb.blaster then
		if isRapidFire then
			applyRapidRofToBlaster(activeAb.blaster, true)
		end
		if isInstantReload then
			applyInstantReloadToBlaster(activeAb.blaster, true)
		end
		if isNoSpread then
			applyNoSpreadToBlaster(activeAb.blaster, true)
		end
		if isNoRecoil then
			applyNoRecoilToBlaster(activeAb.blaster, true)
		end
		if isMultishot then
			applyMultishotToBlaster(activeAb.blaster, true)
		end

		local serverAmmo = tonumber(activeAb.blaster:GetAttribute("_ammo"))
		local serverReloading = (activeAb.blaster:GetAttribute("_reloading") == true)
		if typeof(serverAmmo) == "number" then
			if serverReloading or serverAmmo <= 0 then
				waitingServerReload = true
				if isInstantReload then
					-- กันปืนฝั่ง client ยิงกระสุนหลอกทิ้งระหว่างเซิร์ฟเวอร์กำลังรีโหลด และไม่สแปม Reload ซ้ำ
					activeAb.ammo = 0
					if not serverReloading and serverAmmo <= 0 then
						safeTriggerReload(activeAb, now)
					end
					if serverReloading then
						activeAb.reloading = true
					end
				end
			else
				-- ซิงก์กระสุนให้ตรงกับเซิร์ฟเวอร์ตลอด และทันทีที่รีโหลดเสร็จปลดล็อกให้ยิงได้ทันที
				if (isRapidFire or isInstantReload) and activeAb.ammo ~= serverAmmo then
					activeAb.ammo = serverAmmo
					if activeAb.guiController and type(activeAb.guiController.setAmmo) == "function" then
						pcall(function() activeAb.guiController:setAmmo(serverAmmo) end)
					end
				end
				if waitingServerReload or activeAb.reloading or (isInstantReload and activeAb.ammo <= 0) then
					waitingServerReload = false
					activeAb.reloading = false
					activeAb.reloadTask = nil
					activeAb.ammo = serverAmmo
					activeAb.naechsterSchuss = 0
					lastRapidAt = 0
					lastChainAt = 0
					if activeAb.guiController then
						pcall(function()
							activeAb.guiController:setReloading(false)
							activeAb.guiController:setAmmo(serverAmmo)
						end)
					end
					if activeAb.activated and not activeAb.shooting and type(activeAb.startShooting) == "function" then
						task.spawn(function()
							pcall(function() activeAb:startShooting() end)
						end)
					end
				end
			end
		end
	end

	local shouldUpdateUi = (now - lastUiUpdate >= 0.1)
	if shouldUpdateUi then
		lastUiUpdate = now
		if hrp then
			ui.heightDisplay.Text = string.format("📐 ความสูง (Y): %d Studs", math.floor(hrp.Position.Y + 0.5))
		else
			ui.heightDisplay.Text = "📐 ความสูง (Y): - Studs"
		end
		local wNum = workspace:GetAttribute("RundeWelle") or "-"
		local wState = workspace:GetAttribute("RundeZustand") or "Lobby"
		local alive = countAliveMonsters()
		local gongReady = (workspace:GetAttribute("RundeGongStumm") == false) and " | กดฆ้องได้" or ""
		local skipPausedTag = (autoSkipMode ~= "Off" and skipLimitCfg.enabled and alive > skipLimitCfg.maxMonsters) and " | ⛔ เกินลิมิต" or ""
		local targetTag = ""
		if skipLimitCfg.targetReplay.enabled then
			targetTag = skipLimitCfg.targetReplay.lettingDie and " | 💀 รอแตก->ซ้ำ" or (" | 🎯 เป้า W" .. tostring(skipLimitCfg.targetReplay.targetWave))
		end
		ui.waveInfoLabel.Text = string.format("🌊 เวฟ %s (%s) | มอนในฉาก: %d%s%s%s", tostring(wNum), tostring(wState), alive, gongReady, skipPausedTag, targetTag)

		if raidDodge.enabled then
			if raidDodge.isInRaid() then
				ui.raidDodgeStatus.Text = raidDodge.activeLabel
				ui.raidDodgeStatus.TextColor3 = raidDodge.inDanger and Color3.fromRGB(255, 195, 95) or Color3.fromRGB(115, 245, 165)
			else
				ui.raidDodgeStatus.Text = "⏳ Raid: เปิดรออยู่ (จะเริ่มบินหลบอัตโนมัติใน Raid)"
				ui.raidDodgeStatus.TextColor3 = Color3.fromRGB(160, 210, 245)
			end
		end
	end

	local canWallbangTarget = false
	hasAnyShootable = false
	if not skipLimitCfg.targetReplay.lettingDie and (isAimLock or isFlyFollow or (isAutoShoot and isChainAll)) then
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
					ui.targetDisplay.Text = string.format("🎯 %s %s (%dm%s)%s", tag, picked.model.Name, math.floor(picked.dist), baseTxt, statusTag)
				end
			else
				currentTargetModel = nil
				currentAimPart = nil
				currentTargetHasLoS = false
				if shouldUpdateUi then
					ui.targetDisplay.Text = "🎯 เป้าหมาย: ไม่พบมอนสเตอร์"
				end
			end
		end
	elseif skipLimitCfg.targetReplay.lettingDie then
		currentTargetModel = nil
		currentAimPart = nil
		currentTargetHasLoS = false
		if shouldUpdateUi then
			ui.targetDisplay.Text = "🎯 เป้าหมาย: หยุดยิงรอฐานแตกเพื่อเล่นซ้ำ"
		end
	end

	-- ระบบยิงอัตโนมัติ
	if isAutoShoot and not skipLimitCfg.targetReplay.lettingDie then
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
			local sAmmo = ab.blaster and tonumber(ab.blaster:GetAttribute("_ammo"))
			local sRel = ab.blaster and (ab.blaster:GetAttribute("_reloading") == true)
			if sRel or (typeof(sAmmo) == "number" and sAmmo <= 0) or ab.ammo <= 0 then
				if not sRel then
					safeTriggerReload(ab, now)
				end
			else
				if ab.reloading and not sRel then
					ab.reloading = false
					if typeof(sAmmo) == "number" then
						ab.ammo = sAmmo
					end
					ab.naechsterSchuss = 0
				end
				if not ab.activated and type(ab.activate) == "function" then
					weActivatedBlaster = true
					pcall(function() ab:activate() end)
				elseif ab.activated and not ab.shooting and type(ab.startShooting) == "function" then
					task.spawn(function()
						pcall(function() ab:startShooting() end)
					end)
				end
			end
		else
			stopAutoBlaster()
		end
	end

	-- โหมดยิงรัวสูงสุด (Max Rapid Fire)
	if isRapidFire and not skipLimitCfg.targetReplay.lettingDie and (now - lastRapidAt >= 0.015) and realShootRemote then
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
				local serverReloading = (ab.blaster:GetAttribute("_reloading") == true)
				if serverAmmo == nil then serverAmmo = ab.ammo or 0 end

				if serverReloading then
					-- รอเซิร์ฟเวอร์รีโหลดเสร็จแล้วปลดล็อกทันทีข้างบน
				elseif serverAmmo <= 0 then
					safeTriggerReload(ab, now)
				elseif cam then
					if ab.reloading then
						ab.reloading = false
						ab.ammo = serverAmmo
					end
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
						local startTs, stepTs = getBurstStepParams(burstCount)
						local aimingNow = (ab.aiming == true)
						local lastBurstTs = startTs
						for i = 1, burstCount do
							lastBurstTs = nextMonotonicServerTs(startTs + (i - 1) * stepTs)
							realShootRemote:FireServer(lastBurstTs, ab.blaster, fireCf, { ["1"] = targetHum }, aimingNow)
						end
						if isChainAll then
							local remainBudget = math.max(0, serverAmmo - burstCount)
							if remainBudget > 0 then
								local hitMap = { [targetHum] = true }
								local pPos = targetHum.Parent and getAimPart(targetHum.Parent)
								fireChainBurst(lastBurstTs, ab.blaster, fireCf.Position, hitMap, aimingNow, pPos and pPos.Position or fireCf.Position, remainBudget)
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
									if remain <= 0 then
										safeTriggerReload(ab, os.clock())
									end
								end
							end
						end)
					elseif isChainAll and hasAnyShootable then
						lastRapidAt = now
						fireChainBurst(nextMonotonicServerTs(), ab.blaster, cam.CFrame.Position, nil, ab.aiming == true, cam.CFrame.Position, serverAmmo)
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

	if moveVec.Magnitude == 0 and raidDodge.enabled and raidDodge.isInRaid() then
		local desiredPos, speedOverride, stopDist = raidDodge.computeDesiredPosition(hrp.Position)
		if desiredPos then
			local toTarget = desiredPos - hrp.Position
			if toTarget.Magnitude > (stopDist or 1.5) then
				local activeSpd = speedOverride or flySpeed
				local moveSpeed = math.min(activeSpd, toTarget.Magnitude * 10)
				bodyVelocity.Velocity = toTarget.Unit * moveSpeed
			else
				bodyVelocity.Velocity = Vector3.zero
			end
		else
			bodyVelocity.Velocity = Vector3.zero
		end
	elseif moveVec.Magnitude == 0 and isFlyFollow and currentTargetModel and currentAimPart and currentAimPart.Parent then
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
	raidDodge.enabled = false
	raidDodge.autoReplay = false
	raidDodge.coreMerge.enabled = false
	raidDodge.coreMerge.cancelRequested = true
	raidDodge.clearAll()
	autoSkipMode = "Off"
	isChainAll = false
	isRapidFire = false
	isInstantReload = false
	isNoSpread = false
	isNoRecoil = false
	isMultishot = false
	isAutoReplay = false
	skipLimitCfg.targetReplay.enabled = false
	skipLimitCfg.targetReplay.lettingDie = false
	skipLimitCfg.targetReplay.sawRoundEnd = false
	setAntiAfkState(false)
	syncBlasterHooks()
	clearAllHitboxes()
	restoreAllReloadTimes()
	restoreAllRateOfFire()
	restoreAllSpreads()
	restoreAllRecoils()
	restoreAllMultishots()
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
raidDodge.coreMerge.updateUi()
selectTab("Combat")
suppressSave = true
setAntiAfkState(isAntiAfk)
setNoSpreadState(isNoSpread)
setNoRecoilState(isNoRecoil)
setMultishotState(isMultishot)
setSkipLimitState(skipLimitCfg.enabled)
setSkipMonsterLimit(skipLimitCfg.maxMonsters)
setSkipStackCount(skipLimitCfg.stackCount)
skipLimitCfg.targetReplay.setWave(skipLimitCfg.targetReplay.targetWave)
skipLimitCfg.targetReplay.setState(skipLimitCfg.targetReplay.enabled)
suppressSave = false
local loadedCfg = loadConfig()
print("[FlyCombatGui] Tabbed UI + SkipLimit + Multishot + AntiAFK Loaded! SaveConfig=" .. tostring(loadedCfg))
