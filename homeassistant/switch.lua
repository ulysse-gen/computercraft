-- ================================================================
--  HomeAssistant Switch Controller
--  For ComputerCraft: Tweaked
--  Supports any monitor size from 1x1 up to any
--
--  The entire screen acts as a toggle button.
--  Tap anywhere to switch ON/OFF.
--  Display adapts to monitor size:
--    Tiny (1x1): colored block with ON/OFF
--    Small:      label + state
--    Medium+:    label, state, colored background, full status
--
--  Usage:
--    1. Set HA_URL, TOKEN, ENTITY, SwitchLabel below
--    2. Place any size advanced monitor adjacent to the computer
--    3. Run: ha_switch
--    4. Tap the screen to toggle
-- ================================================================

local HA_URL = "https://yourhomeassistant.url"
local TOKEN = "eyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy"
local ENTITY      = "switch.your_switch"
local SwitchLabel = "Switch Name For Display"        -- Display name shown on the switch
local refreshRate = 2                   -- Seconds between HA state pulls

----------------------------------------------------------------
--  DEPENDENCY CHECKS
----------------------------------------------------------------
if not http then
    error("HTTP API is not enabled! Enable it in the CC:T server config (server.properties).")
end

local mon = peripheral.find("monitor")
if not mon then
    error("No monitor found! Place a monitor adjacent to the computer and restart.")
end

----------------------------------------------------------------
--  STATE VARIABLES
----------------------------------------------------------------
local switchOn = false

----------------------------------------------------------------
--  MONITOR SETUP
----------------------------------------------------------------
-- Use 0.5 scale for all sizes — gives more characters on tiny monitors
mon.setTextScale(0.5)
local W, H = mon.getSize()

----------------------------------------------------------------
--  UTILITY: CENTERING
----------------------------------------------------------------

--- Center a string horizontally on the monitor
--- Returns the X coordinate to start writing at
local function centerX(text)
    return math.max(1, math.floor((W - #text) / 2) + 1)
end

--- Center a row vertically within a given range
--- Returns the Y coordinate for the row
local function centerY(top, bottom)
    return math.max(top, math.floor((top + bottom) / 2))
end

----------------------------------------------------------------
--  HOMEASSISTANT API
----------------------------------------------------------------

--- Send a GET request to the HA REST API
--- Returns the parsed JSON response as a Lua table, or nil on failure
local function haGet(path)
    local url = HA_URL .. "/api/" .. path
    local ok, res = pcall(http.get, url, {
        ["Authorization"] = "Bearer " .. TOKEN,
        ["Content-Type"]  = "application/json",
    })
    if ok and res then
        local data = res.readAll()
        res.close()
        if data and #data > 0 then
            local ok2, parsed = pcall(textutils.unserialiseJSON, data)
            if ok2 then return parsed end
        end
    end
    return nil
end

--- Send a POST request to the HA REST API
local function haPost(path, body)
    local url = HA_URL .. "/api/" .. path
    local jsonBody = textutils.serialiseJSON(body)
    local ok, res = pcall(http.post, url, jsonBody, {
        ["Authorization"] = "Bearer " .. TOKEN,
        ["Content-Type"]  = "application/json",
    })
    if ok and res then
        pcall(function() res.close() end)
    end
end

--- Fetch the current switch state from HomeAssistant
local function fetchState()
    local data = haGet("states/" .. ENTITY)
    if not data then return end
    switchOn = (data.state == "on")
end

--- Push the current state to HomeAssistant
local function pushState()
    if switchOn then
        haPost("services/switch/turn_on", {
            entity_id = ENTITY,
        })
    else
        haPost("services/switch/turn_off", {
            entity_id = ENTITY,
        })
    end
end

----------------------------------------------------------------
--  DRAWING
----------------------------------------------------------------

--- Draw the full switch UI — adapts to any monitor size
local function draw()
    -- Background color: green when ON, dark gray when OFF
    if switchOn then
        mon.setBackgroundColor(colors.green)
    else
        mon.setBackgroundColor(colors.red)
    end
    mon.clear()

    -- Determine text colors based on state
    local labelColor = switchOn and colors.white or colors.white
    local stateColor = switchOn and colors.white or colors.black
    local stateText  = switchOn and "ON" or "OFF"

    if W < 4 or H < 2 then
        -- TINY: just show ON/OFF centered, nothing else fits
        mon.setTextColor(stateColor)
        mon.setCursorPos(centerX(stateText), centerY(1, H))
        mon.write(stateText)
        return
    end

    if H < 5 then
        -- SHORT: label and state on adjacent rows
        mon.setTextColor(labelColor)
        mon.setCursorPos(centerX(SwitchLabel), 1)
        mon.write(SwitchLabel)

        mon.setTextColor(stateColor)
        mon.setCursorPos(centerX(stateText), math.min(H, 2))
        mon.write(stateText)
        return
    end

    -- MEDIUM+: full layout with label, divider, state, and hint
    local titleY  = centerY(1, math.floor(H * 0.4))
    local stateY  = centerY(math.floor(H * 0.5), H - 1)

    -- Label (top portion)
    mon.setTextColor(labelColor)
    mon.setCursorPos(centerX(SwitchLabel), titleY)
    mon.write(SwitchLabel)

    -- Divider line
    local divY = math.floor(H * 0.45)
    mon.setTextColor(colors.black)
    mon.setCursorPos(1, divY)
    mon.write(string.rep("-", W))

    -- State text (large, centered, bottom portion)
    mon.setTextColor(stateColor)
    mon.setCursorPos(centerX(stateText), stateY)
    mon.write(stateText)

    -- Tap hint at the very bottom if there's room
    if H >= 7 then
        mon.setTextColor(colors.black)
        local hint = "tap to toggle"
        mon.setCursorPos(centerX(hint), H)
        mon.write(hint)
    end
end

----------------------------------------------------------------
--  INPUT HANDLING
----------------------------------------------------------------

--- Toggle the switch state, push to HA, and redraw
local function handleTouch()
    switchOn = not switchOn
    pushState()
    draw()
end

----------------------------------------------------------------
--  MAIN LOOP
----------------------------------------------------------------

-- Attempt initial state fetch from HA (non-fatal if it fails)
pcall(fetchState)

-- Draw the initial UI
draw()

-- Set up a periodic refresh timer
local refreshTimer = os.startTimer(refreshRate)

-- Event loop
while true do
    local ev = { os.pullEventRaw() }

    if ev[1] == "monitor_touch" then
        -- Tap anywhere = toggle
        handleTouch()

    elseif ev[1] == "timer" and ev[2] == refreshTimer then
        -- Periodic state refresh from HA
        pcall(fetchState)
        draw()
        refreshTimer = os.startTimer(refreshRate)

    elseif ev[1] == "terminate" then
        -- Ctrl+C: clean exit
        mon.setBackgroundColor(colors.black)
        mon.setTextColor(colors.white)
        mon.clear()
        mon.setCursorPos(1, 1)
        mon.write("HA Switch stopped.")
        return

    elseif ev[1] == "char" and ev[2] == "q" then
        -- Optional: press 'q' on the computer keyboard to quit
        mon.setBackgroundColor(colors.black)
        mon.setTextColor(colors.white)
        mon.clear()
        mon.setCursorPos(1, 1)
        mon.write("HA Switch stopped.")
        return
    end
end
