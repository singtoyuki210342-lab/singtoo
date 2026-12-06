-- ========================================================
-- 👁️ Universal Player ESP Hub (Highlight + Box + Name/HP/Dist + Tracer)
-- รองรับทุกแมป: Chams ทะลุกำแพง + กล่อง 2D + เส้นชี้ + หลอดเลือด + ระยะ + กรองทีม + Save Config
-- ========================================================
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local CoreGui = game:GetService("CoreGui")

local localPlayer = Players.LocalPlayer

-- ล้างระบบและ UI เดิมหากเคยรันไว้แล้ว
if _G.__PlayerESPCleanup then
	pcall(_G.__PlayerESPCleanup)
	_G.__PlayerESPCleanup = nil
end

local guiParent
if type(gethui) == "function" then
	guiParent = gethui()
else
	local ok = pcall(function() return CoreGui.Name end)
	guiParent = ok and CoreGui or localPlayer:WaitForChild("PlayerGui")
end

local existingGui = guiParent and guiParent:FindFirstChild("PlayerEspHubGui")
if existingGui then existingGui:Destroy() end

local hasDrawing = false
pcall(function()
	hasDrawing = (Drawing ~= nil and type(Drawing.new) == "function")
end)

local CONFIG_FILE = "PlayerESP_Config.json"
local suppressSave = false
local connections = {}
local espEntries = {} -- [Player] = { hl, bb, box, boxOutline, tracer, hpBg, hpFill, nameLbl, distLbl, ... }

local cfg = {
	enabled = true,
	chams = true,
	box2d = true,
	nameDist = true,
	healthBar = true,
	tracers = false,
	teamCheck = true,
	useTeamColor = false,
	maxDistance = 1500, -- 0 = ไม่จำกัด
	fillAlpha = 0.68,
	mainPos = { 0, 62, 0.25, 0 },
	floatPos = { 0, 12, 0.52, 0 },
}

-- ==========================================
-- ตัวช่วยหาตัวละคร ทีม และสี
-- ==========================================
local TEAM_ATTR_KEYS = { "Team", "TeamId", "TeamID", "Side", "Faction", "Squad" }

local function getAttrTeam(inst)
	if not inst then return nil end
	for _, k in ipairs(TEAM_ATTR_KEYS) do
		local v = inst:GetAttribute(k)
		if v ~= nil and v ~= "" then
			return tostring(v)
		end
	end
	return nil
end

local function isTeammate(plr)
	if not plr or plr == localPlayer then return true end
	if localPlayer.Team ~= nil and plr.Team ~= nil then
		return plr.Team == localPlayer.Team
	end
	if not localPlayer.Neutral and not plr.Neutral and localPlayer.TeamColor == plr.TeamColor then
		return true
	end
	local myAttr = getAttrTeam(localPlayer) or getAttrTeam(localPlayer.Character)
	local theirAttr = getAttrTeam(plr) or getAttrTeam(plr.Character)
	if myAttr and theirAttr then
		return myAttr == theirAttr
	end
	return false
end

local function getEspColor(plr, teammate)
	if cfg.useTeamColor and plr.TeamColor then
		return plr.TeamColor.Color
	end
	if teammate then
		return Color3.fromRGB(70, 210, 255)
	end
	return Color3.fromRGB(255, 72, 88)
end

local CHAR_CONTAINER_NAMES = { "Characters", "Players", "Agents", "Units", "Entities", "Alive" }

local function resolveCharacter(plr)
	if plr.Character and plr.Character.Parent then
		return plr.Character
	end
	local direct = workspace:FindFirstChild(plr.Name)
	if direct and direct:IsA("Model") and direct:FindFirstChildOfClass("Humanoid") then
		return direct
	end
	for _, folderName in ipairs(CHAR_CONTAINER_NAMES) do
		local f = workspace:FindFirstChild(folderName)
		local m = f and f:FindFirstChild(plr.Name)
		if m and m:IsA("Model") and m:FindFirstChildOfClass("Humanoid") then
			return m
		end
	end
	return nil
end

