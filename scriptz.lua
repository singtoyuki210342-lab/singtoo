-- ========================================================
-- 🕊️🎯 Fly & Auto Combat Controller (Zombie Castle Defense)
-- บินปรับระดับ + ล็อกมอนสเตอร์ + ยิงอัตโนมัติ + ยิงทะลุกำแพง + ขยาย Hitbox มอน
-- ========================================================
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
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
local isAutoFollow = false
local isHitboxExpand = false
local isAutoSkipWave = false
local targetPriority = "BossFirst" -- "BossFirst" | "NormalFirst" | "Nearest"

local flySpeed = 60
local MIN_SPEED = 10
local MAX_SPEED = 500
local SPEED_STEP = 10
local HEIGHT_STEP = 10
local MAX_WALLBANG_OFFSET = 17

local hitboxSize = 14
local MIN_HITBOX = 4
local MAX_HITBOX = 40
local HITBOX_STEP = 4
local HITBOX_PART_NAME = "__ExpandedHitbox"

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

local function buildWallOnlyParams()
	local exclude = {}
	for _, inst in ipairs(getRayExcludeList()) do
		table.insert(exclude, inst)
	end
	local zf = workspace:FindFirstChild("Zombies")
	if zf then table.insert(exclude, zf) end
	local rk = workspace:FindFirstChild("RaidKampf")
	if rk then table.insert(exclude, rk) end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.IgnoreWater = true
	params.FilterDescendantsInstances = exclude
	return params
end

local function findWallbangOrigin(originPos, targetPos)
	local toTarget = targetPos - originPos
	local dist = toTarget.Magnitude
	if dist <= 1 then return originPos end
	local dir = toTarget.Unit

	local wallParams = buildWallOnlyParams()
	local maxCheck = math.min(MAX_WALLBANG_OFFSET, dist - 1.5)
	if maxCheck <= 0.5 then return originPos end

	local firstHit = workspace:Raycast(originPos, dir * maxCheck, wallParams)
	if not firstHit then
		return originPos
	end

	local stepStart = math.max(0.5, firstHit.Distance + 0.5)
	for d = stepStart, maxCheck, 1.0 do
		local testPos = originPos + dir * d
		local insideWall = workspace:GetPartBoundsInRadius(testPos, 0.4, wallParams)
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
-- Hook castRays และ Shoot (ยิงทะลุกำแพง + ส่งกระสุนเข้าหัวจริงเมื่อโดน Hitbox)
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

	-- กรณีตัวผู้เล่นเข้าไปอยู่ในกล่อง Hitbox ใหญ่ๆ (Spherecast เริ่มจากข้างในจะไม่ชนขอบนอก)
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

local shootProxy = {
	FireServer = function(_, timestamp, blaster, cf, hits, aiming)
		if not realShootRemote then return end

		if (isWallbang or isHitboxExpand) and typeof(cf) == "CFrame" and type(hits) == "table" then
			local targetPos = nil
			for _, hum in pairs(hits) do
				if typeof(hum) == "Instance" and hum.Parent then
					local part = getAimPart(hum.Parent)
					if part then
						targetPos = part.Position
						break
					end
				end
			end

			if targetPos then
				local originPos = cf.Position
				if isWallbang then
					originPos = findWallbangOrigin(originPos, targetPos)
				end
				-- ถ้าเปิด Hitbox Expander หรือ Wallbang ให้หันแนวกระสุนที่ส่งไปเซิร์ฟเวอร์เข้าเป้าจริงของมอนที่โดน Hitbox
				if (targetPos - originPos).Magnitude > 0.2 then
					cf = CFrame.lookAt(originPos, targetPos)
				end
			end
		end

		realShootRemote:FireServer(timestamp, blaster, cf, hits, aiming)
	end
}

