--[[
    BF AUTO LEVEL - SINGLE FILE (FIXED & OPTIMIZED)
    First Sea | Level 1-699
    GUI ON/OFF | Strict Quest FSM | Auto Stats (MELEE ONLY)
    Quest progression, target count detection, progress tracking, smooth movement

    Note:
    Client-side implementation.
    Does not manipulate server NPCs or bypass attack cooldowns.
]]

if not game:IsLoaded() then
    game.Loaded:Wait()
end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local VU = game:GetService("VirtualUser")
local TweenService = game:GetService("TweenService")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local LP = Players.LocalPlayer

-- ================= CONFIG =================

local TEAM = "Pirates"
local WEAPON_TYPE = "Melee"
local AUTO_STATS_TARGET = "Melee" -- Strictly locked to Melee only

local TWEEN_SPEED = 180
local HOVER_HEIGHT = 12
local SIDE_OFFSET = 0

local QUEST_VERIFY_TIMEOUT = 3.5
local QUEST_COMPLETE_CONFIRM_DELAY = 1.0
local QUEST_RETRY_DELAY = 3.0
local QUEST_MAX_TRIES = 4

local ATTACK_INTERVAL = 0.30
local HAKI_INTERVAL = 10.0
local STAT_INTERVAL = 1.5

-- ===========================================

local env = (typeof(getgenv) == "function" and getgenv()) or _G

if env.BFAutoFarmStop then
    pcall(env.BFAutoFarmStop)
end

local Running = true
local Alive = true

-- Quest Finite State Machine (FSM) States:
-- "IDLE"                 -> Ready to select stage and take quest
-- "TAKING_QUEST"         -> Moving to NPC and invoking StartQuest
-- "VERIFYING_QUEST"      -> Waiting for Quest GUI to appear and match stage mob + parsing required count
-- "FARMING"              -> Actively farming target NPCs and monitoring kill progress
-- "VERIFYING_COMPLETION" -> Confirming Quest GUI closed after all targets defeated before next quest
local QuestState = "IDLE"

local LockedStage = nil
local CurrentMob = nil

local QuestTargetMob = ""
local QuestCurrentCount = 0
local QuestRequiredCount = 0
local QuestVerifyDeadline = 0
local QuestCompletionStartedAt = 0
local QuestAttemptCount = 0
local QuestNextAttempt = 0

local NextAttackAt = 0
local NextHakiAt = 0
local NextStatAt = 0

local ActiveTween = nil
local StabilizerBV = nil
local NoclipConn = nil
local Blacklist = {}

local VIM
pcall(function()
    VIM = game:GetService("VirtualInputManager")
end)

-- ================= GUI =================

local GUI = Instance.new("ScreenGui")
GUI.Name = "BFAutoFarm"
GUI.ResetOnSpawn = false
GUI.DisplayOrder = 999

local guiParent
pcall(function()
    guiParent = gethui()
end)

if not guiParent then
    guiParent = LP:WaitForChild("PlayerGui")
end

GUI.Parent = guiParent

local Main = Instance.new("Frame")
Main.Size = UDim2.new(0, 255, 0, 190)
Main.Position = UDim2.new(0.5, -127, 0.32, 0)
Main.BackgroundColor3 = Color3.fromRGB(22, 22, 28)
Main.BorderSizePixel = 0
Main.Active = true
Main.Parent = GUI

Instance.new("UICorner", Main).CornerRadius = UDim.new(0, 10)

local Stroke = Instance.new("UIStroke", Main)
Stroke.Color = Color3.fromRGB(185, 35, 50)
Stroke.Thickness = 1.5

local Header = Instance.new("Frame")
Header.Size = UDim2.new(1, 0, 0, 35)
Header.BackgroundColor3 = Color3.fromRGB(145, 25, 40)
Header.BorderSizePixel = 0
Header.Parent = Main

Instance.new("UICorner", Header).CornerRadius = UDim.new(0, 10)

local Title = Instance.new("TextLabel")
Title.Size = UDim2.new(1, 0, 1, 0)
Title.BackgroundTransparency = 1
Title.Text = "REDZ STYLE | LEVEL FARM"
Title.TextColor3 = Color3.new(1, 1, 1)
Title.Font = Enum.Font.GothamBold
Title.TextSize = 13
Title.Parent = Header

