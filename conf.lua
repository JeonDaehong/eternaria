function love.conf(t)
    t.title          = "Chain of Proof"
    t.version        = "11.5"
    t.window.width   = 1280
    t.window.height  = 720
    t.window.vsync   = 1
    t.window.resizable = false

    -- disable unused modules to reduce startup time
    t.modules.joystick = false
    t.modules.physics  = false
    t.modules.video    = false
end