local function syncBlasterHooks()
	if not BlasterController or type(BlasterController.shoot) ~= "function" then return end
	if not realCastRays or not realShootRemote then return end

	local needCastHook = (isWallbang or isHitboxExpand)
	local needShootHook = (isWallbang or isHitboxExpand)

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
		if targetPriority == "BossFirst" then
			if a.isBoss ~= b.isBoss then
				return a.isBoss
			end
		elseif targetPriority == "NormalFirst" then
			if a.isBoss ~= b.isBoss then
				return not a.isBoss
			end
		end

		local aShootable = a.hasLoS or a.canWallbangHit
		local bShootable = b.hasLoS or b.canWallbangHit
		if aShootable ~= bShootable then
			return aShootable
		end

		if a.hasLoS ~= b.hasLoS then
			return a.hasLoS
		end

		return a.dist < b.dist
	end)

	return candidates[1]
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

-- หน้าต่างหลักขนาดกะทัดรัด (262 x 416)
local mainFrame = Instance.new("Frame")
mainFrame.Name = "MainFrame"
mainFrame.Size = UDim2.new(0, 262, 0, 416)
mainFrame.Position = UDim2.new(0, 62, 0.22, 0)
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

-- แถว 1: บิน + ยิงอัตโนมัติ
local flyToggleBtn = makeBtn("✈️ บิน: ปิด [F]", 10, 36, 118, 28, Color3.fromRGB(175, 55, 55), 11)
local shootToggleBtn = makeBtn("🔫 ยิงออโต้: ปิด [G]", 134, 36, 118, 28, Color3.fromRGB(175, 55, 55), 11)

-- แถว 2: ล็อกมอน + ยิงทะลุกำแพง
local aimToggleBtn = makeBtn("🎯 ล็อกมอน: ปิด", 10, 69, 118, 26, Color3.fromRGB(48, 52, 65), 11)
local wallbangBtn = makeBtn("🧱 ยิงทะลุกำแพง: ปิด", 134, 69, 118, 26, Color3.fromRGB(48, 52, 65), 10)

-- แถว 3: บินทะลุกำแพง (Noclip) + บินตามเป้าอัตโนมัติ
local noclipBtn = makeBtn("👻 บินทะลุกำแพง: ปิด", 10, 100, 118, 26, Color3.fromRGB(48, 52, 65), 10)
local followToggleBtn = makeBtn("🚁 บินตามเป้า: ปิด", 134, 100, 118, 26, Color3.fromRGB(48, 52, 65), 10)

-- แถว 4: ออโต้ข้ามเวฟหลังฆ่ามอนหมด
local autoSkipBtn = makeBtn("⏭️ ข้ามเวฟออโต้ (หลังหมดมอน): ปิด", 10, 131, 242, 26, Color3.fromRGB(48, 52, 65), 10)

-- แถว 5: แสดงเป้าหมายที่ล็อกอยู่
local targetDisplay = makeLabel("🎯 เป้าหมาย: ยังไม่เปิดล็อก", 10, 162, 242, 22, Color3.fromRGB(28, 32, 44), Color3.fromRGB(255, 200, 110), 10)

-- แถว 6: เลือกเป้าหมาย (3 ปุ่ม)
local prioBossBtn = makeBtn("👑 บอสก่อน", 10, 189, 78, 25, Color3.fromRGB(50, 120, 225), 10)
local prioNormBtn = makeBtn("🧟 มอนก่อน", 92, 189, 78, 25, Color3.fromRGB(32, 36, 48), 10)
local prioNearBtn = makeBtn("📍 ใกล้สุด", 174, 189, 78, 25, Color3.fromRGB(32, 36, 48), 10)

-- แถว 7: ขยาย Hitbox มอนสเตอร์ + ปรับขนาด (-4 / ขนาด / +4)
local hitboxToggleBtn = makeBtn("📦 Hitbox มอน: ปิด", 10, 220, 134, 26, Color3.fromRGB(48, 52, 65), 10)
local minusHitboxBtn = makeBtn("-4", 148, 220, 32, 26, Color3.fromRGB(35, 40, 54), 11)
local hitboxSizeLabel = makeLabel("14", 183, 220, 34, 26, Color3.fromRGB(28, 32, 44), Color3.fromRGB(255, 130, 130), 11)
local plusHitboxBtn = makeBtn("+4", 220, 220, 32, 26, Color3.fromRGB(35, 40, 54), 11)

-- แถว 8: ความเร็วบิน
local speedDisplay = makeLabel("⚡ ความเร็วบิน: 60 | ระดับ 2 (กลาง)", 10, 252, 242, 22, Color3.fromRGB(28, 32, 44), Color3.fromRGB(255, 215, 70), 10)