local function Label(text, y)
    local obj = Instance.new("TextLabel")
    obj.Size = UDim2.new(1, -20, 0, 20)
    obj.Position = UDim2.new(0, 10, 0, y)
    obj.BackgroundTransparency = 1
    obj.TextColor3 = Color3.fromRGB(225, 225, 225)
    obj.TextXAlignment = Enum.TextXAlignment.Left
    obj.Font = Enum.Font.Gotham
    obj.TextSize = 12
    obj.TextTruncate = Enum.TextTruncate.AtEnd
    obj.Text = text
    obj.Parent = Main
    return obj
end

local LevelLabel = Label("Level: Loading...", 40)
local TargetLabel = Label("Target: None", 62)
local ProgressLabel = Label("Quest: None (0/0)", 84)
local StatsLabel = Label("Auto Stats: Melee Only", 106)
local StatusLabel = Label("Status: Starting...", 128)

local Toggle = Instance.new("TextButton")
Toggle.Size = UDim2.new(1, -20, 0, 28)
Toggle.Position = UDim2.new(0, 10, 0, 154)
Toggle.BackgroundColor3 = Color3.fromRGB(35, 150, 80)
Toggle.TextColor3 = Color3.new(1, 1, 1)
Toggle.Font = Enum.Font.GothamBold
Toggle.TextSize = 12
Toggle.Text = "STOP AUTO FARM"
Toggle.Parent = Main

Instance.new("UICorner", Toggle).CornerRadius = UDim.new(0, 6)

local function SetStatus(text)
    StatusLabel.Text = "Status: " .. text
end

local function SetProgressText(text)
    ProgressLabel.Text = "Quest: " .. text
end

-- ================= MOVEMENT & PHYSICS =================

local function GetCharacter()
    local char = LP.Character
    if not char then return end

    local hum = char:FindFirstChildOfClass("Humanoid")
    local root = char:FindFirstChild("HumanoidRootPart")

    if hum and root and hum.Health > 0 then
        return char, hum, root
    end
end

local function EnableStabilizer(root)
    if not root then return end
    if not StabilizerBV or StabilizerBV.Parent ~= root then
        if StabilizerBV then
            pcall(function() StabilizerBV:Destroy() end)
        end
        local bv = Instance.new("BodyVelocity")
        bv.Name = "BFAutoFarmStabilizer"
        bv.MaxForce = Vector3.new(1e5, 1e5, 1e5)
        bv.Velocity = Vector3.zero
        bv.Parent = root
        StabilizerBV = bv
    else
        StabilizerBV.Velocity = Vector3.zero
    end
end

local function DisableStabilizer()
    if StabilizerBV then
        pcall(function()
            StabilizerBV:Destroy()
        end)
        StabilizerBV = nil
    end
end

local function StartNoclip()
    if NoclipConn then return end
    NoclipConn = RunService.Stepped:Connect(function()
        if not Running or not Alive then return end
        local char = LP.Character
        if not char then return end
        for _, part in ipairs(char:GetDescendants()) do
            if part:IsA("BasePart") and part.CanCollide then
                part.CanCollide = false
            end
        end
    end)
end

local function StopNoclip()
    if NoclipConn then
        NoclipConn:Disconnect()
        NoclipConn = nil
    end
end

local function CancelMove()
    if ActiveTween then
        pcall(function()
            ActiveTween:Cancel()
        end)
        ActiveTween = nil
    end
end

local function MoveTo(cf, cancelCheck)
    local _, _, root = GetCharacter()
    if not root then return false end

    EnableStabilizer(root)
    CancelMove()

    local distance = (root.Position - cf.Position).Magnitude

    if distance < 8 then
        root.CFrame = cf
        return true
    end

    local duration = distance / math.max(TWEEN_SPEED, 1)

    local tween = TweenService:Create(
        root,
        TweenInfo.new(duration, Enum.EasingStyle.Linear),
        {CFrame = cf}
    )

    ActiveTween = tween
    tween:Play()

    while tween.PlaybackState == Enum.PlaybackState.Playing do
        if not Alive or not Running then
            CancelMove()
            return false
        end

        local _, _, currentRoot = GetCharacter()
        if currentRoot ~= root then
            CancelMove()
            return false
        end

        EnableStabilizer(root)

        if cancelCheck and cancelCheck() then
            CancelMove()
            return false
        end

        task.wait(0.05)
    end

    local completed = (tween.PlaybackState == Enum.PlaybackState.Completed)

    if ActiveTween == tween then
        ActiveTween = nil
    end

    return completed
end

-- ================= QUEST DATABASE =================

local FISHMAN_FROM = CFrame.new(3865, 7, -1926)
local FISHMAN_TO = Vector3.new(61164, 12, 1820)

