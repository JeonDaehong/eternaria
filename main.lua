local GameState = require("src.gamestate")
local Input = require("src.input")
local Screen = require("src.screen")
local Sfx = require("src.sfx")

function love.load()
    love.window.setTitle("Chain of Proof")
    love.window.setMode(1280, 720, {
        resizable = false,
        vsync = true,
    })
    love.graphics.setDefaultFilter("nearest", "nearest")
    love.graphics.setLineStyle("rough")

    Sfx.load()
    Input.load()
    GameState.load()
end

function love.update(dt)
    Input.update()
    GameState.update(dt)
end

function love.draw()
    -- Letterbox: scale the 1280×720 virtual canvas to fit the actual window
    love.graphics.clear(0, 0, 0, 1)
    local s, ox, oy = Screen.viewport()
    love.graphics.push()
    love.graphics.translate(ox, oy)
    love.graphics.scale(s, s)
    GameState.draw()
    love.graphics.pop()
end

function love.keypressed(key, scancode, isrepeat)
    Input.keypressed(key, scancode, isrepeat)
    GameState.keypressed(key)
end

function love.keyreleased(key)
    Input.keyreleased(key)
end

function love.mousepressed(x, y, button)
    local mx, my = Screen.toVirtual(x, y)
    GameState.mousepressed(mx, my, button)
end

function love.mousereleased(x, y, button)
    local mx, my = Screen.toVirtual(x, y)
    GameState.mousereleased(mx, my, button)
end

function love.resize(w, h)
    GameState.resize(w, h)
end
