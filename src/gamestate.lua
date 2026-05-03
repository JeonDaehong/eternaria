local GameState = {}

local states = {
    menu    = require("src.states.menu"),
    game    = require("src.states.game"),
    options = require("src.states.options"),
}

local current = nil

local function setState(name)
    if current and current.leave then
        current.leave()
    end
    current = states[name]
    if current and current.enter then
        current.enter()
    end
end

function GameState.load()
    -- expose setState so states can trigger transitions
    for _, state in pairs(states) do
        state.goto = setState
    end
    setState("menu")
end

function GameState.update(dt)
    if current and current.update then current.update(dt) end
end

function GameState.draw()
    if current and current.draw then current.draw() end
end

function GameState.keypressed(key)
    if current and current.keypressed then current.keypressed(key) end
end

function GameState.mousepressed(x, y, button)
    if current and current.mousepressed then current.mousepressed(x, y, button) end
end

function GameState.mousereleased(x, y, button)
    if current and current.mousereleased then current.mousereleased(x, y, button) end
end

function GameState.resize(w, h)
    if current and current.resize then current.resize(w, h) end
end

return GameState