local SKY_FROM = CFrame.new(-4608, 873, -1668)
local SKY_TO = Vector3.new(-7895, 5547, -380)

local Stages = {
    {1, 9, "Bandit", "BanditQuest1", 1,
        CFrame.new(1059, 16, 1550),
        CFrame.new(1046, 27, 1561)},

    {10, 14, "Monkey", "JungleQuest", 1,
        CFrame.new(-1598, 36, 153),
        CFrame.new(-1448, 68, 11)},

    {15, 29, "Gorilla", "JungleQuest", 2,
        CFrame.new(-1598, 36, 153),
        CFrame.new(-1130, 40, -525)},

    {30, 39, "Pirate", "BuggyQuest1", 1,
        CFrame.new(-1140, 5, 3827),
        CFrame.new(-1104, 14, 3896)},

    {40, 59, "Brute", "BuggyQuest1", 2,
        CFrame.new(-1140, 5, 3827),
        CFrame.new(-1140, 15, 4323)},

    {60, 74, "Desert Bandit", "DesertQuest", 1,
        CFrame.new(897, 6, 4390),
        CFrame.new(985, 16, 4418)},

    {75, 89, "Desert Officer", "DesertQuest", 2,
        CFrame.new(897, 6, 4390),
        CFrame.new(1547, 14, 4382)},

    {90, 99, "Snow Bandit", "SnowQuest", 1,
        CFrame.new(1387, 87, -1298),
        CFrame.new(1356, 106, -1328)},

    {100, 119, "Snowman", "SnowQuest", 2,
        CFrame.new(1387, 87, -1298),
        CFrame.new(1219, 138, -1488)},

    {120, 149, "Chief Petty Officer", "MarineQuest2", 1,
        CFrame.new(-5035, 29, 4324),
        CFrame.new(-4931, 66, 4122)},

    {150, 174, "Sky Bandit", "SkyQuest", 1,
        CFrame.new(-4842, 718, -2623),
        CFrame.new(-4956, 365, -2908)},

    {175, 189, "Dark Master", "SkyQuest", 2,
        CFrame.new(-4842, 718, -2623),
        CFrame.new(-5148, 439, -2333)},

    {190, 209, "Prisoner", "PrisonerQuest", 1,
        CFrame.new(5310, 0, 475),
        CFrame.new(5099, 0, 474)},

    {210, 249, "Dangerous Prisoner", "PrisonerQuest", 2,
        CFrame.new(5310, 0, 475),
        CFrame.new(5655, 16, 866)},

    {250, 274, "Toga Warrior", "ColosseumQuest", 1,
        CFrame.new(-1580, 6, -2986),
        CFrame.new(-1820, 52, -2741)},

    {275, 299, "Gladiator", "ColosseumQuest", 2,
        CFrame.new(-1580, 6, -2986),
        CFrame.new(-1293, 56, -3339)},

    {300, 324, "Military Soldier", "MagmaQuest", 1,
        CFrame.new(-5313, 11, 8515),
        CFrame.new(-5411, 11, 8454)},

    {325, 374, "Military Spy", "MagmaQuest", 2,
        CFrame.new(-5313, 11, 8515),
        CFrame.new(-5803, 86, 8829)},

    {375, 399, "Fishman Warrior", "FishmanQuest", 1,
        CFrame.new(61123, 19, 1568),
        CFrame.new(60844, 98, 1298),
        FISHMAN_FROM, FISHMAN_TO},

    {400, 449, "Fishman Commando", "FishmanQuest", 2,
        CFrame.new(61123, 19, 1568),
        CFrame.new(61738, 64, 1434),
        FISHMAN_FROM, FISHMAN_TO},

    {450, 474, "God's Guard", "SkyExp1Quest", 1,
        CFrame.new(-4722, 845, -1950),
        CFrame.new(-4628, 867, -1931)},

    {475, 524, "Shanda", "SkyExp1Quest", 2,
        CFrame.new(-7859, 5544, -381),
        CFrame.new(-7678, 5566, -497),
        SKY_FROM, SKY_TO},

    {525, 549, "Royal Squad", "SkyExp2Quest", 1,
        CFrame.new(-7907, 5635, -1412),
        CFrame.new(-7624, 5658, -1467),
        SKY_FROM, SKY_TO},

    {550, 624, "Royal Soldier", "SkyExp2Quest", 2,
        CFrame.new(-7907, 5635, -1412),
        CFrame.new(-7837, 5638, -1795),
        SKY_FROM, SKY_TO},

    {625, 649, "Galley Pirate", "FountainQuest", 1,
        CFrame.new(5258, 39, 4050),
        CFrame.new(5557, 152, 3999)},

    {650, 699, "Galley Captain", "FountainQuest", 2,
        CFrame.new(5258, 39, 4050),
        CFrame.new(5678, 93, 4967)}
}

