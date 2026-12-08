-- ========================================================
-- 🌱 [🎅] Roll a Plant — Auto Reroll + เลือกซื้อต้นไม้รายชนิด
-- ========================================================
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local Workspace = game:GetService("Workspace")
local CoreGui = game:GetService("CoreGui")

local player = Players.LocalPlayer
local CONFIG_FILE = "rollaplant_autoroll_config.json"

if _G.__RollAPlantCleanup then
	pcall(_G.__RollAPlantCleanup)
	_G.__RollAPlantCleanup = nil
end

_G.__RollAPlantLastError = nil

local guiParent = player:WaitForChild("PlayerGui")

if gethui then
	pcall(function()
		local h = gethui()
		if h then
			local old = h:FindFirstChild("RollAPlantAutoGui")
			if old then old:Destroy() end
		end
	end)
end
for _, p in ipairs({ CoreGui, guiParent }) do
	pcall(function()
		local old = p and p:FindFirstChild("RollAPlantAutoGui")
		if old then old:Destroy() end
	end)
end

-- ==========================================
-- โมดูลและข้อมูลเกม
-- ==========================================
local Config = require(ReplicatedStorage:WaitForChild("Config"))
local Modules = ReplicatedStorage:WaitForChild("Modules")
local Format = require(Modules:WaitForChild("Format"))
local AutoRollRules = require(Modules:WaitForChild("AutoRollRules"))
local ItemKeys = require(Modules:WaitForChild("ItemKeys"))

local RollStarted = ReplicatedStorage:WaitForChild("RollStarted")
local RollReset = ReplicatedStorage:WaitForChild("RollReset")
local CloverPatchLeave = ReplicatedStorage:WaitForChild("CloverPatchLeave")
local TableBonusTap = ReplicatedStorage:WaitForChild("TableBonusTap")
local PlantsPanel = ReplicatedStorage:WaitForChild("PlantsPanel")

local state = _G.__RollAPlantState or {}
if state.autoReroll == nil then state.autoReroll = false end
if state.autoCollectMoney == nil then state.autoCollectMoney = false end
if state.autoEquipBest == nil then state.autoEquipBest = false end
if state.altMode == nil then state.altMode = false end
if state.luckTrainSec == nil then state.luckTrainSec = 15 end
if state.rollsPerCycle == nil then state.rollsPerCycle = 3 end
if state.selectedPlants == nil then state.selectedPlants = {} end -- { [plantId] = true }
if state.buyNew == nil then state.buyNew = false end
if state.buyAnyMutation == nil then state.buyAnyMutation = false end
if state.minRarityRank == nil then state.minRarityRank = 0 end -- 0 = ปิด, >=1 = ซื้ออัตโนมัติตั้งแต่ระดับนั้นขึ้นไป
if state.betterMode == nil then state.betterMode = "Off" end -- "Off" | "Worst" | "Best"
if state.waitIfPoor == nil then state.waitIfPoor = false end -- true = หยุดรอเงินถ้าสุ่มเจอตัวที่เลือกแต่เงินไม่พอ
if state.extraDelay == nil then state.extraDelay = 0.25 end
if state.filterCat == nil then state.filterCat = "All" end
if state.filterRarity == nil then state.filterRarity = "All" end
if state.searchText == nil then state.searchText = "" end
if state.rollCount == nil then state.rollCount = 0 end
if state.buyCount == nil then state.buyCount = 0 end
if state.lastRolledText == nil then state.lastRolledText = "-" end
if state.lastStatusText == nil then state.lastStatusText = "พร้อมทำงาน" end
_G.__RollAPlantState = state

local connections = {}
local running = true
local suppressSave = false
local isBusyStep = false
local cooldownUntil = 0
local lastCollectAt = 0
local lastTrainerLeaveAt = 0
local lastBonusTapAt = 0
local lastEquipBestAt = 0
local lastEquipHotbar = nil

local function reportErr(err)
	_G.__RollAPlantLastError = tostring(err)
	state.lastStatusText = "Error: " .. tostring(err)
end

local function abbr(num)
	if type(num) ~= "number" then return "0" end
	if Format and type(Format.abbreviate) == "function" then
		local ok, res = pcall(Format.abbreviate, num)
		if ok and type(res) == "string" then
			return res
		end
	end
	return tostring(math.floor(num))
end

local function getMoney()
	local stats = player:FindFirstChild("Stats")
	local m = stats and stats:FindFirstChild("Money")
	if m and (m:IsA("NumberValue") or m:IsA("IntValue")) then
		return m.Value
	end
	return 0
end

local function getPendingMoney()
	local pm = player:GetAttribute("PendingMoney")
	if type(pm) == "number" then
		return pm
	end
	return 0
end

local function getMyPlot()
	local plotName = player:GetAttribute("PlotName")
	if typeof(plotName) ~= "string" or plotName == "" then return nil end
	local plots = Workspace:FindFirstChild("Plots")
	return plots and plots:FindFirstChild(plotName)
end

local function getStationParts()
	local plot = getMyPlot()
	if not plot then return nil end
	local rs = plot:FindFirstChild("RollSeed")
	if not rs then return nil end
	local btnModel = rs:FindFirstChild("Button")
	local btnPart = btnModel and btnModel:FindFirstChild("InteractButton")
	local btnPrompt = btnPart and btnPart:FindFirstChildOfClass("ProximityPrompt")
	local dispFolder = rs:FindFirstChild("DisplaySeed")

	local slots = {}
	if dispFolder then
		for _, ch in ipairs(dispFolder:GetChildren()) do
			if ch:IsA("BasePart") and string.match(ch.Name, "^DisplayHere%d*$") then
				local buyPrompt = ch:FindFirstChildOfClass("ProximityPrompt")
				local seedAttr, mutAttr = AutoRollRules.offerAttributes(ch.Name)
				table.insert(slots, {
					name = ch.Name,
					part = ch,
					prompt = buyPrompt,
					seedAttr = seedAttr,
					mutAttr = mutAttr,
				})
			end
		end
	end
	table.sort(slots, function(a, b) return a.name < b.name end)

	return {
		plot = plot,
		rollSeed = rs,
		btnPart = btnPart,
		btnPrompt = btnPrompt,
		slots = slots,
	}
end

-- รวบรวมข้อมูลพืชทั้งหมดจาก Config.Plants
local rarityOrder = { "All", "Common", "Uncommon", "Rare", "Very Rare", "Epic", "Legendary", "Exotic", "Relic", "Mythic", "Immortal", "Primordial", "Celestial", "Eternal", "Divine" }
local minRarityChoices = {
	{ rank = 0, label = "ขั้นต่ำ: ปิด" },
	{ rank = 2, label = "ขั้นต่ำ: Uncommon+" },
	{ rank = 3, label = "ขั้นต่ำ: Rare+" },
	{ rank = 4, label = "ขั้นต่ำ: Very Rare+" },
	{ rank = 5, label = "ขั้นต่ำ: Epic+" },
	{ rank = 6, label = "ขั้นต่ำ: Legendary+" },
	{ rank = 7, label = "ขั้นต่ำ: Exotic+" },
	{ rank = 9, label = "ขั้นต่ำ: Mythic+" },
	{ rank = 11, label = "ขั้นต่ำ: Primordial+" },
	{ rank = 12, label = "ขั้นต่ำ: Celestial+" },
	{ rank = 13, label = "ขั้นต่ำ: Eternal+" },
}

local rarityColorMap = {
	Common = Color3.fromRGB(165, 175, 190),
	Uncommon = Color3.fromRGB(105, 220, 120),
	Rare = Color3.fromRGB(80, 170, 255),
	["Very Rare"] = Color3.fromRGB(125, 130, 255),
	Epic = Color3.fromRGB(190, 105, 255),
	Legendary = Color3.fromRGB(255, 185, 65),
	Exotic = Color3.fromRGB(255, 95, 155),
	Relic = Color3.fromRGB(255, 130, 75),
	Mythic = Color3.fromRGB(255, 70, 70),
	Immortal = Color3.fromRGB(120, 245, 225),
	Primordial = Color3.fromRGB(240, 100, 255),
	Celestial = Color3.fromRGB(150, 230, 255),
	Eternal = Color3.fromRGB(255, 235, 145),
	Divine = Color3.fromRGB(255, 255, 210),
}

