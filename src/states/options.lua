local Font   = require("src.font")
local Config = require("src.config")
local Screen = require("src.screen")

local Options = {}

local ROW_RESOLUTION  = 1
local ROW_FULLSCREEN  = 2
local ROW_BACK        = 3
local NUM_ROWS        = 3

local selected = 1

-- layout constants
local LABEL_W   = 200
local PANEL_W   = 560
local ROW_H     = 72
local ARROW_SZ  = 38
local CB_SZ     = 28
local BTN_W     = 220
local BTN_H     = 50

local function panelRect()
    local W, H = Screen.W, Screen.H
    local ph = NUM_ROWS * ROW_H + 80
    return W / 2 - PANEL_W / 2, H * 0.30, PANEL_W, ph
end

local function rowY(index)
    local _, py = panelRect()
    return py + 40 + (index - 1) * ROW_H
end

local function inRect(x, y, rx, ry, rw, rh)
    return x >= rx and x <= rx + rw and y >= ry and y <= ry + rh
end

local function drawCheckbox(x, y, size, checked)
    love.graphics.rectangle("line", x, y, size, size, 3, 3)
    if checked then
        local p = 5
        love.graphics.rectangle("fill", x + p, y + p, size - p * 2, size - p * 2, 2, 2)
    end
end

function Options.enter()
    selected = 1
end

function Options.update(dt) end

function Options.draw()
    local W, H = Screen.W, Screen.H

    love.graphics.setBackgroundColor(0.05, 0.05, 0.10)

    -- Title
    love.graphics.setFont(Font.new(42))
    love.graphics.setColor(0.88, 0.82, 1.00)
    love.graphics.printf("옵션", 0, H * 0.12, W, "center")

    -- Panel background
    local px, py, pw, ph = panelRect()
    love.graphics.setColor(0.09, 0.08, 0.18, 0.90)
    love.graphics.rectangle("fill", px, py, pw, ph, 12, 12)
    love.graphics.setColor(0.25, 0.20, 0.45)
    love.graphics.rectangle("line", px, py, pw, ph, 12, 12)

    local midX = px + pw / 2

    -- ── Row 1: 해상도 ───────────────────────────────────────────
    do
        local ry = rowY(ROW_RESOLUTION)
        local hot = (selected == ROW_RESOLUTION)

        -- label
        love.graphics.setFont(Font.new(22))
        love.graphics.setColor(0.68, 0.68, 0.88)
        love.graphics.printf("해상도", px, ry + 10, LABEL_W, "right")

        local valueX = px + LABEL_W + 14
        local leftX  = valueX
        local valW   = pw - LABEL_W - 14 - ARROW_SZ - 20
        local rightX = valueX + ARROW_SZ + valW

        -- left arrow
        if hot then love.graphics.setColor(0.80, 0.55, 1.00)
        else         love.graphics.setColor(0.40, 0.38, 0.60) end
        love.graphics.rectangle("fill", leftX, ry + 8, ARROW_SZ, ARROW_SZ, 5, 5)
        love.graphics.setColor(0.05, 0.05, 0.10)
        love.graphics.setFont(Font.new(20))
        love.graphics.printf("<", leftX, ry + 18, ARROW_SZ, "center")

        -- resolution label
        love.graphics.setFont(Font.new(22))
        if hot then love.graphics.setColor(1.00, 0.90, 0.30)
        else         love.graphics.setColor(0.90, 0.90, 0.95) end
        if not Config.fullscreen then
            love.graphics.printf(
                Config.resolutions[Config.resolutionIndex].label,
                leftX + ARROW_SZ, ry + 10, valW, "center")
        else
            love.graphics.setColor(0.45, 0.45, 0.60)
            love.graphics.printf("전체화면 시 자동", leftX + ARROW_SZ, ry + 10, valW, "center")
        end

        -- right arrow
        if hot then love.graphics.setColor(0.80, 0.55, 1.00)
        else         love.graphics.setColor(0.40, 0.38, 0.60) end
        love.graphics.rectangle("fill", rightX, ry + 8, ARROW_SZ, ARROW_SZ, 5, 5)
        love.graphics.setColor(0.05, 0.05, 0.10)
        love.graphics.setFont(Font.new(20))
        love.graphics.printf(">", rightX, ry + 18, ARROW_SZ, "center")

        -- row highlight
        if hot then
            love.graphics.setColor(1, 0.85, 0.30, 0.12)
            love.graphics.rectangle("fill", px + 6, ry - 4, pw - 12, ROW_H - 10, 6, 6)
        end
    end

    -- ── Row 2: 전체화면 ──────────────────────────────────────────
    do
        local ry = rowY(ROW_FULLSCREEN)
        local hot = (selected == ROW_FULLSCREEN)

        love.graphics.setFont(Font.new(22))
        love.graphics.setColor(0.68, 0.68, 0.88)
        love.graphics.printf("전체화면", px, ry + 10, LABEL_W, "right")

        local cbX = px + LABEL_W + 14
        local cbY = ry + 8

        if hot then love.graphics.setColor(0.80, 0.55, 1.00)
        else         love.graphics.setColor(0.40, 0.38, 0.60) end
        love.graphics.setLineWidth(2)
        drawCheckbox(cbX, cbY, CB_SZ, Config.fullscreen)
        love.graphics.setLineWidth(1)

        love.graphics.setFont(Font.new(20))
        if Config.fullscreen then
            love.graphics.setColor(1.00, 0.90, 0.30)
            love.graphics.print("켜짐", cbX + CB_SZ + 10, ry + 12)
        else
            love.graphics.setColor(0.45, 0.45, 0.60)
            love.graphics.print("꺼짐", cbX + CB_SZ + 10, ry + 12)
        end

        if hot then
            love.graphics.setColor(1, 0.85, 0.30, 0.12)
            love.graphics.rectangle("fill", px + 6, ry - 4, pw - 12, ROW_H - 10, 6, 6)
        end
    end

    -- ── Row 3: 뒤로가기 button ───────────────────────────────────
    do
        local ry = rowY(ROW_BACK)
        local hot = (selected == ROW_BACK)
        local bx = midX - BTN_W / 2
        local by = ry

        -- shadow
        love.graphics.setColor(0, 0, 0, 0.30)
        love.graphics.rectangle("fill", bx + 3, by + 4, BTN_W, BTN_H, 8, 8)

        if hot then love.graphics.setColor(0.28, 0.16, 0.55, 0.95)
        else         love.graphics.setColor(0.10, 0.09, 0.20, 0.85) end
        love.graphics.rectangle("fill", bx, by, BTN_W, BTN_H, 8, 8)

        if hot then
            love.graphics.setColor(0.70, 0.48, 1.00)
            love.graphics.setLineWidth(2)
        else
            love.graphics.setColor(0.28, 0.28, 0.45)
            love.graphics.setLineWidth(1)
        end
        love.graphics.rectangle("line", bx, by, BTN_W, BTN_H, 8, 8)
        love.graphics.setLineWidth(1)

        love.graphics.setFont(Font.new(22))
        if hot then love.graphics.setColor(1.00, 0.90, 0.30)
        else         love.graphics.setColor(0.72, 0.72, 0.84) end
        love.graphics.printf("뒤로가기", bx, by + BTN_H / 2 - 12, BTN_W, "center")
    end

    -- Hint
    love.graphics.setFont(Font.new(14))
    love.graphics.setColor(0.40, 0.40, 0.55)
    love.graphics.printf("↑↓ 이동   ←→ 해상도 변경   Enter / Space 선택   ESC 뒤로", 0, H - 36, W, "center")

    love.graphics.setColor(1, 1, 1)
