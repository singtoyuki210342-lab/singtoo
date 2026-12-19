-- ========================================================
-- 🎮 Invasion Auto Play (เลือกตัวลง) & Auto Replay
-- ========================================================
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local Workspace = game:GetService("Workspace")
local CoreGui = game:GetService("CoreGui")

local okVU, VirtualUser = pcall(function() return game:GetService("VirtualUser") end)
if not okVU then VirtualUser = nil end

local player = Players.LocalPlayer
local CONFIG_FILE = "invasion_auto_replay_config.json"

if _G.__InvasionAutoReplayCleanup then
	pcall(_G.__InvasionAutoReplayCleanup)
	_G.__InvasionAutoReplayCleanup = nil
end

_G.__InvasionAutoReplayLastError = nil
_G.__InvasionAutoReplayBootStage = "start"

local okBoot, errBoot = xpcall(function()

local function restoreCapability()
	if setthreadidentity then
		pcall(setthreadidentity, 8)
	end
end

-- ==========================================
-- Events, Modules & State Objects
-- ==========================================
local Events = ReplicatedStorage:WaitForChild("Events")
local RetryEvent = Events:FindFirstChild("Retry")
local ChangeSettingEvent = Events:FindFirstChild("ChangeSetting")
local MatchRestartedEvent = Events:FindFirstChild("MatchRestarted")
local StartWaveEvent = Events:FindFirstChild("StartWave")
local SpawnUnitEvent = Events:FindFirstChild("SpawnUnit")
local SetAutoSpawnSlotEvent = Events:FindFirstChild("SetAutoSpawnSlot")
local GetUnitsEquippedInfoFn = Events:FindFirstChild("GetUnitsEquippedInfo")

local GameFinished = ReplicatedStorage:FindFirstChild("GameFinished")
local GameStarted = ReplicatedStorage:FindFirstChild("GameStarted")
local MapInfo = ReplicatedStorage:FindFirstChild("MapInfo")
local MapValue = MapInfo and MapInfo:FindFirstChild("Map")
local WaveValue = MapInfo and MapInfo:FindFirstChild("Wave")
local DiffValue = MapInfo and MapInfo:FindFirstChild("Difficulty")

local PlayerValues = player:WaitForChild("PlayerValues")
local PlayerRetreated = PlayerValues:FindFirstChild("PlayerRetreated")
local EnergyValue = PlayerValues:FindFirstChild("Energy")
local MaxEnergyValue = PlayerValues:FindFirstChild("MaxEnergy")

local function isInMatch()
	return GameStarted ~= nil and GameFinished ~= nil and SpawnUnitEvent ~= nil
end

local UnitStats = nil
pcall(function()
	UnitStats = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("UnitStats"))
end)
restoreCapability()

-- ==========================================
-- State & Config
-- ==========================================
local state = _G.__InvasionAutoReplayState or {}
if state.autoPlay == nil then state.autoPlay = true end
if state.waitForExpensive == nil then state.waitForExpensive = true end
if state.autoReplay == nil then state.autoReplay = true end
if state.autoReady == nil then state.autoReady = true end
if state.antiAfk == nil then state.antiAfk = true end
if type(state.selectedSlots) ~= "table" then
	state.selectedSlots = { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true }
else
	for i = 1, 5 do
		if state.selectedSlots[i] == nil then
			state.selectedSlots[i] = true
		end
	end
end
if state.unitsSpawned == nil then state.unitsSpawned = 0 end
if state.replaysCount == nil then state.replaysCount = 0 end
if state.lastStatus == nil then state.lastStatus = "พร้อมทำงาน" end
_G.__InvasionAutoReplayState = state

local running = true
local suppressSave = false
local connections = {}
local lastInputAt = os.clock()
local lastRetrySentAt = 0
local lastReadyClickAt = 0
local lastAfkPingAt = 0
local lastAutoSpawnSyncAt = 0
local lastLobbyEqFetchAt = 0
local cachedLobbyEquipped = nil
local retryPendingForFinish = false
local lastSpawnAtBySlot = {}

local function reportErr(err)
	_G.__InvasionAutoReplayLastError = tostring(err)
	state.lastStatus = "Error: " .. tostring(err)
end

local function pulseAntiAfk()
	lastAfkPingAt = os.clock()
	if VirtualUser then
		pcall(function()
			VirtualUser:CaptureController()
			VirtualUser:ClickButton2(Vector2.new(0, 0))
		end)
	end
end

local function syncGameSetting(name, val)
	if not ChangeSettingEvent then return end
	pcall(function()
		if player:GetAttribute("Setting_" .. name) ~= val then
			ChangeSettingEvent:FireServer(name, val)
		end
	end)
	restoreCapability()