local function getRootAndHead(char)
	if not char then return nil, nil end
	local hrp = char:FindFirstChild("HumanoidRootPart")
		or char:FindFirstChild("UpperTorso")
		or char:FindFirstChild("Torso")
		or char.PrimaryPart
	local head = char:FindFirstChild("Head") or hrp
	return hrp, head
end

-- ==========================================
-- จัดการ Drawing + Highlight + BillboardGui ต่อผู้เล่น 1 คน
-- ==========================================
local function safeRemoveDrawing(obj)
	if obj then
		pcall(function() obj:Remove() end)
	end
end

local function clearEntry(plr)
	local e = espEntries[plr]
	if not e then return end
	if e.hl and e.hl.Parent then pcall(function() e.hl:Destroy() end) end
	if e.bb and e.bb.Parent then pcall(function() e.bb:Destroy() end) end
	safeRemoveDrawing(e.boxOutline)
	safeRemoveDrawing(e.box)
	safeRemoveDrawing(e.tracer)
	espEntries[plr] = nil
end

local function clearAllEntries()
	for plr in pairs(espEntries) do
		clearEntry(plr)
	end
end

local function hideEntryVisuals(e)
	if e.hl then e.hl.Enabled = false end
	if e.bb then e.bb.Enabled = false end
	if e.boxOutline then e.boxOutline.Visible = false end
	if e.box then e.box.Visible = false end
	if e.tracer then e.tracer.Visible = false end
end

local function ensureEntry(plr)
	local e = espEntries[plr]
	if e then return e end

	e = {}

	-- 1) Highlight Chams (ทะลุกำแพง)
	local hl = Instance.new("Highlight")
	hl.Name = "__PlayerESPHighlight"
	hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	hl.FillTransparency = cfg.fillAlpha
	hl.OutlineTransparency = 0
	hl.Enabled = false
	hl.Parent = guiParent
	e.hl = hl

	-- 2) BillboardGui (ชื่อ + ระยะ + หลอดเลือด)
	local bb = Instance.new("BillboardGui")
	bb.Name = "__PlayerESPInfo"
	bb.AlwaysOnTop = true
	bb.Size = UDim2.new(0, 150, 0, 42)
	bb.StudsOffset = Vector3.new(0, 2.8, 0)
	bb.ResetOnSpawn = false
	bb.Enabled = false
	bb.Parent = guiParent

	local holder = Instance.new("Frame")
	holder.Size = UDim2.fromScale(1, 1)
	holder.BackgroundTransparency = 1
	holder.Parent = bb

	local nameLbl = Instance.new("TextLabel")
	nameLbl.Size = UDim2.new(1, 0, 0, 16)
	nameLbl.Position = UDim2.new(0, 0, 0, 0)
	nameLbl.BackgroundTransparency = 1
	nameLbl.Font = Enum.Font.GothamBold
	nameLbl.TextSize = 12
	nameLbl.TextColor3 = Color3.new(1, 1, 1)
	nameLbl.TextStrokeTransparency = 0.25
	nameLbl.TextStrokeColor3 = Color3.new(0, 0, 0)
	nameLbl.Text = plr.DisplayName
	nameLbl.Parent = holder

	local subLbl = Instance.new("TextLabel")
	subLbl.Size = UDim2.new(1, 0, 0, 13)
	subLbl.Position = UDim2.new(0, 0, 0, 15)
	subLbl.BackgroundTransparency = 1
	subLbl.Font = Enum.Font.GothamBold
	subLbl.TextSize = 10
	subLbl.TextColor3 = Color3.fromRGB(220, 235, 255)
	subLbl.TextStrokeTransparency = 0.3
	subLbl.TextStrokeColor3 = Color3.new(0, 0, 0)
	subLbl.Text = "0m | 100 HP"
	subLbl.Parent = holder

	local hpBg = Instance.new("Frame")
	hpBg.Size = UDim2.new(0, 72, 0, 5)
	hpBg.Position = UDim2.new(0.5, -36, 0, 30)
	hpBg.BackgroundColor3 = Color3.fromRGB(18, 20, 26)
	hpBg.BorderSizePixel = 0
	hpBg.Parent = holder

	local hpBgCorner = Instance.new("UICorner")
	hpBgCorner.CornerRadius = UDim.new(1, 0)
	hpBgCorner.Parent = hpBg

	local hpStroke = Instance.new("UIStroke")
	hpStroke.Thickness = 1
	hpStroke.Color = Color3.fromRGB(0, 0, 0)
	hpStroke.Transparency = 0.25
	hpStroke.Parent = hpBg

	local hpFill = Instance.new("Frame")
	hpFill.Size = UDim2.fromScale(1, 1)
	hpFill.BackgroundColor3 = Color3.fromRGB(80, 235, 115)
	hpFill.BorderSizePixel = 0
	hpFill.Parent = hpBg

	local hpFillCorner = Instance.new("UICorner")
	hpFillCorner.CornerRadius = UDim.new(1, 0)
	hpFillCorner.Parent = hpFill

	e.bb = bb
	e.nameLbl = nameLbl
	e.subLbl = subLbl
	e.hpBg = hpBg
	e.hpFill = hpFill

	-- 3) 2D Box + Tracer (Drawing API)
	if hasDrawing then
		local okD = pcall(function()
			local boxOutline = Drawing.new("Square")
			boxOutline.Filled = false
			boxOutline.Thickness = 3
			boxOutline.Color = Color3.new(0, 0, 0)
			boxOutline.Transparency = 0.85
			boxOutline.Visible = false

			local box = Drawing.new("Square")
			box.Filled = false
			box.Thickness = 1.5
			box.Color = Color3.fromRGB(255, 72, 88)
			box.Transparency = 1
			box.Visible = false

			local tracer = Drawing.new("Line")
			tracer.Thickness = 1.5
			tracer.Color = Color3.fromRGB(255, 72, 88)
			tracer.Transparency = 0.9
			tracer.Visible = false

			e.boxOutline = boxOutline
			e.box = box
			e.tracer = tracer
		end)
		if not okD then
			safeRemoveDrawing(e.boxOutline)
			safeRemoveDrawing(e.box)
			safeRemoveDrawing(e.tracer)
			e.boxOutline, e.box, e.tracer = nil, nil, nil
		end
	end

	espEntries[plr] = e
	return e