end

-- ── Input ────────────────────────────────────────────────────────

local function changeResolution(dir)
    if Config.fullscreen then return end
    local n = #Config.resolutions
    Config.resolutionIndex = ((Config.resolutionIndex - 1 + dir) % n) + 1
    Config.apply()
end

local function toggleFullscreen()
    Config.fullscreen = not Config.fullscreen
    Config.apply()
end

function Options.keypressed(key)
    if key == "up" then
        selected = ((selected - 2) % NUM_ROWS) + 1
    elseif key == "down" then
        selected = (selected % NUM_ROWS) + 1
    elseif key == "escape" then
        Options.goto("menu")
    elseif key == "left" and selected == ROW_RESOLUTION then
        changeResolution(-1)
    elseif key == "right" and selected == ROW_RESOLUTION then
        changeResolution(1)
    elseif key == "return" or key == "space" then
        if selected == ROW_FULLSCREEN then
            toggleFullscreen()
        elseif selected == ROW_BACK then
            Options.goto("menu")
        end
    end
end

function Options.mousepressed(x, y, button)
    if button ~= 1 then return end

    local px, _, pw, _ = panelRect()
    local midX = px + pw / 2

    -- Row 1: resolution arrows
    do
        local ry = rowY(ROW_RESOLUTION)
        local valueX = px + LABEL_W + 14
        local valW   = pw - LABEL_W - 14 - ARROW_SZ - 20
        local rightX = valueX + ARROW_SZ + valW
        if inRect(x, y, valueX, ry + 8, ARROW_SZ, ARROW_SZ) then
            selected = ROW_RESOLUTION
            changeResolution(-1)
            return
        end
        if inRect(x, y, rightX, ry + 8, ARROW_SZ, ARROW_SZ) then
            selected = ROW_RESOLUTION
            changeResolution(1)
            return
        end
    end

    -- Row 2: fullscreen checkbox area
    do
        local ry = rowY(ROW_FULLSCREEN)
        local cbX = px + LABEL_W + 14
        if inRect(x, y, cbX, ry + 8, CB_SZ + 60, CB_SZ) then
            selected = ROW_FULLSCREEN
            toggleFullscreen()
            return
        end
    end

    -- Row 3: back button
    do
        local ry = rowY(ROW_BACK)
        local bx = midX - BTN_W / 2
        if inRect(x, y, bx, ry, BTN_W, BTN_H) then
            Options.goto("menu")
            return
        end
    end
end

function Options.leave() end

return Options
