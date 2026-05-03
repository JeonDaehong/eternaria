local Input = {}

local held    = {}
local pressed = {}
local released = {}

function Input.load()
end

function Input.update()
    pressed  = {}
    released = {}
end

function Input.keypressed(key, scancode, isrepeat)
    if not isrepeat then
        held[key]    = true
        pressed[key] = true
    end
end

function Input.keyreleased(key)
    held[key]     = false
    released[key] = true
end

function Input.isDown(key)    return held[key]     == true end
function Input.isPressed(key) return pressed[key]  == true end
function Input.isReleased(key) return released[key] == true end

return Input