end

-- ==========================================
-- Equipped Unit Slots Reader
-- ==========================================
local function readEquippedSlots()
	local slots = {}
	local pg = player:FindFirstChildOfClass("PlayerGui")
	local su = pg and pg:FindFirstChild("SpawnUnits")
	local ue = su and su:FindFirstChild("UnitsEquipped")
	local umf = ue and ue:FindFirstChild("UnitsMainFrame")

	if not umf and GetUnitsEquippedInfoFn and (os.clock() - lastLobbyEqFetchAt) >= 2.5 then
		lastLobbyEqFetchAt = os.clock()
		local okEq, resEq = pcall(function()
			return GetUnitsEquippedInfoFn:InvokeServer()
		end)
		restoreCapability()
		if okEq and type(resEq) == "table" then
			cachedLobbyEquipped = resEq
		end
	end

	for i = 1, 5 do
		local info = {
			index = i,
			unit = "",
			displayName = "ว่าง",
			cost = 0,
			cdVisible = false,
			isBoss = false,
			isLocked = false,
			visible = false,
		}
		local slotFrame = umf and umf:FindFirstChild("UnitSlot" .. i)
		if slotFrame then
			info.visible = slotFrame.Visible
			local eq = slotFrame:FindFirstChild("EquippedUnit")
			local uName = eq and tostring(eq.Value) or ""
			if uName ~= "" and uName ~= "None" then
				info.unit = uName
				info.displayName = uName
				local prof = slotFrame:FindFirstChild("UnitProfile")
				local unitCard = prof and prof:FindFirstChild(uName)
				if unitCard then
					local unitNode = unitCard:FindFirstChild("Unit", true)
					local nameLbl = unitNode and unitNode:FindFirstChild("NameText")
					if nameLbl and nameLbl:IsA("TextLabel") and nameLbl.Text ~= "" then
						info.displayName = nameLbl.Text
					end
					local cdFrame = unitNode and unitNode:FindFirstChild("CooldownFrame")
					info.cdVisible = cdFrame and cdFrame:IsA("GuiObject") and cdFrame.Visible or false
				end
				local eFrame = slotFrame:FindFirstChild("EnergyFrame")
				local eTxt = eFrame and eFrame:FindFirstChild("EnergyText", true)
				if eTxt and eTxt:IsA("TextLabel") then
					local parsedCost = tonumber(eTxt.Text)
					if parsedCost then
						info.cost = parsedCost
					end
				end
				local lockFolder = slotFrame:FindFirstChild("LockedSlotEffects")
				if lockFolder then
					for _, child in ipairs(lockFolder:GetChildren()) do
						if child:IsA("GuiObject") and child.Visible then
							info.isLocked = true
							break
						end
					end
				end
				if UnitStats then
					local okS, st = pcall(UnitStats.GetStats, uName)
					restoreCapability()
					if okS and type(st) == "table" then
						if info.cost == 0 and tonumber(st.EnergyCost) then
							info.cost = tonumber(st.EnergyCost)
						end
						if st.Rarity == 6 then
							info.isBoss = true
						end
					end
				end
			end
		elseif type(cachedLobbyEquipped) == "table" then
			local uName = tostring(cachedLobbyEquipped[tostring(i)] or "")
			if uName ~= "" and uName ~= "None" then
				info.unit = uName
				info.displayName = uName
				info.visible = true
				if UnitStats then
					local okS, st = pcall(UnitStats.GetStats, uName)
					restoreCapability()
					if okS and type(st) == "table" then
						info.cost = tonumber(st.EnergyCost) or 0
						if st.Rarity == 6 then
							info.isBoss = true
						end
					end
				end
			end
		end
		slots[i] = info
	end
	return slots
end