local catOrder = { "All", "Selected", "Event", "Standard", "Forest", "Jungle", "Frozen", "Twilight", "Volcanic", "Ether", "Angelic" }
local catLabels = {
	All = "หมวด: ทั้งหมด",
	Selected = "หมวด: ที่เลือกไว้",
	Event = "หมวด: Event",
	Standard = "หมวด: Standard",
}

local allPlants = {}
local plantById = {}
for id, data in pairs(Config.Plants or {}) do
	local rar = Config.RarityForPlant(id)
	local rank = Config.RarityRank(rar)
	local entry = {
		id = id,
		name = (typeof(data.DisplayName) == "string" and data.DisplayName) or id,
		cost = (type(data.Cost) == "number" and data.Cost) or 0,
		mps = (type(data.MoneyPerSecond) == "number" and data.MoneyPerSecond) or 0,
		rarity = rar,
		rank = rank,
		biome = (typeof(data.Biome) == "string" and data.Biome) or "Standard",
		isEvent = Config.IsEventPlant(id),
	}
	table.insert(allPlants, entry)
	plantById[id] = entry
end

table.sort(allPlants, function(a, b)
	if a.rank ~= b.rank then return a.rank < b.rank end
	if a.cost ~= b.cost then return a.cost < b.cost end
	return a.name < b.name
end)

local function getFilteredPlants()
	local out = {}
	local q = string.lower(state.searchText or "")
	for _, item in ipairs(allPlants) do
		local okCat = false
		if state.filterCat == "All" then
			okCat = true
		elseif state.filterCat == "Selected" then
			okCat = state.selectedPlants[item.id] == true
		elseif state.filterCat == "Event" then
			okCat = item.isEvent == true
		else
			okCat = item.biome == state.filterCat
		end
		local okRar = (state.filterRarity == "All") or (item.rarity == state.filterRarity)
		local okSearch = (q == "") or (string.find(string.lower(item.name), q, 1, true) ~= nil) or (string.find(string.lower(item.id), q, 1, true) ~= nil)
		if okCat and okRar and okSearch then
			table.insert(out, item)
		end
	end
	return out
end

local function getOwnedIncomeStats()
	local worstInc, bestInc = nil, 0
	local plantedCount = 0
	local plot = getMyPlot()
	local plantsFolder = plot and plot:FindFirstChild("Plants")
	if plantsFolder then
		for _, m in ipairs(plantsFolder:GetChildren()) do
			local pid = m:GetAttribute("PlantId")
			if m:IsA("Model") and typeof(pid) == "string" and Config.Plants[pid] ~= nil then
				local inc = Config.PlantIncome(pid, m:GetAttribute("Mutation"), m:GetAttribute("Size") or 1)
				if type(inc) == "number" then
					plantedCount += 1
					if worstInc == nil or inc < worstInc then
						worstInc = inc
					end
					if inc > bestInc then
						bestInc = inc
					end
				end
			end
		end
	end

	-- เช็กต้นไม้ในกระเป๋า/Hotbar เผื่อเทียบกับตัวที่ดีที่สุดที่มีทั้งหมด (สำหรับโหมด Best)
	local function scanItemKey(k)
		if typeof(k) ~= "string" or k == "" then return end
		local _, id, mut, size = ItemKeys.parse(k)
		if id and Config.Plants[id] ~= nil then
			local inc = Config.PlantIncome(id, mut, size or 1)
			if type(inc) == "number" and inc > bestInc then
				bestInc = inc
			end
		end
	end

	local hotbarStr = player:GetAttribute("HotbarItems")
	if typeof(hotbarStr) == "string" and hotbarStr ~= "" then
		for token in string.gmatch(hotbarStr, "[^,]+") do
			scanItemKey(token)
		end
	end
	local backpack = player:FindFirstChildOfClass("Backpack")
	for _, container in ipairs({ player.Character, backpack }) do
		if container then
			for _, tool in ipairs(container:GetChildren()) do
				if tool:IsA("Tool") then
					scanItemKey(tool:GetAttribute(ItemKeys.TOOL_ATTRIBUTE))
				end
			end
		end
	end

	return {
		worstInc = worstInc or 0,
		bestInc = bestInc or 0,
		plantedCount = plantedCount,
	}
end

local function isOfferWanted(seedId, mut)
	if typeof(seedId) ~= "string" or seedId == "" then
		return false, nil
	end
	local info = plantById[seedId]
	local cleanMut = (typeof(mut) == "string" and mut ~= "") and mut or nil
	local offerInc = AutoRollRules.offerIncome(seedId, cleanMut) or 0

	local passesBetter = true
	local betterTag = nil
	if state.betterMode == "Worst" then
		local stats = getOwnedIncomeStats()
		local thr = (stats.plantedCount > 0) and stats.worstInc or 0
		passesBetter = offerInc > thr
		betterTag = string.format("$%s/s > แย่สุด $%s/s", abbr(offerInc), abbr(thr))
	elseif state.betterMode == "Best" then
		local stats = getOwnedIncomeStats()
		local thr = stats.bestInc or 0
		passesBetter = offerInc > thr
		betterTag = string.format("$%s/s > ดีสุด $%s/s", abbr(offerInc), abbr(thr))
	end

	if state.betterMode ~= "Off" and not passesBetter then
		return false, nil
	end

	local anyOtherRule = (next(state.selectedPlants) ~= nil) or state.buyNew or state.buyAnyMutation or (state.minRarityRank > 0)
	if state.betterMode ~= "Off" and not anyOtherRule then
		return true, betterTag
	end

	if state.selectedPlants[seedId] == true then
		return true, "ตรงรายการที่เลือก"
	end
	if state.buyNew and player:GetAttribute("Unlocked_" .. seedId) ~= true then
		return true, "ต้นไม้ใหม่"
	end
	if state.buyAnyMutation and cleanMut ~= nil then
		return true, "ติด Mutation (" .. cleanMut .. ")"
	end
	if state.minRarityRank > 0 and info and info.rank >= state.minRarityRank then
		return true, "ระดับ " .. info.rarity
	end
	return false, nil
end

local function getCurrentOffersText(st)
	if not st then return "-" end
	local parts = {}
	for _, sl in ipairs(st.slots) do
		local seedId = player:GetAttribute(sl.seedAttr)
		local mut = player:GetAttribute(sl.mutAttr)
		if typeof(seedId) == "string" and seedId ~= "" then
			local info = plantById[seedId]
			local nm = (info and info.name) or seedId
			local cost = (info and info.cost) or 0
			local mutStr = (typeof(mut) == "string" and mut ~= "") and ("[" .. mut .. "] ") or ""
			local newStr = (player:GetAttribute("Unlocked_" .. seedId) ~= true) and " ★NEW" or ""
			table.insert(parts, string.format("%s%s ($%s)%s", mutStr, nm, abbr(cost), newStr))
		end
	end
	if #parts == 0 then return "(ว่าง / กำลังสุ่ม)" end
	return table.concat(parts, " | ")
end

-- ==========================================
-- การเคลื่อนที่สั้นๆ และยิง Prompt อย่างปลอดภัย
-- ==========================================
local function getHrp()
	local char = player.Character
	return char and char:FindFirstChild("HumanoidRootPart")
end

local function collectMoneyOnce()
	local pending = getPendingMoney()
	if pending < 1 then return false end
	local plot = getMyPlot()
	local resources = plot and plot:FindFirstChild("Resources")
	local moneyCollect = resources and resources:FindFirstChild("MoneyCollect")
	local claimPart = moneyCollect and moneyCollect:FindFirstChild("ClaimPart")
	local hrp = getHrp()
	if not hrp or not claimPart or not claimPart:IsA("BasePart") then return false end
	if firetouchinterest then
		pcall(function()
			firetouchinterest(hrp, claimPart, 0)
			task.wait(0.05)
			firetouchinterest(hrp, claimPart, 1)
		end)
		lastCollectAt = os.clock()
		return true
	end
	return false
end

local function getLuckTrainerHitbox()
	local plot = getMyPlot()
	local resources = plot and plot:FindFirstChild("Resources")
	local lt = resources and resources:FindFirstChild("LuckTrainer")
	if not lt then return nil end
	for _, ch in ipairs(lt:GetChildren()) do
		if ch:IsA("Model") then
			local hb = ch:FindFirstChild("Hitbox")
			if hb and hb:IsA("BasePart") then
				return hb
			end
		end
	end
	return nil
end