local function GetStageForLevel(level)
    for _, stage in ipairs(Stages) do
        if level >= stage[1] and level <= stage[2] then
            return stage
        end
    end
end

-- ================= AUTO STATS (MELEE ONLY) =================

local CommF

local function ProcessAutoStats()
    if os.clock() < NextStatAt then
        return
    end
    NextStatAt = os.clock() + STAT_INTERVAL

    local data = LP:FindFirstChild("Data")
    if not data then return end

    local pointsObj = data:FindFirstChild("Points")
    local statsFolder = data:FindFirstChild("Stats")
    local meleeStat = statsFolder and statsFolder:FindFirstChild("Melee")
    local meleeLevel = meleeStat and meleeStat:FindFirstChild("Level")

    local availablePoints = pointsObj and pointsObj.Value or 0
    local currentMeleeLv = meleeLevel and meleeLevel.Value or 0

    if meleeLevel then
        StatsLabel.Text = string.format(
            "Melee Stat: Lv %d | Pts: %d",
            currentMeleeLv,
            availablePoints
        )
    else
        StatsLabel.Text = string.format(
            "Auto Stats: Melee Only (Pts: %d)",
            availablePoints
        )
    end

    if availablePoints > 0 and currentMeleeLv < 2550 then
        task.spawn(function()
            pcall(function()
                CommF:InvokeServer("AddPoint", AUTO_STATS_TARGET, availablePoints)
            end)
        end)
    end
end

-- ================= NPC DETECTION =================