-- ==========================================
-- UI Construction
-- ==========================================
local ui = {}
do
	restoreCapability()
	local old = CoreGui:FindFirstChild("InvasionAutoReplayGui")
	if old then old:Destroy() end

	local sg = Instance.new("ScreenGui")
	sg.Name = "InvasionAutoReplayGui"
	sg.ResetOnSpawn = false
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	sg.DisplayOrder = 2000
	sg.Parent = CoreGui
	ui.sg = sg

	local floatBtn = Instance.new("TextButton")
	floatBtn.Name = "FloatToggle"
	floatBtn.Size = UDim2.fromOffset(84, 34)
	floatBtn.Position = UDim2.new(0, 14, 0.5, -17)
	floatBtn.BackgroundColor3 = Color3.fromRGB(22, 26, 38)
	floatBtn.TextColor3 = Color3.fromRGB(235, 242, 255)
	floatBtn.Font = Enum.Font.GothamBold
	floatBtn.TextSize = 12
	floatBtn.Text = "📌 เมนู"
	floatBtn.AutoButtonColor = true
	floatBtn.Parent = sg
	ui.floatBtn = floatBtn

	local fc = Instance.new("UICorner")
	fc.CornerRadius = UDim.new(0, 8)
	fc.Parent = floatBtn
	local fs = Instance.new("UIStroke")
	fs.Color = Color3.fromRGB(85, 240, 150)
	fs.Thickness = 1.5
	fs.Parent = floatBtn
	ui.floatStroke = fs

	local main = Instance.new("Frame")
	main.Name = "MainFrame"
	main.Size = UDim2.fromOffset(296, 444)
	main.Position = UDim2.new(0, 108, 0.5, -222)
	main.BackgroundColor3 = Color3.fromRGB(18, 22, 32)
	main.BorderSizePixel = 0
	main.Visible = true
	main.Parent = sg
	ui.main = main

	local mc = Instance.new("UICorner")
	mc.CornerRadius = UDim.new(0, 10)
	mc.Parent = main
	local ms = Instance.new("UIStroke")
	ms.Color = Color3.fromRGB(68, 78, 102)
	ms.Thickness = 1.2
	ms.Parent = main

	local topBar = Instance.new("Frame")
	topBar.Name = "TopBar"
	topBar.Size = UDim2.new(1, 0, 0, 30)
	topBar.BackgroundColor3 = Color3.fromRGB(28, 34, 48)
	topBar.BorderSizePixel = 0
	topBar.Parent = main
	ui.topBar = topBar

	local tc = Instance.new("UICorner")
	tc.CornerRadius = UDim.new(0, 10)
	tc.Parent = topBar

	local titleLbl = Instance.new("TextLabel")
	titleLbl.Size = UDim2.new(1, -64, 1, 0)
	titleLbl.Position = UDim2.fromOffset(10, 0)
	titleLbl.BackgroundTransparency = 1
	titleLbl.Text = "🎮 Invasion Auto Play & Replay"
	titleLbl.TextColor3 = Color3.fromRGB(235, 242, 255)
	titleLbl.Font = Enum.Font.GothamBold
	titleLbl.TextSize = 12
	titleLbl.TextXAlignment = Enum.TextXAlignment.Left
	titleLbl.Parent = topBar

	local minBtn = Instance.new("TextButton")
	minBtn.Size = UDim2.fromOffset(24, 22)
	minBtn.Position = UDim2.new(1, -54, 0, 4)
	minBtn.BackgroundColor3 = Color3.fromRGB(52, 60, 82)
	minBtn.Text = "—"
	minBtn.TextColor3 = Color3.fromRGB(235, 242, 255)
	minBtn.Font = Enum.Font.GothamBold
	minBtn.TextSize = 12
	minBtn.BorderSizePixel = 0
	minBtn.Parent = topBar
	local minC = Instance.new("UICorner")
	minC.CornerRadius = UDim.new(0, 5)
	minC.Parent = minBtn
	ui.minBtn = minBtn

	local closeBtn = Instance.new("TextButton")
	closeBtn.Size = UDim2.fromOffset(24, 22)
	closeBtn.Position = UDim2.new(1, -28, 0, 4)
	closeBtn.BackgroundColor3 = Color3.fromRGB(145, 48, 56)
	closeBtn.Text = "✕"
	closeBtn.TextColor3 = Color3.fromRGB(255, 240, 240)
	closeBtn.Font = Enum.Font.GothamBold
	closeBtn.TextSize = 11
	closeBtn.BorderSizePixel = 0
	closeBtn.Parent = topBar
	local cc = Instance.new("UICorner")
	cc.CornerRadius = UDim.new(0, 5)
	cc.Parent = closeBtn
	ui.closeBtn = closeBtn

	local infoLbl = Instance.new("TextLabel")
	infoLbl.Name = "InfoLbl"
	infoLbl.Size = UDim2.new(1, -20, 0, 18)
	infoLbl.Position = UDim2.fromOffset(10, 36)
	infoLbl.BackgroundTransparency = 1
	infoLbl.Text = "W:0 | ⚡0/0 | ลง:0 | R:0"
	infoLbl.TextColor3 = Color3.fromRGB(165, 210, 255)
	infoLbl.Font = Enum.Font.GothamSemibold
	infoLbl.TextSize = 11
	infoLbl.TextXAlignment = Enum.TextXAlignment.Left
	infoLbl.Parent = main
	ui.infoLbl = infoLbl

	local statusLbl = Instance.new("TextLabel")
	statusLbl.Name = "StatusLbl"
	statusLbl.Size = UDim2.new(1, -20, 0, 20)
	statusLbl.Position = UDim2.fromOffset(10, 56)
	statusLbl.BackgroundTransparency = 1
	statusLbl.Text = "สถานะ: พร้อมทำงาน"
	statusLbl.TextColor3 = Color3.fromRGB(150, 240, 185)
	statusLbl.Font = Enum.Font.Gotham
	statusLbl.TextSize = 11
	statusLbl.TextXAlignment = Enum.TextXAlignment.Left
	statusLbl.TextTruncate = Enum.TextTruncate.AtEnd
	statusLbl.Parent = main
	ui.statusLbl = statusLbl

	local function makeBtn(name, text, y, h, color)
		local b = Instance.new("TextButton")
		b.Name = name
		b.Size = UDim2.new(1, -20, 0, h)
		b.Position = UDim2.fromOffset(10, y)
		b.BackgroundColor3 = color
		b.Text = text
		b.TextColor3 = Color3.fromRGB(245, 248, 255)
		b.Font = Enum.Font.GothamBold
		b.TextSize = 11
		b.BorderSizePixel = 0
		b.Parent = main
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 6)
		c.Parent = b
		return b
	end

	ui.autoPlayBtn = makeBtn("AutoPlayBtn", "🤖 Auto Play (ลงตัวที่เลือก): เปิด", 82, 32, Color3.fromRGB(46, 138, 86))
	ui.modeBtn = makeBtn("ModeBtn", "🎯 ลำดับลง: รอตัวแพงก่อน (⚡มาก→น้อย)", 120, 28, Color3.fromRGB(72, 92, 138))

	local pickLbl = Instance.new("TextLabel")
	pickLbl.Size = UDim2.new(1, -20, 0, 16)
	pickLbl.Position = UDim2.fromOffset(10, 154)
	pickLbl.BackgroundTransparency = 1
	pickLbl.Text = "เลือกตัวที่จะลง (คลิกเปิด/ปิด):"
	pickLbl.TextColor3 = Color3.fromRGB(200, 212, 235)
	pickLbl.Font = Enum.Font.GothamSemibold
	pickLbl.TextSize = 11
	pickLbl.TextXAlignment = Enum.TextXAlignment.Left
	pickLbl.Parent = main

	ui.slotBtns = {}
	for i = 1, 5 do
		local b = makeBtn("SlotBtn" .. i, string.format("⬜ [%d] ว่าง", i), 174 + (i - 1) * 28, 24, Color3.fromRGB(44, 50, 66))
		b.TextXAlignment = Enum.TextXAlignment.Left
		local pad = Instance.new("UIPadding")
		pad.PaddingLeft = UDim.new(0, 8)
		pad.Parent = b
		ui.slotBtns[i] = b
	end

	ui.autoReplayBtn = makeBtn("AutoReplayBtn", "🔄 Auto Replay (เริ่มใหม่): เปิด", 320, 32, Color3.fromRGB(46, 138, 86))
	ui.autoReadyBtn = makeBtn("AutoReadyBtn", "⚡ Auto Ready (พร้อมอัตโนมัติ): เปิด", 358, 32, Color3.fromRGB(58, 118, 168))
	ui.antiAfkBtn = makeBtn("AntiAfkBtn", "🔋 Anti AFK: เปิด", 396, 32, Color3.fromRGB(52, 118, 92))