local function tryTapCloverBonus()
	if player:GetAttribute("AtCloverPatch") ~= true then return false end
	if os.clock() - lastBonusTapAt < 1.0 then return false end
	local pg = player:FindFirstChild("PlayerGui")
	local hud = pg and pg:FindFirstChild("CloverPatchHud")
	local bonusBtn = hud and hud:FindFirstChild("BonusButton")
	if bonusBtn and bonusBtn:IsA("GuiObject") and bonusBtn.Visible then
		lastBonusTapAt = os.clock()
		pcall(function()
			TableBonusTap:FireServer()
		end)
		return true
	end
	return false
end

local function tryEquipBest(forceReport)
	lastEquipBestAt = os.clock()
	lastEquipHotbar = player:GetAttribute("HotbarItems")
	local ok, res = pcall(function()
		return PlantsPanel:InvokeServer("EquipBest")
	end)
	if ok and type(res) == "table" and res.ok == true then
		local placed = (type(res.placed) == "number" and res.placed) or 0
		local swapped = (type(res.swapped) == "number" and res.swapped) or 0
		if placed > 0 or swapped > 0 or forceReport then
			state.lastStatusText = string.format("🌟 Equip Best: วาง %d, สลับ %d", placed, swapped)
		end
		return true, placed, swapped
	elseif forceReport then
		state.lastStatusText = "🌟 Equip Best: ไม่มีต้นที่คุ้มกว่าในกระเป๋า"
	end
	return false, 0, 0
end

local function enterLuckTrainer()
	if player:GetAttribute("AtCloverPatch") == true then
		return true
	end
	local hitbox = getLuckTrainerHitbox()
	local hrp = getHrp()
	if not hitbox or not hrp then
		return false, "no_trainer"
	end
	local leaveCd = (Config.CloverPatch and Config.CloverPatch.LeaveCooldown) or 2
	while running and state.altMode and (os.clock() - lastTrainerLeaveAt < leaveCd + 0.1) do
		task.wait(0.1)
	end
	if not running or not state.altMode then return false, "stopped" end

	hrp.CFrame = CFrame.new(hitbox.Position + Vector3.new(0, 1.5, 0))
	hrp.AssemblyLinearVelocity = Vector3.zero
	task.wait(0.16)
	if firetouchinterest then
		pcall(function()
			firetouchinterest(hrp, hitbox, 0)
			task.wait(0.05)
			firetouchinterest(hrp, hitbox, 1)
		end)
	end

	local t0 = os.clock()
	while os.clock() - t0 < 1.8 do
		if player:GetAttribute("AtCloverPatch") == true then
			return true
		end
		task.wait(0.08)
	end
	return player:GetAttribute("AtCloverPatch") == true
end

local function leaveLuckTrainer()
	if player:GetAttribute("AtCloverPatch") ~= true then
		return true
	end
	CloverPatchLeave:FireServer()
	lastTrainerLeaveAt = os.clock()
	local t0 = os.clock()
	while os.clock() - t0 < 2.5 do
		if player:GetAttribute("AtCloverPatch") ~= true then
			break
		end
		task.wait(0.08)
	end
	task.wait(0.15)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if hum and hum.WalkSpeed == 0 then
		hum.WalkSpeed = 16
	end
	return player:GetAttribute("AtCloverPatch") ~= true
end

local function moveNearLever(st)
	local hrp = getHrp()
	if not hrp or not st or not st.btnPart then return false end
	local btnPos = st.btnPart.Position
	local nearestDispDist = 999
	local dispCenter = btnPos
	if #st.slots > 0 then
		dispCenter = st.slots[1].part.Position
		for _, sl in ipairs(st.slots) do
			nearestDispDist = math.min(nearestDispDist, (hrp.Position - sl.part.Position).Magnitude)
		end
	end
	local btnDist = (hrp.Position - btnPos).Magnitude
	-- ต้องอยู่ใกล้คันโยก <= 7.5 และห่างแท่นซื้อ >= 10.8 เพื่อไม่ให้ RollClient ซ่อนคันโยก
	if btnDist > 7.5 or nearestDispDist < 10.8 then
		local away = Vector3.new(btnPos.X - dispCenter.X, 0, btnPos.Z - dispCenter.Z)
		if away.Magnitude < 0.1 then
			away = Vector3.new(1, 0, 0)
		else
			away = away.Unit
		end
		local target = Vector3.new(btnPos.X, math.max(btnPos.Y + 1.5, hrp.Position.Y), btnPos.Z) + away * 3.5
		hrp.CFrame = CFrame.new(target, Vector3.new(btnPos.X, target.Y, btnPos.Z))
		task.wait(0.12)
	end
	return true
end

local function tryBuySlot(sl)
	if not sl or not sl.prompt or not sl.part then return false, "no_prompt" end
	local seedId = player:GetAttribute(sl.seedAttr)
	if typeof(seedId) ~= "string" or seedId == "" then
		return false, "no_offer"
	end
	local info = plantById[seedId]
	local cost = (info and info.cost) or 0
	if getMoney() < cost then
		return false, "no_money"
	end

	local hrp = getHrp()
	if not hrp then return false, "no_hrp" end

	local dispPos = sl.part.Position
	if (hrp.Position - dispPos).Magnitude > 7.5 then
		local toward = Vector3.new(hrp.Position.X - dispPos.X, 0, hrp.Position.Z - dispPos.Z)
		if toward.Magnitude < 0.1 then toward = Vector3.new(0, 0, 1) else toward = toward.Unit end
		local target = Vector3.new(dispPos.X, math.max(3.2, hrp.Position.Y), dispPos.Z) + toward * 3.5
		hrp.CFrame = CFrame.new(target, Vector3.new(dispPos.X, target.Y, dispPos.Z))
		task.wait(0.14)
	end

	if not sl.prompt.Enabled then
		return false, "prompt_disabled"
	end

	local resetSeen = false
	local myPlotName = player:GetAttribute("PlotName")
	local cReset = RollReset.OnClientEvent:Connect(function(pName, sName)
		if pName == myPlotName and (sName == nil or sName == sl.name) then
			resetSeen = true
		end
	end)

	local beforeMoney = getMoney()
	fireproximityprompt(sl.prompt)

	local t0 = os.clock()
	while os.clock() - t0 < 1.8 do
		local curSeed = player:GetAttribute(sl.seedAttr)
		if resetSeen or curSeed == nil or curSeed == "" or getMoney() < beforeMoney then
			break
		end
		task.wait(0.06)
	end
	cReset:Disconnect()

	local boughtOk = resetSeen or (player:GetAttribute(sl.seedAttr) ~= seedId) or (getMoney() < beforeMoney)
	if boughtOk then
		state.buyCount += 1
		local nm = (info and info.name) or seedId
		state.lastStatusText = string.format("ซื้อสำเร็จ: %s ($%s)", nm, abbr(cost))
		if state.autoEquipBest then
			task.spawn(tryEquipBest, false)
		end
		return true, "bought"
	end
	return false, "buy_failed"
end

local function checkAndBuyMatching(st)
	if not st then return false, nil end
	local waitingForMoney = false
	for _, sl in ipairs(st.slots) do
		local seedId = player:GetAttribute(sl.seedAttr)
		local mut = player:GetAttribute(sl.mutAttr)
		local wanted, reason = isOfferWanted(seedId, mut)
		if wanted then
			local info = plantById[seedId]
			local cost = (info and info.cost) or 0
			local nm = (info and info.name) or tostring(seedId)
			if getMoney() < cost then
				if state.waitIfPoor then
					state.lastStatusText = string.format("รอเงินซื้อ %s ($%s) [%s]", nm, abbr(cost), reason or "")
					waitingForMoney = true
				else
					state.lastStatusText = string.format("เจอ %s แต่เงินไม่พอ ($%s) → ข้าม", nm, abbr(cost))
				end
			else
				state.lastStatusText = string.format("กำลังซื้อ %s (%s)...", nm, reason or "")
				local okBuy = tryBuySlot(sl)
				if okBuy then
					return true, "bought"
				end
			end
		end
	end
	return false, waitingForMoney and "wait_money" or nil
end

