-- Virtual screen + letterbox scaling. The whole game is laid out for a
-- 1280×720 logical resolution; this module maps that virtual canvas to
-- whatever window size the user picks, preserving aspect with bars.

local Screen = {W = 1280, H = 720}

function Screen.viewport()
    local W, H = love.graphics.getDimensions()
    if W <= 0 or H <= 0 then return 1, 0, 0 end
    local s  = math.min(W / Screen.W, H / Screen.H)
    local ox = math.floor((W - Screen.W * s) * 0.5)
    local oy = math.floor((H - Screen.H * s) * 0.5)
    return s, ox, oy
end

function Screen.toVirtual(mx, my)
    local s, ox, oy = Screen.viewport()
    if s <= 0 then return mx, my end
    return (mx - ox) / s, (my - oy) / s
end

function Screen.mouse()
    return Screen.toVirtual(love.mouse.getPosition())
end

return Screen