end

local function refreshUi()
	restoreCapability()
	if isInMatch() then
		local mapName = MapValue and tostring(MapValue.Value) or "Invasion"
		local waveNum = WaveValue and (tonumber(WaveValue.Value) or 0) or 0
		local energy = EnergyValue and (tonumber(EnergyValue.Value) or 0) or 0
		local maxE = MaxEnergyValue and (tonumber(MaxEnergyValue.Value) or 0) or 0
		ui.infoLbl.Text = string.format("%s W:%d | ⚡%d/%d | ลง:%d | R:%d",
			mapName, waveNum, energy, maxE, state.unitsSpawned, state.replaysCount)
	else
		ui.infoLbl.Text = string.format("Lobby | ตั้งค่าไว้แล้ว | ลง:%d | R:%d", state.unitsSpawned, state.replaysCount)
	end
	ui.statusLbl.Text = "สถานะ: " .. tostring(state.lastStatus)

	if state.autoPlay then
		ui.autoPlayBtn.Text = "🤖 Auto Play (ลงตัวที่เลือก): เปิด"
		ui.autoPlayBtn.BackgroundColor3 = Color3.fromRGB(46, 138, 86)
	else
		ui.autoPlayBtn.Text = "🤖 Auto Play (ลงตัวที่เลือก): ปิด"
		ui.autoPlayBtn.BackgroundColor3 = Color3.fromRGB(62, 68, 86)
	end

	if state.waitForExpensive then
		ui.modeBtn.Text = "🎯 ลำดับลง: รอตัวแพงก่อน (⚡มาก→น้อย)"
		ui.modeBtn.BackgroundColor3 = Color3.fromRGB(72, 92, 138)
	else
		ui.modeBtn.Text = "🎯 ลำดับลง: ลงทันทีที่ Energy พอ"
		ui.modeBtn.BackgroundColor3 = Color3.fromRGB(116, 86, 52)
	end

	local slots = readEquippedSlots()
	for i = 1, 5 do
		local b = ui.slotBtns[i]
		local s = slots[i]
		if s.unit == "" then
			b.Text = string.format("— [%d] ว่าง —", i)
			b.BackgroundColor3 = Color3.fromRGB(32, 36, 48)
			b.TextColor3 = Color3.fromRGB(130, 140, 165)
		elseif s.isBoss then
			b.Text = string.format("👑 [%d] %s (Boss ลงท้ายเวฟ)", i, s.displayName)
			b.BackgroundColor3 = Color3.fromRGB(68, 56, 84)
			b.TextColor3 = Color3.fromRGB(235, 225, 255)
		elseif state.selectedSlots[i] then
			local cdTag = s.cdVisible and " [CD]" or ""
			b.Text = string.format("✅ [%d] %s (⚡%d)%s", i, s.displayName, s.cost, cdTag)
			b.BackgroundColor3 = Color3.fromRGB(46, 128, 78)
			b.TextColor3 = Color3.fromRGB(245, 255, 248)
		else
			b.Text = string.format("⬜ [%d] %s (⚡%d)", i, s.displayName, s.cost)
			b.BackgroundColor3 = Color3.fromRGB(54, 60, 76)
			b.TextColor3 = Color3.fromRGB(210, 218, 235)
		end
	end

	if state.autoReplay then
		ui.autoReplayBtn.Text = "🔄 Auto Replay (เริ่มใหม่): เปิด"
		ui.autoReplayBtn.BackgroundColor3 = Color3.fromRGB(46, 138, 86)
	else
		ui.autoReplayBtn.Text = "🔄 Auto Replay (เริ่มใหม่): ปิด"
		ui.autoReplayBtn.BackgroundColor3 = Color3.fromRGB(62, 68, 86)
	end

	if state.autoReady then
		ui.autoReadyBtn.Text = "⚡ Auto Ready (พร้อมอัตโนมัติ): เปิด"
		ui.autoReadyBtn.BackgroundColor3 = Color3.fromRGB(58, 118, 168)
	else
		ui.autoReadyBtn.Text = "⚡ Auto Ready (พร้อมอัตโนมัติ): ปิด"
		ui.autoReadyBtn.BackgroundColor3 = Color3.fromRGB(62, 68, 86)
	end

	if state.antiAfk then
		ui.antiAfkBtn.Text = "🔋 Anti AFK: เปิด"
		ui.antiAfkBtn.BackgroundColor3 = Color3.fromRGB(52, 118, 92)
	else
		ui.antiAfkBtn.Text = "🔋 Anti AFK: ปิด"
		ui.antiAfkBtn.BackgroundColor3 = Color3.fromRGB(62, 68, 86)
	end

	ui.floatStroke.Color = (state.autoPlay or state.autoReplay or state.autoReady)
		and Color3.fromRGB(85, 240, 150)
		or Color3.fromRGB(120, 140, 175)
