-- ================================================================
--  HomeAssistant Light Controller
--  For ComputerCraft: Tweaked
--  Target display: 3-wide x 2-tall monitor array
--
--  Layout:
--    LEFT  | Brightness slider + RGB rainbow slider
--    RIGHT | Status info (State, Brightness, Color) + ON/OFF buttons
--
--  Usage:
--    1. Set HA_URL, TOKEN, ENTITY below
--    2. Place a 3x2 (3 wide, 2 tall) advanced monitor array
--    3. Run: ha_light_control
--    4. Touch sliders to adjust, tap ON/OFF to toggle
-- ================================================================
local HA_URL = "https://yourhomeassistant.url"
local TOKEN = "eyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy"
local ENTITY = "light.your_light"
local LightName   = "Light Name For Display"       -- Display name shown as the title
local refreshRate = 2                   -- Seconds between HA state pulls

----------------------------------------------------------------
--  DEPENDENCY CHECKS
----------------------------------------------------------------
if not http then
    error("HTTP API is not enabled! Enable it in the CC:T server config (server.properties).")
end

local mon = peripheral.find("monitor")
if not mon then
    error("No monitor found! Place a 2x2 monitor array adjacent to the computer and restart.")
end

----------------------------------------------------------------
--  STATE VARIABLES
----------------------------------------------------------------
local brightness  = 128              -- 0..255
local hue         = 0                -- 0..360 (HSV hue for rainbow slider)
local lightOn     = false
local currentRGB  = {255, 0, 0}      -- last known RGB from HA

----------------------------------------------------------------
--  MONITOR SETUP & LAYOUT
----------------------------------------------------------------
mon.setTextScale(0.5)
local W, H = mon.getSize()

if W < 20 or H < 10 then
    error("Monitor too small (" .. W .. "x" .. H .. "). Use a 2x2 monitor array at scale 0.5.")
end

-- Single column — full width with padding
local PAD = 2
local PX  = PAD                         -- panel start X
local PW  = W - PAD * 2                -- panel usable width (slider width)

-- Vertical positions — everything in one column, top to bottom
local TITLE_Y  = 1                      -- LightName title

local BRI_LY   = 3                      -- brightness label row
local BRI_SY   = BRI_LY + 2             -- brightness slider row

local CLR_LY   = BRI_SY + 3            -- color label row
local CLR_SY   = CLR_LY + 2            -- color slider row

local SEP_Y    = CLR_SY + 3            -- horizontal separator row

local STAT_Y   = SEP_Y + 2             -- status info start row
local SWATCH_Y = STAT_Y + 4            -- color swatch row

local BTN_Y    = H - 2                 -- button row (near bottom)

-- Button dimensions (full width split in two)
local BTN_GAP  = 2
local BTN_W    = math.max(4, math.floor((PW - BTN_GAP) / 2))
local BTN_ON_X = PX
local BTN_OFF_X = PX + BTN_W + BTN_GAP

----------------------------------------------------------------
--  UTILITY: HSV <-> RGB CONVERSION
----------------------------------------------------------------

--- Convert HSV to RGB (h: 0-360, s: 0-100, v: 0-100)
--- Returns r, g, b each in 0-255 range
local function hsvToRgb(h, s, v)
    h = h % 360
    s, v = s / 100, v / 100
    local c = v * s
    local x = c * (1 - math.abs((h / 60) % 2 - 1))
    local m = v - c
    local r, g, b
    if     h < 60  then r, g, b = c, x, 0
    elseif h < 120 then r, g, b = x, c, 0
    elseif h < 180 then r, g, b = 0, c, x
    elseif h < 240 then r, g, b = 0, x, c
    elseif h < 300 then r, g, b = x, 0, c
    else                r, g, b = c, 0, x
    end
    return math.floor((r + m) * 255 + 0.5),
           math.floor((g + m) * 255 + 0.5),
           math.floor((b + m) * 255 + 0.5)
end

--- Extract the hue component from an RGB color (r, g, b in 0-255)
--- Returns hue 0-360
local function rgbToHue(r, g, b)
    r, g, b = r / 255, g / 255, b / 255
    local mx = math.max(r, g, b)
    local mn = math.min(r, g, b)
    local d = mx - mn
    if d < 0.001 then return 0 end
    local h
    if mx == r then
        h = ((g - b) / d) % 6
    elseif mx == g then
        h = (b - r) / d + 2
    else
        h = (r - g) / d + 4
    end
    return math.floor(h * 60 + 0.5) % 360
end

----------------------------------------------------------------
--  UTILITY: HUE -> CC:T COLOR MAPPING
----------------------------------------------------------------
-- Maps hue ranges to CC:T's 16-color palette in rainbow order.
-- Each entry: { hue_threshold, blit_hex_code }
-- Blit hex codes: 0=white 1=orange 2=magenta 3=lightBlue 4=yellow
--   5=lime 6=pink 7=lightGray 8=gray 9=cyan a=purple b=blue
--   c=brown d=green e=red f=black

