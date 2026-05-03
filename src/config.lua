local Config = {}

Config.resolutions = {
    {w = 800,  h = 600,  label = "800 x 600"},
    {w = 1280, h = 720,  label = "1280 x 720"},
    {w = 1920, h = 1080, label = "1920 x 1080"},
}
Config.resolutionIndex = 2
Config.fullscreen = false

function Config.apply()
    if Config.fullscreen then
        love.window.setMode(0, 0, {
            fullscreen     = true,
            fullscreentype = "desktop",
            vsync          = true,
        })
    else
        local r = Config.resolutions[Config.resolutionIndex]
        love.window.setMode(r.w, r.h, {
            fullscreen = false,
            vsync      = true,
            resizable  = false,
        })
    end
end

return Config