local function performOneRoll(st)
	if not st or not st.btnPrompt or not st.btnPart then
		state.lastStatusText = "ไม่พบเครื่องสุ่มใน Plot"
		return false, "no_station"
	end

	-- ตรวจว่าของเดิมบนแท่นตรงเงื่อนไขซื้อไหมก่อนสุ่มทับ!
	local didBuy, buyState = checkAndBuyMatching(st)
	if buyState == "wait_money" then
		return false, "wait_money"
	end
	if didBuy then
		task.wait(0.12)
	end

	-- รอหากเกมกำลังเล่นคัตซีนตัวหายาก/ตัวใหม่ และรอคูลดาวน์ปุ่มสุ่มให้พร้อม
	local waitStart = os.clock()
	while (player:GetAttribute("RollCutsceneActive") == true or not st.btnPrompt.Enabled) and (os.clock() - waitStart < 10.0) do
		if not running then return false, "stopped" end
		if player:GetAttribute("RollCutsceneActive") == true then
			state.lastStatusText = "รอคัตซีนต้นไม้ใหม่/ตัวหายากจบ..."
		end
		task.wait(0.08)
	end
	if player:GetAttribute("RollCutsceneActive") == true or not st.btnPrompt.Enabled then
		state.lastStatusText = "ปุ่มสุ่มยังไม่พร้อม"
		return false, "not_enabled"
	end

	if not moveNearLever(st) then
		return false, "no_hrp"
	end

	local tGuard = os.clock()
	while st.btnPrompt.MaxActivationDistance <= 0 and (os.clock() - tGuard < 0.4) do
		task.wait(0.04)
	end

	local myPlotName = player:GetAttribute("PlotName")
	local rollInfo = nil
	local cRoll = RollStarted.OnClientEvent:Connect(function(pName, seedId, rarity, mut, rollTime, slotName)
		if pName == myPlotName then
			rollInfo = {
				seedId = seedId,
				rarity = rarity,
				mut = mut,
				rollTime = (type(rollTime) == "number" and rollTime > 0) and rollTime or (Config.RollTime or 3),
				slotName = slotName,
			}
		end
	end)

	state.lastStatusText = "กำลังดึงคันโยกสุ่ม..."
	fireproximityprompt(st.btnPrompt)

	local tFire = os.clock()
	while os.clock() - tFire < 2.0 do
		if rollInfo then break end
		task.wait(0.05)
	end
	cRoll:Disconnect()

	if not rollInfo then
		state.lastStatusText = "ส่งคำสั่งสุ่มไม่ติด (ลองใหม่อีกครั้ง)"
		cooldownUntil = os.clock() + 0.5
		return false, "no_event"
	end

	state.rollCount += 1
	local info = plantById[rollInfo.seedId]
	local nm = (info and info.name) or tostring(rollInfo.seedId)
	local mutStr = (typeof(rollInfo.mut) == "string" and rollInfo.mut ~= "") and ("[" .. rollInfo.mut .. "] ") or ""
	state.lastRolledText = string.format("%s%s (%s • $%s)", mutStr, nm, rollInfo.rarity or "?", abbr(info and info.cost or 0))
	state.lastStatusText = string.format("กำลังสุ่มได้: %s%s (รอ %.1f วิ)...", mutStr, nm, rollInfo.rollTime)

	-- รอจนอนิเมชันจบ + Prompt พร้อม
	local waitReveal = os.clock()
	local maxWait = rollInfo.rollTime + 2.5
	while os.clock() - waitReveal < maxWait do
		if not running then return false, "stopped" end
		if (os.clock() - waitReveal >= rollInfo.rollTime + 0.25) and st.btnPrompt.Enabled then
			break
		end
		task.wait(0.1)
	end

	-- หลังเปิดรางวัลแล้ว ตรวจซื้อทันทีถ้าตรงเงื่อนไข!
	local boughtAfter, buyAfterState = checkAndBuyMatching(st)
	if not boughtAfter and buyAfterState ~= "wait_money" then
		state.lastStatusText = string.format("สุ่มได้: %s%s (พร้อมสุ่มต่อ)", mutStr, nm)
	end
	cooldownUntil = os.clock() + state.extraDelay
	return true, rollInfo
end