local RAINBOW_MAP = {
    {   0, "e" },   -- red
    {  30, "1" },   -- orange
    {  55, "4" },   -- yellow
    {  85, "5" },   -- lime
    { 130, "d" },   -- green
    { 175, "9" },   -- cyan
    { 210, "3" },   -- lightBlue
    { 250, "b" },   -- blue
    { 290, "a" },   -- purple
    { 320, "2" },   -- magenta
    { 345, "e" },   -- red (wraps around)
}

--- Convert a hue (0-360) to a CC:T blit hex color code
local function hueToBlit(h)
    h = h % 360
    for i = #RAINBOW_MAP, 1, -1 do
        if h >= RAINBOW_MAP[i][1] then
            return RAINBOW_MAP[i][2]
        end
    end
    return "e"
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

--- Fetch the current light state from HomeAssistant
--- Updates local state variables: lightOn, brightness, currentRGB, hue
local function fetchState()
    local data = haGet("states/" .. ENTITY)
    if not data then return end

    lightOn = (data.state == "on")

    if data.attributes then
        -- HA brightness is 0-255
        if data.attributes.brightness then
            brightness = math.min(255, math.max(0,
                math.floor(data.attributes.brightness + 0.5)))
        end
        -- HA rgb_color is an array {r, g, b} each 0-255
        if data.attributes.rgb_color then
            currentRGB = data.attributes.rgb_color
            hue = rgbToHue(
                currentRGB[1] or 0,
                currentRGB[2] or 0,
                currentRGB[3] or 0
            )
        end
    end
end

--- Push the current local state to HomeAssistant
--- Computes RGB from hue and sends the appropriate turn_on/turn_off call
local function pushState()
    if lightOn then
        local r, g, b = hsvToRgb(hue, 100, 100)
        currentRGB = { r, g, b }
        haPost("services/light/turn_on", {
            entity_id  = ENTITY,
            brightness = brightness,
            rgb_color  = currentRGB,
        })
    else
        haPost("services/light/turn_off", {
            entity_id = ENTITY,
        })
    end
end

----------------------------------------------------------------
--  DRAWING HELPERS
----------------------------------------------------------------

--- Reset monitor colors to default (black bg, white text)
local function resetColors()
    mon.setBackgroundColor(colors.black)
    mon.setTextColor(colors.white)
end

--- Write text at absolute position (x, y)
local function writeAt(x, y, text)
    mon.setCursorPos(x, y)
    mon.write(text)
end

--- Blit text at absolute position with per-character colors
local function blitAt(x, y, text, textColor, bgColor)
    mon.setCursorPos(x, y)
    mon.blit(text, textColor, bgColor)
end