-- แถว 9: 4 ปุ่มระดับความเร็ว
local presetBtns = {}
for i, preset in ipairs(speedPresets) do
	local b = makeBtn(preset.label .. " (" .. preset.speed .. ")", 10 + (i - 1) * 61, 279, 58, 25, Color3.fromRGB(32, 36, 48), 10)
	presetBtns[preset.speed] = b
end

-- แถว 10: ปรับความเร็ว -10 / +10
local minusSpeedBtn = makeBtn("- ลดความเร็ว (10)", 10, 309, 118, 24, Color3.fromRGB(35, 40, 54), 10)
local plusSpeedBtn = makeBtn("+ เพิ่มความเร็ว (10)", 134, 309, 118, 24, Color3.fromRGB(35, 40, 54), 10)

-- แถว 11: ระดับความสูง Y
local heightDisplay = makeLabel("📐 ความสูง (Y): 0 Studs", 10, 339, 242, 22, Color3.fromRGB(28, 32, 44), Color3.fromRGB(110, 215, 255), 10)

-- แถว 12: ปรับความสูง -10 / +10
local downHeightBtn = makeBtn("⬇️ ลดระดับ (-10)", 10, 366, 118, 25, Color3.fromRGB(40, 62, 95), 10)
local upHeightBtn = makeBtn("⬆️ เพิ่มระดับ (+10)", 134, 366, 118, 25, Color3.fromRGB(40, 95, 130), 10)

-- แถวคำแนะนำ
local tipLabel = Instance.new("TextLabel")
tipLabel.Text = "F=บิน | G=ยิงออโต้ | Space/E=ขึ้น | Ctrl/Q=ลง"
tipLabel.Size = UDim2.new(1, 0, 0, 16)
tipLabel.Position = UDim2.new(0, 0, 0, 396)
tipLabel.BackgroundTransparency = 1
tipLabel.TextColor3 = Color3.fromRGB(130, 138, 155)
tipLabel.TextSize = 9
tipLabel.Font = Enum.Font.Gotham
tipLabel.Parent = mainFrame

-- ==========================================
-- อัปเดต UI และระบบควบคุม
-- ==========================================
local function updateFloatStroke()
	if isFlying or isAutoShoot or isWallbang or isHitboxExpand or isAutoSkipWave then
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
end

local function updatePriorityUi()
	local map = {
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
end

local function setHitboxSize(val)
	hitboxSize = math.clamp(math.floor(val), MIN_HITBOX, MAX_HITBOX)
	hitboxSizeLabel.Text = tostring(hitboxSize)
	if isHitboxExpand then
		syncMonsterHitboxes()
	end
end

local function setAutoFollowState(enabled)
	isAutoFollow = enabled
	if isAutoFollow then
		followToggleBtn.BackgroundColor3 = Color3.fromRGB(35, 145, 155)
		followToggleBtn.Text = "🚁 บินตามเป้า: เปิด"
		if not isFlying then setFlyState(true) end
		if not isAimLock then setAimLockState(true) end
	else
		followToggleBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 65)
		followToggleBtn.Text = "🚁 บินตามเป้า: ปิด"
	end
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
end

-- เชื่อมต่อปุ่ม UI
flyToggleBtn.MouseButton1Click:Connect(function() setFlyState(not isFlying) end)
shootToggleBtn.MouseButton1Click:Connect(function() setAutoShootState(not isAutoShoot) end)
aimToggleBtn.MouseButton1Click:Connect(function() setAimLockState(not isAimLock) end)
wallbangBtn.MouseButton1Click:Connect(function() setWallbangState(not isWallbang) end)
noclipBtn.MouseButton1Click:Connect(function() isNoclip = not isNoclip; updateNoclipUi() end)
followToggleBtn.MouseButton1Click:Connect(function() setAutoFollowState(not isAutoFollow) end)

hitboxToggleBtn.MouseButton1Click:Connect(function() setHitboxState(not isHitboxExpand) end)
minusHitboxBtn.MouseButton1Click:Connect(function() setHitboxSize(hitboxSize - HITBOX_STEP) end)
plusHitboxBtn.MouseButton1Click:Connect(function() setHitboxSize(hitboxSize + HITBOX_STEP) end)