local function NameMatches(instanceName, mobName)
    return instanceName == mobName
        or string.sub(instanceName, 1, #mobName + 2) == mobName .. " ["
end

local function FindMob(name, root)
    local enemies = workspace:FindFirstChild("Enemies")
    if not enemies then return end

    local nearest = nil
    local shortest = math.huge
    local now = os.clock()

    for _, mob in ipairs(enemies:GetChildren()) do
        local mobHum = mob:FindFirstChildOfClass("Humanoid")
        local mobRoot = mob:FindFirstChild("HumanoidRootPart")
        local blocked = Blacklist[mob]

        if mobHum and mobRoot
            and mobHum.Health > 0
            and NameMatches(mob.Name, name)
            and not (blocked and blocked > now) then

            local distance = (root.Position - mobRoot.Position).Magnitude
            if distance < shortest then
                shortest = distance
                nearest = mob
            end
        end
    end

    return nearest
end

local function GetSpawnCF(stage)
    local origin = workspace:FindFirstChild("_WorldOrigin")
    local spawns = origin and origin:FindFirstChild("EnemySpawns")

    if spawns then
        local best = nil
        local shortest = math.huge

        for _, sp in ipairs(spawns:GetChildren()) do
            if NameMatches(sp.Name, stage[3]) then
                local part = sp:IsA("BasePart") and sp
                    or sp:FindFirstChildWhichIsA("BasePart", true)

                if part then
                    local distance = (part.Position - stage[6].Position).Magnitude
                    if distance < shortest then
                        shortest = distance
                        best = part
                    end
                end
            end
        end

        if best then
            return best.CFrame * CFrame.new(0, HOVER_HEIGHT, 0)
        end
    end

    return stage[7] * CFrame.new(0, HOVER_HEIGHT, 0)
end

-- ================= QUEST SYSTEM & PARSER =================

local function GetQuestFrame()
    local playerGui = LP:FindFirstChild("PlayerGui")
    local main = playerGui and playerGui:FindFirstChild("Main")
    local quest = main and main:FindFirstChild("Quest")
    return quest
end

local function NormalizeText(str)
    return string.lower((string.gsub(str or "", "^%s*(.-)%s*$", "%1")))
end

-- Checks if the Quest UI text matches the expected mob name (handles plural 's' or 'es')
local function TextMatchesMob(rawText, mobName)
    if not rawText or not mobName then return false end
    local lowerText = NormalizeText(rawText)
    local lowerMob = NormalizeText(mobName)

    if string.find(lowerText, lowerMob, 1, true) then
        return true
    end

    -- Handle words ending in 'y' -> 'ies' (e.g. Military Spy -> Military Spies)
    if string.sub(lowerMob, -1) == "y" then
        local stem = string.sub(lowerMob, 1, -2)
        if string.find(lowerText, stem .. "ies", 1, true) then
            return true
        end
    end

    -- Handle "Man" -> "Men" (e.g. Snowman -> Snowmen)
    if string.sub(lowerMob, -3) == "man" then
        local stem = string.sub(lowerMob, 1, -4)
        if string.find(lowerText, stem .. "men", 1, true) then
            return true
        end
    end

    return false
end

-- Extracts quest state from PlayerGui.Main.Quest:
-- Returns: isVisible (bool), titleText (string), currentKills (number|nil), requiredKills (number|nil)
local function ReadQuestDetails()
    local questFrame = GetQuestFrame()
    if not questFrame or not questFrame.Visible then
        return false, "", nil, nil
    end

    local titleText = ""
    local container = questFrame:FindFirstChild("Container")
    local questTitle = container and container:FindFirstChild("QuestTitle")
    local titleLabel = questTitle and questTitle:FindFirstChild("Title")

    if titleLabel and titleLabel:IsA("TextLabel") then
        titleText = titleLabel.Text or ""
    else
        -- Fallback scan across all TextLabels inside Quest frame
        local texts = {}
        for _, desc in ipairs(questFrame:GetDescendants()) do
            if desc:IsA("TextLabel") and desc.Visible and desc.Text ~= "" then
                table.insert(texts, desc.Text)
            end
        end
        titleText = table.concat(texts, " | ")
    end

    local cur, req
    -- Pattern 1: "(current/required)" or "current/required" e.g. "(0/8)" or "3/8"
    local c1, r1 = string.match(titleText, "(%d+)%s*/%s*(%d+)")
    if c1 and r1 then
        cur = tonumber(c1)
        req = tonumber(r1)
    end

    -- Pattern 2: "Defeat 8 Bandits" when no X/Y fraction is present
    if not req then
        local r2 = string.match(titleText, "[Dd]efeat%s+(%d+)")
        if r2 then
            req = tonumber(r2)
            cur = cur or 0
        end
    end

    return true, titleText, cur, req
end

local function FindMatchingStageFromQuestText(titleText)
    for _, stage in ipairs(Stages) do
        if TextMatchesMob(titleText, stage[3]) then
            return stage
        end
    end
    return nil
end

local function ResetQuestFSM()
    QuestState = "IDLE"
    LockedStage = nil
    CurrentMob = nil
    QuestTargetMob = ""
    QuestCurrentCount = 0
    QuestRequiredCount = 0
    QuestVerifyDeadline = 0
    QuestCompletionStartedAt = 0
    SetProgressText("None (0/0)")
end

-- ================= WEAPON & COMBAT =================

local function GetWeapon(char, hum)
    for _, tool in ipairs(char:GetChildren()) do
        if tool:IsA("Tool") and tool.ToolTip == WEAPON_TYPE then
            return tool
        end
    end

    local backpack = LP:FindFirstChild("Backpack")
    if backpack then
        for _, tool in ipairs(backpack:GetChildren()) do
            if tool:IsA("Tool") and tool.ToolTip == WEAPON_TYPE then
                pcall(function()
                    hum:EquipTool(tool)
                end)
                return tool
            end
        end
    end
end

local function EnableHaki(char)
    if char:FindFirstChild("HasBuso") or char:GetAttribute("HasBuso") then
        return
    end

    if os.clock() < NextHakiAt then
        return
    end

    NextHakiAt = os.clock() + HAKI_INTERVAL

    task.spawn(function()
        pcall(function()
            CommF:InvokeServer("Buso")
        end)
    end)
end

local function Attack(char, weapon)
    if os.clock() < NextAttackAt then
        return
    end

    NextAttackAt = os.clock() + ATTACK_INTERVAL

    -- Always trigger tool:Activate() if equipped
    if weapon and weapon.Parent == char then
        pcall(function()
            weapon:Activate()
        end)
    end

    -- Trigger VirtualUser click for Blox Fruits combat controller
    pcall(function()
        VU:CaptureController()
        VU:Button1Down(Vector2.new(1280, 672))
        VU:Button1Up(Vector2.new(1280, 672))
    end)
end

-- ================= ISLAND ENTRY =================

local function EnsureIsland(stage)
    local entranceFrom = stage[8]
    local entranceTo = stage[9]

    if not entranceFrom or not entranceTo then
        return true
    end

    local _, _, root = GetCharacter()
    if not root then return false end

    if (root.Position - stage[6].Position).Magnitude < 3000 then
        return true
    end

    -- Request direct entrance first (Blox Fruits supports direct requestEntrance for Sky/Fishman)
    SetStatus("Requesting island entrance...")
    pcall(function()
        CommF:InvokeServer("requestEntrance", entranceTo)
    end)
    task.wait(1.0)

    local _, _, checkRoot = GetCharacter()
    if checkRoot and (checkRoot.Position - stage[6].Position).Magnitude < 3000 then
        return true
    end

    SetStatus("Moving to island entrance")
    if not MoveTo(entranceFrom) then
        return false
    end

    local _, _, newRoot = GetCharacter()
    if not newRoot then return false end

    if (newRoot.Position - entranceFrom.Position).Magnitude < 80 then
        SetStatus("Entering island")
        pcall(function()
            CommF:InvokeServer("requestEntrance", entranceTo)
        end)
        task.wait(1.5)
    end

    return (newRoot.Position - stage[6].Position).Magnitude < 3000
end

-- ================= MAIN FARM & QUEST FSM =================

local function FarmStageMob(stage, level, root, char, hum)
    local mob = FindMob(stage[3], root)

    if not mob then
        CurrentMob = nil
        SetStatus(string.format("Waiting %s (%d/%d)", stage[3], QuestCurrentCount, QuestRequiredCount))
        MoveTo(GetSpawnCF(stage))
        return
    end

    CurrentMob = mob
    local mobRoot = mob:FindFirstChild("HumanoidRootPart")
    local mobHum = mob:FindFirstChildOfClass("Humanoid")

    if not mobRoot or not mobHum then
        return
    end

    local mobPos = mobRoot.Position
    local standPos = Vector3.new(
        mobPos.X + SIDE_OFFSET,
        mobPos.Y + HOVER_HEIGHT,
        mobPos.Z
    )

    local standCF = CFrame.lookAt(standPos, mobPos)

    local moved = MoveTo(standCF, function()
        if not Running or not Alive then return true end
        if not mob.Parent or mobHum.Health <= 0 then return true end
        local vis = ReadQuestDetails()
        if not vis then return true end
        return false
    end)

    if not moved then return end

    char, hum, root = GetCharacter()
    if not root then return end

    if not mob.Parent or mobHum.Health <= 0 then
        CurrentMob = nil
        return
    end

    -- Keep orientation locked downward toward target NPC while attacking
    pcall(function()
        root.CFrame = CFrame.lookAt(
            Vector3.new(mobRoot.Position.X + SIDE_OFFSET, mobRoot.Position.Y + HOVER_HEIGHT, mobRoot.Position.Z),
            mobRoot.Position
        )
    end)

    EnableHaki(char)
    local weapon = GetWeapon(char, hum)
    Attack(char, weapon)

    if weapon then
        SetStatus(string.format("Lv %d | Farming %s (%d/%d)", level, stage[3], QuestCurrentCount, QuestRequiredCount))
    else
        SetStatus("Equip " .. WEAPON_TYPE .. " weapon")
    end
end

local function Step()
    local level = LP.Data.Level.Value
    LevelLabel.Text = "Level: " .. level .. " / 700"

    -- Always allocate stats to MELEE ONLY
    ProcessAutoStats()

    if level >= 700 then
        SetStatus("Level 700 reached (First Sea complete)")
        CancelMove()
        DisableStabilizer()
        Running = false
        return
    end

    local char, hum, root = GetCharacter()
    if not root then
        DisableStabilizer()
        SetStatus("Waiting character...")
        return
    end

    local questVisible, questText, curKills, reqKills = ReadQuestDetails()

    -- =========================================================================
    -- STATE 1: IDLE (Select Stage or Adopt Existing Valid Quest)
    -- =========================================================================
    if QuestState == "IDLE" then
        local desiredStage = GetStageForLevel(level)
        if not desiredStage then
            SetStatus("No stage found for Lv " .. level)
            return
        end

        if questVisible then
            -- Check if the currently active quest matches any known stage
            local activeStage = FindMatchingStageFromQuestText(questText)
            if activeStage then
                -- Lock onto the existing active quest until it is 100% completed
                LockedStage = activeStage
                QuestTargetMob = activeStage[3]
                QuestCurrentCount = curKills or 0
                QuestRequiredCount = reqKills or 1
                TargetLabel.Text = "Target: " .. LockedStage[3]
                SetProgressText(string.format("%s (%d/%d)", QuestTargetMob, QuestCurrentCount, QuestRequiredCount))
                QuestState = "FARMING"
                return
            else
                -- Unknown/invalid quest active from outside First Sea table: abandon once while IDLE
                SetStatus("Abandoning mismatched quest...")
                pcall(function()
                    CommF:InvokeServer("AbandonQuest")
                end)
                task.wait(0.8)
                return
            end
        end

        -- No quest active: lock stage for this quest cycle
        LockedStage = desiredStage
        QuestTargetMob = desiredStage[3]
        QuestCurrentCount = 0
        QuestRequiredCount = 0
        TargetLabel.Text = "Target: " .. LockedStage[3]
        SetProgressText("Taking Quest...")
        QuestState = "TAKING_QUEST"
        return
    end

    -- Safety fallback if LockedStage is ever nil
    if not LockedStage then
        ResetQuestFSM()
        return
    end

    TargetLabel.Text = "Target: " .. LockedStage[3]

    -- =========================================================================
    -- STATE 2: TAKING_QUEST (Move to Quest Giver & Invoke StartQuest)
    -- =========================================================================
    if QuestState == "TAKING_QUEST" then
        -- If quest already appeared, move directly to verification
        if questVisible then
            QuestVerifyDeadline = os.clock() + QUEST_VERIFY_TIMEOUT
            QuestState = "VERIFYING_QUEST"
            return
        end

        if not EnsureIsland(LockedStage) then
            return
        end

        local now = os.clock()
        if now < QuestNextAttempt then
            SetStatus(string.format("Waiting retry (%.1fs)...", QuestNextAttempt - now))
            return
        end

        if QuestAttemptCount >= QUEST_MAX_TRIES then
            -- Re-evaluate level in case stage changed or server lagged
            QuestAttemptCount = 0
            LockedStage = GetStageForLevel(level) or LockedStage
        end

        SetStatus("Lv " .. level .. " | Moving to Quest NPC")
        local moved = MoveTo(LockedStage[6])
        if not moved then
            return
        end

        char, hum, root = GetCharacter()
        if not root then return end

        local distance = (root.Position - LockedStage[6].Position).Magnitude
        if distance > 20 then
            return
        end

        SetStatus("Lv " .. level .. " | Starting Quest: " .. LockedStage[3])
        local ok, err = pcall(function()
            CommF:InvokeServer("StartQuest", LockedStage[4], LockedStage[5])
        end)

        QuestAttemptCount += 1
        QuestNextAttempt = os.clock() + QUEST_RETRY_DELAY

        if not ok then
            warn("[BFAutoFarm] StartQuest error: " .. tostring(err))
            return
        end

        QuestVerifyDeadline = os.clock() + QUEST_VERIFY_TIMEOUT
        QuestState = "VERIFYING_QUEST"
        return
    end

    -- =========================================================================
    -- STATE 3: VERIFYING_QUEST (Confirm Quest Active & Parse Target Count)
    -- =========================================================================
    if QuestState == "VERIFYING_QUEST" then
        SetStatus("Verifying active quest...")

        if questVisible then
            if TextMatchesMob(questText, LockedStage[3]) then
                QuestCurrentCount = curKills or 0
                QuestRequiredCount = reqKills or 1
                QuestAttemptCount = 0
                SetProgressText(string.format("%s (%d/%d)", LockedStage[3], QuestCurrentCount, QuestRequiredCount))
                SetStatus(string.format("Quest verified: %d %s", QuestRequiredCount, LockedStage[3]))
                QuestState = "FARMING"
                return
            else
                -- Wrong quest was somehow taken; abandon and re-take
                SetStatus("Wrong quest detected, resetting...")
                pcall(function()
                    CommF:InvokeServer("AbandonQuest")
                end)
                task.wait(0.8)
                QuestState = "TAKING_QUEST"
                return
            end
        end

        if os.clock() >= QuestVerifyDeadline then
            SetStatus("Quest verification timeout, retrying...")
            QuestState = "TAKING_QUEST"
        end
        return
    end

    -- =========================================================================
    -- STATE 4: FARMING (Monitor Progress, Farm Target NPCs, Never Abandon Early)
    -- =========================================================================
    if QuestState == "FARMING" then
        if not questVisible then
            -- Quest GUI disappeared -> transition to VERIFYING_COMPLETION
            QuestCompletionStartedAt = os.clock()
            QuestState = "VERIFYING_COMPLETION"
            SetStatus("Verifying quest completion...")
            return
        end

        -- Update live kill counter from Quest GUI
        if curKills then
            QuestCurrentCount = curKills
        end
        if reqKills and reqKills > 0 then
            QuestRequiredCount = reqKills
        end

        SetProgressText(string.format("%s (%d/%d)", LockedStage[3], QuestCurrentCount, QuestRequiredCount))

        -- Check if all required NPCs are defeated according to text counter
        if QuestRequiredCount > 0 and QuestCurrentCount >= QuestRequiredCount then
            QuestCompletionStartedAt = os.clock()
            QuestState = "VERIFYING_COMPLETION"
            SetStatus("Target count reached! Verifying completion...")
            return
        end

        if not EnsureIsland(LockedStage) then
            return
        end

        char, hum, root = GetCharacter()
        if not root then return end

        FarmStageMob(LockedStage, level, root, char, hum)
        return
    end

    -- =========================================================================
    -- STATE 5: VERIFYING_COMPLETION (Confirm Quest Truly Finished Before Next)
    -- =========================================================================
    if QuestState == "VERIFYING_COMPLETION" then
        if questVisible then
            -- If Quest UI is still visible and kills < required, resume farming
            if curKills and reqKills and curKills < reqKills then
                QuestCurrentCount = curKills
                QuestRequiredCount = reqKills
                QuestState = "FARMING"
                return
            end
            -- Otherwise wait for server to close the Quest UI upon completion reward
            SetStatus("Waiting server quest completion...")
            return
        end

        -- Quest UI is now hidden; wait QUEST_COMPLETE_CONFIRM_DELAY to prevent race conditions
        if os.clock() - QuestCompletionStartedAt < QUEST_COMPLETE_CONFIRM_DELAY then
            SetProgressText(string.format("Completed (%d/%d)", QuestRequiredCount, QuestRequiredCount))
            SetStatus("Quest completed! Preparing next quest...")
            return
        end

        -- Quest is 100% verified completed! Unlock stage and return to IDLE
        ResetQuestFSM()
        return
    end
end

-- ================= BUTTON & DRAG =================

local function SetRunning(state)
    Running = state

    Toggle.Text = state and "STOP AUTO FARM" or "START AUTO FARM"
    Toggle.BackgroundColor3 = state
        and Color3.fromRGB(35, 150, 80)
        or Color3.fromRGB(175, 45, 50)

    if not state then
        CancelMove()
        DisableStabilizer()
        SetStatus("Stopped")
    else
        ResetQuestFSM()
        SetStatus("Restarting...")
    end
end

Toggle.MouseButton1Click:Connect(function()
    SetRunning(not Running)
end)

local dragging = false
local dragStart
local startPosition

Header.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.MouseButton1 then

        dragging = true
        dragStart = input.Position
        startPosition = Main.Position

        input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then
                dragging = false
            end
        end)
    end