-- ==========================================
-- สร้าง GUI (Parent ใน PlayerGui)
-- ==========================================
local ui = {}
do
	local sg = Instance.new("ScreenGui")
	sg.Name = "RollAPlantAutoGui"
	sg.ResetOnSpawn = false
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	sg.DisplayOrder = 58
	sg.Parent = guiParent
	ui.sg = sg

	local floatBtn = Instance.new("TextButton")
	floatBtn.Name = "FloatBtn"
	floatBtn.Text = "🌱"
	floatBtn.Size = UDim2.fromOffset(44, 44)
	floatBtn.Position = UDim2.new(0, 16, 0.5, -22)
	floatBtn.BackgroundColor3 = Color3.fromRGB(22, 30, 26)
	floatBtn.TextSize = 20
	floatBtn.Font = Enum.Font.GothamBold
	floatBtn.BorderSizePixel = 0
	floatBtn.Parent = sg
	local fc = Instance.new("UICorner")
	fc.CornerRadius = UDim.new(1, 0)
	fc.Parent = floatBtn
	local fs = Instance.new("UIStroke")
	fs.Thickness = 2
	fs.Color = Color3.fromRGB(90, 220, 130)
	fs.Parent = floatBtn
	ui.floatBtn = floatBtn
	ui.floatStroke = fs

	local main = Instance.new("Frame")
	main.Name = "MainFrame"
	main.Size = UDim2.fromOffset(334, 624)
	main.Position = UDim2.new(0, 70, 0.5, -312)
	main.BackgroundColor3 = Color3.fromRGB(18, 22, 30)
	main.BorderSizePixel = 0
	main.Parent = sg
	local mc = Instance.new("UICorner")
	mc.CornerRadius = UDim.new(0, 9)
	mc.Parent = main
	local ms = Instance.new("UIStroke")
	ms.Thickness = 1.5
	ms.Color = Color3.fromRGB(70, 88, 108)
	ms.Parent = main
	ui.main = main

	local topBar = Instance.new("Frame")
	topBar.Size = UDim2.new(1, 0, 0, 30)
	topBar.BackgroundColor3 = Color3.fromRGB(26, 33, 44)
	topBar.BorderSizePixel = 0
	topBar.Parent = main
	local tc = Instance.new("UICorner")
	tc.CornerRadius = UDim.new(0, 9)
	tc.Parent = topBar
	ui.topBar = topBar

	local title = Instance.new("TextLabel")
	title.Text = "🌱 Roll a Plant — Auto Reroll & เลือกซื้อ"
	title.Size = UDim2.new(1, -36, 1, 0)
	title.Position = UDim2.new(0, 10, 0, 0)
	title.BackgroundTransparency = 1
	title.TextColor3 = Color3.fromRGB(240, 248, 242)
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

	local function makeBtn(parent, name, text, x, y, w, h, bg, textSize)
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
		b.Parent = parent
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 5)
		c.Parent = b
		return b
	end

	local function makeLabel(parent, text, x, y, w, h, color, textSize, align)
		local l = Instance.new("TextLabel")
		l.Text = text
		l.Position = UDim2.fromOffset(x, y)
		l.Size = UDim2.fromOffset(w, h)
		l.BackgroundTransparency = 1
		l.TextColor3 = color or Color3.fromRGB(210, 218, 235)
		l.Font = Enum.Font.GothamSemibold
		l.TextSize = textSize or 11
		l.TextXAlignment = align or Enum.TextXAlignment.Left
		l.TextTruncate = Enum.TextTruncate.AtEnd
		l.Parent = parent
		return l
	end

	-- กล่องข้อมูลสถานะ
	local infoBox = Instance.new("Frame")
	infoBox.Position = UDim2.fromOffset(10, 36)
	infoBox.Size = UDim2.fromOffset(314, 58)
	infoBox.BackgroundColor3 = Color3.fromRGB(26, 33, 46)
	infoBox.BorderSizePixel = 0
	infoBox.Parent = main
	local ic = Instance.new("UICorner")
	ic.CornerRadius = UDim.new(0, 6)
	ic.Parent = infoBox

	ui.moneyLabel = makeLabel(main, "เงิน: $0 | สุ่ม: 0 | ซื้อ: 0", 18, 40, 298, 17, Color3.fromRGB(255, 228, 130), 11)
	ui.offerLabel = makeLabel(main, "บนแท่น: -", 18, 57, 298, 17, Color3.fromRGB(165, 235, 255), 10)
	ui.statLabel = makeLabel(main, "ล่าสุด: -", 18, 74, 298, 17, Color3.fromRGB(175, 240, 195), 10)

	-- ปุ่มเปิด/ปิด Auto Reroll & Auto Collect Money
	ui.autoBtn = makeBtn(main, "AutoRollBtn", "🌱 Auto Reroll: ปิด", 10, 100, 155, 30, Color3.fromRGB(165, 48, 48), 11)
	ui.autoCollectBtn = makeBtn(main, "AutoCollectBtn", "💵 Auto Collect: ปิด", 169, 100, 155, 30, Color3.fromRGB(165, 48, 48), 11)

	-- ปุ่มคำสั่งด่วน + หน่วงเวลา
	ui.rollOnceBtn = makeBtn(main, "RollOnceBtn", "🎲 สุ่ม 1 ครั้ง", 10, 136, 102, 26, Color3.fromRGB(58, 102, 182), 10)
	ui.buyNowBtn = makeBtn(main, "BuyNowBtn", "🛒 ซื้อบนแท่น", 116, 136, 102, 26, Color3.fromRGB(48, 132, 82), 10)
	ui.minusDelayBtn = makeBtn(main, "MinusDelayBtn", "-", 224, 136, 24, 26, Color3.fromRGB(48, 56, 76), 12)
	ui.delayLabel = makeLabel(main, "0.2s", 250, 137, 46, 24, Color3.fromRGB(235, 240, 255), 10, Enum.TextXAlignment.Center)
	ui.plusDelayBtn = makeBtn(main, "PlusDelayBtn", "+", 298, 136, 26, 26, Color3.fromRGB(48, 56, 76), 12)

	-- โหมดสลับ Luck Trainer <-> Roll Plant
	ui.altModeBtn = makeBtn(main, "AltModeBtn", "🔄 โหมดสลับ (Luck ↔ Roll): ปิดอยู่", 10, 168, 314, 26, Color3.fromRGB(72, 66, 118), 11)
	makeLabel(main, "ฟาร์ม:", 10, 199, 36, 22, Color3.fromRGB(175, 235, 185), 10)
	ui.minusLuckBtn = makeBtn(main, "MinusLuckBtn", "-", 48, 198, 22, 22, Color3.fromRGB(48, 56, 76), 12)
	ui.luckSecLabel = makeLabel(main, "15s", 72, 199, 38, 22, Color3.fromRGB(235, 245, 238), 10, Enum.TextXAlignment.Center)
	ui.plusLuckBtn = makeBtn(main, "PlusLuckBtn", "+", 112, 198, 22, 22, Color3.fromRGB(48, 56, 76), 12)

	makeLabel(main, "สุ่ม:", 148, 199, 30, 22, Color3.fromRGB(175, 215, 250), 10)
	ui.minusCycleRollBtn = makeBtn(main, "MinusCycleRollBtn", "-", 180, 198, 22, 22, Color3.fromRGB(48, 56, 76), 12)
	ui.cycleRollLabel = makeLabel(main, "3 รอบ", 204, 199, 44, 22, Color3.fromRGB(235, 240, 255), 10, Enum.TextXAlignment.Center)
	ui.plusCycleRollBtn = makeBtn(main, "PlusCycleRollBtn", "+", 250, 198, 22, 22, Color3.fromRGB(48, 56, 76), 12)
	ui.leaveLuckBtn = makeBtn(main, "LeaveLuckBtn", "ออกโต๊ะ", 276, 198, 48, 22, Color3.fromRGB(112, 68, 68), 9)

	-- กฎเสริม Auto Buy
	makeLabel(main, "⚙️ เงื่อนไขซื้ออัตโนมัติ (ใช้ร่วมกับรายการที่ติ๊กด้านล่าง):", 10, 228, 314, 16, Color3.fromRGB(195, 206, 224), 10)
	ui.buyNewBtn = makeBtn(main, "BuyNewBtn", "★ ตัวใหม่: ปิด", 10, 246, 102, 24, Color3.fromRGB(50, 58, 76), 10)
	ui.buyMutBtn = makeBtn(main, "BuyMutBtn", "🌈 ติด Mutation: ปิด", 116, 246, 102, 24, Color3.fromRGB(50, 58, 76), 9)
	ui.minRarBtn = makeBtn(main, "MinRarBtn", "ขั้นต่ำ: ปิด", 222, 246, 102, 24, Color3.fromRGB(50, 58, 76), 9)
	ui.waitPoorBtn = makeBtn(main, "WaitPoorBtn", "💰 งบขาด: ข้ามต่อ", 10, 274, 155, 22, Color3.fromRGB(52, 62, 82), 9)
	ui.autoEquipBtn = makeBtn(main, "AutoEquipBtn", "🌟 Equip Best: ปิด", 169, 274, 155, 22, Color3.fromRGB(52, 62, 82), 10)
	ui.betterModeBtn = makeBtn(main, "BetterModeBtn", "📈 ซื้อเฉพาะที่ดีกว่าที่มี: ปิด", 10, 300, 314, 22, Color3.fromRGB(52, 62, 82), 10)

	-- ส่วนเลือกซื้อรายต้นไม้
	local subPanel = Instance.new("Frame")
	subPanel.Name = "PlantPickerPanel"
	subPanel.Position = UDim2.fromOffset(10, 328)
	subPanel.Size = UDim2.fromOffset(314, 270)
	subPanel.BackgroundColor3 = Color3.fromRGB(24, 29, 40)
	subPanel.BorderSizePixel = 0
	subPanel.Parent = main
	local spc = Instance.new("UICorner")
	spc.CornerRadius = UDim.new(0, 6)
	spc.Parent = subPanel
	local sps = Instance.new("UIStroke")
	sps.Thickness = 1
	sps.Color = Color3.fromRGB(55, 65, 92)
	sps.Parent = subPanel
	ui.subPanel = subPanel

	ui.selectedSummaryLbl = makeLabel(subPanel, "🛒 รายการต้นไม้ที่เลือกซื้อ (0/77 ต้น):", 8, 4, 298, 16, Color3.fromRGB(185, 230, 195), 10)

	-- ช่องค้นหา
	local searchBox = Instance.new("TextBox")
	searchBox.Name = "SearchBox"
	searchBox.Position = UDim2.fromOffset(6, 23)
	searchBox.Size = UDim2.fromOffset(302, 22)
	searchBox.BackgroundColor3 = Color3.fromRGB(16, 20, 30)
	searchBox.TextColor3 = Color3.fromRGB(235, 240, 255)
	searchBox.PlaceholderText = "🔍 พิมพ์ค้นหาชื่อต้นไม้ (เช่น Daisy, Frost, Gate)..."
	searchBox.PlaceholderColor3 = Color3.fromRGB(120, 130, 152)
	searchBox.Text = ""
	searchBox.ClearTextOnFocus = false
	searchBox.Font = Enum.Font.Gotham
	searchBox.TextSize = 10
	searchBox.TextXAlignment = Enum.TextXAlignment.Left
	searchBox.BorderSizePixel = 0
	searchBox.Parent = subPanel
	local sbc = Instance.new("UICorner")
	sbc.CornerRadius = UDim.new(0, 4)
	sbc.Parent = searchBox
	local sbPad = Instance.new("UIPadding")
	sbPad.PaddingLeft = UDim.new(0, 6)
	sbPad.Parent = searchBox
	ui.searchBox = searchBox

	-- ปุ่ม Filter หมวด & ระดับ
	ui.catFilterBtn = makeBtn(subPanel, "CatFilterBtn", "หมวด: ทั้งหมด ▾", 6, 49, 149, 22, Color3.fromRGB(48, 58, 82), 10)
	ui.rarFilterBtn = makeBtn(subPanel, "RarFilterBtn", "ระดับ: ทั้งหมด ▾", 159, 49, 149, 22, Color3.fromRGB(48, 58, 82), 10)

	-- ปุ่มเลือก/ล้างที่กรอง
	ui.selectFilteredBtn = makeBtn(subPanel, "SelectFilteredBtn", "✅ เลือกที่กรอง", 6, 75, 149, 22, Color3.fromRGB(42, 114, 72), 10)
	ui.clearFilteredBtn = makeBtn(subPanel, "ClearFilteredBtn", "❌ ยกเลิกที่กรอง", 159, 75, 149, 22, Color3.fromRGB(148, 56, 56), 10)

	-- รายชื่อต้นไม้ทั้ง 77 ต้น
	local listFrame = Instance.new("ScrollingFrame")
	listFrame.Name = "PlantScroll"
	listFrame.Position = UDim2.fromOffset(6, 102)
	listFrame.Size = UDim2.fromOffset(302, 162)
	listFrame.BackgroundColor3 = Color3.fromRGB(16, 20, 29)
	listFrame.BorderSizePixel = 0
	listFrame.ScrollBarThickness = 5
	listFrame.ScrollBarImageColor3 = Color3.fromRGB(90, 220, 130)
	listFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
	listFrame.CanvasSize = UDim2.fromOffset(0, 0)
	listFrame.Parent = subPanel
	local lfc = Instance.new("UICorner")
	lfc.CornerRadius = UDim.new(0, 5)
	lfc.Parent = listFrame
	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 3)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = listFrame
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 3)
	pad.PaddingBottom = UDim.new(0, 3)
	pad.PaddingLeft = UDim.new(0, 3)
	pad.PaddingRight = UDim.new(0, 6)
	pad.Parent = listFrame
	ui.listFrame = listFrame

	ui.plantRows = {}
	for idx, item in ipairs(allPlants) do
		local row = Instance.new("TextButton")
		row.Name = "Plant_" .. item.id
		row.LayoutOrder = idx
		row.Size = UDim2.new(1, 0, 0, 24)
		row.BackgroundColor3 = Color3.fromRGB(28, 34, 48)
		row.AutoButtonColor = false
		row.Text = ""
		row.BorderSizePixel = 0
		row.Parent = listFrame
		local rc = Instance.new("UICorner")
		rc.CornerRadius = UDim.new(0, 4)
		rc.Parent = row

		local bar = Instance.new("Frame")
		bar.Size = UDim2.fromOffset(4, 16)
		bar.Position = UDim2.fromOffset(4, 4)
		bar.BackgroundColor3 = rarityColorMap[item.rarity] or Color3.fromRGB(170, 180, 195)
		bar.BorderSizePixel = 0
		bar.Parent = row
		local bc = Instance.new("UICorner")
		bc.CornerRadius = UDim.new(0, 2)
		bc.Parent = bar

		local titleLbl = Instance.new("TextLabel")
		titleLbl.Name = "Title"
		titleLbl.Position = UDim2.fromOffset(12, 0)
		titleLbl.Size = UDim2.new(1, -74, 1, 0)
		titleLbl.BackgroundTransparency = 1
		titleLbl.Text = string.format("%s ($%s)", item.name, abbr(item.cost))
		titleLbl.TextColor3 = Color3.fromRGB(230, 236, 248)
		titleLbl.Font = Enum.Font.GothamSemibold
		titleLbl.TextSize = 10
		titleLbl.TextXAlignment = Enum.TextXAlignment.Left
		titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
		titleLbl.Parent = row

		local badge = Instance.new("TextLabel")
		badge.Name = "Badge"
		badge.AnchorPoint = Vector2.new(1, 0.5)
		badge.Position = UDim2.new(1, -4, 0.5, 0)
		badge.Size = UDim2.fromOffset(54, 18)
		badge.BackgroundColor3 = Color3.fromRGB(52, 58, 76)
		badge.Text = "ข้าม"
		badge.TextColor3 = Color3.new(1, 1, 1)
		badge.Font = Enum.Font.GothamBold
		badge.TextSize = 9
		badge.BorderSizePixel = 0
		badge.Parent = row
		local bgc = Instance.new("UICorner")
		bgc.CornerRadius = UDim.new(0, 4)
		bgc.Parent = badge

		ui.plantRows[item.id] = {
			item = item,
			row = row,
			title = titleLbl,
			badge = badge,
		}
	end

	ui.statusLabel = makeLabel(main, "สถานะ: พร้อมทำงาน", 10, 603, 314, 16, Color3.fromRGB(165, 220, 255), 10)