end

-- ==========================================
-- สร้างหน้าต่าง UI ควบคุม Player ESP
-- ==========================================
local ui = {}
do
	local sg = Instance.new("ScreenGui")
	sg.Name = "PlayerEspHubGui"
	sg.ResetOnSpawn = false
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	sg.Parent = guiParent
	ui.screenGui = sg

	local floatBtn = Instance.new("TextButton")
	floatBtn.Name = "EspFloatToggle"
	floatBtn.Size = UDim2.new(0, 42, 0, 42)
	floatBtn.Position = UDim2.new(cfg.floatPos[1], cfg.floatPos[2], cfg.floatPos[3], cfg.floatPos[4])
	floatBtn.BackgroundColor3 = Color3.fromRGB(22, 26, 38)
	floatBtn.Text = "👁️"
	floatBtn.TextSize = 20
	floatBtn.TextColor3 = Color3.new(1, 1, 1)
	floatBtn.BorderSizePixel = 0
	floatBtn.Active = true
	floatBtn.Parent = sg
	ui.floatBtn = floatBtn

	local flCorner = Instance.new("UICorner")
	flCorner.CornerRadius = UDim.new(1, 0)
	flCorner.Parent = floatBtn

	local flStroke = Instance.new("UIStroke")
	flStroke.Color = Color3.fromRGB(45, 185, 115)
	flStroke.Thickness = 2
	flStroke.Parent = floatBtn
	ui.floatStroke = flStroke

	local mainFrame = Instance.new("Frame")
	mainFrame.Name = "MainFrame"
	mainFrame.Size = UDim2.new(0, 256, 0, 316)
	mainFrame.Position = UDim2.new(cfg.mainPos[1], cfg.mainPos[2], cfg.mainPos[3], cfg.mainPos[4])
	mainFrame.BackgroundColor3 = Color3.fromRGB(20, 23, 32)
	mainFrame.BorderSizePixel = 0
	mainFrame.Active = true
	mainFrame.ClipsDescendants = true
	mainFrame.Parent = sg
	ui.mainFrame = mainFrame

	local mfCorner = Instance.new("UICorner")
	mfCorner.CornerRadius = UDim.new(0, 8)
	mfCorner.Parent = mainFrame

	local mfStroke = Instance.new("UIStroke")
	mfStroke.Color = Color3.fromRGB(62, 76, 108)
	mfStroke.Thickness = 1.5
	mfStroke.Parent = mainFrame

	local topBar = Instance.new("Frame")
	topBar.Size = UDim2.new(1, 0, 0, 30)
	topBar.BackgroundColor3 = Color3.fromRGB(15, 17, 25)
	topBar.BorderSizePixel = 0
	topBar.Parent = mainFrame
	ui.topBar = topBar

	local title = Instance.new("TextLabel")
	title.Text = "👁️ Player ESP Hub"
	title.Size = UDim2.new(1, -34, 1, 0)
	title.Position = UDim2.new(0, 10, 0, 0)
	title.BackgroundTransparency = 1
	title.TextColor3 = Color3.fromRGB(240, 245, 255)
	title.TextSize = 12
	title.Font = Enum.Font.GothamBold
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Parent = topBar

	local closeBtn = Instance.new("TextButton")
	closeBtn.Text = "X"
	closeBtn.Size = UDim2.new(0, 22, 0, 22)
	closeBtn.Position = UDim2.new(1, -26, 0, 4)
	closeBtn.BackgroundColor3 = Color3.fromRGB(44, 48, 62)
	closeBtn.TextColor3 = Color3.fromRGB(225, 225, 230)
	closeBtn.Font = Enum.Font.GothamBold
	closeBtn.TextSize = 11
	closeBtn.BorderSizePixel = 0
	closeBtn.Parent = topBar
	ui.closeBtn = closeBtn

	local cc = Instance.new("UICorner")
	cc.CornerRadius = UDim.new(0, 4)
	cc.Parent = closeBtn

	local function makeBtn(text, x, y, w, h, bg, textSize)
		local b = Instance.new("TextButton")
		b.Text = text
		b.Position = UDim2.new(0, x, 0, y)
		b.Size = UDim2.new(0, w, 0, h)
		b.BackgroundColor3 = bg
		b.TextColor3 = Color3.new(1, 1, 1)
		b.Font = Enum.Font.GothamBold
		b.TextSize = textSize or 10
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
		l.TextSize = textSize or 10
		l.BorderSizePixel = 0
		l.TextTruncate = Enum.TextTruncate.AtEnd
		l.Parent = mainFrame
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 5)
		c.Parent = l
		return l
	end

	ui.masterBtn = makeBtn("👁️ เปิดใช้งาน ESP: เปิด [V]", 10, 36, 236, 28, Color3.fromRGB(45, 165, 95), 11)

	ui.chamsBtn = makeBtn("✨ ไฮไลต์ทะลุกำแพง: เปิด", 10, 70, 236, 25, Color3.fromRGB(50, 120, 220), 10)
	ui.boxBtn = makeBtn("⬜ กรอบ 2D: เปิด", 10, 100, 115, 25, Color3.fromRGB(50, 120, 220), 10)
	ui.tracerBtn = makeBtn("📏 เส้นชี้: ปิด", 131, 100, 115, 25, Color3.fromRGB(48, 52, 65), 10)

	ui.nameDistBtn = makeBtn("🏷️ ชื่อ & ระยะ: เปิด", 10, 130, 115, 25, Color3.fromRGB(50, 120, 220), 10)
	ui.hpBarBtn = makeBtn("❤️ หลอดเลือด: เปิด", 131, 130, 115, 25, Color3.fromRGB(50, 120, 220), 10)

	ui.teamCheckBtn = makeBtn("🛡️ ซ่อนเพื่อนร่วมทีม: เปิด", 10, 160, 236, 25, Color3.fromRGB(38, 145, 150), 10)
	ui.teamColorBtn = makeBtn("🎨 สี ESP: แดงศัตรู/ฟ้าทีม", 10, 190, 236, 25, Color3.fromRGB(48, 52, 65), 10)

	makeLabel("🔭 ระยะมองเห็น:", 10, 221, 98, 25, Color3.fromRGB(28, 32, 44), Color3.fromRGB(175, 215, 255), 10)
	ui.minusDistBtn = makeBtn("-250", 112, 221, 36, 25, Color3.fromRGB(35, 40, 54), 10)
	ui.distLabel = makeBtn("1500m", 152, 221, 54, 25, Color3.fromRGB(28, 32, 44), 10)
	ui.distLabel.TextColor3 = Color3.fromRGB(255, 215, 110)
	ui.plusDistBtn = makeBtn("+250", 210, 221, 36, 25, Color3.fromRGB(35, 40, 54), 10)

	ui.statusLabel = makeLabel("👥 ผู้เล่นในห้อง: 0 | แสดง ESP: 0", 10, 254, 236, 24, Color3.fromRGB(25, 29, 40), Color3.fromRGB(130, 245, 175), 10)
	makeLabel("กด [V] เปิด/ปิด ESP | กด 👁️ ซ่อนเมนู | Auto Save", 10, 284, 236, 22, Color3.fromRGB(20, 23, 32), Color3.fromRGB(135, 145, 165), 9)
