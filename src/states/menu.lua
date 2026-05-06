local Font   = require("src.font")
local Screen = require("src.screen")
local Sfx    = require("src.sfx")
local Menu = {}

local BTN_W, BTN_H, BTN_GAP = 280, 56, 18

local items = {
    {label = "게임시작", action = function() Sfx.play("portal", {volume=0.7}); Menu.goto("game")    end},
    {label = "옵션",    action = function() Sfx.play("ui");    Menu.goto("options") end},
    {label = "나가기",  action = function() Sfx.play("ui");    love.event.quit()    end},
}
local selected = 1
local _t = 0
local _embers = {}
local _runes  = {}
local _initialized = false
local _lastSelected = 1

local function initParticles()
    -- Drifting embers — pre-seeded so the screen looks lived-in on first paint.
    local W, H = Screen.W, Screen.H
    for i = 1, 60 do
        _embers[i] = {
            x = math.random() * W,
            y = math.random() * H,
            vy = -10 - math.random()*40,
            vx = (math.random()-0.5)*30,
            life = 1.5 + math.random()*4,
            size = 1 + math.random()*1.6,
            r = 1.0,
            g = 0.45 + math.random()*0.30,
            b = 0.20,
            a = 0.5 + math.random()*0.5,
        }
    end
    -- Floating arcane runes — three rotating glyphs around the title.
    for i = 1, 3 do
        _runes[i] = {
            ang = i * (math.pi*2/3),
            speed = 0.3 + math.random()*0.2,
            radius = 200 + i*40,
            size = 26 + i*4,
            glyph = ({"✦","✧","◈"})[i],
        }
    end
    _initialized = true
end

local function buildButtons()
    local W, H = Screen.W, Screen.H
    local totalH = #items * BTN_H + (#items - 1) * BTN_GAP
    local startY = H / 2 - totalH / 2 + H * 0.10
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
    _t = 0
    _lastSelected = 1
    if not _initialized then initParticles() end
end

function Menu.update(dt)
    _t = _t + dt
    local W, H = Screen.W, Screen.H
    -- ember update
    for i, e in ipairs(_embers) do
        e.x = e.x + e.vx * dt
        e.y = e.y + e.vy * dt
        e.life = e.life - dt
        if e.life <= 0 or e.y < -10 then
            e.x = math.random() * W
            e.y = H + 10
            e.vy = -15 - math.random()*40
            e.vx = (math.random()-0.5)*30
            e.life = 1.5 + math.random()*4
            e.a = 0.5 + math.random()*0.5
        end
    end
    -- rune rotation
    for _, r in ipairs(_runes) do
        r.ang = r.ang + r.speed * dt
    end

    local mx, my = Screen.mouse()
    local btns = buildButtons()
    for i, btn in ipairs(btns) do
        if inBtn(btn, mx, my) then
            if selected ~= i then
                Sfx.play("ui", {volume = 0.4, pitch = 1.05})
            end
            selected = i
            return
        end
    end
end