end

-- ==========================================
-- Config Save / Load
-- ==========================================
local function saveConfig()
	if suppressSave or not writefile then return end
	pcall(function()
		local mPos = ui.main.Position
		local fPos = ui.floatBtn.Position
		local sel = {}
		for i = 1, 5 do
			sel[i] = state.selectedSlots[i] == true
		end
		writefile(CONFIG_FILE, HttpService:JSONEncode({
			autoPlay = state.autoPlay,
			waitForExpensive = state.waitForExpensive,
			autoReplay = state.autoReplay,
			autoReady = state.autoReady,
			antiAfk = state.antiAfk,
			selectedSlots = sel,
			mainPos = { mPos.X.Scale, mPos.X.Offset, mPos.Y.Scale, mPos.Y.Offset },
			floatPos = { fPos.X.Scale, fPos.X.Offset, fPos.Y.Scale, fPos.Y.Offset },
		}))
	end)
end

local function isGuiOnScreen(obj)
	if not obj then return false end
	local cam = Workspace.CurrentCamera
	local vp = cam and cam.ViewportSize or Vector2.new(1920, 1080)
	local pos = obj.AbsolutePosition
	local sz = obj.AbsoluteSize
	return pos.X + sz.X > 16 and pos.Y + sz.Y > 16 and pos.X < vp.X - 16 and pos.Y < vp.Y - 16