end

-- ==========================================
-- บันทึก/โหลด Config + อัปเดต UI
-- ==========================================
local function saveConfig()
	if suppressSave or type(writefile) ~= "function" then return end
	local data = {
		enabled = cfg.enabled,
		chams = cfg.chams,
		box2d = cfg.box2d,
		nameDist = cfg.nameDist,
		healthBar = cfg.healthBar,
		tracers = cfg.tracers,
		teamCheck = cfg.teamCheck,
		useTeamColor = cfg.useTeamColor,
		maxDistance = cfg.maxDistance,
		mainPos = { ui.mainFrame.Position.X.Scale, ui.mainFrame.Position.X.Offset, ui.mainFrame.Position.Y.Scale, ui.mainFrame.Position.Y.Offset },
		floatPos = { ui.floatBtn.Position.X.Scale, ui.floatBtn.Position.X.Offset, ui.floatBtn.Position.Y.Scale, ui.floatBtn.Position.Y.Offset },
	}
	local ok, json = pcall(function() return HttpService:JSONEncode(data) end)
	if ok and type(json) == "string" then
		pcall(writefile, CONFIG_FILE, json)
	end
end

local function updateUi()
	local activeCol = Color3.fromRGB(50, 120, 220)
	local offCol = Color3.fromRGB(48, 52, 65)

	ui.masterBtn.BackgroundColor3 = cfg.enabled and Color3.fromRGB(45, 165, 95) or Color3.fromRGB(175, 55, 55)
	ui.masterBtn.Text = cfg.enabled and "👁️ เปิดใช้งาน ESP: เปิด [V]" or "👁️ เปิดใช้งาน ESP: ปิด [V]"
	ui.floatStroke.Color = cfg.enabled and Color3.fromRGB(45, 185, 115) or Color3.fromRGB(175, 55, 55)

	ui.chamsBtn.BackgroundColor3 = cfg.chams and activeCol or offCol
	ui.chamsBtn.Text = cfg.chams and "✨ ไฮไลต์ทะลุกำแพง: เปิด" or "✨ ไฮไลต์ทะลุกำแพง: ปิด"

	if hasDrawing then
		ui.boxBtn.BackgroundColor3 = cfg.box2d and activeCol or offCol
		ui.boxBtn.Text = cfg.box2d and "⬜ กรอบ 2D: เปิด" or "⬜ กรอบ 2D: ปิด"
		ui.tracerBtn.BackgroundColor3 = cfg.tracers and activeCol or offCol
		ui.tracerBtn.Text = cfg.tracers and "📏 เส้นชี้: เปิด" or "📏 เส้นชี้: ปิด"
	else
		ui.boxBtn.BackgroundColor3 = offCol
		ui.boxBtn.Text = "⬜ กรอบ 2D: ไม่รองรับ"
		ui.tracerBtn.BackgroundColor3 = offCol
		ui.tracerBtn.Text = "📏 เส้นชี้: ไม่รองรับ"
	end

	ui.nameDistBtn.BackgroundColor3 = cfg.nameDist and activeCol or offCol
	ui.nameDistBtn.Text = cfg.nameDist and "🏷️ ชื่อ & ระยะ: เปิด" or "🏷️ ชื่อ & ระยะ: ปิด"

	ui.hpBarBtn.BackgroundColor3 = cfg.healthBar and activeCol or offCol
	ui.hpBarBtn.Text = cfg.healthBar and "❤️ หลอดเลือด: เปิด" or "❤️ หลอดเลือด: ปิด"

	ui.teamCheckBtn.BackgroundColor3 = cfg.teamCheck and Color3.fromRGB(38, 145, 150) or offCol
	ui.teamCheckBtn.Text = cfg.teamCheck and "🛡️ ซ่อนเพื่อนร่วมทีม: เปิด" or "🛡️ ซ่อนเพื่อนร่วมทีม: ปิด"

	ui.teamColorBtn.BackgroundColor3 = cfg.useTeamColor and Color3.fromRGB(145, 82, 185) or offCol
	ui.teamColorBtn.Text = cfg.useTeamColor and "🎨 สี ESP: ใช้สีทีมของเกม" or "🎨 สี ESP: แดงศัตรู/ฟ้าทีม"

	ui.distLabel.Text = (cfg.maxDistance <= 0) and "ไม่จำกัด" or (tostring(cfg.maxDistance) .. "m")
