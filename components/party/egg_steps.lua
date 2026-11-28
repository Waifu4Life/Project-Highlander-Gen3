-- Egg steps left (all five Gen 3 games). Always on.
-- An Egg's summary page gets one more line under its memo ("An odd POKéMON
-- EGG found by the DAY CARE couple." and the like): "Steps left: N", the
-- footsteps still to walk before it hatches.
--
-- How the count works (the game's own daycare step, src/core/game3/daycare.lua
-- and rs/daycare.lua): every 256 steps, when the daycare step counter reaches
-- 255, each Egg in the party loses one hatch cycle (its friendship byte), or
-- two in Emerald with a Flame Body / Magma Armor Pokémon in the party. An Egg
-- that is already at 0 cycles hatches on that tick. Only Eggs in the party
-- count down.
--
-- Each game has its own summary screen, so there are three hooks:
--   FireRed/LeafGreen  SummaryData.formatTrainerMemo (the egg memo lines)
--   Emerald            the RSE summary's draw (one more line in the memo window)
--   Ruby/Sapphire      the RS summary policy's memo (one more text run)
return function(ctx)
  local E = { done = {} }
  local STEP_CYCLE, TICK_AT = 256, 255

  local function req(name)
    local ok, m = pcall(require, name)
    return ok and type(m) == "table" and m or nil
  end

  local function warn(fmt, ...)
    if ctx.mod.log then ctx.mod.log:warn(fmt, ...) end
  end

  local function isEgg(mon)
    return type(mon) == "table" and (mon.isEgg == true or mon.egg == true)
  end

  local function runtimeSession()
    local rt = package.loaded["src.core.game3.runtime"]
    return rt and rt.getSession and rt.getSession() or nil
  end

  -- cycles taken off per tick: 2 in Emerald with Flame Body / Magma Armor
  -- (pokeemerald GetEggCyclesToSubtract); RS has its own daycare step that
  -- always takes 1, and FireRed/LeafGreen always take 1
  local function cyclesPerTick(session, Daycare)
    local Profile = req("src.core.game3.profile")
    if not Profile then return 1 end
    local ok, row = pcall(Profile.forSession, session)
    if not ok or type(row) ~= "table" or row.family ~= "rse" then return 1 end
    local policy = row.daycare
    if type(policy) == "table" and policy.step then return 1 end
    if not Daycare.eggCyclesToSubtract then return 1 end
    local okS, sub = pcall(Daycare.eggCyclesToSubtract, session)
    return (okS and tonumber(sub) == 2) and 2 or 1
  end

  function E.stepsLeft(session, mon)
    if not isEgg(mon) or mon.isBadEgg then return nil end
    session = session or runtimeSession()
    local Daycare = req("src.core.game3.daycare")
    if not (session and Daycare and Daycare.stateOf) then return nil end
    local okD, dc = pcall(Daycare.stateOf, session)
    if not okD or type(dc) ~= "table" then return nil end
    local cycles = math.floor(tonumber(mon.friendship or mon.eggCycles or mon.cycles) or 0) % 256
    local counter = math.floor(tonumber(dc.stepCounter) or 0) % STEP_CYCLE
    local toTick = (TICK_AT - counter) % STEP_CYCLE
    if toTick == 0 then toTick = STEP_CYCLE end
    -- ticks to bring the cycles to 0 (with 2 per tick, a last odd cycle
    -- still takes a tick of its own), then the tick that hatches it
    local sub = cyclesPerTick(session, Daycare)
    local ticks = math.ceil(cycles / sub)
    return toTick + ticks * STEP_CYCLE
  end

  function E.line(session, mon)
    local steps = E.stepsLeft(session, mon)
    if not steps then return nil end
    return "Steps left: " .. tostring(steps)
  end

  -- ------- FireRed / LeafGreen
  local function installFrlg()
    local SummaryData = req("src.core.game3.summary_data")
    if not (SummaryData and type(SummaryData.formatTrainerMemo) == "function") then return false end
    local Summary = req("src.ui.game3.summary_menu")
    local orig = SummaryData.formatTrainerMemo
    SummaryData.formatTrainerMemo = function(mon, playerState, opts, ...)
      local out = orig(mon, playerState, opts, ...)
      if type(out) == "table" and isEgg(mon) and #out > 0 then
        local okL, line = pcall(E.line, playerState or (Summary and Summary._playerState), mon)
        if okL and line then
          local copy = {}
          for i, v in ipairs(out) do copy[i] = v end
          -- on the memo's own last line, so it takes the font's own line pitch
          copy[#copy] = tostring(copy[#copy]) .. "\n" .. line
          return copy
        end
      end
      return out
    end
    return true
  end

  -- ------- Emerald
  local function installRse()
    local Rse = req("src.ui.game3.rse.summary_menu")
    local Kit = req("src.ui.game3.rse.scene_kit")
    local PalText = req("src.ui.game3.rse.pal_text")
    local FrlgFont = req("src.ui.game3.frlg_font")
    if not (Rse and Kit and PalText and FrlgFont and type(Rse.draw) == "function") then return false end
    local MEMO_KEY = "gText_OddEggFoundByCouple"

    local function bankPal(m, bank)
      local out = {}
      for i = 1, 16 do out[i] = m.palette[bank * 16 + i] or 0 end
      return out
    end
    local function textColors(m, id)
      local tc = m.textColors
      return { tc[id * 3 + 1] or 0, tc[id * 3 + 2] or 1, tc[id * 3 + 3] or 2 }
    end

    local function drawLine(Sm)
      if not (Sm and Sm.open) then return end
      local mon = Sm._party and Sm._party[Sm._cursor]
      if not isEgg(mon) then return end
      if Rse.page then
        local page = Rse.page(Sm)
        if page ~= 0 then return end
      end
      local line = E.line(Sm._playerState, mon)
      if not line then return end
      local m = Kit.manifest(Rse.SUB)
      local w = m and m.pageWindows and m.pageWindows.info and m.pageWindows.info[4]
      if not (w and m.palette and m.textColors) then return end
      -- under the memo's own lines (drawn at y 1 of the same window)
      local lines = 1
      for _, seg in ipairs(PalText.segments(MEMO_KEY)) do
        if seg.nl then lines = lines + 1 end
      end
      local pitch = FrlgFont.linePitch and FrlgFont.linePitch() or 16
      PalText.draw(line, w.left * 8, w.top * 8 + 1 + lines * pitch, {
        pal = bankPal(m, w.paletteNum or 0), colors = textColors(m, 0),
      })
    end

    local orig = Rse.draw
    Rse.draw = function(Sm, ...)
      local a, b, c = orig(Sm, ...)
      local okL, err = pcall(drawLine, Sm or req("src.ui.game3.summary_menu"))
      if not okL and not E.rseWarned then
        E.rseWarned = true
        warn("egg steps (Emerald): %s", tostring(err))
      end
      return a, b, c
    end
    return true
  end

  -- ------- Ruby / Sapphire
  local function installRs()
    local Policy = req("src.ui.game3.rs.summary_policy")
    if not (Policy and type(Policy.memo) == "function") then return false end
    local Rs = req("src.ui.game3.rs.summary_menu")
    local orig = Policy.memo
    Policy.memo = function(mon, owner, locationName, ...)
      local runs = orig(mon, owner, locationName, ...)
      if type(runs) == "table" and isEgg(mon) then
        local okL, line = pcall(E.line, Rs and Rs._playerState, mon)
        if okL and line then
          local copy = {}
          for i, v in ipairs(runs) do copy[i] = v end
          copy[#copy + 1] = { text = "\n" .. line, color = 255 }
          return copy
        end
      end
      return runs
    end
    return true
  end

  -- install() can run twice (before and at game.ready): each hook goes in once
  function E.install()
    for name, fn in pairs({ frlg = installFrlg, rse = installRse, rs = installRs }) do
      if not E.done[name] then
        local ok, res = pcall(fn)
        if ok and res then
          E.done[name] = true
        elseif not ok then
          warn("egg steps (%s): %s", name, tostring(res))
        end
      end
    end
  end

  return E
end
