-- CursedItem.lua
-- Implements the Cursed Relic mechanics

local CURSED_ITEM_ID = 990001
local CURSED_CHEST_GO_ID = 990002
local CURE_ITEM_ID = 990003

-- 3 Categories of debuffs (so they stack), each with 3 random variants
local CURSED_VARIANTS = {
    curses = { 18223 },                   -- PERMANENT: Curse of Exhaustion (Guarantees the beautiful visual you wanted)
    magic = { 770, 48511, 1130 },         -- Faerie Fire (Purple Glow), Earth and Moon, Hunter's Mark (Arrow)
    diseases = { 50303, 3043, 1160 }      -- Swine Flu (Green Cloud), Scorpid Sting (Poison drops), Demoralizing Roar
}

local SOUND_GET = 8585      -- C'thun whisper: "You will die." (In your head)
local SOUND_DELETE = 11965  -- Headless Horseman Laugh (Mocking you)
local SOUND_DEATH = 8586    -- C'thun whisper: "You are weak."

local CURSED_YELLS = {
    "Help me... it's tearing my mind apart!",
    "I can't take it anymore! Somebody, end this suffering!",
    "The whispers... they won't stop! Get out of my head!",
    "It burns! The relic is consuming my very soul!",
    "Kill me! It's the only way to make it stop!",
    "Shadows... everywhere... I can't see the light anymore!",
    "I am no longer in control... run away from me!",
    "My blood is boiling! It demands a sacrifice!",
    "No... please... I don't want to carry it anymore!",
    "Death is the only escape... who will take this burden from me?!"
}

local CONFIG_SEPARATE_FACTIONS = true -- If true, Alliance and Horde have separate Cursed Relics and Cures!
local CONFIG_CURE_DROP_CHANCE_PERCENT = 100 -- Set to 1 for production (1% drop chance on all loots)
local CONFIG_CURSE_COOLDOWN_HOURS = 24 -- Number of hours the curse is disabled after being cured

local FactionState = {
    [0] = { lost = true, cureSpawned = false, cursedGUID = nil, timerId = nil, name = "Alliance / Global", cooldownUntil = 0 },
    [1] = { lost = true, cureSpawned = false, cursedGUID = nil, timerId = nil, name = "Horde", cooldownUntil = 0 }
}

local function GetPlayerBucket(player)
    if not CONFIG_SEPARATE_FACTIONS then return 0 end
    local team = player:GetTeam()
    if team == 0 or team == 469 then return 0 end -- Alliance
    return 1 -- Horde
end

local function GetPrefix(b)
    if not CONFIG_SEPARATE_FACTIONS then return "|cffFF0000[Cursed Relic]|r " end
    return "|cffFF0000[Cursed Relic - " .. FactionState[b].name .. "]|r "
end

local function GetCurePrefix(b)
    if not CONFIG_SEPARATE_FACTIONS then return "|cff00FF00[The Cure]|r " end
    return "|cff00FF00[The Cure - " .. FactionState[b].name .. "]|r "
end

-- Auto-create the leaderboard table to prevent crashes if the SQL file wasn't run
CharDBExecute([[
CREATE TABLE IF NOT EXISTS `custom_cursed_leaderboard` (
  `guid` INT UNSIGNED NOT NULL COMMENT 'Player GUID',
  `playerName` VARCHAR(50) NOT NULL COMMENT 'Player Name',
  `timesCursed` INT UNSIGNED DEFAULT 0 COMMENT 'Number of times they acquired the curse',
  `timesDied` INT UNSIGNED DEFAULT 0 COMMENT 'Number of times they died with the curse',
  `totalTimeSeconds` INT UNSIGNED DEFAULT 0 COMMENT 'Total time holding the curse in seconds',
  PRIMARY KEY (`guid`)
);
]])

CharDBExecute([[
CREATE TABLE IF NOT EXISTS `custom_cursed_cooldown` (
    `bucket` INT NOT NULL,
    `cooldownUntil` BIGINT NOT NULL,
    PRIMARY KEY (`bucket`)
);
]])

local function LoadCooldowns()
    local q = CharDBQuery("SELECT bucket, cooldownUntil FROM custom_cursed_cooldown")
    if q then
        repeat
            local b = q:GetUInt32(0)
            local cd = q:GetUInt32(1)
            if FactionState[b] then
                FactionState[b].cooldownUntil = cd
            end
        until not q:NextRow()
    end
end

-- Wait 2 seconds before querying the DB to ensure CharDBExecute has finished creating the table
CreateLuaEvent(LoadCooldowns, 2000, 1)

local function CancelLostItemTimer(b)
    if FactionState[b].timerId then
        RemoveEventById(FactionState[b].timerId)
        FactionState[b].timerId = nil
    end
end