end

local function loadConfig()
	if not isfile or not readfile or not isfile(CONFIG_FILE) then return end
	local ok, raw = pcall(readfile, CONFIG_FILE)
	if not ok or not raw then return end
	local okDec, cfg = pcall(function() return HttpService:JSONDecode(raw) end)
	if not okDec or type(cfg) ~= "table" then return end
	suppressSave = true
	if type(cfg.autoPlay) == "boolean" then state.autoPlay = cfg.autoPlay end
	if type(cfg.waitForExpensive) == "boolean" then state.waitForExpensive = cfg.waitForExpensive end
	if type(cfg.autoReplay) == "boolean" then state.autoReplay = cfg.autoReplay end
	if type(cfg.autoReady) == "boolean" then state.autoReady = cfg.autoReady end
	if type(cfg.antiAfk) == "boolean" then state.antiAfk = cfg.antiAfk end
	if type(cfg.selectedSlots) == "table" then
		for i = 1, 5 do
			local v = cfg.selectedSlots[i]
			if v == nil then v = cfg.selectedSlots[tostring(i)] end
			if type(v) == "boolean" then
				state.selectedSlots[i] = v
			end
		end
	end
	if type(cfg.mainPos) == "table" and #cfg.mainPos == 4 then
		ui.main.Position = UDim2.new(cfg.mainPos[1], cfg.mainPos[2], cfg.mainPos[3], cfg.mainPos[4])
		if not isGuiOnScreen(ui.main) then
			ui.main.Position = UDim2.new(0, 108, 0.5, -222)
		end
	end
	if type(cfg.floatPos) == "table" and #cfg.floatPos == 4 then
		ui.floatBtn.Position = UDim2.new(cfg.floatPos[1], cfg.floatPos[2], cfg.floatPos[3], cfg.floatPos[4])
		if not isGuiOnScreen(ui.floatBtn) then
			ui.floatBtn.Position = UDim2.new(0, 14, 0.5, -17)
		end
	end
	suppressSave = false
	saveConfig()
end

-- ==========================================
-- Button Handlers & Drag
-- ==========================================
restoreCapability()

ui.autoPlayBtn.MouseButton1Click:Connect(function()
	state.autoPlay = not state.autoPlay
	state.lastStatus = state.autoPlay and "🤖 เปิด Auto Play แล้ว" or "ปิด Auto Play แล้ว"
	refreshUi()
	saveConfig()
end)

ui.modeBtn.MouseButton1Click:Connect(function()
	state.waitForExpensive = not state.waitForExpensive
	state.lastStatus = state.waitForExpensive and "🎯 โหมด: รอตัวแพงก่อน" or "🎯 โหมด: ลงทันทีที่ Energy พอ"
	refreshUi()
	saveConfig()
end)

for i = 1, 5 do
	ui.slotBtns[i].MouseButton1Click:Connect(function()
		state.selectedSlots[i] = not state.selectedSlots[i]
		local slots = readEquippedSlots()
		local s = slots[i]
		if s.unit ~= "" and not s.isBoss then
			state.lastStatus = string.format("%s ช่อง [%d] %s",
				state.selectedSlots[i] and "✅ เลือก" or "⬜ ปิด", i, s.displayName)
		end
		refreshUi()
		saveConfig()
	end)
end

ui.autoReplayBtn.MouseButton1Click:Connect(function()
	state.autoReplay = not state.autoReplay
	syncGameSetting("AutoRetry", state.autoReplay)
	state.lastStatus = state.autoReplay and "🔄 เปิด Auto Replay แล้ว" or "ปิด Auto Replay แล้ว"
	refreshUi()
	saveConfig()
end)

ui.autoReadyBtn.MouseButton1Click:Connect(function()
	state.autoReady = not state.autoReady
	syncGameSetting("AutoReady", state.autoReady)
	state.lastStatus = state.autoReady and "⚡ เปิด Auto Ready แล้ว" or "ปิด Auto Ready แล้ว"
	refreshUi()
	saveConfig()
end)

ui.antiAfkBtn.MouseButton1Click:Connect(function()
	state.antiAfk = not state.antiAfk
	if state.antiAfk then pulseAntiAfk() end
	state.lastStatus = state.antiAfk and "เปิด Anti AFK แล้ว" or "ปิด Anti AFK แล้ว"
	refreshUi()
	saveConfig()
end)

ui.minBtn.MouseButton1Click:Connect(function()
	ui.main.Visible = false
	refreshUi()
end)

ui.closeBtn.MouseButton1Click:Connect(function()
	if _G.__InvasionAutoReplayCleanup then
		pcall(_G.__InvasionAutoReplayCleanup)
	end
end)