end

-- ==========================================
-- อัปเดต UI และ Config
-- ==========================================
local function countSelectedPlants()
	local n = 0
	for id, v in pairs(state.selectedPlants) do
		if v == true and plantById[id] then
			n += 1
		end
	end
	return n
end

local function getMinRarityLabel()
	for _, ch in ipairs(minRarityChoices) do
		if ch.rank == state.minRarityRank then
			return ch.label
		end
	end
	return "ขั้นต่ำ: ปิด"
end

local function refreshUi()
	local ok, err = xpcall(function()
		local st = getStationParts()
		local money = getMoney()
		local pending = getPendingMoney()
		ui.moneyLabel.Text = string.format("เงิน: $%s (+$%s) | สุ่ม: %d | ซื้อ: %d", abbr(money), abbr(pending), state.rollCount, state.buyCount)
		ui.offerLabel.Text = "บนแท่น: " .. getCurrentOffersText(st)
		ui.statLabel.Text = "ล่าสุด: " .. tostring(state.lastRolledText)

		if state.autoReroll then
			ui.autoBtn.Text = "🌱 Auto Reroll: เปิด"
			ui.autoBtn.BackgroundColor3 = Color3.fromRGB(38, 138, 80)
		else
			ui.autoBtn.Text = "🌱 Auto Reroll: ปิด"
			ui.autoBtn.BackgroundColor3 = Color3.fromRGB(165, 48, 48)
		end

		if state.autoCollectMoney then
			ui.autoCollectBtn.Text = "💵 Auto Collect: เปิด"
			ui.autoCollectBtn.BackgroundColor3 = Color3.fromRGB(38, 138, 80)
		else
			ui.autoCollectBtn.Text = "💵 Auto Collect: ปิด"
			ui.autoCollectBtn.BackgroundColor3 = Color3.fromRGB(165, 48, 48)
		end

		if state.autoReroll or state.autoCollectMoney or state.altMode or state.autoEquipBest then
			ui.floatStroke.Color = Color3.fromRGB(80, 240, 140)
		else
			ui.floatStroke.Color = Color3.fromRGB(115, 165, 255)
		end

		if state.altMode then
			local phaseTag = (player:GetAttribute("AtCloverPatch") == true) and "กำลังฟาร์ม Luck" or "กำลังสุ่ม"
			ui.altModeBtn.Text = "🔄 โหมดสลับ (Luck ↔ Roll): เปิด (" .. phaseTag .. ")"
			ui.altModeBtn.BackgroundColor3 = Color3.fromRGB(46, 136, 118)
		else
			ui.altModeBtn.Text = "🔄 โหมดสลับ (Luck ↔ Roll): ปิดอยู่"
			ui.altModeBtn.BackgroundColor3 = Color3.fromRGB(72, 66, 118)
		end
		ui.luckSecLabel.Text = string.format("%ds", state.luckTrainSec)
		ui.cycleRollLabel.Text = string.format("%d รอบ", state.rollsPerCycle)

		ui.delayLabel.Text = string.format("พัก %.2fs", state.extraDelay)

		ui.buyNewBtn.Text = state.buyNew and "★ ตัวใหม่: เปิด" or "★ ตัวใหม่: ปิด"
		ui.buyNewBtn.BackgroundColor3 = state.buyNew and Color3.fromRGB(46, 128, 76) or Color3.fromRGB(50, 58, 76)

		ui.buyMutBtn.Text = state.buyAnyMutation and "🌈 Mutation: เปิด" or "🌈 Mutation: ปิด"
		ui.buyMutBtn.BackgroundColor3 = state.buyAnyMutation and Color3.fromRGB(130, 82, 175) or Color3.fromRGB(50, 58, 76)

		ui.minRarBtn.Text = getMinRarityLabel()
		ui.minRarBtn.BackgroundColor3 = (state.minRarityRank > 0) and Color3.fromRGB(168, 112, 42) or Color3.fromRGB(50, 58, 76)

		if state.waitIfPoor then
			ui.waitPoorBtn.Text = "💰 งบขาด: หยุดรอเงิน"
			ui.waitPoorBtn.BackgroundColor3 = Color3.fromRGB(135, 105, 42)
		else
			ui.waitPoorBtn.Text = "💰 งบขาด: ข้ามต่อ"
			ui.waitPoorBtn.BackgroundColor3 = Color3.fromRGB(52, 62, 82)
		end

		if state.autoEquipBest then
			ui.autoEquipBtn.Text = "🌟 Equip Best: เปิด"
			ui.autoEquipBtn.BackgroundColor3 = Color3.fromRGB(46, 132, 82)
		else
			ui.autoEquipBtn.Text = "🌟 Equip Best: ปิด"
			ui.autoEquipBtn.BackgroundColor3 = Color3.fromRGB(52, 62, 82)
		end

		if state.betterMode == "Worst" then
			local incStats = getOwnedIncomeStats()
			local thr = (incStats.plantedCount > 0) and incStats.worstInc or 0
			ui.betterModeBtn.Text = string.format("📈 ดีกว่าที่มีเท่านั้น: แทนตัวแย่สุด (>$%s/s)", abbr(thr))
			ui.betterModeBtn.BackgroundColor3 = Color3.fromRGB(42, 126, 148)
		elseif state.betterMode == "Best" then
			local incStats = getOwnedIncomeStats()
			ui.betterModeBtn.Text = string.format("📈 ดีกว่าที่มีเท่านั้น: แซงตัวดีสุด (>$%s/s)", abbr(incStats.bestInc))
			ui.betterModeBtn.BackgroundColor3 = Color3.fromRGB(128, 76, 168)
		else
			ui.betterModeBtn.Text = "📈 ซื้อเฉพาะต้นที่ดีกว่าที่มี: ปิด"
			ui.betterModeBtn.BackgroundColor3 = Color3.fromRGB(52, 62, 82)
		end

		local selCount = countSelectedPlants()
		ui.selectedSummaryLbl.Text = string.format("🛒 รายการต้นไม้ที่เลือกซื้อ (%d/%d ต้น):", selCount, #allPlants)
		ui.catFilterBtn.Text = (catLabels[state.filterCat] or ("หมวด: " .. state.filterCat)) .. " ▾"
		ui.rarFilterBtn.Text = ((state.filterRarity == "All") and "ระดับ: ทั้งหมด" or ("ระดับ: " .. state.filterRarity)) .. " ▾"

		local filtered = getFilteredPlants()
		ui.selectFilteredBtn.Text = string.format("✅ เลือกที่กรอง (%d)", #filtered)
		ui.clearFilteredBtn.Text = string.format("❌ ยกเลิกที่กรอง (%d)", #filtered)

		local filteredSet = {}
		for _, item in ipairs(filtered) do
			filteredSet[item.id] = true
		end

		for _, item in ipairs(allPlants) do
			local entry = ui.plantRows[item.id]
			local show = filteredSet[item.id] == true
			entry.row.Visible = show
			if show then
				local ownedTag = (player:GetAttribute("Unlocked_" .. item.id) == true) and "" or " ★ใหม่"
				entry.title.Text = string.format("%s ($%s · %s)%s", item.name, abbr(item.cost), item.rarity, ownedTag)
				local selected = state.selectedPlants[item.id] == true
				if selected then
					entry.row.BackgroundColor3 = Color3.fromRGB(28, 52, 40)
					entry.badge.BackgroundColor3 = Color3.fromRGB(46, 132, 82)
					entry.badge.Text = "✅ ซื้อ"
				else
					entry.row.BackgroundColor3 = Color3.fromRGB(28, 34, 48)
					entry.badge.BackgroundColor3 = Color3.fromRGB(58, 64, 82)
					entry.badge.Text = "ข้าม"
				end
			end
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
			autoReroll = state.autoReroll,
			autoCollectMoney = state.autoCollectMoney,
			autoEquipBest = state.autoEquipBest,
			altMode = state.altMode,
			luckTrainSec = state.luckTrainSec,
			rollsPerCycle = state.rollsPerCycle,
			selectedPlants = state.selectedPlants,
			buyNew = state.buyNew,
			buyAnyMutation = state.buyAnyMutation,
			minRarityRank = state.minRarityRank,
			betterMode = state.betterMode,
			waitIfPoor = state.waitIfPoor,
			extraDelay = state.extraDelay,
			filterCat = state.filterCat,
			filterRarity = state.filterRarity,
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
	if type(cfg.autoReroll) == "boolean" then state.autoReroll = cfg.autoReroll end
	if type(cfg.autoCollectMoney) == "boolean" then state.autoCollectMoney = cfg.autoCollectMoney end
	if type(cfg.autoEquipBest) == "boolean" then state.autoEquipBest = cfg.autoEquipBest end
	if type(cfg.altMode) == "boolean" then state.altMode = cfg.altMode end
	if type(cfg.luckTrainSec) == "number" then state.luckTrainSec = math.clamp(math.floor(cfg.luckTrainSec), 5, 120) end
	if type(cfg.rollsPerCycle) == "number" then state.rollsPerCycle = math.clamp(math.floor(cfg.rollsPerCycle), 1, 20) end
	if type(cfg.selectedPlants) == "table" then
		state.selectedPlants = {}
		for k, v in pairs(cfg.selectedPlants) do
			if v == true and plantById[k] then state.selectedPlants[k] = true end
		end
	end
	if type(cfg.buyNew) == "boolean" then state.buyNew = cfg.buyNew end
	if type(cfg.buyAnyMutation) == "boolean" then state.buyAnyMutation = cfg.buyAnyMutation end
	if type(cfg.minRarityRank) == "number" then state.minRarityRank = cfg.minRarityRank end
	if cfg.betterMode == "Off" or cfg.betterMode == "Worst" or cfg.betterMode == "Best" then state.betterMode = cfg.betterMode end
	if type(cfg.waitIfPoor) == "boolean" then state.waitIfPoor = cfg.waitIfPoor end
	if type(cfg.extraDelay) == "number" then state.extraDelay = math.clamp(cfg.extraDelay, 0.0, 5.0) end
	if type(cfg.filterCat) == "string" and table.find(catOrder, cfg.filterCat) then state.filterCat = cfg.filterCat end
	if type(cfg.filterRarity) == "string" and table.find(rarityOrder, cfg.filterRarity) then state.filterRarity = cfg.filterRarity end
	if type(cfg.mainPos) == "table" and #cfg.mainPos == 4 then
		ui.main.Position = UDim2.new(cfg.mainPos[1], cfg.mainPos[2], cfg.mainPos[3], cfg.mainPos[4])
	end
	if type(cfg.floatPos) == "table" and #cfg.floatPos == 4 then
		ui.floatBtn.Position = UDim2.new(cfg.floatPos[1], cfg.floatPos[2], cfg.floatPos[3], cfg.floatPos[4])
	end
	suppressSave = false
end

-- ==========================================
-- ปุ่มควบคุม
-- ==========================================
ui.autoBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.autoReroll = not state.autoReroll
		if state.autoReroll and state.altMode then
			state.altMode = false
		end
		state.lastStatusText = state.autoReroll and "เปิด Auto Reroll แล้ว" or "ปิด Auto Reroll แล้ว"
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.altModeBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.altMode = not state.altMode
		if state.altMode then
			state.autoReroll = false
			state.lastStatusText = "เปิดโหมดสลับ Luck ↔ Roll แล้ว"
		else
			state.lastStatusText = "ปิดโหมดสลับแล้ว"
		end
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.minusLuckBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.luckTrainSec = math.clamp(state.luckTrainSec - 5, 5, 120)
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.plusLuckBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.luckTrainSec = math.clamp(state.luckTrainSec + 5, 5, 120)
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.minusCycleRollBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.rollsPerCycle = math.clamp(state.rollsPerCycle - 1, 1, 20)
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.plusCycleRollBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.rollsPerCycle = math.clamp(state.rollsPerCycle + 1, 1, 20)
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.leaveLuckBtn.MouseButton1Click:Connect(function()
	task.spawn(function()
		local ok, err = xpcall(function()
			leaveLuckTrainer()
			state.lastStatusText = "ออกจากโต๊ะ Luck Trainer แล้ว"
			refreshUi()
		end, debug.traceback)
		if not ok then reportErr(err) end
	end)
end)

ui.autoCollectBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.autoCollectMoney = not state.autoCollectMoney
		state.lastStatusText = state.autoCollectMoney and "เปิด Auto Collect Money แล้ว" or "ปิด Auto Collect Money แล้ว"
		if state.autoCollectMoney then
			task.spawn(collectMoneyOnce)
		end
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.rollOnceBtn.MouseButton1Click:Connect(function()
	task.spawn(function()
		if isBusyStep then return end
		isBusyStep = true
		local ok, err = xpcall(function()
			performOneRoll(getStationParts())
			refreshUi()
		end, debug.traceback)
		isBusyStep = false
		if not ok then reportErr(err) end
	end)
end)

ui.buyNowBtn.MouseButton1Click:Connect(function()
	task.spawn(function()
		if isBusyStep then return end
		isBusyStep = true
		local ok, err = xpcall(function()
			local st = getStationParts()
			if not st or #st.slots == 0 then
				state.lastStatusText = "ไม่พบแท่นซื้อ"
			else
				local boughtAny = false
				for _, sl in ipairs(st.slots) do
					local seedId = player:GetAttribute(sl.seedAttr)
					if typeof(seedId) == "string" and seedId ~= "" then
						local okBuy, res = tryBuySlot(sl)
						if okBuy then
							boughtAny = true
						elseif res == "no_money" then
							local info = plantById[seedId]
							state.lastStatusText = string.format("เงินไม่พอซื้อ %s ($%s)", info and info.name or seedId, abbr(info and info.cost or 0))
						end
					end
				end
				if not boughtAny and state.lastStatusText == "พร้อมทำงาน" then
					state.lastStatusText = "ไม่มีต้นไม้ที่ซื้อได้บนแท่น"
				end
			end
			refreshUi()
		end, debug.traceback)
		isBusyStep = false
		if not ok then reportErr(err) end
	end)
end)

ui.minusDelayBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.extraDelay = math.clamp(math.floor((state.extraDelay - 0.25) * 100 + 0.5) / 100, 0.0, 5.0)
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.plusDelayBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.extraDelay = math.clamp(math.floor((state.extraDelay + 0.25) * 100 + 0.5) / 100, 0.0, 5.0)
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.buyNewBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.buyNew = not state.buyNew
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.buyMutBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.buyAnyMutation = not state.buyAnyMutation
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.minRarBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		local curIdx = 1
		for idx, ch in ipairs(minRarityChoices) do
			if ch.rank == state.minRarityRank then
				curIdx = idx
				break
			end
		end
		local nextIdx = (curIdx % #minRarityChoices) + 1
		state.minRarityRank = minRarityChoices[nextIdx].rank
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.waitPoorBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.waitIfPoor = not state.waitIfPoor
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.autoEquipBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		state.autoEquipBest = not state.autoEquipBest
		state.lastStatusText = state.autoEquipBest and "เปิด Auto Equip Best แล้ว" or "ปิด Auto Equip Best แล้ว"
		if state.autoEquipBest then
			task.spawn(tryEquipBest, true)
		end
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.betterModeBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		if state.betterMode == "Off" then
			state.betterMode = "Worst"
			state.lastStatusText = "ซื้อเฉพาะต้นที่รายได้สูงกว่าตัวแย่สุดในแปลง"
		elseif state.betterMode == "Worst" then
			state.betterMode = "Best"
			state.lastStatusText = "ซื้อเฉพาะต้นที่รายได้สูงกว่าตัวดีสุดที่มี"
		else
			state.betterMode = "Off"
			state.lastStatusText = "ปิดตัวกรองเฉพาะต้นที่ดีกว่าที่มีแล้ว"
		end
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.catFilterBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		local idx = table.find(catOrder, state.filterCat) or 1
		state.filterCat = catOrder[(idx % #catOrder) + 1]
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.rarFilterBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		local idx = table.find(rarityOrder, state.filterRarity) or 1
		state.filterRarity = rarityOrder[(idx % #rarityOrder) + 1]
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

table.insert(connections, ui.searchBox:GetPropertyChangedSignal("Text"):Connect(function()
	local ok, err = xpcall(function()
		state.searchText = ui.searchBox.Text or ""
		refreshUi()
	end, debug.traceback)
	if not ok then reportErr(err) end
end))

ui.selectFilteredBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		local filtered = getFilteredPlants()
		for _, item in ipairs(filtered) do
			state.selectedPlants[item.id] = true
		end
		state.lastStatusText = string.format("เลือกซื้อเพิ่ม %d ต้น", #filtered)
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

ui.clearFilteredBtn.MouseButton1Click:Connect(function()
	local ok, err = xpcall(function()
		local filtered = getFilteredPlants()
		for _, item in ipairs(filtered) do
			state.selectedPlants[item.id] = nil
		end
		state.lastStatusText = string.format("ยกเลิกเลือก %d ต้น", #filtered)
		refreshUi()
		saveConfig()
	end, debug.traceback)
	if not ok then reportErr(err) end
end)

for id, entry in pairs(ui.plantRows) do
	entry.row.MouseButton1Click:Connect(function()
		local ok, err = xpcall(function()
			if state.selectedPlants[id] then
				state.selectedPlants[id] = nil
			else
				state.selectedPlants[id] = true
			end
			refreshUi()
			saveConfig()
		end, debug.traceback)
		if not ok then reportErr(err) end
	end)
end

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

-- ลูป Auto Collect Money & Auto Equip Best แยกอิสระ
task.spawn(function()
	while running do
		local okCol, errCol = xpcall(function()
			local claimCd = (Config.MoneyClaim and Config.MoneyClaim.CooldownSeconds) or 1
			if state.autoCollectMoney and (os.clock() - lastCollectAt >= claimCd + 0.15) then
				collectMoneyOnce()
			end
			if state.autoEquipBest then
				local curHotbar = player:GetAttribute("HotbarItems")
				local changed = (curHotbar ~= lastEquipHotbar)
				if (changed and os.clock() - lastEquipBestAt >= 1.2) or (os.clock() - lastEquipBestAt >= 6.0) then
					tryEquipBest(false)
				end
			end
		end, debug.traceback)
		if not okCol then
			reportErr(errCol)
		end
		task.wait(0.35)
	end
end)

-- ==========================================
-- ลูป Auto Reroll & โหมดสลับหลัก
-- ==========================================
task.spawn(function()
	while running do
		local okLoop, errLoop = xpcall(function()
			if state.altMode and not isBusyStep then
				isBusyStep = true
				local okAlt, errAlt = xpcall(function()
					-- ช่วงที่ 1: ฟาร์ม Luck Trainer
					local entered = enterLuckTrainer()
					if entered then
						local tStart = os.clock()
						while running and state.altMode and (os.clock() - tStart < state.luckTrainSec) do
							tryTapCloverBonus()
							local rem = math.max(0, math.ceil(state.luckTrainSec - (os.clock() - tStart)))
							state.lastStatusText = string.format("🍀 ฟาร์ม Luck (เหลือ %d วิ) • Luck: %s", rem, abbr(player:GetAttribute("FarmedLuck") or 0))
							task.wait(0.25)
						end
					else
						state.lastStatusText = "⚠️ เข้า Luck Trainer ไม่ได้ → ไปสุ่มแทน"
					end

					if not running or not state.altMode then return end

					-- ช่วงที่ 2: ออกจาก Luck Trainer แล้วสุ่ม + ซื้อตามจำนวนรอบ
					leaveLuckTrainer()
					for i = 1, state.rollsPerCycle do
						if not running or not state.altMode then break end
						state.lastStatusText = string.format("🔄 สุ่มรอบสลับ %d/%d...", i, state.rollsPerCycle)
						local _, resCode = performOneRoll(getStationParts())
						if resCode == "wait_money" then
							break
						end
						if i < state.rollsPerCycle then
							task.wait(math.max(0.15, state.extraDelay))
						end
					end
				end, debug.traceback)
				isBusyStep = false
				if not okAlt then
					reportErr(errAlt)
					task.wait(1.0)
				end
			elseif state.autoReroll and not isBusyStep and os.clock() >= cooldownUntil then
				isBusyStep = true
				local okR, resOrErr = xpcall(function()
					return performOneRoll(getStationParts())
				end, debug.traceback)
				isBusyStep = false
				if not okR then
					reportErr(resOrErr)
					cooldownUntil = os.clock() + 1.0
				end
			end
			if ui.main and ui.main.Visible then
				refreshUi()
			end
		end, debug.traceback)
		if not okLoop then
			reportErr(errLoop)
		end
		task.wait(0.2)
	end
end)

_G.__RollAPlantCleanup = function()
	running = false
	for _, c in ipairs(connections) do
		pcall(function() c:Disconnect() end)
	end
	table.clear(connections)
end

loadConfig()
refreshUi()
print(string.format("[RollAPlantAuto] Loaded! Plants=%d autoReroll=%s", #allPlants, tostring(state.autoReroll)))