end

local function loadConfig()
	if type(isfile) ~= "function" or type(readfile) ~= "function" then return end
	local okE, exists = pcall(isfile, CONFIG_FILE)
	if not okE or not exists then return end
	local okR, raw = pcall(readfile, CONFIG_FILE)
	if not okR or type(raw) ~= "string" then return end
	local okD, dec = pcall(function() return HttpService:JSONDecode(raw) end)
	if not okD or type(dec) ~= "table" then return end

	suppressSave = true
	for _, k in ipairs({ "enabled", "chams", "box2d", "nameDist", "healthBar", "tracers", "teamCheck", "useTeamColor" }) do
		if type(dec[k]) == "boolean" then
			cfg[k] = dec[k]
		end
	end
	if type(dec.maxDistance) == "number" then
		cfg.maxDistance = math.clamp(math.floor(dec.maxDistance), 0, 5000)
	end
	if type(dec.mainPos) == "table" and #dec.mainPos == 4 then
		ui.mainFrame.Position = UDim2.new(dec.mainPos[1], dec.mainPos[2], dec.mainPos[3], dec.mainPos[4])
	end
	if type(dec.floatPos) == "table" and #dec.floatPos == 4 then
		ui.floatBtn.Position = UDim2.new(dec.floatPos[1], dec.floatPos[2], dec.floatPos[3], dec.floatPos[4])
	end
	suppressSave = false