end)

UIS.InputChanged:Connect(function(input)
    if dragging and (
        input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.MouseMovement
    ) then
        local delta = input.Position - dragStart
        Main.Position = UDim2.new(
            startPosition.X.Scale,
            startPosition.X.Offset + delta.X,
            startPosition.Y.Scale,
            startPosition.Y.Offset + delta.Y
        )
    end
end)

-- Anti-AFK
LP.Idled:Connect(function()
    pcall(function()
        VU:CaptureController()
        VU:ClickButton2(Vector2.zero)
    end)
end)

-- ================= CLEANUP =================

env.BFAutoFarmStop = function()
    Alive = false
    Running = false

    CancelMove()
    DisableStabilizer()
    StopNoclip()

    if GUI then
        GUI:Destroy()
    end
end

-- ================= INITIALIZATION =================

if game.PlaceId ~= 2753915549 then
    SetStatus("First Sea only")
    warn("[BFAutoFarm] Wrong sea")
    return
end

if not LP.Character then
    LP.CharacterAdded:Wait()
end

local Remotes = RS:WaitForChild("Remotes", 30)
CommF = Remotes and Remotes:WaitForChild("CommF_", 30)

if not CommF then
    SetStatus("Remote unavailable")
    return
end

if not LP.Team then
    pcall(function()
        CommF:InvokeServer("SetTeam", TEAM)
    end)
end

local Data = LP:WaitForChild("Data", 30)
local LevelValue = Data and Data:WaitForChild("Level", 30)

if not LevelValue then
    SetStatus("Level data unavailable")
    return
end

StartNoclip()
SetStatus("Ready")

-- ================= MAIN LOOP =================

task.spawn(function()
    while Alive do
        task.wait(0.15)

        if Running then
            local ok, err = pcall(Step)
            if not ok then
                SetStatus("Error - check console")
                warn("[BFAutoFarm] " .. tostring(err))
            end
        end
    end
end)

print("[BFAutoFarm] Single file (Strict Quest FSM + Melee Auto Stats) loaded")