local function enableDrag(handle, target, onClick)
	local dragging, dragInput, dragStart, startPos, moved
	table.insert(connections, handle.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			moved = false
			dragStart = input.Position
			startPos = target.Position
		end
	end))
	table.insert(connections, handle.InputChanged:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			dragInput = input
		end
	end))
	table.insert(connections, UserInputService.InputChanged:Connect(function(input)
		if dragging and input == dragInput then
			local delta = input.Position - dragStart
			if delta.Magnitude > 5 then moved = true end
			target.Position = UDim2.new(
				startPos.X.Scale, startPos.X.Offset + delta.X,
				startPos.Y.Scale, startPos.Y.Offset + delta.Y
			)
		end
	end))
	table.insert(connections, UserInputService.InputEnded:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
			dragging = false
			if moved then
				saveConfig()
			elseif onClick then
				onClick()
			end
		end
	end))
end

enableDrag(ui.topBar, ui.main)
enableDrag(ui.floatBtn, ui.floatBtn, function()
	ui.main.Visible = not ui.main.Visible
	refreshUi()
end)

-- ==========================================
-- Listeners & Automation Logic
-- ==========================================
table.insert(connections, UserInputService.InputBegan:Connect(function(input)
	local t = input.UserInputType
	if t == Enum.UserInputType.Keyboard or t == Enum.UserInputType.Touch
		or t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.MouseButton2
		or t == Enum.UserInputType.MouseButton3 or string.sub(t.Name, 1, 7) == "Gamepad"
	then
		lastInputAt = os.clock()
	end
end))

table.insert(connections, player.Idled:Connect(function()
	if running and state.antiAfk then
		pulseAntiAfk()
	end
end))

local function fireRetryVote()
	if not RetryEvent or not MapValue or not PlayerRetreated then return false end
	if MapValue.Value == "Tutorial" or PlayerRetreated.Value == true then
		return false
	end
	local idle = math.max(os.clock() - lastInputAt, 0)
	pcall(function()
		RetryEvent:FireServer(idle)
	end)
	restoreCapability()
	lastRetrySentAt = os.clock()
	return true
end

local function tryClickReadyButton()
	local pg = player:FindFirstChildOfClass("PlayerGui")
	local readyGui = pg and pg:FindFirstChild("ReadyGui")
	local readyFrame = readyGui and readyGui:FindFirstChild("ReadyFrame")
	local btn = readyFrame and readyFrame:FindFirstChild("Button")
	if readyGui and readyGui.Enabled and btn and btn:IsA("GuiButton") then
		if firesignal then
			pcall(firesignal, btn.MouseButton1Click)
			pcall(firesignal, btn.Activated)
		end
		lastReadyClickAt = os.clock()
		return true
	end
	return false
end

local function disableBuiltinAutoSpawnSlots()
	if not SetAutoSpawnSlotEvent then return end
	if (os.clock() - lastAutoSpawnSyncAt) < 1.5 then return end
	lastAutoSpawnSyncAt = os.clock()
	for i = 1, 5 do
		if player:GetAttribute("AutoSpawn_" .. i) == true then
			pcall(function()
				SetAutoSpawnSlotEvent:FireServer(i, false)
			end)
		end
	end
	restoreCapability()
end

local function stepAutoPlay()
	if not isInMatch() then return end
	if not GameStarted.Value then return end
	local fin = GameFinished.Value
	if fin == "Victory" or fin == "Defeat" or (PlayerRetreated and PlayerRetreated.Value == true) then
		return
	end
	if MapValue and MapValue.Value == "Tutorial" then
		return
	end

	-- ปิด AutoSpawn ของเกมเอง เพื่อไม่ให้ลงตัวที่เราไม่ได้เลือก
	disableBuiltinAutoSpawnSlots()

	local slots = readEquippedSlots()
	local candidates = {}
	for i = 1, 5 do
		local s = slots[i]
		if s.unit ~= "" and not s.isBoss and not s.isLocked and state.selectedSlots[i] == true then
			table.insert(candidates, s)
		end
	end

	if #candidates == 0 then
		state.lastStatus = "⚠️ ยังไม่ได้เลือกตัวที่จะลง"
		return
	end

	local energy = tonumber(EnergyValue.Value) or 0
	local now = os.clock()
	local readyList = {}
	for _, s in ipairs(candidates) do
		local recentlyFired = (now - (lastSpawnAtBySlot[s.index] or 0)) < 0.75
		if not s.cdVisible and not recentlyFired then
			table.insert(readyList, s)
		end
	end

	if #readyList == 0 then
		return
	end

	-- เรียงตัวที่ EnergyCost สูงกว่ามาก่อน (ถ้าเท่ากันเอาช่องมาก่อน)
	table.sort(readyList, function(a, b)
		if a.cost ~= b.cost then
			return a.cost > b.cost
		end
		return a.index < b.index
	end)

	local chosen = nil
	if state.waitForExpensive then
		local topReady = readyList[1]
		if energy >= topReady.cost then
			chosen = topReady
		else
			state.lastStatus = string.format("⏳ รอ ⚡%d/%d ลง %s...", energy, topReady.cost, topReady.displayName)
			return
		end
	else
		for _, s in ipairs(readyList) do
			if energy >= s.cost then
				chosen = s
				break
			end
		end
		if not chosen then
			return
		end
	end

	if chosen then
		lastSpawnAtBySlot[chosen.index] = now
		pcall(function()
			SpawnUnitEvent:FireServer(chosen.unit)
		end)
		restoreCapability()
		state.unitsSpawned += 1
		state.lastStatus = string.format("⚔️ ลง %s (⚡%d)", chosen.displayName, chosen.cost)
	end