local function MarkItemLostAlliance()
    FactionState[0].lost = true
    FactionState[0].cureSpawned = false
    FactionState[0].cursedGUID = nil
    SendWorldMessage(GetPrefix(0) .. "The Cursed Relic has vanished into the aether... waiting for its next victim.")
end

local function MarkItemLostHorde()
    FactionState[1].lost = true
    FactionState[1].cureSpawned = false
    FactionState[1].cursedGUID = nil
    SendWorldMessage(GetPrefix(1) .. "The Cursed Relic has vanished into the aether... waiting for its next victim.")
end

local function AssignRandomCurses(player)
    local s1 = CURSED_VARIANTS.curses[math.random(1, #CURSED_VARIANTS.curses)]
    local s2 = CURSED_VARIANTS.magic[math.random(1, #CURSED_VARIANTS.magic)]
    local s3 = CURSED_VARIANTS.diseases[math.random(1, #CURSED_VARIANTS.diseases)]
    
    player:SetData("CurseSpell1", s1)
    player:SetData("CurseSpell2", s2)
    player:SetData("CurseSpell3", s3)
    player:SetData("IsCursed", true)
    
    player:AddAura(s1, player)
    player:AddAura(s2, player)
    player:AddAura(s3, player)
    
    player:SetData("CursedTimeHeld", 0) -- Reset time tracking session
    
    local guid = player:GetGUIDLow()
    local name = player:GetName()
    CharDBExecute("INSERT INTO custom_cursed_leaderboard (guid, playerName, timesCursed) VALUES (" .. guid .. ", '" .. name .. "', 1) ON DUPLICATE KEY UPDATE playerName = '" .. name .. "', timesCursed = timesCursed + 1")
end

local function OnCursedChestUse(event, go, player)
    player:AddItem(CURSED_ITEM_ID, 1)
    AssignRandomCurses(player)
    
    player:PlayDirectSound(SOUND_GET)
    SendWorldMessage("|cffFF0000[Cursed Relic]|r " .. player:GetName() .. " has claimed the Cursed Relic!")
    go:RemoveFromWorld()
    CancelLostItemTimer()
    return true
end

local function OnLootItem(event, player, item, count)
    local b = GetPlayerBucket(player)
    local state = FactionState[b]
    
    if state.lost then
        if os.time() < state.cooldownUntil then
            return -- Curse is defeated and on cooldown. It cannot drop.
        end
        player:AddItem(CURSED_ITEM_ID, 1)
        state.lost = false
        state.cureSpawned = false
        CancelLostItemTimer(b)
        SendWorldMessage(GetPrefix(b) .. "The Relic has chosen a new host! " .. player:GetName() .. " has unwittingly picked it up!")
    elseif state.cursedGUID and state.cursedGUID ~= player:GetGUID() and not state.cureSpawned then
        if math.random(1, 100) <= CONFIG_CURE_DROP_CHANCE_PERCENT then
            player:AddItem(CURE_ITEM_ID, 1)
            state.cureSpawned = true
            SendWorldMessage(GetCurePrefix(b) .. "The Cleansing Scroll has been discovered by " .. player:GetName() .. "! Find them to lift the Curse!")
        end
    end
end

local function CurseEnforcer()
    local foundCursed = { [0] = false, [1] = false }
    
    for _, player in ipairs(GetPlayersInWorld()) do
        local hasItem = player:HasItem(CURSED_ITEM_ID)
        local wasCursed = player:GetData("IsCursed")
        local b = GetPlayerBucket(player)
        
        if hasItem then
            foundCursed[b] = true
            FactionState[b].cursedGUID = player:GetGUID()
        end
        
        if not player:IsAlive() then
            -- Death logic
            if hasItem then
                player:RemoveItem(CURSED_ITEM_ID, 1)
                
                -- Remove the specific randomly assigned auras
                local s1 = player:GetData("CurseSpell1")
                local s2 = player:GetData("CurseSpell2")
                local s3 = player:GetData("CurseSpell3")
                if s1 then player:RemoveAura(s1) end
                if s2 then player:RemoveAura(s2) end
                if s3 then player:RemoveAura(s3) end
                
                player:DeMorph() -- Remove skeleton if they had it
                
                player:SetData("IsCursed", false)
                player:SetData("CurseSpell1", nil)
                player:SetData("CurseSpell2", nil)
                player:SetData("CurseSpell3", nil)
                player:SetData("CursedTimeHeld", nil)
                
                FactionState[b].cursedGUID = nil
                
                CharDBExecute("UPDATE custom_cursed_leaderboard SET timesDied = timesDied + 1 WHERE guid = " .. player:GetGUIDLow())
                
                player:PlayDirectSound(SOUND_DEATH)
                
                if player:InBattleground() or player:InArena() then
                    FactionState[b].lost = true
                    SendWorldMessage(GetPrefix(b) .. "The Cursed Relic was lost in the heat of battle...")
                else
                    player:SummonGameObject(CURSED_CHEST_GO_ID, player:GetX(), player:GetY(), player:GetZ(), player:GetO(), 600)
                    SendWorldMessage(GetPrefix(b) .. "The Cursed Relic has dropped from " .. player:GetName() .. "'s corpse! It will vanish in 10 minutes if not claimed.")
                    CancelLostItemTimer(b)
                    if b == 0 then
                        FactionState[b].timerId = CreateLuaEvent(MarkItemLostAlliance, 600000, 1)
                    else
                        FactionState[b].timerId = CreateLuaEvent(MarkItemLostHorde, 600000, 1)
                    end
                end
            end
        else
            -- Alive logic
            if hasItem then
                -- Cleanup any leftover auras from previous testing
                if player:HasAura(41285) then player:RemoveAura(41285) end
                if player:HasAura(47865) then player:RemoveAura(47865) end
                if player:HasAura(50303) then player:RemoveAura(50303) end
                
                -- 1. If they log in with the item or just got it through anti-delete, assign random auras
                if not wasCursed then
                    AssignRandomCurses(player)
                end
                
                -- 2. Keep the randomly assigned auras active. If they expire, pick a NEW random one!
                local s1 = player:GetData("CurseSpell1")
                local s2 = player:GetData("CurseSpell2")
                local s3 = player:GetData("CurseSpell3")
                
                if s1 and not player:HasAura(s1) then 
                    s1 = CURSED_VARIANTS.curses[math.random(1, #CURSED_VARIANTS.curses)]
                    player:SetData("CurseSpell1", s1)
                    player:AddAura(s1, player) 
                end
                if s2 and not player:HasAura(s2) then 
                    s2 = CURSED_VARIANTS.magic[math.random(1, #CURSED_VARIANTS.magic)]
                    player:SetData("CurseSpell2", s2)
                    player:AddAura(s2, player) 
                end
                if s3 and not player:HasAura(s3) then 
                    s3 = CURSED_VARIANTS.diseases[math.random(1, #CURSED_VARIANTS.diseases)]
                    player:SetData("CurseSpell3", s3)
                    player:AddAura(s3, player) 
                end
                
                -- 3. No Mounts / No Flying
                if player:IsMounted() then
                    player:Dismount()
                    player:SendAreaTriggerMessage("The burden of the curse drags you down... you cannot ride!")
                end
                
                -- 4. Random Cursed Yells (approx 5% chance every 3s)
                if math.random(1, 100) <= 5 then
                    local yellMsg = CURSED_YELLS[math.random(1, #CURSED_YELLS)]
                    player:Yell(yellMsg, 0)
                end
                
                -- 5. Sporadic Drunk Effect (approx 5% chance every 3s)
                if math.random(1, 100) <= 5 then
                    player:SetDrunkValue(100)
                    local pGuid = player:GetGUID()
                    CreateLuaEvent(function()
                        local p = GetPlayerByGUID(pGuid)
                        if p then p:SetDrunkValue(0) end
                    end, 5000, 1)
                end
                
                -- 6. Leaderboard Time Tracking & Skeleton Transformation
                local currentHeldTime = player:GetData("CursedTimeHeld") or 0
                currentHeldTime = currentHeldTime + 3
                player:SetData("CursedTimeHeld", currentHeldTime)
                
                if currentHeldTime % 60 == 0 then
                    CharDBExecute("UPDATE custom_cursed_leaderboard SET totalTimeSeconds = totalTimeSeconds + 60 WHERE guid = " .. player:GetGUIDLow())
                end
                
                -- Skeleton Transformation after 1 hour (3600 seconds)
                if currentHeldTime >= 3600 then
                    if player:GetDisplayId() ~= 8571 then
                        player:SetDisplayId(8571)
                        player:SendAreaTriggerMessage("The curse has completely consumed your body...")
                    end
                end
                
            elseif wasCursed and not hasItem then
                -- ANTI-DELETE PROTECTION
                player:AddItem(CURSED_ITEM_ID, 1)
                player:PlayDistanceSound(SOUND_DELETE)
                player:SendAreaTriggerMessage("The Cursed Relic returns to your hands... you cannot escape it!")
                player:SendBroadcastMessage("|cffFF0000[Cursed Relic]|r The Cursed Relic returns to your bags. You cannot destroy it!")
            end
        end
    end
    
    for i = 0, 1 do
        if not foundCursed[i] and not FactionState[i].lost then
            -- Safety cleanup if player was deleted from DB while holding item
            FactionState[i].cursedGUID = nil
        end
    end
end

local function OnServerChat(event, player, message, Type, lang)
    if message == "#curse status" or message == "#curse" then
        if not CONFIG_SEPARATE_FACTIONS then
            local state = FactionState[0]
            if os.time() < state.cooldownUntil then
                local remaining = state.cooldownUntil - os.time()
                local hours = math.floor(remaining / 3600)
                local mins = math.floor((remaining % 3600) / 60)
                player:SendBroadcastMessage("|cffFF0000[Cursed Relic]|r Status: DEFEATED. The curse is recovering (Returns in " .. hours .. "h " .. mins .. "m).")
            elseif state.lost then
                player:SendBroadcastMessage("|cffFF0000[Cursed Relic]|r Status: LOST IN THE AETHER (Waiting to drop on next loot event).")
            else
                local found = false
                for _, p in ipairs(GetPlayersInWorld()) do
                    if p:HasItem(CURSED_ITEM_ID) then
                        player:SendBroadcastMessage("|cffFF0000[Cursed Relic]|r Status: SECURE. Held by " .. p:GetName() .. " in an unknown area.")
                        found = true
                        break
                    end
                end
                if not found then
                    player:SendBroadcastMessage("|cffFF0000[Cursed Relic]|r Status: WAITING IN CORPSE CHEST.")
                end
            end
        else
            for b = 0, 1 do
                local state = FactionState[b]
                local prefix = "|cffFF0000[" .. state.name .. " Curse]|r "
                if os.time() < state.cooldownUntil then
                    local remaining = state.cooldownUntil - os.time()
                    local hours = math.floor(remaining / 3600)
                    local mins = math.floor((remaining % 3600) / 60)
                    player:SendBroadcastMessage(prefix .. "Status: DEFEATED. The curse is recovering (Returns in " .. hours .. "h " .. mins .. "m).")
                elseif state.lost then
                    player:SendBroadcastMessage(prefix .. "Status: LOST IN THE AETHER.")
                else
                    local found = false
                    for _, p in ipairs(GetPlayersInWorld()) do
                        if p:HasItem(CURSED_ITEM_ID) and GetPlayerBucket(p) == b then
                            player:SendBroadcastMessage(prefix .. "Status: SECURE. Held by " .. p:GetName() .. " in an unknown area.")
                            found = true
                            break
                        end
                    end
                    if not found then
                        player:SendBroadcastMessage(prefix .. "Status: WAITING IN CORPSE CHEST.")
                    end
                end
            end
        end
        return false
    end
end

local function OnCureItemUse(event, player, item, target)
    local targetPlayer = nil
    if target and target:ToPlayer() then
        targetPlayer = target:ToPlayer()
    else
        local selGUID = player:GetSelection()
        if selGUID then
            targetPlayer = GetPlayerByGUID(selGUID)
        end
        if not targetPlayer then targetPlayer = player end
    end
    
    if targetPlayer:HasItem(CURSED_ITEM_ID) then
        targetPlayer:RemoveItem(CURSED_ITEM_ID, 1)
        targetPlayer:DeMorph()
        
        local s1 = targetPlayer:GetData("CurseSpell1")
        local s2 = targetPlayer:GetData("CurseSpell2")
        local s3 = targetPlayer:GetData("CurseSpell3")
        if s1 then targetPlayer:RemoveAura(s1) end
        if s2 then targetPlayer:RemoveAura(s2) end
        if s3 then targetPlayer:RemoveAura(s3) end
        
        targetPlayer:SetData("IsCursed", false)
        targetPlayer:SetData("CurseSpell1", nil)
        targetPlayer:SetData("CurseSpell2", nil)
        targetPlayer:SetData("CurseSpell3", nil)
        targetPlayer:SetData("CursedTimeHeld", nil)
        
        local b = GetPlayerBucket(targetPlayer)
        FactionState[b].lost = true
        FactionState[b].cureSpawned = false
        FactionState[b].cursedGUID = nil
        FactionState[b].cooldownUntil = os.time() + (CONFIG_CURSE_COOLDOWN_HOURS * 3600)
        
        CharDBExecute("REPLACE INTO custom_cursed_cooldown (bucket, cooldownUntil) VALUES (" .. b .. ", " .. FactionState[b].cooldownUntil .. ")")
        
        SendWorldMessage(GetCurePrefix(b) .. "The Curse has been broken! " .. player:GetName() .. " has cleansed " .. targetPlayer:GetName() .. " of the terrible burden! The Relic goes dormant...")
        
        player:RemoveItem(CURE_ITEM_ID, 1)
    else
        player:SendBroadcastMessage("That target is not cursed!")
    end
    return false
end

CreateLuaEvent(CurseEnforcer, 3000, 0)
RegisterServerEvent(16, OnServerChat)
RegisterPlayerEvent(18, OnServerChat)
RegisterPlayerEvent(32, OnLootItem)
RegisterGameObjectEvent(CURSED_CHEST_GO_ID, 14, OnCursedChestUse)
RegisterItemEvent(CURE_ITEM_ID, 2, OnCureItemUse)