function Menu.draw()
    local W, H = Screen.W, Screen.H

    -- Atmospheric backdrop — vertical gradient, dark indigo to deep purple.
    for y = 0, H, 4 do
        local t = y / H
        local r = 0.04 + t*0.05
        local g = 0.03 + t*0.03
        local b = 0.07 + t*0.10
        love.graphics.setColor(r, g, b, 1)
        love.graphics.rectangle("fill", 0, y, W, 4)
    end

    -- Embers (drift up)
    for _, e in ipairs(_embers) do
        love.graphics.setColor(e.r, e.g, e.b, e.a * math.min(1, e.life))
        love.graphics.circle("fill", e.x, e.y, e.size)
    end

    -- Distant arch / window silhouette behind the title
    local cx, cy = W/2, H * 0.30
    love.graphics.setColor(0.04, 0.02, 0.06, 0.85)
    love.graphics.ellipse("fill", cx, cy + 80, 380, 240)

    -- Sword silhouette behind the title, pulsing
    local pulse = 0.55 + 0.45 * math.sin(_t * 1.4)
    do
        local sx, sy = cx, cy + 30
        love.graphics.setColor(0.55, 0.20, 0.55, 0.20 + 0.15*pulse)
        love.graphics.polygon("fill",
            sx-3, sy - 130, sx+3, sy - 130,
            sx+5, sy + 60,  sx-5, sy + 60)
        love.graphics.setColor(0.85, 0.55, 1.00, 0.30 + 0.20*pulse)
        love.graphics.polygon("fill",
            sx-2, sy - 130, sx+2, sy - 130,
            sx+3, sy + 50,  sx-3, sy + 50)
        -- crossguard
        love.graphics.setColor(0.65, 0.30, 0.95, 0.40 + 0.20*pulse)
        love.graphics.rectangle("fill", sx-30, sy + 60, 60, 6)
        -- pommel
        love.graphics.setColor(0.85, 0.55, 1.00, 0.45 + 0.20*pulse)
        love.graphics.circle("fill", sx, sy + 80, 6)
    end

    -- Orbiting runes
    love.graphics.setFont(Font.new(28))
    for _, r in ipairs(_runes) do
        local rx = cx + math.cos(r.ang) * r.radius
        local ry = cy + 40 + math.sin(r.ang) * (r.radius * 0.5)
        love.graphics.setColor(0.85, 0.55, 1.00, 0.30)
        love.graphics.print(r.glyph, rx - 14, ry - 14)
    end

    -- Title — large, with shadow + glow halo
    love.graphics.setFont(Font.new(64))
    local titleAlpha = math.min(1, _t * 0.6)
    -- glow halo
    for k = 1, 4 do
        love.graphics.setColor(0.85, 0.55, 1.00, 0.10 * titleAlpha * pulse)
        love.graphics.printf("Chain of Proof", -k, H * 0.18, W, "center")
        love.graphics.printf("Chain of Proof",  k, H * 0.18, W, "center")
        love.graphics.printf("Chain of Proof",  0, H * 0.18 - k, W, "center")
        love.graphics.printf("Chain of Proof",  0, H * 0.18 + k, W, "center")
    end
    -- shadow
    love.graphics.setColor(0, 0, 0, 0.65 * titleAlpha)
    love.graphics.printf("Chain of Proof", 4, H * 0.18 + 4, W, "center")
    -- main title
    love.graphics.setColor(0.95, 0.88, 1.00, titleAlpha)
    love.graphics.printf("Chain of Proof", 0, H * 0.18, W, "center")

    -- Subtitle reveal — fades in 0.3s after the title
    local subAlpha = math.max(0, math.min(1, (_t - 0.5) * 1.2))
    love.graphics.setFont(Font.new(20))
    love.graphics.setColor(0.65, 0.55, 0.85, subAlpha)
    love.graphics.printf("논증의 사슬", 0, H * 0.18 + 76, W, "center")

    -- Decorative line
    love.graphics.setColor(0.65, 0.45, 0.95, 0.55 * subAlpha)
    love.graphics.setLineWidth(1)
    love.graphics.line(W/2 - 110, H * 0.18 + 110, W/2 + 110, H * 0.18 + 110)

    -- Buttons (slide in from right)
    local btns = buildButtons()
    local btnReveal = math.max(0, math.min(1, (_t - 0.7) * 1.5))
    for i, btn in ipairs(btns) do
        local hot = (i == selected)
        -- per-button stagger: each enters slightly later
        local localK = math.max(0, math.min(1, btnReveal - (i-1)*0.10))
        if localK <= 0 then goto continue end
        local slide = (1 - localK) * 80
        local bx = btn.x + slide
        local by = btn.y
        -- shadow
        love.graphics.setColor(0, 0, 0, 0.45 * localK)
        love.graphics.rectangle("fill", bx + 3, by + 4, btn.w, btn.h, 8, 8)
        -- fill
        if hot then
            local hp = 0.55 + 0.45 * math.sin(_t * 5)
            love.graphics.setColor(0.30 + 0.10*hp, 0.18, 0.65, 0.95 * localK)
        else
            love.graphics.setColor(0.10, 0.09, 0.20, 0.85 * localK)
        end
        love.graphics.rectangle("fill", bx, by, btn.w, btn.h, 8, 8)
        -- subtle inner gradient (top sheen)
        love.graphics.setColor(1, 1, 1, 0.05 * localK)
        love.graphics.rectangle("fill", bx, by, btn.w, btn.h*0.4, 8, 8)
        -- border
        if hot then
            love.graphics.setColor(0.85, 0.55, 1.00, localK)
            love.graphics.setLineWidth(2)
        else
            love.graphics.setColor(0.32, 0.26, 0.45, localK)
            love.graphics.setLineWidth(1)
        end
        love.graphics.rectangle("line", bx, by, btn.w, btn.h, 8, 8)
        love.graphics.setLineWidth(1)
        -- side bracket on hot
        if hot then
            love.graphics.setColor(1.00, 0.85, 0.30, localK)
            love.graphics.polygon("fill",
                bx - 14, by + btn.h*0.5,
                bx - 4,  by + btn.h*0.5 - 8,
                bx - 4,  by + btn.h*0.5 + 8)
        end
        -- label
        love.graphics.setFont(Font.new(24))
        if hot then
            love.graphics.setColor(1.00, 0.92, 0.45, localK)
        else
            love.graphics.setColor(0.78, 0.78, 0.90, localK)
        end
        love.graphics.printf(btn.label, bx, by + BTN_H/2 - 13, btn.w, "center")
        ::continue::
    end

    -- Footer hint
    love.graphics.setFont(Font.new(11))
    love.graphics.setColor(0.55, 0.55, 0.75, 0.60)
    love.graphics.printf("↑↓ 선택   Enter 결정   ESC 종료 (메뉴에서는 작동하지 않음)",
        0, H - 28, W, "center")
    love.graphics.setColor(0.45, 0.40, 0.55, 0.45)
    love.graphics.printf("v0.2  ·  Eternaria",
        0, H - 14, W, "center")

    -- Vignette
    local edge = 90
    for i = 0, edge do
        local t = i / edge
        local a = 0.30 * (1 - t) * (1 - t)
        love.graphics.setColor(0.05, 0.02, 0.08, a)
        love.graphics.rectangle("fill", 0, i, W, 1)
        love.graphics.rectangle("fill", 0, H-1-i, W, 1)
        love.graphics.rectangle("fill", i, 0, 1, H)
        love.graphics.rectangle("fill", W-1-i, 0, 1, H)
    end

    love.graphics.setColor(1, 1, 1)
end

function Menu.keypressed(key)
    if key == "up" then
        selected = ((selected - 2) % #items) + 1
        Sfx.play("ui", {volume = 0.4, pitch = 1.05})
    elseif key == "down" then
        selected = (selected % #items) + 1
        Sfx.play("ui", {volume = 0.4, pitch = 1.05})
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