end

-- เชื่อมปุ่ม
ui.masterBtn.MouseButton1Click:Connect(function() cfg.enabled = not cfg.enabled; updateUi(); saveConfig() end)
ui.chamsBtn.MouseButton1Click:Connect(function() cfg.chams = not cfg.chams; updateUi(); saveConfig() end)
ui.boxBtn.MouseButton1Click:Connect(function() if hasDrawing then cfg.box2d = not cfg.box2d; updateUi(); saveConfig() end end)
ui.tracerBtn.MouseButton1Click:Connect(function() if hasDrawing then cfg.tracers = not cfg.tracers; updateUi(); saveConfig() end end)
ui.nameDistBtn.MouseButton1Click:Connect(function() cfg.nameDist = not cfg.nameDist; updateUi(); saveConfig() end)
ui.hpBarBtn.MouseButton1Click:Connect(function() cfg.healthBar = not cfg.healthBar; updateUi(); saveConfig() end)
ui.teamCheckBtn.MouseButton1Click:Connect(function() cfg.teamCheck = not cfg.teamCheck; updateUi(); saveConfig() end)
ui.teamColorBtn.MouseButton1Click:Connect(function() cfg.useTeamColor = not cfg.useTeamColor; updateUi(); saveConfig() end)
ui.minusDistBtn.MouseButton1Click:Connect(function()
	cfg.maxDistance = math.max(0, cfg.maxDistance - 250)
	updateUi(); saveConfig()
end)
ui.distLabel.MouseButton1Click:Connect(function()
	cfg.maxDistance = (cfg.maxDistance == 0) and 1500 or 0
	updateUi(); saveConfig()
end)
ui.plusDistBtn.MouseButton1Click:Connect(function()
	cfg.maxDistance = math.min(5000, cfg.maxDistance + 250)
	updateUi(); saveConfig()
end)