end

if MatchRestartedEvent then
	table.insert(connections, MatchRestartedEvent.OnClientEvent:Connect(function()
		if retryPendingForFinish then
			state.replaysCount += 1
			retryPendingForFinish = false
		end
		table.clear(lastSpawnAtBySlot)
		state.lastStatus = "🔄 รีสตาร์ทแมตช์ใหม่แล้ว!"
		refreshUi()
	end))
end

if StartWaveEvent then
	table.insert(connections, StartWaveEvent.OnClientEvent:Connect(function()
		if running then
			state.lastStatus = string.format("⚔️ กำลังเล่น Wave %d...", WaveValue and (tonumber(WaveValue.Value) or 1) or 1)
			refreshUi()
		end
	end))
end

if GameFinished then
	table.insert(connections, GameFinished.Changed:Connect(function()
		local val = GameFinished.Value
		if running and state.autoReplay and (val == "Victory" or val == "Defeat") then
			retryPendingForFinish = true
			state.lastStatus = string.format("🏁 จบเกม (%s) กำลังกด Replay...", tostring(val))
			refreshUi()
			task.spawn(function()
				task.wait(1.2)
				if running and state.autoReplay and GameFinished and (GameFinished.Value == "Victory" or GameFinished.Value == "Defeat") then
					fireRetryVote()
				end
			end)
		elseif val == "Waiting" then
			retryPendingForFinish = false
		end
	end))
end

loadConfig()
syncGameSetting("AutoRetry", state.autoReplay)
syncGameSetting("AutoReady", state.autoReady)
if not isInMatch() then
	state.lastStatus = "🏠 อยู่ใน Lobby — ตั้งค่าล่วงหน้าพร้อมใช้งาน"
end
refreshUi()
_G.__InvasionAutoReplayBootStage = "ready"

task.spawn(function()
	while running do
		local okLoop, errLoop = xpcall(function()
			if state.antiAfk and (os.clock() - lastAfkPingAt) >= 60 then
				pulseAntiAfk()
			end

			if state.autoReplay then
				syncGameSetting("AutoRetry", true)
				if GameFinished and PlayerRetreated then
					local fin = GameFinished.Value
					if (fin == "Victory" or fin == "Defeat") and PlayerRetreated.Value ~= true then
						retryPendingForFinish = true
						if (os.clock() - lastRetrySentAt) >= 3.0 then
							state.lastStatus = string.format("🏁 จบเกม (%s) ส่งคำสั่ง Replay...", tostring(fin))
							fireRetryVote()
						end
					end
				end
			end

			if state.autoReady then
				syncGameSetting("AutoReady", true)
				if isInMatch() and not GameStarted.Value and (os.clock() - lastReadyClickAt) >= 2.0 then
					if tryClickReadyButton() then
						state.lastStatus = "⚡ กด Ready อัตโนมัติแล้ว"
					end
				end
			end

			if state.autoPlay then
				stepAutoPlay()
			end

			restoreCapability()
			if ui.main and ui.main.Visible then
				refreshUi()
			end
		end, debug.traceback)
		if not okLoop then
			restoreCapability()
			reportErr(errLoop)
		end
		task.wait(0.25)
	end
end)

_G.__InvasionAutoReplayCleanup = function()
	running = false
	for _, conn in ipairs(connections) do
		pcall(function() conn:Disconnect() end)
	end
	table.clear(connections)
	restoreCapability()
	if ui.sg then
		pcall(function() ui.sg:Destroy() end)
	end
end

end, debug.traceback)

if not okBoot then
	_G.__InvasionAutoReplayLastError = tostring(errBoot)
end
