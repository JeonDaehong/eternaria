local Font   = require("src.font")
local Screen = require("src.screen")
local Menu = {}

local BTN_W, BTN_H, BTN_GAP = 280, 56, 18

local items = {
    {label = "게임시작", action = function() Menu.goto("game")    end},
    {label = "옵션",    action = function() Menu.goto("options") end},
    {label = "나가기",  action = function() love.event.quit()    end},
}
local selected = 1

local function buildButtons()
    local W, H = Screen.W, Screen.H
    local totalH = #items * BTN_H + (#items - 1) * BTN_GAP
    local startY = H / 2 - totalH / 2 + H * 0.06
    local btns = {}
    for i, item in ipairs(items) do
        btns[i] = {
            x = W / 2 - BTN_W / 2,
            y = startY + (i - 1) * (BTN_H + BTN_GAP),
            w = BTN_W,
            h = BTN_H,
            label = item.label,
        }
    end
    return btns
end

local function inBtn(btn, mx, my)
    return mx >= btn.x and mx <= btn.x + btn.w
       and my >= btn.y and my <= btn.y + btn.h
end

function Menu.enter()
    selected = 1
end

function Menu.update(dt)
    local mx, my = Screen.mouse()
    local btns = buildButtons()
    for i, btn in ipairs(btns) do
        if inBtn(btn, mx, my) then
            selected = i
            return
        end
    end
end

function Menu.draw()
    local W, H = Screen.W, Screen.H

    love.graphics.setBackgroundColor(0.05, 0.05, 0.10)

    -- Title
    love.graphics.setFont(Font.new(52))
    love.graphics.setColor(0.88, 0.82, 1.00)
    love.graphics.printf("Chain of Proof", 0, H * 0.20, W, "center")

    -- Subtitle
    love.graphics.setFont(Font.new(18))
    love.graphics.setColor(0.5, 0.48, 0.65)
    love.graphics.printf("논증의 사슬", 0, H * 0.20 + 62, W, "center")

    -- Buttons
    local btns = buildButtons()
    for i, btn in ipairs(btns) do
        local hot = (i == selected)

        -- shadow
        love.graphics.setColor(0, 0, 0, 0.35)
        love.graphics.rectangle("fill", btn.x + 3, btn.y + 4, btn.w, btn.h, 8, 8)

        -- fill
        if hot then
            love.graphics.setColor(0.28, 0.16, 0.55, 0.95)
        else
            love.graphics.setColor(0.10, 0.09, 0.20, 0.85)
        end
        love.graphics.rectangle("fill", btn.x, btn.y, btn.w, btn.h, 8, 8)

        -- border
        if hot then
            love.graphics.setColor(0.70, 0.48, 1.00)
            love.graphics.setLineWidth(2)
        else
            love.graphics.setColor(0.28, 0.28, 0.45)
            love.graphics.setLineWidth(1)
        end
        love.graphics.rectangle("line", btn.x, btn.y, btn.w, btn.h, 8, 8)
        love.graphics.setLineWidth(1)

        -- label
        love.graphics.setFont(Font.new(24))
        if hot then
            love.graphics.setColor(1.00, 0.90, 0.30)
        else
            love.graphics.setColor(0.72, 0.72, 0.84)
        end
        love.graphics.printf(btn.label, btn.x, btn.y + BTN_H / 2 - 13, btn.w, "center")
    end

    love.graphics.setColor(1, 1, 1)
end

function Menu.keypressed(key)
    if key == "up" then
        selected = ((selected - 2) % #items) + 1
    elseif key == "down" then
        selected = (selected % #items) + 1
    elseif key == "return" or key == "space" then
        items[selected].action()
    end
    -- ESC intentionally does nothing here — quitting only happens via the
    -- "나가기" menu item so an accidental ESC in the main menu can't kill the game.
end

function Menu.mousepressed(x, y, button)
    if button ~= 1 then return end
    local btns = buildButtons()
    for i, btn in ipairs(btns) do
        if inBtn(btn, x, y) then
            items[i].action()
            return
        end
    end
end

function Menu.leave() end

return Menu