-- ลากหน้าต่าง + ซ่อน/เปิด
do
	local function enableDrag(handle, target, onClick)
		local dragging, moved = false, false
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
							if not moved and onClick then
								onClick()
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
				target.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
			end
		end))
	end

	local function toggleMenu()
		ui.mainFrame.Visible = not ui.mainFrame.Visible
	end
	ui.closeBtn.MouseButton1Click:Connect(toggleMenu)
	enableDrag(ui.topBar, ui.mainFrame)
	enableDrag(ui.floatBtn, ui.floatBtn, toggleMenu)
end

table.insert(connections, UserInputService.InputBegan:Connect(function(input, gp)
	if gp or UserInputService:GetFocusedTextBox() then return end
	if input.KeyCode == Enum.KeyCode.V then
		cfg.enabled = not cfg.enabled
		updateUi()
		saveConfig()
	end
end))

table.insert(connections, Players.PlayerRemoving:Connect(function(plr)
	clearEntry(plr)
end))

-- ==========================================
-- RenderStepped อัปเดต ESP ผู้เล่นทุกคนแบบเรียลไทม์
-- ==========================================
local lastStatusAt = 0

table.insert(connections, RunService.RenderStepped:Connect(function()
	local cam = workspace.CurrentCamera
	local myHrp = localPlayer.Character and localPlayer.Character:FindFirstChild("HumanoidRootPart")
	local refPos = (myHrp and myHrp.Position) or (cam and cam.CFrame.Position)

	local totalOther = 0
	local shownCount = 0

	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= localPlayer then
			totalOther += 1
			local e = espEntries[plr]
			if not cfg.enabled then
				if e then hideEntryVisuals(e) end
			else
				local teammate = isTeammate(plr)
				if cfg.teamCheck and teammate then
					if e then hideEntryVisuals(e) end
				else
					local char = resolveCharacter(plr)
					local hum = char and char:FindFirstChildOfClass("Humanoid")
					local hrp, head = getRootAndHead(char)

					if not char or not hrp or (hum and hum.Health <= 0) then
						if e then hideEntryVisuals(e) end
					else
						local dist = refPos and (hrp.Position - refPos).Magnitude or 0
						if cfg.maxDistance > 0 and dist > cfg.maxDistance then
							if e then hideEntryVisuals(e) end
						else
							shownCount += 1
							e = ensureEntry(plr)
							local col = getEspColor(plr, teammate)

							-- 1) Highlight Chams
							if cfg.chams then
								e.hl.Adornee = char
								e.hl.FillColor = col
								e.hl.OutlineColor = col
								e.hl.FillTransparency = cfg.fillAlpha
								e.hl.Enabled = true
							else
								e.hl.Enabled = false
							end

							-- 2) Billboard Info (Name / Dist / HP Bar)
							local showInfo = cfg.nameDist or cfg.healthBar
							if showInfo and head then
								e.bb.Adornee = head
								e.bb.Enabled = true

								e.nameLbl.Visible = cfg.nameDist
								e.subLbl.Visible = cfg.nameDist
								if cfg.nameDist then
									local teamTag = plr.Team and ("[" .. plr.Team.Name .. "] ") or ""
									e.nameLbl.Text = teamTag .. plr.DisplayName
									e.nameLbl.TextColor3 = col
									local hpTxt = hum and string.format("%d/%d HP", math.ceil(hum.Health), math.max(1, math.ceil(hum.MaxHealth))) or ""
									e.subLbl.Text = (hpTxt ~= "") and string.format("%dm | %s", math.floor(dist + 0.5), hpTxt) or string.format("%dm", math.floor(dist + 0.5))
								end

								e.hpBg.Visible = cfg.healthBar and (hum ~= nil)
								if e.hpBg.Visible and hum then
									local ratio = math.clamp(hum.Health / math.max(1, hum.MaxHealth), 0, 1)
									e.hpFill.Size = UDim2.fromScale(ratio, 1)
									e.hpFill.BackgroundColor3 = Color3.fromHSV(ratio * 0.33, 0.85, 0.95)
								end
							else
								e.bb.Enabled = false
							end

							-- 3) 2D Box + Tracer (Drawing)
							if hasDrawing and e.box and cam and (cfg.box2d or cfg.tracers) then
								local rootPos = hrp.Position
								local topWorld = head and (head.Position + Vector3.new(0, head.Size.Y * 0.65, 0)) or (rootPos + Vector3.new(0, 2.8, 0))
								local botWorld = rootPos - Vector3.new(0, 3.0, 0)

								local topVP, topOn = cam:WorldToViewportPoint(topWorld)
								local botVP, botOn = cam:WorldToViewportPoint(botWorld)

								if topOn or botOn then
									local vp = cam.ViewportSize
									local h = math.clamp(math.abs(botVP.Y - topVP.Y), 10, vp.Y * 1.4)
									local w = math.clamp(h * 0.58, 6, vp.X * 0.9)
									local cx = (topVP.X + botVP.X) * 0.5
									local bx = cx - w * 0.5
									local by = math.min(topVP.Y, botVP.Y)

									if cfg.box2d and topVP.Z > 0 and botVP.Z > 0 then
										e.boxOutline.Position = Vector2.new(bx, by)
										e.boxOutline.Size = Vector2.new(w, h)
										e.boxOutline.Visible = true

										e.box.Position = Vector2.new(bx, by)
										e.box.Size = Vector2.new(w, h)
										e.box.Color = col
										e.box.Visible = true
									else
										e.boxOutline.Visible = false
										e.box.Visible = false
									end

									if cfg.tracers and botVP.Z > 0 then
										e.tracer.From = Vector2.new(vp.X * 0.5, vp.Y - 12)
										e.tracer.To = Vector2.new(botVP.X, botVP.Y)
										e.tracer.Color = col
										e.tracer.Visible = true
									else
										e.tracer.Visible = false
									end
								else
									e.boxOutline.Visible = false
									e.box.Visible = false
									e.tracer.Visible = false
								end
							elseif e.box then
								e.boxOutline.Visible = false
								e.box.Visible = false
								e.tracer.Visible = false
							end
						end
					end
				end
			end
		end
	end

	-- ล้างผู้เล่นที่ออกไปแล้วหากยังค้างในตาราง
	for plr in pairs(espEntries) do
		if not plr.Parent then
			clearEntry(plr)
		end
	end

	local now = os.clock()
	if now - lastStatusAt >= 0.25 then
		lastStatusAt = now
		ui.statusLabel.Text = string.format("👥 ผู้เล่นในห้อง: %d | แสดง ESP: %d", totalOther, shownCount)
	end
end))

_G.__PlayerESPCleanup = function()
	for _, c in ipairs(connections) do
		pcall(function() c:Disconnect() end)
	end
	table.clear(connections)
	clearAllEntries()
	if ui.screenGui and ui.screenGui.Parent then
		pcall(function() ui.screenGui:Destroy() end)
	end
end

loadConfig()
updateUi()
print("[PlayerEspHub] Loaded! Keybind=[V] Drawing=" .. tostring(hasDrawing))