prioBossBtn.MouseButton1Click:Connect(function() targetPriority = "BossFirst"; updatePriorityUi() end)
prioNormBtn.MouseButton1Click:Connect(function() targetPriority = "NormalFirst"; updatePriorityUi() end)
prioNearBtn.MouseButton1Click:Connect(function() targetPriority = "Nearest"; updatePriorityUi() end)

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
					if dragging and not moved and onClickOnly then
						onClickOnly()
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

-- ==========================================
-- Loop 1: ค้นหาเป้าหมาย + Hitbox มอน + ยิงอัตโนมัติ (Heartbeat)
-- ==========================================
local lastUiUpdate = 0
local lastHitboxSync = 0

table.insert(connections, RunService.Heartbeat:Connect(function()
	local _, hum, hrp = getCharParts()
	local cam = workspace.CurrentCamera

	local now = os.clock()
	if isHitboxExpand and (now - lastHitboxSync >= 0.25) then
		lastHitboxSync = now
		syncMonsterHitboxes()
	end

	local shouldUpdateUi = (now - lastUiUpdate >= 0.1)
	if shouldUpdateUi then
		lastUiUpdate = now
		if hrp then
			heightDisplay.Text = string.format("📐 ความสูง (Y): %d Studs", math.floor(hrp.Position.Y + 0.5))
		else
			heightDisplay.Text = "📐 ความสูง (Y): - Studs"
		end
	end

	local canWallbangTarget = false
	if isAimLock or isAutoFollow then
		local originPos = (cam and cam.CFrame.Position) or (hrp and hrp.Position)
		if originPos then
			local picked = pickBestTarget(originPos)
			if picked then
				currentTargetModel = picked.model
				currentAimPart = picked.aimPart
				currentTargetHasLoS = picked.hasLoS
				canWallbangTarget = picked.canWallbangHit

				if shouldUpdateUi then
					local tag = picked.isBoss and "👑" or "🧟"
					local statusTag = ""
					if not picked.hasLoS then
						statusTag = picked.canWallbangHit and " [ทะลุ]" or " [บัง]"
					end
					targetDisplay.Text = string.format("🎯 %s %s (%dm)%s", tag, picked.model.Name, math.floor(picked.dist), statusTag)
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
			if isWallbang then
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
end))

-- ==========================================
-- Loop 2: ควบคุมการบิน + บินตามเป้า (RenderStepped)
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
	if not cam then return end

	local lookFlat = Vector3.new(cam.CFrame.LookVector.X, 0, cam.CFrame.LookVector.Z)
	if lookFlat.Magnitude > 0.001 then
		bodyGyro.CFrame = CFrame.lookAt(hrp.Position, hrp.Position + lookFlat)
	end

	local moveVec = Vector3.zero
	local typing = UserInputService:GetFocusedTextBox() ~= nil

	if not typing then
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

	if moveVec.Magnitude == 0 and isAutoFollow and currentTargetModel and currentAimPart and currentAimPart.Parent then
		local tRoot = currentTargetModel:FindFirstChild("HumanoidRootPart") or currentAimPart
		local mobHeight = tonumber(currentTargetModel:GetAttribute("Hoehe")) or 7
		local hoverY = math.max(mobHeight * 0.65 + 20, 22)

		local flatDir = Vector3.new(hrp.Position.X - tRoot.Position.X, 0, hrp.Position.Z - tRoot.Position.Z)
		if flatDir.Magnitude < 0.1 then flatDir = Vector3.new(0, 0, 1) else flatDir = flatDir.Unit end

		local desiredPos = tRoot.Position + Vector3.new(0, hoverY, 0) + flatDir * 18
		local toTarget = desiredPos - hrp.Position
		if toTarget.Magnitude > 4 then
			bodyVelocity.Velocity = toTarget.Unit * flySpeed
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
	isWallbang = false
	isHitboxExpand = false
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
end

updateSpeedUi()
updatePriorityUi()
print("[FlyCombatGui] Loaded with Hitbox Expander! F=บิน | G=ยิงออโต้")
