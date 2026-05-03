local Font = {}
local _cache = {}
local _fontData = nil

local function loadFontData()
    if _fontData ~= nil then return _fontData end
    local paths = {
        "C:/Windows/Fonts/malgunbd.ttf",
        "C:/Windows/Fonts/malgun.ttf",
    }
    for _, path in ipairs(paths) do
        local f = io.open(path, "rb")
        if f then
            local data = f:read("*all")
            f:close()
            if data and #data > 0 then
                _fontData = data
                return _fontData
            end
        end
    end
    _fontData = false
    return nil
end

function Font.new(size)
    if _cache[size] then return _cache[size] end
    local data = loadFontData()
    local font
    if data then
        local ok, result = pcall(function()
            local fd = love.filesystem.newFileData(data, "font.ttf")
            return love.graphics.newFont(fd, size)
        end)
        if ok and result then font = result end
    end
    if not font then
        font = love.graphics.newFont(size)
    end
    _cache[size] = font
    return font
end

return Font