--- Draw a filled button with centered label
--- active: if true, the button gets a highlighted/inverted style
local function drawButton(x, y, w, label, bgCol, active)
    w = math.min(w, W - x)  -- clamp to screen width
    if w <= 0 then return end

    mon.setCursorPos(x, y)
    if active then
        mon.setBackgroundColor(colors.white)
        mon.setTextColor(bgCol)
    else
        mon.setBackgroundColor(bgCol)
        mon.setTextColor(colors.white)
    end

    local padL = math.floor((w - #label) / 2)
    local padR = w - #label - padL
    mon.write(string.rep(" ", padL) .. label .. string.rep(" ", padR))
    resetColors()
end

--- Check if a point (x, y) is inside a rectangle
local function inRect(px, py, rx, ry, rw, rh)
    return px >= rx and px < rx + rw and py >= ry and py < ry + rh
end

----------------------------------------------------------------
--  FULL REDRAW
----------------------------------------------------------------
local function draw()
    mon.setBackgroundColor(colors.black)
    mon.clear()

    -- TITLE
    mon.setTextColor(colors.cyan)
    writeAt(PX, TITLE_Y, LightName)
    resetColors()

    -- BRIGHTNESS SLIDER
    -- Label + value on the same line
    mon.setTextColor(colors.lightGray)
    writeAt(PX, BRI_LY, "BRIGHTNESS")
    mon.setTextColor(colors.white)
    writeAt(PX + PW - 7, BRI_LY, string.format("%3d/255", brightness))

    -- Slider track: filled portion is light gray, empty is dark gray
    for i = 0, PW - 1 do
        local ratio = i / math.max(1, PW - 1)
        local filled = ratio <= (brightness / 255)
        if filled then
            blitAt(PX + i, BRI_SY, " ", "7", "7")  -- lightGray block
        else
            blitAt(PX + i, BRI_SY, " ", "8", "8")  -- gray block
        end
    end

    -- Slider marker: white block at current position
    local briPos = PX + math.floor((brightness / 255) * math.max(0, PW - 1))
    blitAt(briPos, BRI_SY, " ", "f", "0")  -- white bg, black text

    -- Marker indicator (triangle) below the slider
    mon.setTextColor(colors.white)
    writeAt(briPos, BRI_SY + 1, "^")
    resetColors()

    -- COLOR (HUE) RAINBOW SLIDER
    -- Label + RGB value on the same line
    local cr, cg, cb = hsvToRgb(hue, 100, 100)
    mon.setTextColor(colors.lightGray)
    writeAt(PX, CLR_LY, "COLOR")
    mon.setTextColor(colors.white)
    writeAt(PX + PW - 11, CLR_LY, string.format("R%d G%d B%d", cr, cg, cb))

    -- Rainbow track: each character position maps to a hue
    for i = 0, PW - 1 do
        local ratio = i / math.max(1, PW - 1)
        local thisHue = ratio * 360
        local code = hueToBlit(thisHue)
        blitAt(PX + i, CLR_SY, " ", code, code)
    end

    -- Slider marker: white block stands out against any rainbow color
    local clrPos = PX + math.floor((hue / 360) * math.max(0, PW - 1))
    blitAt(clrPos, CLR_SY, " ", "f", "0")  -- white bg, black text

    -- Marker indicator below
    mon.setTextColor(colors.white)
    writeAt(clrPos, CLR_SY + 1, "^")
    resetColors()

    -- HORIZONTAL SEPARATOR
    for i = 0, PW - 1 do
        mon.setCursorPos(PX + i, SEP_Y)
        mon.setTextColor(colors.gray)
        mon.write("-")
    end
    resetColors()

    -- STATUS INFO
    -- State indicator (colored ON/OFF)
    if lightOn then
        mon.setTextColor(colors.lime)
        writeAt(PX, STAT_Y, "State: ON")
    else
        mon.setTextColor(colors.red)
        writeAt(PX, STAT_Y, "State: OFF")
    end

    -- Brightness readout
    mon.setTextColor(colors.white)
    writeAt(PX, STAT_Y + 1, "Brightness: " .. brightness)

    -- Color readout
    writeAt(PX, STAT_Y + 2, string.format("Color: %d,%d,%d",
        currentRGB[1] or 0, currentRGB[2] or 0, currentRGB[3] or 0))

    -- Hue readout
    writeAt(PX, STAT_Y + 3, "Hue: " .. hue .. "deg")

    -- Color swatch: two rows of colored blocks showing the selected color
    if PW > 0 then
        local swCode = hueToBlit(hue)
        local swBg = string.rep(swCode, PW)
        local swTxt = string.rep(" ", PW)
        blitAt(PX, SWATCH_Y, swTxt, swBg, swBg)
        blitAt(PX, SWATCH_Y + 1, swTxt, swBg, swBg)
    end

    -- ON / OFF BUTTONS
    drawButton(BTN_ON_X, BTN_Y, BTN_W, "ON",  colors.green, lightOn)
    drawButton(BTN_OFF_X, BTN_Y, BTN_W, "OFF", colors.red,   not lightOn)

    resetColors()
end

----------------------------------------------------------------
--  INPUT HANDLING
----------------------------------------------------------------

--- Process a monitor touch at coordinates (x, y)
--- Updates local state, pushes to HA, and redraws the UI
local function handleTouch(x, y)

    -- Brightness slider region
    -- Clickable area: from label row to one row below the slider
    if inRect(x, y, PX, BRI_LY, PW, (BRI_SY - BRI_LY) + 2) then
        if x >= PX and x < PX + PW then
            local ratio = (x - PX) / math.max(1, PW - 1)
            brightness = math.min(255, math.max(1, math.floor(ratio * 255 + 0.5)))
            lightOn = true
            pushState()
            draw()
        end
        return
    end

    -- Color (hue) slider region
    if inRect(x, y, PX, CLR_LY, PW, (CLR_SY - CLR_LY) + 2) then
        if x >= PX and x < PX + PW then
            local ratio = (x - PX) / math.max(1, PW - 1)
            hue = math.floor(ratio * 360 + 0.5) % 360
            lightOn = true
            pushState()
            draw()
        end
        return
    end

    -- ON button
    if inRect(x, y, BTN_ON_X, BTN_Y, BTN_W, 1) then
        lightOn = true
        pushState()
        draw()
        return
    end

    -- OFF button
    if inRect(x, y, BTN_OFF_X, BTN_Y, BTN_W, 1) then
        lightOn = false
        pushState()
        draw()
        return
    end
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
        -- ev: "monitor_touch", side, x, y
        local _, side, x, y = ev[1], ev[2], ev[3], ev[4]
        handleTouch(x, y)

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
        mon.write("HA Light Controller stopped.")
        return

    elseif ev[1] == "char" and ev[2] == "q" then
        -- Optional: press 'q' on the computer keyboard to quit
        mon.setBackgroundColor(colors.black)
        mon.setTextColor(colors.white)
        mon.clear()
        mon.setCursorPos(1, 1)
        mon.write("HA Light Controller stopped.")
        return
    end
end
