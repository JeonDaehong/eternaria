local Input  = require("src.input")
local Font   = require("src.font")
local Fx     = require("src.fx")
local Sfx    = require("src.sfx")
local Screen = require("src.screen")

local Game = {}

local W, H    = 1280, 720
local WORLD_W = 3840
local WORLD_H = 720

-- ── Side-scroll physics ──────────────────────────────────────────
-- Bundled into a single local so Game.update only captures one upvalue
-- for all of them (Lua caps upvalues per function at 60).
local SS = {
    GROUND_Y   = 720 - 80,  -- feet y when on ground (WORLD_H is 720)
    GRAVITY    = 2400,       -- px/s²
    JUMP_SPEED = 880,        -- initial upward speed on jump
    MAX_JUMPS  = 2,          -- 2x jump
    FALL_CAP   = 1800,       -- terminal velocity
}
-- legacy aliases used by file-scope code that doesn't need upvalues
local GROUND_Y = SS.GROUND_Y

-- ── Camera ───────────────────────────────────────────────────────
local cam = {x=0, y=0}

-- ── Terrain (side-scroll) ────────────────────────────────────────
-- terrain.hills are far-background silhouettes drawn behind the action.
-- terrain.tufts decorate the ground line in town. terrain.cobble +
-- terrain.dark fill the dungeon floor / cave walls.
-- terrain.props is town-only decorative dressing — lantern posts, a well,
-- and stacked crates. Stored on terrain (already an upvalue) so Game.draw
-- doesn't need an extra upvalue.
-- terrain.platforms are MapleStory-style jump-through floating slabs (boss room).
-- Each entry: {x, y, w, broken=false, brokenT=0, warnT=0, regenT=0}.
-- Player drops through gravity normally, but lands on top when feet were
-- above the slab last frame. They also block falling meteors / overhead
-- danger zones, giving the player movement options the flat floor lacked.
local terrain = {kind="town", hills={}, path={}, tufts={}, dark={}, cobble={}, props={}, platforms={}}

local function genTownTerrain()
    terrain.kind="town"
    terrain.hills={}; terrain.path={}; terrain.tufts={}; terrain.dark={}; terrain.cobble={}
    terrain.props={}
    terrain.platforms = {}
    local nHills = math.max(4, math.floor(WORLD_W/280))
    local nTufts = math.max(40, math.floor(WORLD_W/14))
    for _ = 1, nHills do
        terrain.hills[#terrain.hills+1] = {
            x  = math.random()*WORLD_W,
            y  = GROUND_Y - 50 - math.random()*120,
            rx = 130 + math.random()*200,
            ry = 50  + math.random()*70,
            t  = math.random(),
        }
    end
    for _ = 1, nTufts do
        terrain.tufts[#terrain.tufts+1] = {
            x = math.random()*WORLD_W,
            y = GROUND_Y - 2 + math.random()*8,
            s = 4 + math.random()*8,
            a = 0.32 + math.random()*0.50,
        }
    end
    -- Hand-placed props give the town a recognizable layout. Positions
    -- match WORLD_W ratios so they hold up regardless of room length.
    -- kind: "lantern" / "well" / "crates" / "barrel" / "tree" / "house" /
    --       "flowers" / "stall" / "campfire"
    terrain.props[#terrain.props+1] = {kind="house",   x = WORLD_W*0.08, color={0.62,0.32,0.20}}
    terrain.props[#terrain.props+1] = {kind="tree",    x = WORLD_W*0.12, h = 80}
    terrain.props[#terrain.props+1] = {kind="lantern", x = WORLD_W*0.18}
    terrain.props[#terrain.props+1] = {kind="flowers", x = WORLD_W*0.22}
    terrain.props[#terrain.props+1] = {kind="house",   x = WORLD_W*0.26, color={0.55,0.40,0.24}}
    terrain.props[#terrain.props+1] = {kind="crates",  x = WORLD_W*0.30}
    terrain.props[#terrain.props+1] = {kind="campfire",x = WORLD_W*0.36}
    terrain.props[#terrain.props+1] = {kind="stall",   x = WORLD_W*0.45}
    terrain.props[#terrain.props+1] = {kind="well",    x = WORLD_W*0.50}
    terrain.props[#terrain.props+1] = {kind="flowers", x = WORLD_W*0.55}
    terrain.props[#terrain.props+1] = {kind="tree",    x = WORLD_W*0.62, h = 90}
    terrain.props[#terrain.props+1] = {kind="house",   x = WORLD_W*0.66, color={0.50,0.30,0.18}}
    terrain.props[#terrain.props+1] = {kind="lantern", x = WORLD_W*0.70}
    terrain.props[#terrain.props+1] = {kind="barrel",  x = WORLD_W*0.78}
    terrain.props[#terrain.props+1] = {kind="flowers", x = WORLD_W*0.82}
    terrain.props[#terrain.props+1] = {kind="tree",    x = WORLD_W*0.92, h = 70}
    -- Tutorial sign just before the dungeon portal at WORLD_W*0.85.
    terrain.props[#terrain.props+1] = {
        kind="sign",
        x = WORLD_W*0.80,
        lines = {
            "≪조작법≫",
            "← →  이동   Space  점프(2단)",
            "Ctrl  공격(3연타)   Shift  패링",
            "Q W E R  스킬   I/K/O  메뉴",
        },
    }
end

local function genDungeonTerrain()
    terrain.kind="dungeon"
    terrain.hills={}; terrain.path={}; terrain.tufts={}; terrain.dark={}; terrain.cobble={}
    terrain.platforms = {}
    -- distant cave walls (dark silhouettes behind the gameplay plane)
    local nDark = math.max(4, math.floor(WORLD_W/300))
    for _ = 1, nDark do
        terrain.dark[#terrain.dark+1] = {
            x  = math.random()*WORLD_W,
            y  = GROUND_Y - 120 - math.random()*150,
            rx = 110 + math.random()*180,
            ry = 70  + math.random()*70,
        }
    end
    -- scattered cobble pebbles on the floor
    local nCobble = math.max(60, math.floor(WORLD_W/8))
    for _ = 1, nCobble do
        terrain.cobble[#terrain.cobble+1] = {
            x = math.random()*WORLD_W,
            y = GROUND_Y + 4 + math.random()*(WORLD_H-GROUND_Y-8),
            s = 4 + math.floor(math.random()*4)*2,
            a = 0.20 + math.random()*0.40,
        }
    end
end

-- compatibility shim for old call-sites
local function genTerrain() genTownTerrain() end

-- ── Pixel sprites ────────────────────────────────────────────────
-- Sprites are arrays of equal-length strings. Each char maps to a palette
-- color (or " "/"." = transparent). drawPx draws the sprite centered at
-- (cx,cy) with each cell rendered as a `scale`-pixel square at integer
-- coordinates (so it stays crisp under the camera transform).
-- Sprite compile cache. Each sprite (a list of pattern strings) is compiled
-- once into per-color flat coordinate arrays so per-frame draws don't churn
-- string:sub() allocations and setColor is called once per palette key
-- instead of once per pixel.
local _spriteCache = {}
local function compileSprite(sprite)
    local cached = _spriteCache[sprite]
    if cached then return cached end
    local rows = #sprite
    local cols = #sprite[1]
    local byKey = {}  -- key → flat {x, y, x, y, ...}
    for ry = 1, rows do
        local row = sprite[ry]
        for ci = 1, cols do
            local k = row:sub(ci, ci)
            if k ~= "." then
                local arr = byKey[k]
                if not arr then arr = {}; byKey[k] = arr end
                arr[#arr+1] = ci - 1
                arr[#arr+1] = ry - 1
            end
        end
    end
    local out = {rows=rows, cols=cols, byKey=byKey}
    _spriteCache[sprite] = out
    return out
end

local function drawPx(cx, cy, sprite, palette, scale, tint)
    scale = scale or 4
    local cs   = compileSprite(sprite)
    local ox   = math.floor(cx - cs.cols * scale / 2)
    local oy   = math.floor(cy - cs.rows * scale / 2)
    local rect = love.graphics.rectangle
    local setC = love.graphics.setColor
    for k, arr in pairs(cs.byKey) do
        local c = palette[k]
        if c then
            if tint then
                setC(c[1]*tint[1], c[2]*tint[2], c[3]*tint[3], c[4] or 1)
            else
                setC(c[1], c[2], c[3], c[4] or 1)
            end
            for i = 1, #arr, 2 do
                rect("fill", ox + arr[i]*scale, oy + arr[i+1]*scale, scale, scale)
            end
        end
    end
end

-- Player sprite — a small armored knight (8x9 cells, scale 4 = 32x36 px)
local SPR_PLAYER = {
    "..bbbb..",
    ".bWWWWb.",
    ".bWBWBb.",
    ".bWWmWb.",
    "bWWWWWWb",
    "bbWWWWbb",
    ".bsWWsb.",
    "..s..s..",
    "..g..g..",
}
local PAL_PLAYER = {
    b = {0.10, 0.18, 0.40},   -- dark blue outline
    W = {0.45, 0.70, 1.00},   -- light blue armor
    B = {0.06, 0.06, 0.14},   -- eyes
    m = {0.90, 0.85, 0.50},   -- visor highlight
    s = {0.22, 0.30, 0.55},   -- mid blue legs
    g = {0.55, 0.40, 0.20},   -- boots
}

-- Generic enemy sprite — small red goblin (8x8, scale 4)
local SPR_ENEMY = {
    "..rrrr..",
    ".rRRRRr.",
    ".rRBBRr.",
    ".rRRRRr.",
    "rRRYYRRr",
    "rRRRRRRr",
    ".rrRRrr.",
    "..r..r..",
}
local PAL_ENEMY = {
    r = {0.35, 0.05, 0.05},   -- dark red outline
    R = {0.85, 0.12, 0.12},   -- red body
    B = {0.05, 0.04, 0.08},   -- black eyes
    Y = {1.00, 0.85, 0.20},   -- teeth
}

-- Special / elite mob — purple (used as placeholder)
local PAL_SPECIAL = {
    r = {0.20, 0.05, 0.30},
    R = {0.60, 0.18, 0.85},
    B = {0.05, 0.04, 0.08},
    Y = {1.00, 0.80, 0.30},
}

-- Per-kind enemy visuals. Bundled into a single table so Game.draw only
-- captures ONE upvalue for the whole set (Lua caps a function at 60 upvalues).
local KIND_VIS = {
    archer = {
        sprite = {
            "..gggg..",
            ".gGGGGg.",
            ".gGBBGg.",
            ".gGGyGg.",
            "ggGGGGgg",
            "Yg......",  -- bow string hint left arm
            ".gGGGGg.",
            "..g..g..",
            "..s..s..",
        },
        palette = {
            g = {0.05, 0.18, 0.08},
            G = {0.32, 0.55, 0.22},
            B = {0.02, 0.02, 0.06},
            y = {0.95, 0.78, 0.30},
            Y = {0.62, 0.42, 0.18},
            s = {0.18, 0.12, 0.06},
        },
    },
    brute = {
        sprite = {
            "..rrrrr..",
            ".rRRRRRr.",
            ".rRBBBRr.",
            ".rRRyRRr.",
            "rRRRRRRRr",
            "rRRRRRRRr",
            "rRRRRRRRr",
            ".rrRRRrr.",
            "..r...r..",
        },
        palette = {
            r = {0.20, 0.04, 0.04},
            R = {0.62, 0.10, 0.10},
            B = {0.05, 0.03, 0.05},
            y = {0.95, 0.75, 0.25},
        },
    },
    -- Bomber: spherical creature with a fuse, charges the player and
    -- explodes on contact or when its fuse runs out.
    bomber = {
        sprite = {
            "....yy....",
            "...yYYy...",
            "..oooooo..",
            ".oOOOOOOo.",
            ".oOBBOBOo.",
            ".oOOOOOOo.",
            ".oOOOOOOo.",
            "..oooooo..",
            "...oooo...",
            "....oo....",
        },
        palette = {
            o = {0.20, 0.10, 0.04},   -- dark fuse-bomb outline
            O = {0.85, 0.45, 0.15},   -- orange body
            B = {0.05, 0.03, 0.05},   -- eyes
            y = {1.00, 0.95, 0.45},   -- bright fuse
            Y = {1.00, 0.55, 0.15},
        },
    },
    -- Wraith: thin shadowy assassin, blink-teleports, shadow trail.
    wraith = {
        sprite = {
            "...kkkkk....",
            "..kKKKKKk...",
            ".kKKKpKKKk..",
            ".kKpppKKKk..",
            "..kKKKKKk...",
            "...kKKkk....",
            "....kkk.....",
            "....kk......",
            "...kk.......",
            "...k........",
        },
        palette = {
            k = {0.05, 0.02, 0.10},
            K = {0.30, 0.10, 0.45},
            p = {0.85, 0.45, 1.00},
        },
    },
}

-- Boss sprite — 14x14 dark demon
local SPR_BOSS = {
    "....KKKK......",
    "..KKDDDDKK....",
    ".KDDRRRRDDK...",
    ".KDRRRRRRDK...",
    "KDRRRRRRRRDK..",
    "KDRYYRRYYRRDK.",
    "KDRYYRRYYRRDK.",
    "KDRRRRRRRRRDK.",
    "KDRRRrrrrRRDK.",
    ".KDRRRRRRRRDK.",
    ".KDRRrrrrRRDK.",
    "..KDRRRRRRDK..",
    "...KDDDDDDK...",
    "....KKKKKK....",
}
local PAL_BOSS = {
    K = {0.05, 0.02, 0.05},
    D = {0.18, 0.04, 0.10},
    R = {0.60, 0.06, 0.18},
    r = {0.30, 0.02, 0.06},
    Y = {1.00, 0.85, 0.25},
}

-- Town NPC (merchant) sprite
local SPR_NPC = {
    "..bbbb..",
    ".bWWWWb.",
    ".bWBWBb.",
    ".bWWmWb.",
    "bgggggGb",
    "bggGGggb",
    ".gggggg.",
    "..g..g..",
}
local PAL_NPC = {
    b = {0.20, 0.12, 0.05},
    W = {0.95, 0.80, 0.65},
    B = {0.10, 0.05, 0.05},
    m = {0.55, 0.30, 0.20},
    g = {0.45, 0.30, 0.15},
    G = {0.85, 0.70, 0.20},
}

-- Portal sprite — glowing rune ring
local SPR_PORTAL = {
    "..PPPP..",
    ".PpppP..",
    "PpccccpP",
    "Pcc..ccP",
    "Pcc..ccP",
    "PpccccpP",
    ".PpppP..",
    "..PPPP..",
}
local PAL_PORTAL_BLUE = {
    P = {0.20, 0.45, 0.95},
    p = {0.55, 0.85, 1.00},
    c = {0.85, 0.95, 1.00},
}
local PAL_PORTAL_GOLD = {
    P = {0.85, 0.55, 0.10},
    p = {1.00, 0.80, 0.25},
    c = {1.00, 0.95, 0.55},
}
local PAL_PORTAL_PURPLE = {
    P = {0.40, 0.10, 0.80},
    p = {0.75, 0.40, 1.00},
    c = {0.95, 0.85, 1.00},
}

-- ── World / area / dungeon state ─────────────────────────────────
local game = {
    area     = "town",   -- "town" | "dungeon"
    floor    = 1,
    roomKey  = "town",   -- "town" | "entry" | "combat" | "trap" | "merchant" | "event" | "special" | "boss"
    cleared  = false,    -- room objective complete (e.g., enemies cleared)
    title    = "고요한 마을",
    titleT   = 2.4,      -- room-name banner timer (counts down)
    portalCD = 0.50,     -- ignore portal collisions briefly after a transition
    eventMsg = nil,      -- event room flavor text
    hitStop  = 0,        -- global brief time-freeze right after impacts
    -- Lookup tables / helpers attached early so file-scope code that runs
    -- before the rest of the game is built (e.g. ITEM_DEFS init) can populate
    -- them without a nil-index crash.
    _itemNames = {},
    pickups = {},
    toasts  = {},
    -- ── Mode + roguelike map ──
    -- mode == "play" runs the side-scroll world. mode == "map" pauses the
    -- world and renders the layer-graph map screen instead.
    mode = "play",
    -- map persists across rooms within a floor: {floor, layers={...},
    -- currentLayer, currentNode, mapTime} — see game.generateMap.
    map = nil,
    mapHover = nil,    -- node currently hovered (for highlight)
}

local function addHitStop(t)
    if t > game.hitStop then game.hitStop = t end
end

-- ── UI overlays (I = inventory, K = skills, O = stats) ──────────
-- ui.open is nil during gameplay; while open the game is paused.
local ui = {
    open      = nil,   -- nil | "inventory" | "skills" | "stats" | "scroll_skill" | "scroll_variant"
    skillSlot = nil,   -- "Q" | "W" | "E" | "R" — which slot is being edited
    -- click hit-rects rebuilt by each menu draw, keyed per overlay
    skillRects   = {slots={}, list={}},
    invRects     = {},
    scrollRects  = {},
    -- scroll usage flow: nil when not using a scroll
    -- {kind="normal"|"shining", invIdx=N, targetSkillId=string?}
    scroll       = nil,
}
ui.click = function(x, y) end  -- replaced by menu draw — no-op default

-- ── Inventory ────────────────────────────────────────────────────
-- Cached item images keyed by id; lazy-loaded on first use.
local ITEM_IMAGES = {}
local ITEM_DEFS = {
    scroll  = {name="스크롤",        img="assets/images/scroll.png",
               desc="강화 가능한 스킬 중 하나를 골라 사용하면, 다음 단계 강화 중 하나가 무작위로 적용된다."},
    scroll2 = {name="빛나는 스크롤", img="assets/images/scroll2.png",
               desc="강화 가능한 스킬 중 하나를 골라 사용하면, 다음 단계 강화를 직접 골라서 적용할 수 있다."},
}
-- Mirror of {id → display name} attached to `game` so call sites inside
-- Game.update can look up names without capturing ITEM_DEFS as an upvalue.
for _id, _def in pairs(ITEM_DEFS) do game._itemNames[_id] = _def.name end
local function itemImage(id)
    if ITEM_IMAGES[id] ~= nil then return ITEM_IMAGES[id] end
    local def = ITEM_DEFS[id]
    if def and def.img then
        local ok, im = pcall(love.graphics.newImage, def.img)
        ITEM_IMAGES[id] = ok and im or false
    else
        ITEM_IMAGES[id] = false
    end
    return ITEM_IMAGES[id]
end

-- Skill thumbnail icons (K-menu list + HUD slot). Lazy-loaded once.
local SKILL_THUMBS = {
    smash = "assets/images/bang_skill.png",
}
local _skillThumbCache = {}
local function skillThumb(id)
    if _skillThumbCache[id] ~= nil then return _skillThumbCache[id] end
    local p = SKILL_THUMBS[id]
    if not p then _skillThumbCache[id] = false; return false end
    local ok, im = pcall(love.graphics.newImage, p)
    _skillThumbCache[id] = ok and im or false
    return _skillThumbCache[id]
end

-- Player idle animation (5-frame strip in assets/sprites/c_idle.png).
-- Source frames are 480x480; we draw scaled down. Lazy-loaded once.
local PL_IDLE_PATH    = "assets/sprites/c_idle.png"
local PL_IDLE_FRAMES  = 5
local PL_IDLE_FPS     = 6        -- ~0.83 s per loop (gentle breathing)
local PL_IDLE_HEIGHT  = 64       -- on-screen height in px
local _plIdleImg, _plIdleQuads, _plIdleFW, _plIdleFH
local function playerIdleSprite()
    if _plIdleImg ~= nil then return _plIdleImg end
    local ok, im = pcall(love.graphics.newImage, PL_IDLE_PATH)
    if not ok or not im then _plIdleImg = false; return false end
    im:setFilter("linear", "linear")
    local iw, ih = im:getDimensions()
    _plIdleFW = math.floor(iw / PL_IDLE_FRAMES)
    _plIdleFH = ih
    _plIdleQuads = {}
    for i = 0, PL_IDLE_FRAMES - 1 do
        _plIdleQuads[i+1] = love.graphics.newQuad(
            i*_plIdleFW, 0, _plIdleFW, _plIdleFH, iw, ih)
    end
    _plIdleImg = im
    return im
end

local inventory = {}  -- list of {id=, count=}

-- Inventory grant helper, attached to the existing `game` table so callers
-- like Game.update can reach it without consuming a fresh upvalue (Lua caps
-- a function at 60 and Game.update is at the limit).
game.grant = function(id, count)
    count = count or 1
    for _, it in ipairs(inventory) do
        if it.id == id then it.count = (it.count or 1) + count; return end
    end
    inventory[#inventory+1] = {id = id, count = count}
end

-- (game.altarRoll is defined further below, after `pl` and `parry` are in
-- scope — placing it here would cause its inner closures to bind those
-- names as globals, then crash at first invocation when they read nil.)

local portals = {}       -- {x,y,r,target={area=,key=,floor=},label=,palette=}
local npcs    = {}       -- {x,y,sprite,palette,label}
local hazards = {}       -- {x,y,r,dmg,active=true}
-- Pickup + toast state lives on the existing `game` table (declared above)
-- so Game.update doesn't have to capture additional upvalues. Lua caps a
-- function at 60 and Game.update is right at the edge — adding a separate
-- local for these would push it over.
-- game.pickups[i]: {x, y, r, kind="chest", reward={id=, count=}, taken=false, openT=0, label=, rewardName=}
-- game.toasts[i]:  {text, r, g, b, t, T}
-- Persistent run stats — incremented from inside Game.update / inline call
-- sites. Exposed in the stats menu so the player can see how the run is
-- going (perfect parries, scrolls used, enemies killed).
game.stats = {perfectParries=0, scrollsUsed=0, kills=0, bossKills=0, deaths=0}
local function pushToast(text, r, g, b)
    game.toasts[#game.toasts+1] = {
        text = text, r = r or 1, g = g or 0.92, b = b or 0.55,
        t = 2.4, T = 2.4,
    }
end

local ROOM_NAMES = {
    town     = "고요한 마을",
    entry    = "지하 던전",
    map      = "층 지도",
    combat   = "잡몹 구역",
    trap     = "함정의 방",
    merchant = "떠돌이 상인",
    event    = "수상한 사건",
    special  = "특수 적 출현",
    rest     = "모닥불",
    boss     = "보스의 방",
}
local SIDE_ROOM_TYPES = {"combat","trap","merchant","event","special"}

-- Map node icons / labels (for the roguelike layer-graph). Phase-dependent
-- symbols + a Korean caption shown under the node when hovered.
local NODE_TYPES = {
    combat   = {icon="⚔",  name="전투",     color={0.95,0.40,0.40}},
    elite    = {icon="☠",  name="정예",     color={0.85,0.20,0.85}},
    event    = {icon="?",  name="이벤트",   color={0.55,0.85,1.00}},
    shop    = {icon="$",  name="상점",      color={1.00,0.85,0.30}},
    treasure = {icon="✦",  name="보물",     color={1.00,0.65,0.20}},
    rest     = {icon="✿",  name="모닥불",   color={0.55,0.95,0.55}},
    boss     = {icon="◉",  name="보스",     color={1.00,0.20,0.30}},
}
-- Map node type → loadable room key. Most map directly; "elite" reuses the
-- existing "special" room which spawns an oversized champion.
local NODE_TO_KEY = {
    combat   = "combat",
    elite    = "special",
    event    = "event",
    shop    = "merchant",
    treasure = "trap",
    rest     = "rest",
    boss     = "boss",
}

-- ── Player ───────────────────────────────────────────────────────
-- facing is constrained to {0, math.pi} (right / left). All cone/line/
-- projectile math from the top-down build still works because sin(0) =
-- sin(pi) = 0, so "directional" attacks become naturally horizontal.
local pl = {
    x=0, y=0, vx=0, vy=0, speed=460, size=16, facing=0,
    hp=100, maxHp=100, invTimer=0, dead=false, deathTimer=0,
    dustT=0,
    onGround=true, jumpsLeft=SS.MAX_JUMPS,
}

-- ── Enemies (disabled for boss fight) ────────────────────────────
local ECNT   = 0
local enemies = {}

local function spawnEnemy(awayX, awayY)
    local ex, ey
    for _ = 1, 25 do
        ex = 80+math.random()*(WORLD_W-160)
        ey = 80+math.random()*(WORLD_H-160)
        if math.sqrt((ex-awayX)^2+(ey-awayY)^2) > 180 then break end
    end
    return {
        x=ex, y=ey, vx=0, vy=0, speed=44+math.random()*54,
        size=18+math.floor(math.random()*10), hp=3, maxHp=3,
        hitTimer=0, dead=false, respawn=0,
        wAngle=math.random()*math.pi*2, wTimer=0,
    }
end

local function resetEnemies()
    enemies = {}
    for i = 1, ECNT do enemies[i] = spawnEnemy(WORLD_W/2, WORLD_H/2) end
end

-- ── Boss ─────────────────────────────────────────────────────────
local boss = nil

local function spawnBoss()
    -- size matches the SPR_BOSS half-height (14 rows × scale 6 / 2 = 42)
    -- so the sprite bottom lands exactly on GROUND_Y.
    local size = 42
    boss = {
        x=WORLD_W*0.75, y=GROUND_Y - size,
        vx=0, vy=0, size=size,
        hitTimer=0, state="intro", timer=1.8,
        phase=1, maxPhase=3, angle=math.pi,
        projs={}, orbitAngle=0, orbitDir=1,
        dashCount=0, dashAngle=0, spinAngle=0,
        dead=false, deathTimer=0, trailT=0,
        stun=0, parryGlow=0, windupKind=nil,
        -- ── Layered HP (3 phases, multi-row stack) ──
        -- Each phase has its own pool of "rows", each worth ROW_MAX HP.
        -- When a row's HP drops to 0 we strip it (the next row inherits any
        -- overflow damage). When all rows in the current phase are gone the
        -- boss enters the next phase at a full row stack — three full
        -- lifebars total.
        ROW_MAX     = 100,
        rowsPerPhase = {10, 12, 8},  -- 30 rows total (3000 HP across phases)
        rowsLeft    = 10,            -- rows still present in current phase
        rowsInitial = 10,            -- rows the current phase started with
        rowHp       = 100,           -- current row HP (drains)
        rowFlash    = 0,             -- white flash when a row breaks
        ultFired    = {false,false,false},  -- per-phase ultimate fired flag
        phaseFlash  = 0,             -- screen-flash on phase transitions
        -- Phase 3 flying flag (set true on the phase 2→3 roar). When true,
        -- boss eases toward (flyTargetX, flyTargetY) instead of being
        -- ground-locked at the end of updateBoss.
        flying      = false,
        flyTargetX  = WORLD_W*0.75, flyTargetY = SS.GROUND_Y - 42,
        -- ── 전음 (telepathy) line currently shown ──
        -- {text=, t=, T=, hold=, fade=, color={r,g,b}, played=false}
        -- Drawn screen-space. Set during the "telepathLine" state, kept
        -- briefly afterwards so it lingers as the pattern starts.
        telepath = nil,
        -- Counts how many telepathy patterns have already fired so we
        -- don't spam the player with one every roll.
        telepathCount = 0,
    }
end

-- ── Boss 전음 (telepathy) catalogue ──────────────────────────────────
-- Each entry: {line, color={r,g,b}, kind} where kind is the boss state
-- the dialog transitions into when the line finishes. A handful of these
-- intentionally have NO range telegraph — the line itself is the warning,
-- you have to learn the pattern shape.
local TELEPATHY = {
    {line = "너는 죽게 될 것이다!!",
     color = {1.00, 0.20, 0.25}, kind = "tpTriSweepLR",
     subtitle = "[좌-우-좌]"},
    {line = "너는 파멸할 것이다!!",
     color = {1.00, 0.20, 0.25}, kind = "tpTriSweepRL",
     subtitle = "[우-좌-우]"},
    {line = "심연이 너를 부른다...",
     color = {0.65, 0.20, 1.00}, kind = "tpPhantomDive",
     subtitle = "[그림자가 위에서 떨어진다]"},
    {line = "도망갈 곳은 없다!",
     color = {1.00, 0.45, 0.15}, kind = "tpOmenStrike",
     subtitle = "[발 밑을 조심하라]"},
    {line = "어둠이 모든 것을 삼킨다...",
     color = {0.70, 0.15, 0.85}, kind = "tpRingPulse",
     subtitle = "[사방에서]"},
    {line = "지나간 자리에 무덤이 솟으리라!",
     color = {0.95, 0.25, 0.30}, kind = "tpScarBurst",
     subtitle = "[흔적을 따라가라]"},
}

-- ── Combo ────────────────────────────────────────────────────────
local combo = {n=0, timer=0, scale=1}
local function addCombo()
    combo.n=combo.n+1; combo.timer=1.6; combo.scale=1.65
end

-- ── Damage helpers ───────────────────────────────────────────────
local function damagePlayer(dmg, fromAngle)
    if pl.invTimer>0 or pl.dead then return end
    pl.hp = pl.hp-dmg; pl.invTimer = 1.4
    local kb = 320
    pl.vx = pl.vx+math.cos(fromAngle)*kb
    pl.vy = pl.vy+math.sin(fromAngle)*kb
    Fx.playerHit(pl.x, pl.y, fromAngle)
    Fx.floatText(pl.x-10, pl.y-pl.size-22, "-"..dmg, 1, 0.25, 0.25, 26)
    addHitStop(0.10)
    Sfx.play("hurt", {pitch = 0.9 + math.random()*0.2})
    if pl.hp <= 0 then
        pl.dead=true; pl.deathTimer=2.5
        game.stats.deaths = game.stats.deaths + 1
        Fx.deathBurst(pl.x, pl.y)
        Fx.flash(1, 0.05, 0.05, 0.95, 0.55)
        Fx.shake(46, 0.65)
        addHitStop(0.16)
        Sfx.play("boom", {pitch = 0.7})
    end
end

local function hitEnemy(e, angle, power)
    power = power or 1
    -- Crit roll: 15% chance for 2× damage + extra knockback + gold text.
    -- Adds variance so repeating the same combo on the same enemy still
    -- feels different.
    local crit = (math.random() < 0.15)
    local dmg  = crit and 2 or 1
    e.hp=e.hp-dmg; e.hitTimer=0.22
    local kb=(300+combo.n*14)*power*(crit and 1.55 or 1.0)
    e.vx=math.cos(angle)*kb; e.vy=math.sin(angle)*kb
    addCombo()
    -- impact spark at hit point (slightly inside the enemy from attack angle)
    local hx = e.x - math.cos(angle)*e.size*0.4
    local hy = e.y - math.sin(angle)*e.size*0.4
    Fx.hitSpark(hx, hy, angle, crit)
    Fx.shake(crit and 12 or 8, 0.10)
    addHitStop(crit and 0.07 or 0.045)
    if crit then
        Sfx.play("crit", {pitch = 0.95 + math.random()*0.15})
    else
        Sfx.play("hit", {pitch = 0.85 + math.random()*0.30})
    end
    -- damage number (red, or gold for crits) + smaller combo tag below.
    -- Jitter spreads back-to-back hits so a 5-HIT doesn't render as one
    -- unreadable cluster.
    local jx = (math.random()-0.5)*42
    local jy = (math.random()-0.5)*22
    if crit then
        Fx.floatText(e.x-8+jx, e.y-e.size-22+jy,
                     "CRIT "..dmg.."!", 1, 0.85, 0.30, 26)
    else
        Fx.floatText(e.x-6+jx, e.y-e.size-18+jy, tostring(dmg), 1, 0.92, 0.30, 22)
    end
    Fx.floatText(e.x-14+(math.random()-0.5)*36, e.y-e.size-38+(math.random()-0.5)*18,
                 combo.n.."HIT", 1, 0.78, 0.20, 14)
    if e.hp<=0 then
        e.dead=true; e.respawn=2.2
        game.stats.kills = game.stats.kills + 1
        Fx.deathBurst(e.x, e.y); Fx.shake(14, 0.18); addHitStop(0.07)
        Sfx.play("enemyDie", {pitch = 0.85 + math.random()*0.30})
    end
end

-- Convert player skill `power` (roughly 0.8–2.0 per hit) into HP drained
-- from the boss. Higher = boss melts faster. With the new 3000-HP layered
-- pool (3 phases × ~10 rows × 100 HP), 12× makes a clean basic combo chip
-- away ~4 rows in 8 seconds without trivializing the encounter.
local BOSS_DMG_SCALE = 12

local function hitBoss(angle, power)
    if not boss or boss.dead then return end
    power = power or 1
    -- Crits on the boss are 1.8× (a tighter multiplier than mooks since
    -- boss is a meatier target — 2× on every fourth hit would feel cheap).
    local crit  = (math.random() < 0.15)
    local dealt = power * BOSS_DMG_SCALE * (crit and 1.8 or 1.0)
    boss.hitTimer=0.20
    boss.vx = boss.vx+math.cos(angle)*60*power*(crit and 1.4 or 1.0)
    boss.vy = boss.vy+math.sin(angle)*60*power*(crit and 1.4 or 1.0)
    addCombo()
    -- big impact spark on the boss
    local hx = boss.x - math.cos(angle)*boss.size*0.5
    local hy = boss.y - math.sin(angle)*boss.size*0.5
    Fx.hitSpark(hx, hy, angle, true)
    Fx.shake(crit and 16 or 11, 0.12)
    addHitStop(crit and 0.09 or 0.06)
    if crit then
        Sfx.play("crit", {pitch = 0.85 + math.random()*0.15, volume = 1.1})
    else
        Sfx.play("hit", {pitch = 0.70 + math.random()*0.20, volume = 1.0})
    end
    -- Apply damage to the row stack. A single hit can pierce multiple rows
    -- when overflow is large (carries over). Each row break flashes.
    local rowsBroken = 0
    while dealt > 0 and not boss.dead do
        if dealt < boss.rowHp then
            boss.rowHp = boss.rowHp - dealt
            dealt = 0
        else
            -- this hit takes the whole row + carries to next
            dealt = dealt - boss.rowHp
            boss.rowHp = boss.ROW_MAX
            boss.rowsLeft = boss.rowsLeft - 1
            rowsBroken = rowsBroken + 1
            boss.rowFlash = math.max(boss.rowFlash, 0.30)
            if boss.rowsLeft <= 0 then
                -- phase transition: refill or victory
                if boss.phase >= boss.maxPhase then
                    boss.dead = true
                    boss.state = "dead"
                    boss.deathTimer = 3.5
                    game.stats.bossKills = game.stats.bossKills + 1
                    boss.vx = 0; boss.vy = 0
                    Fx.deathBurst(boss.x, boss.y)
                    Fx.deathBurst(boss.x+40, boss.y-30)
                    Fx.deathBurst(boss.x-30, boss.y+40)
                    Fx.flash(1, 0.5, 0.1, 0.95, 0.55)
                    Fx.shake(50, 0.85); addHitStop(0.18)
                    Sfx.play("roar", {pitch = 0.7, volume = 1.2})
                    Sfx.play("boom", {pitch = 0.85, volume = 1.0})
                    dealt = 0
                else
                    boss.phase    = boss.phase + 1
                    boss.rowsInitial = boss.rowsPerPhase[boss.phase] or 10
                    boss.rowsLeft = boss.rowsInitial
                    boss.rowHp    = boss.ROW_MAX
                    boss.phaseFlash = 1.0
                    -- Cancel any in-flight transient pattern state so the
                    -- new phase starts clean (no half-fired sword rain etc).
                    boss.pillars      = nil
                    boss.spears       = nil
                    boss.swordRain    = nil
                    boss.darkRings    = nil
                    boss.crossDash    = nil
                    boss.crossLaserT  = 0
                    boss.dashCount    = 0
                    boss.projs        = {}
                    -- new patterns: nuke any in-flight transient state
                    boss.meteors      = nil
                    boss.shockwaves   = nil
                    boss.mirrors      = nil
                    boss.grabHand     = nil
                    boss.safeZone     = nil
                    boss.shatterPlat  = nil
                    boss.barrageT     = 0
                    -- flying mode: only phase 3 leaves the floor.
                    -- A phase shift never persists flying from a previous phase.
                    if boss.phase < 3 then boss.flying = false end
                    -- Phase transition heralded with a heavy flash + shake +
                    -- short hitstop so the player feels the wall snap.
                    Fx.flash(1, 0.20, 0.05, 0.85, 0.45)
                    Fx.shake(40, 0.55); addHitStop(0.18)
                    Fx.swordSwing(boss.x, boss.y)
                    Sfx.play("roar", {pitch = 0.85 + (boss.phase-1)*0.10, volume = 1.15})
                    Fx.floatText(boss.x-80, boss.y-boss.size-60,
                        "PHASE "..boss.phase, 1, 0.3, 0.1, 30)
                    -- intermission
                    boss.state = "phaseRoar"
                    boss.timer = 1.4
                    -- absorb leftover overflow on the new phase's first row
                    -- so a massive crit doesn't carry through the refill.
                    dealt = 0
                end
            end
        end
    end
    -- Damage number — show the actual HP drained, with a "+rowsBroken줄"
    -- subtitle when the hit pierced one or more rows.
    local dispDmg = math.max(1, math.floor((power * BOSS_DMG_SCALE * (crit and 1.8 or 1.0)) + 0.5))
    if crit then
        Fx.floatText(boss.x-12+(math.random()-0.5)*70, boss.y-boss.size-18+(math.random()-0.5)*30,
                     "CRIT "..dispDmg.."!", 1, 0.85, 0.30, 28)
    else
        Fx.floatText(boss.x-8+(math.random()-0.5)*60, boss.y-boss.size-14+(math.random()-0.5)*30,
                     tostring(dispDmg), 1, 0.92, 0.30, 24)
    end
    Fx.floatText(boss.x-14+(math.random()-0.5)*40, boss.y-boss.size-38+(math.random()-0.5)*22,
                 combo.n.."HIT", 1, 0.78, 0.20, 14)
    if rowsBroken > 0 and not boss.dead then
        Fx.floatText(boss.x-30+(math.random()-0.5)*30, boss.y-boss.size-58,
                     "▸ "..rowsBroken.." 줄!", 1, 0.95, 0.55, 18)
    end
end

-- ── Hit checks ───────────────────────────────────────────────────
local function checkCone(cx, cy, angle, halfSpread, range, power, hitSet)
    for i, e in ipairs(enemies) do
        if not e.dead and (not hitSet or not hitSet[i]) then
            local dx=e.x-cx; local dy=e.y-cy
            local dist=math.sqrt(dx*dx+dy*dy)
            if dist < range+e.size then
                local ea=math.atan2(dy,dx)
                local diff=math.abs(((ea-angle+math.pi)%(math.pi*2))-math.pi)
                if diff < halfSpread then
                    if hitSet then hitSet[i]=true end
                    hitEnemy(e, angle, power)
                end
            end
        end
    end
    if boss and not boss.dead then
        local dx=boss.x-cx; local dy=boss.y-cy
        local dist=math.sqrt(dx*dx+dy*dy)
        if dist < range+boss.size then
            local ea=math.atan2(dy,dx)
            local diff=math.abs(((ea-angle+math.pi)%(math.pi*2))-math.pi)
            if diff < halfSpread then hitBoss(angle, power) end
        end
    end
end

-- damage along a line segment (slash strip) of total length L and width 2*halfW.
-- Each enemy within the strip is hit once per call (per-enemy guard via hitSet).
local function checkLine(x1, y1, x2, y2, halfW, power, hitSet)
    local dx = x2-x1; local dy = y2-y1
    local len = math.sqrt(dx*dx+dy*dy)
    if len < 1e-3 then return end
    local nx = dx/len; local ny = dy/len
    local function distSqToSegment(ex, ey)
        local rx = ex - x1; local ry = ey - y1
        local t  = math.max(0, math.min(len, rx*nx + ry*ny))
        local px = x1 + nx*t; local py = y1 + ny*t
        local ddx = ex-px; local ddy = ey-py
        return ddx*ddx + ddy*ddy
    end
    for i, e in ipairs(enemies) do
        if not e.dead and (not hitSet or not hitSet[i]) then
            local rad = halfW + e.size
            if distSqToSegment(e.x, e.y) < rad*rad then
                if hitSet then hitSet[i] = true end
                local ang = math.atan2(ny, nx)
                hitEnemy(e, ang, power)
            end
        end
    end
    if boss and not boss.dead and (not hitSet or not hitSet["boss"]) then
        local rad = halfW + boss.size
        if distSqToSegment(boss.x, boss.y) < rad*rad then
            if hitSet then hitSet["boss"] = true end
            local ang = math.atan2(ny, nx)
            hitBoss(ang, power)
        end
    end
end

-- compute X-stroke endpoints from a given X CENTER point (cursor target)
local W3_HALFLEN, W3_HALFW = 150, 36
local W3_MIN, W3_MAX = 70, 280   -- clamp distance of X center from player
local function wSlash3Geom(cx, cy, facing, off)
    local sa = facing + off
    return cx - math.cos(sa)*W3_HALFLEN, cy - math.sin(sa)*W3_HALFLEN,
           cx + math.cos(sa)*W3_HALFLEN, cy + math.sin(sa)*W3_HALFLEN
end

-- clamp a target point's distance from player to [W3_MIN, W3_MAX]
local function clampW3Target(tx, ty)
    local dx, dy = tx-pl.x, ty-pl.y
    local d = math.sqrt(dx*dx + dy*dy)
    if d < 0.001 then dx, dy, d = math.cos(pl.facing), math.sin(pl.facing), 1 end
    if d < W3_MIN then return pl.x+dx/d*W3_MIN, pl.y+dy/d*W3_MIN end
    if d > W3_MAX then return pl.x+dx/d*W3_MAX, pl.y+dy/d*W3_MAX end
    return tx, ty
end

local function checkRadius(cx, cy, innerR, outerR, power, hitSet)
    for i, e in ipairs(enemies) do
        if not e.dead and (not hitSet or not hitSet[i]) then
            local dx=e.x-cx; local dy=e.y-cy
            local dist=math.sqrt(dx*dx+dy*dy)
            if dist < outerR+e.size then
                if hitSet then hitSet[i]=true end
                local t=math.min(1,math.max(0,dist-innerR)/math.max(1,outerR-innerR))
                local ea=math.atan2(dy,dx)
                hitEnemy(e, ea, power*(0.50+t*1.30))
                if t>0.60 then
                    for j=1,14 do
                        local ba=math.random()*math.pi*2
                        Fx.particle(e.x,e.y, math.cos(ba)*320+math.cos(ea)*90, math.sin(ba)*320+math.sin(ea)*90, 0.20,7+math.random()*4,1,1,1,1.0)
                    end
                    Fx.streak(e.x,e.y,ea,60,12,1,1,1,0.22); Fx.shake(6,0.08)
                else
                    for j=1,5 do
                        local ba=math.random()*math.pi*2
                        Fx.particle(e.x,e.y, math.cos(ba)*120, math.sin(ba)*120, 0.14,3+math.random()*2,0.72,0.72,0.80,0.70)
                    end
                end
            end
        end
    end
    if boss and not boss.dead then
        local dx=boss.x-cx; local dy=boss.y-cy
        local dist=math.sqrt(dx*dx+dy*dy)
        if dist < outerR+boss.size then
            local t=math.min(1,math.max(0,dist-innerR)/math.max(1,outerR-innerR))
            hitBoss(math.atan2(dy,dx), power*(0.50+t*1.30))
        end
    end
end

-- ── Helpers ──────────────────────────────────────────────────────
-- Side-scroll: facing is left/right only. Updated when an arrow key is
-- held; otherwise we keep the last facing so attacks fired without a
-- direction press still go where the player was last looking.
local function aimAngle()
    if Input.isDown("right") then return 0 end
    if Input.isDown("left")  then return math.pi end
    return pl.facing
end

-- Ahead-of-player point. Used by skills that historically clicked at
-- the cursor (X-cross, etc.) — they now pin to a fixed forward distance.
local function aimPoint()
    return pl.x + math.cos(pl.facing)*180, pl.y
end

-- Horizontal-only movement. Returns (mvx, 0) so all downstream code
-- that scaled by mvy stays a no-op. Up arrow is reserved for jumping
-- and is consumed in keypressed, not here.
local function getMovement()
    local mvx = 0
    if Input.isDown("left")  then mvx = mvx - 1 end
    if Input.isDown("right") then mvx = mvx + 1 end
    return mvx, 0
end

-- ── Skill tables ─────────────────────────────────────────────────
local norm = {cd=0, CD=1.0, freeze=0, FREEZE=0.20,
              step=0, window=0, WINDOW=0.5}
local qsk  = {cd=0,CD=1.0,lunging=false,timer=0,angle=0,vx=0,vy=0,hitSet={},hitAny=false,trailT=0,imgT=0,SPEED=1700,DUR=0.20}
local wsk  = {cd=0,CD=1.0,freeze=0,FREEZE=0.18,
              followT=0,followX=0,followY=0,followAngle=0}
local esk  = {cd=0,CD=1.0,active=false,hit=0,timer=0,hitSet={}}
local rsk  = {cd=0,CD=1.0,casting=0,CAST=0.20}
local smash = {cd=0, CD=1.6, freeze=0, FREEZE=0.30}
-- 강타 skill tree state. `path` is the chain of variant ids the player has
-- chosen, walked depth-first into the tree. e.g. {"twin"} = depth-1 변형
-- 쌍섬, {"twin","triple"} = depth-2 변형 삼월참 (쌍섬 자식 노드).
local skillTree = {smash = {path = {}}}

-- Hierarchical tree. Each node may have children that become the next set
-- of pickable variants. Adding deeper nodes is purely a data change — the
-- nextDepthOptions / applySkillVariant helpers walk the tree generically.
local SKILL_TREES = {
    smash = {
        children = {
            {id="stomp", label="진각참", desc="앞으로 살짝 대쉬한 뒤 큰 횡베기를 후린다.",
             children = {}},
            {id="twin",  label="쌍섬",   desc="오른쪽-왼쪽으로 두 번 횡베기를 한다.",
             children = {
                {id="triple",  label="삼월참",   desc="초승달 궤적의 푸른 검광으로 3연속 횡베기.",
                 children = {}},
                {id="clone",   label="분신난무", desc="좌우 두 분신이 함께 횡베기. 세 줄기 검광.",
                 children = {}},
                {id="eternal", label="영겁참",   desc="끊임없이 이어지는 5연속 횡베기.",
                 children = {}},
             }},
            {id="lumin", label="광휘참", desc="빛나는 횡베기 후 3초간 빛 흔적이 남아 그 위 적에게 지속 데미지.",
             children = {}},
        },
    },
}

-- Walk the picked path in SKILL_TREES, returning the deepest reached node
-- (or the root entry for that skill).
local function _treeNode(skillId)
    local node = SKILL_TREES[skillId]
    if not node then return nil end
    local path = (skillTree[skillId] and skillTree[skillId].path) or {}
    for _, id in ipairs(path) do
        local found
        for _, c in ipairs(node.children or {}) do
            if c.id == id then found = c; break end
        end
        if not found then return node end  -- defensive: stale path entry
        node = found
    end
    return node
end

-- Returns the array of next-depth options under the currently picked path.
-- Empty / nil = nothing further to enhance.
local function nextDepthOptions(skillId)
    local node = _treeNode(skillId)
    if not node or not node.children or #node.children == 0 then return nil end
    return node.children
end

-- Append a chosen variant onto the picked path.
local function applySkillVariant(skillId, variantId)
    skillTree[skillId] = skillTree[skillId] or {path={}}
    local p = skillTree[skillId].path
    p[#p+1] = variantId
end

-- Returns the id of the deepest picked variant (the leaf the player is
-- currently using), or nil if base.
local function activeVariantId(skillId)
    local p = skillTree[skillId] and skillTree[skillId].path
    if not p or #p == 0 then return nil end
    return p[#p]
end

-- Returns true if the path passes through `variantId` (so depth-2+ checks
-- can ask "did the player commit to the twin branch?").
local function pathHas(skillId, variantId)
    local p = skillTree[skillId] and skillTree[skillId].path
    if not p then return false end
    for i = 1, #p do if p[i] == variantId then return true end end
    return false
end
-- 진각참 — short forward dash, then a wide horizontal slash at the end.
local smashStomp = {cd=0, CD=1.6, DASH_DUR=0.14, DASH_SPEED=900,
                    dashing=false, dashT=0, dvx=0, dvy=0, imgT=0,
                    angle=0, freeze=0, FREEZE=0.24}
-- 쌍섬 — two consecutive horizontal slashes (right then left).
local smashTwin  = {cd=0, CD=1.6, state="idle", timer=0, angle=0,
                    GAP=0.14, FREEZE=0.16}
-- 광휘참 — luminous slash; leaves a glowing light trail that DoTs for 3s.
local smashLumin = {cd=0, CD=1.8, freeze=0, FREEZE=0.30}
local lightTrails  = {}  -- {x1,y1,x2,y2, halfW, t, T, tickT}
local lightPillars = {}  -- 광휘참 임팩트 빛기둥 — {x, y, t, T}
local craters      = {}  -- 진각참 지면 크레이터 자국 — {x, y, t, T, r}
local cloneGhosts  = {}  -- 분신난무용 플레이어 잔상 — {sx,sy, ex,ey, t, T, dashT}
local tripleConst  = nil -- 삼월참 별자리 연결선 — {p1,p2,p3, t, T} or nil

-- 쌍섬 갈래의 자식 변형들 (depth-2). 모두 base 강타 크기의 횡베기를 사용한다.
-- 삼월참 — 푸른 검광으로 3연속 횡베기. 우→좌→우 순서.
local smashTriple = {cd=0, CD=2.0, state="idle", timer=0, angle=0, step=0,
                     GAP=0.10, FREEZE=0.16}
-- 분신난무 — 본체 + 좌우 분신 둘이 동시에 횡베기 (총 세 줄기 검광).
local smashClone  = {cd=0, CD=2.0, freeze=0, FREEZE=0.26}
-- 영겁참 — 5연속 호 베기, 끊임없이 이어지는 느낌.
local smashEternal= {cd=0, CD=2.6, state="idle", timer=0, angle=0, step=0,
                     GAP=0.08, FREEZE=0.13}
local parry = {active=false, timer=0, cd=0, WINDOW=0.5, CD=3.0, angle=0}
local rproj = nil
local RSPEED=720; local RRANGE=520; local RSIZE=52
local dsh  = {active=false,timer=0,cd=0,imgT=0,vx=0,vy=0,CD=1.0,SPEED=1300,DUR=0.18}

-- Altar roll: rolls a random buff/debuff. Attached to `game` so callers
-- (Game.update's pickup loop) don't need an extra upvalue. Defined here —
-- AFTER `pl` and `parry` exist as file-locals — so the inner closures
-- bind them as upvalues rather than as nil globals.
local _ALTAR_OUTCOMES = {
    -- buffs
    {kind="buff", text="제단의 가호 ・ 체력 완전 회복", apply=function() pl.hp = pl.maxHp end},
    {kind="buff", text="제단의 축복 ・ 최대 체력 +25", apply=function() pl.maxHp = pl.maxHp + 25; pl.hp = pl.hp + 25 end},
    {kind="buff", text="제단의 보호 ・ 3초 무적",      apply=function() pl.invTimer = math.max(pl.invTimer or 0, 3.0) end},
    {kind="buff", text="제단의 가르침 ・ 패링 +0.05s", apply=function() parry.WINDOW = math.min(0.9, parry.WINDOW + 0.05) end},
    -- debuffs
    {kind="debuff", text="제단의 시험 ・ 체력 절반",   apply=function() pl.hp = math.max(1, math.floor(pl.hp * 0.5)) end},
    {kind="debuff", text="제단의 그림자 ・ 이속 -10%", apply=function() pl.speed = math.max(220, math.floor(pl.speed * 0.9)) end},
}
game.altarRoll = function()
    local pick = _ALTAR_OUTCOMES[math.random(#_ALTAR_OUTCOMES)]
    pick.apply()
    local r, g, b
    if pick.kind == "buff" then r, g, b = 0.55, 1, 0.65
    else                        r, g, b = 1, 0.50, 0.50 end
    game.toasts[#game.toasts+1] = {text=pick.text, r=r, g=g, b=b, t=3.4, T=3.4}
end

local function anySkillActive()
    return qsk.lunging or wsk.freeze>0 or esk.active or rsk.casting>0
        or norm.freeze>0 or parry.active or smash.freeze>0
        or smashStomp.dashing or smashStomp.freeze>0
        or smashTwin.state ~= "idle" or smashLumin.freeze>0
        or smashTriple.state ~= "idle" or smashEternal.state ~= "idle"
        or smashClone.freeze>0
end

-- ── Skill actions ────────────────────────────────────────────────
local function doNormal()
    if anySkillActive() then return end
    pl.facing=aimAngle()
    -- advance combo step if still within window, else restart at step 1
    if norm.window > 0 and norm.step < 3 then
        norm.step = norm.step + 1
    else
        norm.step = 1
    end
    norm.window = norm.WINDOW

    if norm.step == 1 then
        -- 오른쪽으로 베기 (right swing)
        norm.freeze = norm.FREEZE
        Fx.normalSlashSide(pl.x, pl.y, pl.facing, 1)
        checkCone(pl.x, pl.y, pl.facing, math.pi*0.50, 118, 0.80)
    elseif norm.step == 2 then
        -- 왼쪽으로 베기 (left swing)
        norm.freeze = norm.FREEZE
        Fx.normalSlashSide(pl.x, pl.y, pl.facing, -1)
        checkCone(pl.x, pl.y, pl.facing, math.pi*0.50, 118, 0.95)
    else
        -- 찌르기 (thrust) — narrow long line, stronger damage
        norm.freeze = 0.32
        norm.window = 0  -- combo ends here
        Fx.normalThrust(pl.x, pl.y, pl.facing)
        local tx = pl.x + math.cos(pl.facing)*150
        local ty = pl.y + math.sin(pl.facing)*150
        checkLine(pl.x, pl.y, tx, ty, 24, 1.40)
    end
end

local function doQ()
    if qsk.cd>0 or anySkillActive() then return end
    pl.facing=aimAngle()
    qsk.lunging=true; qsk.timer=qsk.DUR; qsk.angle=pl.facing
    qsk.vx=math.cos(pl.facing)*qsk.SPEED; qsk.vy=math.sin(pl.facing)*qsk.SPEED
    qsk.hitSet={}; qsk.hitAny=false; qsk.trailT=0; qsk.imgT=0
    Fx.attackWindup(pl.x,pl.y)
end

local function doW()
    if wsk.cd>0 or anySkillActive() then return end
    pl.facing=aimAngle()
    local a = pl.facing
    -- single-press X-cross at cursor: fire 1st stroke now, schedule 2nd
    local tx, ty = clampW3Target(aimPoint())
    Fx.wSlash3Stroke(tx, ty, a, math.pi*0.25)
    local x1,y1,x2,y2 = wSlash3Geom(tx, ty, a, math.pi*0.25)
    local hs1 = {}
    checkLine(x1, y1, x2, y2, W3_HALFW, 1.10, hs1)
    wsk.followT     = 0.10
    wsk.followX     = tx
    wsk.followY     = ty
    wsk.followAngle = a
    wsk.freeze      = wsk.FREEZE + wsk.followT
    wsk.cd          = wsk.CD
end

local function doE()
    if esk.cd>0 or anySkillActive() then return end
    esk.active=true; esk.hit=0; esk.timer=0; esk.hitSet={}
    Fx.flash(1,1,1,0.18,0.08); Fx.shake(5,0.07)
end

local function doR()
    if rsk.cd>0 or rproj~=nil or anySkillActive() then return end
    pl.facing=aimAngle()
    rsk.cd=rsk.CD; rsk.casting=rsk.CAST
    rproj={x=pl.x,y=pl.y,vx=math.cos(pl.facing)*RSPEED,vy=math.sin(pl.facing)*RSPEED,
           angle=pl.facing,dist=0,hitSet={},trailT=0,ltT=0}
    -- launch swing — wide forward crescent + tight inner one
    local lspan=math.pi*0.95
    local la1=pl.facing-lspan/2; local la2=pl.facing+lspan/2
    Fx.bladeArc(pl.x,pl.y, 70, 56, la1,       la2,       0.62, 0.88, 1, 0.32)
    Fx.bladeArc(pl.x,pl.y, 102,30, la1-0.10,  la2+0.10,  0.85, 0.95, 1, 0.28)
    Fx.bladeArc(pl.x,pl.y, 48, 36, la1+0.10,  la2-0.10,  1, 1, 1, 0.26)
    -- forward thrust streak
    Fx.streak(pl.x,pl.y,pl.facing, 110, 12, 0.78, 0.92, 1, 0.20)
    -- lightning fan + ambient strikes around player
    for i=1,4 do
        local ja=pl.facing+(math.random()-0.5)*1.0
        local jl=70+math.random()*70
        Fx.lightning(pl.x,pl.y, pl.x+math.cos(ja)*jl, pl.y+math.sin(ja)*jl, 0.18)
    end
    for i=1,3 do
        local aa=math.random()*math.pi*2
        local r0=20+math.random()*30
        local r1=r0+40+math.random()*60
        Fx.lightning(pl.x+math.cos(aa)*r0, pl.y+math.sin(aa)*r0,
                     pl.x+math.cos(aa)*r1, pl.y+math.sin(aa)*r1, 0.14)
    end
    -- forward burst sparks
    for i=1,22 do
        local a=pl.facing+(math.random()-0.5)*1.1
        local sp=120+math.random()*320
        Fx.particle(pl.x,pl.y,math.cos(a)*sp,math.sin(a)*sp,
            0.14+math.random()*0.10, 3+math.random()*4, 0.78, 0.92, 1, 1.0)
    end
    Fx.flash(0.70,0.88,1,0.30,0.10); Fx.shake(7,0.10)
end

local function doParry()
    if parry.cd>0 or parry.active or pl.dead then return end
    if anySkillActive() then return end
    pl.facing    = aimAngle()
    parry.active = true
    parry.timer  = parry.WINDOW
    parry.cd     = parry.CD
    parry.angle  = pl.facing  -- lock direction at activation
    Fx.parryGuard(pl.x, pl.y, parry.angle)
end

local function stunBoss(duration)
    if not boss then return end
    boss.stun = math.max(boss.stun or 0, duration)
end

-- Returns true if parry was active AND attack came from the player's
-- facing direction (front half-circle). atX/atY = attack source position.
-- Perfect-parry: a parry executed within the first 0.15s of the window
-- (the player committed BEFORE seeing the impact, not just-in-time). It
-- delivers a stronger reward — longer hitstop, gold burst, and a flag so
-- callers can dish out extra stun. We use parry.elapsed (= WINDOW - timer)
-- to grade the timing.
local function tryParry(fromAngle, atX, atY)
    if not parry.active then return false end
    -- direction guard: source must be within ±90° of facing
    if atX and atY then
        local toSrc = math.atan2(atY-pl.y, atX-pl.x)
        local diff  = math.abs(((toSrc - pl.facing + math.pi) % (math.pi*2)) - math.pi)
        if diff > math.pi*0.5 then return false end
    end
    local elapsed = parry.WINDOW - parry.timer
    local perfect = (elapsed <= 0.15)
    parry.active = false
    parry.timer  = 0
    parry.lastPerfect = perfect
    -- successful parry refunds the cooldown so chained reads stay rewarding.
    -- Perfect reads get a partial CD refund for the parry too (flat 50%).
    parry.cd = perfect and 0 or 0
    local px = atX or (pl.x + math.cos(fromAngle or 0)*30)
    local py = atY or (pl.y + math.sin(fromAngle or 0)*30)
    Fx.parryFlash((pl.x+px)*0.5, (pl.y+py)*0.5, fromAngle)
    if perfect then
        game.stats.perfectParries = game.stats.perfectParries + 1
        Fx.floatText(pl.x-50, pl.y-pl.size-32, "PERFECT!!", 1.0, 0.85, 0.30, 30)
        Fx.flash(1.0, 0.92, 0.50, 0.55, 0.20)
        Fx.shake(18, 0.20)
        addHitStop(0.22)
        Sfx.play("parry", {volume = 1.15, pitch = 1.05})
        Sfx.play("crit", {volume = 0.65, pitch = 1.30})
        -- gold burst around the player for clarity
        for i = 1, 26 do
            local ba = math.random()*math.pi*2
            local sp = 240 + math.random()*220
            Fx.particle(pl.x, pl.y, math.cos(ba)*sp, math.sin(ba)*sp - 80,
                0.35 + math.random()*0.15, 4+math.random()*3,
                1.00, 0.85, 0.30, 1.0)
        end
        Fx.swingArc(pl.x, pl.y, 56, 0, math.pi*2, 14, 1.0, 0.92, 0.40, 0.40)
        Fx.swingArc(pl.x, pl.y, 92, 0, math.pi*2,  6, 1.0, 0.85, 0.30, 0.32)
    else
        Fx.floatText(pl.x-30, pl.y-pl.size-32, "PARRY!", 0.50, 1, 1, 26)
        addHitStop(0.12)
        Sfx.play("parry", {volume = 0.85, pitch = 0.95})
    end
    return true
end

local function doDash()
    if dsh.active or dsh.cd>0 or qsk.lunging or esk.active then return end
    local dx,dy=getMovement()
    if dx==0 and dy==0 then dx=math.cos(pl.facing); dy=math.sin(pl.facing) end
    dsh.active=true; dsh.timer=dsh.DUR; dsh.cd=dsh.CD; dsh.imgT=0
    dsh.vx=dx*dsh.SPEED; dsh.vy=dy*dsh.SPEED
    Fx.dashBurst(pl.x,pl.y,math.atan2(dy,dx))
end

-- Side-scroll jump (Up arrow / Space). Allows a single mid-air jump for
-- a total of SS.MAX_JUMPS = 2 before touching ground again.
local function doJump()
    if pl.dead then return end
    -- block jumping during big locked-in attack states so jumps don't
    -- visually fight horizontal-lunge skills
    if qsk.lunging or smashStomp.dashing or esk.active then return end
    if (pl.jumpsLeft or 0) <= 0 then return end
    pl.vy        = -SS.JUMP_SPEED
    pl.jumpsLeft = pl.jumpsLeft - 1
    pl.onGround  = false
    -- launch puff at feet
    Fx.runDust(pl.x-8, pl.y + pl.size*0.4, -160, -40)
    Fx.runDust(pl.x+8, pl.y + pl.size*0.4,  160, -40)
    -- second jump = brighter chirp so the air-jump reads as distinct
    local doubled = (pl.jumpsLeft + 1) < SS.MAX_JUMPS
    Sfx.play("jump", {pitch = doubled and 1.25 or 0.95, volume = 0.6})
end

-- ── 강타 base + variants ─────────────────────────────────────────
-- 강타 base: heavy ground-pound. White slash + amber shockwave rings +
-- big rock chunks flung outward + a bright fast-expanding warp wave that
-- gives the whole hit a "weighty body-slam" silhouette.
local function doSmashBase()
    pl.facing = aimAngle()
    smash.cd     = smash.CD
    smash.freeze = smash.FREEZE
    local a = pl.facing
    -- wide white horizontal slash
    Fx.wSlash2(pl.x, pl.y, a)
    -- amber ground impact: 3 expanding rings, including a bright warp wave
    local gx, gy = pl.x, pl.y + pl.size*0.35
    Fx.swingArc(gx, gy,  56, 0, math.pi*2, 18, 1.00, 0.92, 0.55, 0.50)  -- bright warp
    Fx.swingArc(gx, gy,  84, 0, math.pi*2, 12, 1.00, 0.62, 0.20, 0.42)
    Fx.swingArc(gx, gy, 130, 0, math.pi*2,  6, 1.00, 0.78, 0.32, 0.30)
    -- brown-amber dust radiating outward at ground level
    for i = 1, 24 do
        local da = math.random()*math.pi*2
        local sp = 80 + math.random()*200
        Fx.particle(gx, gy,
            math.cos(da)*sp, math.sin(da)*sp - (40 + math.random()*60),
            0.34, 4+math.random()*5, 0.78, 0.58, 0.30, 1.0)
    end
    -- big slow-moving rock CHUNKS — bigger size + gravity-ish trajectory
    for i = 1, 10 do
        local da = math.random()*math.pi*2
        local sp = 140 + math.random()*180
        Fx.particle(gx, gy,
            math.cos(da)*sp, math.sin(da)*sp - (180 + math.random()*120),
            0.55, 7+math.random()*4, 0.45, 0.34, 0.20, 1.0)
    end
    -- 4 short forward shockwave streaks (warm)
    for i = -1, 1, 2 do
        local sa = a + i*0.18
        Fx.streak(pl.x + math.cos(sa)*30, pl.y + math.sin(sa)*30,
                  sa, 110, 6, 1.0, 0.78, 0.42, 0.30)
    end
    Fx.flash(1, 0.80, 0.42, 0.46, 0.18)
    Fx.shake(24, 0.32)
    checkCone(pl.x, pl.y, a, math.pi*0.60, 180, 2.0)
end

-- 진각참 (stomp): short dash that ends in an earth-shattering impact —
-- brown dust trail during the dash, then ground crack lines + dirt cloud
-- on landing. Reads as "earth/dirt" theme rather than just a re-skin.
local function doSmashStomp()
    pl.facing            = aimAngle()
    smashStomp.cd        = smashStomp.CD
    smashStomp.dashing   = true
    smashStomp.dashT     = smashStomp.DASH_DUR
    smashStomp.angle     = pl.facing
    smashStomp.dvx       = math.cos(pl.facing) * smashStomp.DASH_SPEED
    smashStomp.dvy       = math.sin(pl.facing) * smashStomp.DASH_SPEED
    smashStomp.imgT      = 0
    -- windup kicks earth tones backward (dust trail telegraph)
    local back = pl.facing + math.pi
    for i = 1, 12 do
        local sa = back + (math.random()-0.5)*0.8
        local sp = 60 + math.random()*120
        Fx.particle(pl.x, pl.y + pl.size*0.3,
            math.cos(sa)*sp, math.sin(sa)*sp - 30,
            0.32, 4+math.random()*4, 0.62, 0.46, 0.26, 1.0)
    end
    Fx.streak(pl.x, pl.y, pl.facing, 70, 9, 0.86, 0.66, 0.36, 0.20)
end

-- 쌍섬: rapid double slash — white blade + cool cyan parallel speed lines
-- biased to the swing direction, giving it a crisp "fast-strike" read.
local function smashTwinStrike(angle, dir)
    Fx.bigSlashSide(pl.x, pl.y, angle, dir)
    -- two parallel cyan speed lines offset perpendicular to the swing
    local sa   = angle + math.pi/2 * dir
    local perp = angle + math.pi/2
    for i = -1, 1, 2 do
        local ox = math.cos(perp)*i*22
        local oy = math.sin(perp)*i*22
        Fx.streak(pl.x + math.cos(sa)*36 + ox, pl.y + math.sin(sa)*36 + oy,
                  sa, 110, 4, 0.72, 0.92, 1, 0.34)
    end
    -- light cyan sparks along the swing edge
    for i = 1, 12 do
        local fa = angle + (math.random()-0.5)*1.6
        local sp = 200 + math.random()*180
        Fx.particle(pl.x + math.cos(fa)*60, pl.y + math.sin(fa)*60,
            math.cos(sa)*sp, math.sin(sa)*sp,
            0.18, 3+math.random()*3, 0.78, 0.94, 1, 1.0)
    end
    checkCone(pl.x, pl.y, angle, math.pi*0.60, 180, 1.20)
end

local function doSmashTwin()
    pl.facing        = aimAngle()
    smashTwin.cd     = smashTwin.CD
    smashTwin.state  = "first"
    smashTwin.timer  = smashTwin.FREEZE
    smashTwin.angle  = pl.facing
    smashTwinStrike(pl.facing, 1)  -- right swing
end

-- 광휘참: a luminous LANCE of light — bright thin beam with a lens-flare
-- burst at the source and a persistent ground trail for DoT. Visually a
-- "light beam" rather than a sword arc, distinguishing it from 강타/쌍섬.
local function doSmashLumin()
    pl.facing         = aimAngle()
    smashLumin.cd     = smashLumin.CD
    smashLumin.freeze = smashLumin.FREEZE
    local a = pl.facing
    -- main beam: 3 layered streaks (outer halo → mid body → bright core),
    -- centered along the forward line.
    local beamLen = 180
    local mx = pl.x + math.cos(a)*beamLen*0.5
    local my = pl.y + math.sin(a)*beamLen*0.5
    Fx.streak(mx, my, a, beamLen*0.5, 26, 0.82, 0.94, 1, 0.36)
    Fx.streak(mx, my, a, beamLen*0.5, 14, 0.92, 0.98, 1, 0.46)
    Fx.streak(mx, my, a, beamLen*0.5,  6, 1, 1, 1, 0.62)
    -- lens flare at the source: 6-pointed spark + concentric circles
    for i = 0, 5 do
        local sa = i * math.pi/3
        Fx.streak(pl.x, pl.y, sa, 56, 4, 1, 1, 1, 0.32)
    end
    Fx.swingArc(pl.x, pl.y, 32, 0, math.pi*2, 10, 1, 1, 1, 0.40)
    Fx.swingArc(pl.x, pl.y, 56, 0, math.pi*2,  5, 0.90, 0.96, 1, 0.30)
    -- bright cyan-white sparks fanning forward
    for i = 1, 22 do
        local sa = a + (math.random()-0.5)*0.7
        local sp = 220 + math.random()*340
        Fx.particle(pl.x, pl.y, math.cos(sa)*sp, math.sin(sa)*sp,
            0.18+math.random()*0.10, 3+math.random()*4, 0.92, 0.98, 1, 1.0)
    end
    Fx.flash(0.92, 0.98, 1, 0.68, 0.18); Fx.shake(16, 0.18)
    -- initial cone hit
    checkCone(pl.x, pl.y, a, math.pi*0.55, 170, 1.60)
    -- spawn light trail along the slash forward line. Cache draw geometry
    -- (center / length / angle) at spawn so the per-frame draw doesn't
    -- recompute trig from x1,y1 → x2,y2 every frame.
    local len = 170
    local x1, y1 = pl.x, pl.y
    local x2, y2 = pl.x + math.cos(a)*len, pl.y + math.sin(a)*len
    lightTrails[#lightTrails+1] = {
        x1 = x1, y1 = y1, x2 = x2, y2 = y2,
        cx = (x1 + x2) * 0.5, cy = (y1 + y2) * 0.5,
        len = len, angle = a, halfW = 44,
        t = 3.0, T = 3.0, tickT = 0.0,
    }
    -- vertical light pillar bursting at the slash impact point
    lightPillars[#lightPillars+1] = {x = x2, y = y2, t = 0.55, T = 0.55}
end

-- ── 쌍섬 갈래 자식 변형 (depth-2) ────────────────────────────────

-- 삼월참: three thin BLUE crescents (초승달) fanned across the cursor
-- direction. Each strike's moon center is recorded so we can draw a
-- 별자리 (constellation) line connecting all three after the final hit.
local function smashTripleStrike(angle, dir, step)
    local r    = 150
    local span = math.pi * 0.85
    local a1   = angle - span/2
    local a2   = angle + span/2
    Fx.bladeArc(pl.x, pl.y, r,    18, a1,        a2,        0.32, 0.55, 0.95, 0.46)
    Fx.bladeArc(pl.x, pl.y, r+12, 10, a1-0.06,   a2+0.06,   0.50, 0.78, 1.00, 0.42)
    Fx.bladeArc(pl.x, pl.y, r+24,  4, a1-0.14,   a2+0.14,   0.78, 0.92, 1.00, 0.36)
    Fx.swingArc(pl.x, pl.y, r,   a1, a2, 4, 0.55, 0.78, 1.0, 0.50)
    for i = 1, 18 do
        local sa = a1 + (a2-a1)*math.random()
        local tang = sa + math.pi/2 * dir
        local sp = 80 + math.random()*180
        Fx.particle(pl.x + math.cos(sa)*r, pl.y + math.sin(sa)*r,
            math.cos(tang)*sp, math.sin(tang)*sp,
            0.20+math.random()*0.10, 2+math.random()*2.5, 0.55, 0.78, 1.0, 1.0)
    end
    Fx.flash(0.50, 0.72, 1, 0.26, 0.10)
    Fx.shake(8, 0.12)
    -- record moon center for constellation drawing
    if step then
        smashTriple.moons = smashTriple.moons or {}
        smashTriple.moons[step] = {x = pl.x + math.cos(angle)*r,
                                   y = pl.y + math.sin(angle)*r}
    end
    checkCone(pl.x, pl.y, angle, math.pi*0.55, r+20, 1.10)
end

local function doSmashTriple()
    pl.facing          = aimAngle()
    smashTriple.cd     = smashTriple.CD
    smashTriple.state  = "first"
    smashTriple.timer  = smashTriple.FREEZE
    smashTriple.angle  = pl.facing
    smashTriple.step   = 1
    smashTriple.moons  = {}
    -- first moon at slight angular offset to the right (counter-swing dir)
    smashTripleStrike(pl.facing - 0.30, 1, 1)
end

-- 분신난무: clones rush in from far perpendicular positions and slash
-- alongside the main body. The ghost-render interpolates from a far
-- spawn point to its final swing position so it actually reads as
-- "분신들이 모여들어 동시에 베기."
local function doSmashClone()
    pl.facing         = aimAngle()
    smashClone.cd     = smashClone.CD
    smashClone.freeze = smashClone.FREEZE
    local a    = pl.facing
    local perp = a + math.pi/2
    local off  = 86
    local far  = 240  -- spawn distance for the inrush animation
    local lx = pl.x + math.cos(perp) * off
    local ly = pl.y + math.sin(perp) * off
    local rx = pl.x - math.cos(perp) * off
    local ry = pl.y - math.sin(perp) * off
    local sLx = pl.x + math.cos(perp) * far
    local sLy = pl.y + math.sin(perp) * far
    local sRx = pl.x - math.cos(perp) * far
    local sRy = pl.y - math.sin(perp) * far
    local ghostT = smashClone.FREEZE + 0.20
    cloneGhosts[#cloneGhosts+1] = {sx=sLx, sy=sLy, ex=lx, ey=ly,
                                   t=ghostT, T=ghostT, dashT=0.16}
    cloneGhosts[#cloneGhosts+1] = {sx=sRx, sy=sRy, ex=rx, ey=ry,
                                   t=ghostT, T=ghostT, dashT=0.16}
    -- 본체 베기 (white)
    Fx.bigSlashSide(pl.x, pl.y, a, 1)
    checkCone(pl.x, pl.y, a, math.pi*0.60, 180, 1.20)
    -- 좌측 분신 베기
    Fx.bigSlashSide(lx, ly, a, 1)
    checkCone(lx, ly, a, math.pi*0.55, 160, 0.80)
    -- 우측 분신 베기
    Fx.bigSlashSide(rx, ry, a, -1)
    checkCone(rx, ry, a, math.pi*0.55, 160, 0.80)
    -- ambient cyan glow tying the three slashes together
    Fx.flash(0.62, 0.92, 1, 0.34, 0.16)
    Fx.shake(14, 0.16)
end

-- 영겁참: 끊임없이 이어지는 황금색 호 — 5연참이 황금빛 검광 + 황금
-- 입자로 흘러간다. 색·이펙트가 다른 변형들과 확연히 구분된다.
local function smashEternalStrike(angle, dir)
    -- gold tapered crescent (no white core override here)
    local r    = 144
    local span = math.pi * 1.05
    local a1   = angle - span/2
    local a2   = angle + span/2
    Fx.bladeArc(pl.x, pl.y, r,    66, a1,       a2,       1.00, 0.82, 0.30, 0.42)
    Fx.bladeArc(pl.x, pl.y, r+30, 30, a1-0.10,  a2+0.10,  1.00, 0.90, 0.45, 0.36)
    Fx.bladeArc(pl.x, pl.y, r-26, 24, a1+0.10,  a2-0.10,  1.00, 0.95, 0.65, 0.32)
    -- 끊김 없는 트레일 — 중간 swingArc + tangential 황금 streak
    Fx.swingArc(pl.x, pl.y, r,    a1, a2, 6, 1.00, 0.85, 0.40, 0.50)
    local sa = angle + math.pi/2 * dir
    Fx.streak(pl.x + math.cos(sa)*36, pl.y + math.sin(sa)*36,
              sa, 100, 12, 1.00, 0.85, 0.40, 0.32)
    -- 황금 입자: arc edge tangential
    for i = 1, 24 do
        local ea   = a1 + (a2-a1)*math.random()
        local tang = ea + math.pi/2 * dir
        local sp   = 200 + math.random()*320
        Fx.particle(pl.x + math.cos(ea)*r, pl.y + math.sin(ea)*r,
            math.cos(tang)*sp, math.sin(tang)*sp,
            0.20+math.random()*0.12, 3+math.random()*3, 1.00, 0.88, 0.42, 1.0)
    end
    -- 잔불 같은 황금 작은 점 — 검을 휘두른 자리 주변에 흩뿌려짐
    for i = 1, 10 do
        local ea = angle + (math.random()-0.5)*math.pi
        Fx.particle(pl.x, pl.y, math.cos(ea)*120, math.sin(ea)*120,
            0.30, 2+math.random()*2, 1.00, 0.78, 0.30, 1.0)
    end
    -- 황금 사슬: 직전 호의 끝과 이번 호의 끝을 잇는 작은 입자 라인.
    -- 첫 스트라이크엔 prevTip이 없어 건너뜀 (loop 사이만 사슬이 보임).
    local tipX = pl.x + math.cos(sa) * 100
    local tipY = pl.y + math.sin(sa) * 100
    if smashEternal.prevTipX then
        local segs = 7
        local px0, py0 = smashEternal.prevTipX, smashEternal.prevTipY
        for s = 1, segs do
            local t = s / segs
            local lx = px0 + (tipX - px0) * t
            local ly = py0 + (tipY - py0) * t
            -- gentle outward spread
            local jt = math.random()*math.pi*2
            Fx.particle(lx, ly, math.cos(jt)*40, math.sin(jt)*40 - 25,
                0.36, 3+math.random()*2, 1.0, 0.86, 0.42, 1.0)
        end
        -- a single faint golden streak for the chain itself
        local mx = (px0 + tipX) * 0.5
        local my = (py0 + tipY) * 0.5
        local cdx, cdy = tipX - px0, tipY - py0
        local clen = math.sqrt(cdx*cdx + cdy*cdy)
        if clen > 4 then
            Fx.streak(mx, my, math.atan2(cdy, cdx), clen*0.5, 3, 1.0, 0.85, 0.40, 0.30)
        end
    end
    smashEternal.prevTipX, smashEternal.prevTipY = tipX, tipY
    Fx.flash(1.00, 0.85, 0.42, 0.34, 0.14)
    Fx.shake(12, 0.16)
    checkCone(pl.x, pl.y, angle, math.pi*0.60, 180, 0.90)
end

local function doSmashEternal()
    pl.facing            = aimAngle()
    smashEternal.cd      = smashEternal.CD
    smashEternal.state   = "first"
    smashEternal.timer   = smashEternal.FREEZE
    smashEternal.angle   = pl.facing
    smashEternal.step    = 1
    smashEternal.prevTipX = nil
    smashEternal.prevTipY = nil
    smashEternalStrike(pl.facing, 1)
end

-- ── doSmash dispatch — 가장 깊은 활성 변형이 우선. ───────────────
local function doSmash()
    if anySkillActive() then return end
    local v = activeVariantId("smash")
    if v == "triple" then
        if smashTriple.cd>0 then return end
        doSmashTriple()
    elseif v == "clone" then
        if smashClone.cd>0 then return end
        doSmashClone()
    elseif v == "eternal" then
        if smashEternal.cd>0 then return end
        doSmashEternal()
    elseif v == "stomp" then
        if smashStomp.cd>0 then return end
        doSmashStomp()
    elseif v == "twin" then
        if smashTwin.cd>0 then return end
        doSmashTwin()
    elseif v == "lumin" then
        if smashLumin.cd>0 then return end
        doSmashLumin()
    else
        if smash.cd>0 then return end
        doSmashBase()
    end
end

-- ── Skill registry & loadout ────────────────────────────────────
-- All five skills are available to learn; the player picks 4 of 5 to
-- bind to the Q / W / E / R slots via the skill menu (K).
local SKILLS = {
    {id="dash",   label="돌진",      desc="앞으로 빠르게 돌진하며 적을 베어버린다.",      col={0.30,0.72,1.00}},
    {id="xcross", label="X자 베기",  desc="앞쪽에 X자를 그리며 두 번 베어 가른다.",       col={1.00,0.70,0.18}},
    {id="spin",   label="휘두르기",  desc="주위를 두 번 360° 회전 베기로 휩쓸어버린다.", col={0.70,0.28,1.00}},
    {id="rmoon",  label="반월파",    desc="번개를 두른 반월 베기를 멀리 발사한다.",       col={0.55,0.82,1.00}},
    {id="smash",  label="강타",      desc="전방에 묵직한 횡베기를 한 번 크게 후린다.",    col={1.00,0.50,0.18}},
}
local SKILLS_BY_ID = {}
for _,s in ipairs(SKILLS) do SKILLS_BY_ID[s.id] = s end

-- Korean labels for the smash variants (used by HUD + scroll modals + stats).
-- Hoisted above first reference so functions defined further down (drawStatsMenu,
-- HUD slot-entry) can index it via upvalue capture instead of a nil global.
local SMASH_VARIANT_LABEL = {
    stomp   = "진각참", twin    = "쌍섬",   lumin   = "광휘참",
    triple  = "삼월참", clone   = "분신난무", eternal = "영겁참",
}

local loadout = {Q=nil, W=nil, E=nil, R=nil}

local function skillCd(id)
    if     id == "dash"   then return qsk.cd, qsk.CD
    elseif id == "xcross" then return wsk.cd, wsk.CD
    elseif id == "spin"   then return esk.cd, esk.CD
    elseif id == "rmoon"  then return rsk.cd, rsk.CD
    elseif id == "smash"  then
        local v = activeVariantId("smash")
        if     v == "triple"  then return smashTriple.cd,  smashTriple.CD
        elseif v == "clone"   then return smashClone.cd,   smashClone.CD
        elseif v == "eternal" then return smashEternal.cd, smashEternal.CD
        elseif v == "stomp"   then return smashStomp.cd,   smashStomp.CD
        elseif v == "twin"    then return smashTwin.cd,    smashTwin.CD
        elseif v == "lumin"   then return smashLumin.cd,   smashLumin.CD
        else                       return smash.cd,        smash.CD end
    end
    return 0, 1
end

local function assignSkill(slot, skillId)
    if slot ~= "Q" and slot ~= "W" and slot ~= "E" and slot ~= "R" then return end
    -- if the skill is already in another slot, free that slot first
    for s, id in pairs(loadout) do
        if id == skillId and s ~= slot then loadout[s] = nil end
    end
    loadout[slot] = skillId
end

local function doSkill(slot)
    local id = loadout[slot]
    if not id then return end
    if     id == "dash"   then doQ()
    elseif id == "xcross" then doW()
    elseif id == "spin"   then doE()
    elseif id == "rmoon"  then doR()
    elseif id == "smash"  then doSmash()
    end
end

-- ── Boss AI ──────────────────────────────────────────────────────
-- Numeric damage values applied to the player by various sources.
-- Centralized here so balance passes don't require chasing call sites.
local DMG = {
    enemyMelee   = 10,  -- goblin slap / lunge
    enemyArrow   = 12,  -- archer bow shot
    enemyProj    = 8,   -- generic mook orb
    -- boss damage softened across the board after playtesting felt unfair:
    -- previous values made any single mistake delete ~25% HP in a row.
    bossProj     = 10,
    bossDash     = 16,
    bossSlam     = 20,
    bossPillar   = 16,
    bossSpear    = 12,
    bossLaser    = 22,
    bossUlt      = 30,
    -- new patterns
    bossMeteor   = 22,
    bossWave     = 18,
    bossGrab     = 18,
    bossStorm    = 24,
    bossDive     = 26,
    spike        = 18,
}

local function fireBossProj(angle, speedMult, dmg, kind)
    speedMult = speedMult or 1
    -- speed scaling softened: previous (280 + phase*60) felt unreadable in
    -- phase 3. New curve (220 + phase*45) keeps phase 1 jog-dodgeable.
    local speed=(220+boss.phase*45)*speedMult
    boss.projs[#boss.projs+1]={
        x=boss.x,y=boss.y,
        vx=math.cos(angle)*speed,vy=math.sin(angle)*speed,
        size=12,life=4.0,trailT=0,
        dmg = dmg or DMG.bossProj,
        kind = kind or "orb",
        angle = angle,
    }
end

local function updateBoss(dt)
    if not boss then return end
    local b=boss

    -- Platform regen / shatter ticking. Lives in updateBoss because the
    -- platforms are populated by the boss room and only meaningful here.
    if terrain.platforms then
        for _, plt in ipairs(terrain.platforms) do
            if (plt.warnT or 0) > 0 then plt.warnT = plt.warnT - dt end
            if plt.broken and (plt.brokenT or 0) > 0 then
                plt.brokenT = plt.brokenT - dt
                if plt.brokenT <= 0 then
                    plt.broken = false
                    plt.brokenT = 0
                    Fx.flash(0.85, 0.95, 1.0, 0.18, 0.10)
                    for k = 1, 8 do
                        local ka = math.random()*math.pi*2
                        Fx.particle(plt.x+plt.w*0.5, plt.y,
                            math.cos(ka)*70, math.sin(ka)*70 - 30,
                            0.30, 3, 0.85, 0.95, 1.0, 0.85)
                    end
                end
            end
        end
    end

    -- projectiles (with optional homing steering)
    for i=#b.projs,1,-1 do
        local p=b.projs[i]
        if p.homing and not pl.dead then
            -- gentle steering toward the player; capped turn rate so the orb
            -- still has dodge windows, and a target speed it accelerates to.
            local hdx = pl.x - p.x; local hdy = pl.y - p.y
            local hd  = math.sqrt(hdx*hdx + hdy*hdy)
            if hd > 1 then
                local desVx = (hdx/hd) * (p.homeSpeed or 240)
                local desVy = (hdy/hd) * (p.homeSpeed or 240)
                local turn  = (p.homeTurn or 2.4) * dt
                p.vx = p.vx + (desVx - p.vx) * math.min(1, turn)
                p.vy = p.vy + (desVy - p.vy) * math.min(1, turn)
            end
        end
        p.x=p.x+p.vx*dt; p.y=p.y+p.vy*dt; p.life=p.life-dt
        p.trailT=p.trailT-dt
        if p.trailT<=0 then
            p.trailT=0.035
            local pr,pg,pb = 0.85, 0.12, 0.15
            if p.kind == "homing" then pr,pg,pb = 0.55, 0.20, 0.95 end
            for j=1,3 do
                local ba=math.random()*math.pi*2
                Fx.particle(p.x,p.y, math.cos(ba)*55, math.sin(ba)*55, 0.10,4,pr,pg,pb,0.85)
            end
        end
        local oob=p.x<-100 or p.x>WORLD_W+100 or p.y<-100 or p.y>WORLD_H+100
        if p.life<=0 or oob then
            table.remove(b.projs,i)
        elseif pl.invTimer<=0 and not pl.dead then
            local pdx=pl.x-p.x; local pdy=pl.y-p.y
            if math.sqrt(pdx*pdx+pdy*pdy)<pl.size+p.size then
                damagePlayer(p.dmg or DMG.bossProj, math.atan2(pdy,pdx))
                table.remove(b.projs,i)
            end
        end
    end

    -- ── Shockwaves (ground-traveling crescents) ──────────────────
    -- Spawned by the SHOCKWAVE pattern. Two crescents leave the boss to L/R
    -- and travel along GROUND_Y. They damage on contact ONLY when the
    -- player's feet are on the floor — jumping or being on a platform clears
    -- you. Updated outside the state-machine so they keep running while the
    -- boss moves on to its next pattern.
    if b.shockwaves then
        for i = #b.shockwaves, 1, -1 do
            local sw = b.shockwaves[i]
            sw.x = sw.x + sw.vx*dt
            sw.life = sw.life - dt
            if math.random() < dt*22 then
                Fx.particle(sw.x, GROUND_Y - 4,
                    sw.vx*0.4 + (math.random()-0.5)*60,
                    -180 - math.random()*140,
                    0.35, 4+math.random()*3, 0.95, 0.55, 0.30, 1.0)
            end
            if pl.invTimer<=0 and not pl.dead and not sw.hit then
                local feetOnFloor = (pl.y + pl.size) >= GROUND_Y - 6
                if feetOnFloor and math.abs(pl.x - sw.x) < 36 then
                    damagePlayer(DMG.bossWave, (sw.vx>0) and 0 or math.pi)
                    sw.hit = true
                end
            end
            if sw.life <= 0 or sw.x < -120 or sw.x > WORLD_W+120 then
                table.remove(b.shockwaves, i)
            end
        end
        if #b.shockwaves == 0 then b.shockwaves = nil end
    end

    -- ── Meteors ──────────────────────────────────────────────────
    -- Each meteor telegraphs its impact x as a red shadow on the floor,
    -- then plunges from above. Hits the player in a small radius around
    -- the impact point. Platforms above the impact x SHIELD the player
    -- so the slabs are tactical cover, not just movement options.
    if b.meteors then
        local stillBusy = false
        for _, m in ipairs(b.meteors) do
            if m.telegraphT > 0 then
                m.telegraphT = m.telegraphT - dt
                if m.telegraphT <= 0 then
                    m.falling = true
                    m.fallY = -120
                    m.fallSpeed = 980
                end
                stillBusy = true
            elseif m.falling then
                m.fallY = m.fallY + m.fallSpeed*dt
                m.fallSpeed = m.fallSpeed + 1400*dt
                stillBusy = true
                if m.fallY >= GROUND_Y - 18 then
                    m.falling = false
                    m.impactT = 0.35
                    Fx.shake(22, 0.30)
                    Fx.flash(1, 0.55, 0.30, 0.32, 0.18)
                    for k = 1, 18 do
                        local ka = math.random()*math.pi
                        local sp = 220 + math.random()*240
                        Fx.particle(m.x, GROUND_Y - 8,
                            math.cos(ka-math.pi)*sp, -math.sin(ka)*sp - 60,
                            0.50, 5+math.random()*4, 0.95, 0.45, 0.20, 1.0)
                    end
                    if pl.invTimer<=0 and not pl.dead and not m.hit then
                        -- platform shielding: any non-broken platform whose
                        -- x range covers m.x AND sits above the player blocks.
                        local sheltered = false
                        if terrain.platforms then
                            for _, plt in ipairs(terrain.platforms) do
                                if (not plt.broken) and pl.x > plt.x-12 and pl.x < plt.x+plt.w+12
                                   and plt.y < pl.y and math.abs(pl.x - m.x) < 90 then
                                    sheltered = true; break
                                end
                            end
                        end
                        if not sheltered then
                            local feetOnFloor = (pl.y + pl.size) >= GROUND_Y - 6
                            if feetOnFloor and math.abs(pl.x - m.x) < 80 then
                                damagePlayer(DMG.bossMeteor, math.atan2(pl.y - GROUND_Y, pl.x - m.x))
                                m.hit = true
                            end
                        end
                    end
                end
            elseif (m.impactT or 0) > 0 then
                m.impactT = m.impactT - dt
                stillBusy = true
            end
        end
        if not stillBusy then b.meteors = nil end
    end

    -- ── Mirror clones ────────────────────────────────────────────
    if b.mirrors then
        local stillBusy = false
        for _, mr in ipairs(b.mirrors) do
            mr.life = mr.life - dt
            if (not mr.fired) and mr.life < 1.4 then
                mr.fired = true
                local ang = math.atan2(pl.y - mr.y, pl.x - mr.x)
                b.projs[#b.projs+1] = {
                    x=mr.x, y=mr.y,
                    vx=math.cos(ang)*340, vy=math.sin(ang)*340,
                    size=10, life=2.6, trailT=0,
                    dmg=DMG.bossProj, kind="shadow", angle=ang,
                }
            end
            if mr.life > 0 then stillBusy = true end
        end
        if not stillBusy then b.mirrors = nil end
    end

    -- ── Grab arm (tracking ground reach) ─────────────────────────
    if b.grabHand then
        local g = b.grabHand
        if g.telegraphT > 0 then
            g.telegraphT = g.telegraphT - dt
            -- the hand AIM-locks at the player's x at the moment of fire,
            -- so kiting just before the lock is the counter.
            if g.telegraphT > 0.20 then g.tx = pl.x end
            if g.telegraphT <= 0 then
                g.fired = true
                g.reachT = 0.45
                Fx.shake(14, 0.18)
            end
        elseif (g.reachT or 0) > 0 then
            g.reachT = g.reachT - dt
            if not g.hit and pl.invTimer<=0 and not pl.dead then
                local feetOnFloor = (pl.y + pl.size) >= GROUND_Y - 6
                local x1, x2 = math.min(b.x, g.tx), math.max(b.x, g.tx)
                if feetOnFloor and pl.x > x1 - 30 and pl.x < x2 + 30 then
                    damagePlayer(DMG.bossGrab, math.atan2(0, g.tx - pl.x))
                    -- yank toward the boss
                    pl.vx = (b.x - pl.x) * 4
                    g.hit = true
                end
            end
            if g.reachT <= 0 then b.grabHand = nil end
        else
            b.grabHand = nil
        end
    end

    -- ── Safe-zone (storm everywhere except a small circle) ───────
    if b.safeZone then
        local sz = b.safeZone
        if sz.telegraphT > 0 then
            sz.telegraphT = sz.telegraphT - dt
            if sz.telegraphT <= 0 and not sz.fired then
                sz.fired = true
                sz.aftermath = 0.35
                Fx.flash(0.85, 0.30, 0.40, 0.32, 0.22)
                Fx.shake(24, 0.32)
                if pl.invTimer<=0 and not pl.dead then
                    local ddx = pl.x - sz.x; local ddy = pl.y - sz.y
                    if (ddx*ddx + ddy*ddy) > sz.r*sz.r then
                        damagePlayer(DMG.bossStorm, math.atan2(ddy, ddx))
                    end
                end
            end
        elseif (sz.aftermath or 0) > 0 then
            sz.aftermath = sz.aftermath - dt
        else
            b.safeZone = nil
        end
    end

    if b.dead then
        b.vx=b.vx*0.88; b.vy=0
        b.x=b.x+b.vx*dt; b.y=GROUND_Y - b.size
        b.deathTimer=b.deathTimer-dt
        if math.random()<dt*6 then
            Fx.deathBurst(b.x+(math.random()-0.5)*50, b.y+(math.random()-0.5)*50)
        end
        return
    end

    if (b.parryGlow or 0) > 0 then b.parryGlow = b.parryGlow - dt end
    if (b.rowFlash  or 0) > 0 then b.rowFlash  = b.rowFlash  - dt end
    if (b.phaseFlash or 0) > 0 then b.phaseFlash = b.phaseFlash - dt end

    -- stunned: skip AI, decay velocity, stay clamped to arena
    if (b.stun or 0) > 0 then
        b.stun = b.stun - dt
        b.vx = b.vx * 0.88
        b.vy = 0
        b.x  = math.max(b.size+90, math.min(WORLD_W-b.size-90, b.x+b.vx*dt))
        b.y  = GROUND_Y - b.size
        b.hitTimer = math.max(0, b.hitTimer-dt)
        return
    end

    local dx=pl.x-b.x; local dy=pl.y-b.y
    local dist=math.sqrt(dx*dx+dy*dy)
    local toPlayer=math.atan2(dy,dx)
    -- Horizontal-only aim. Used for movement (approach/retreat/dash) so
    -- the boss tracks the player along the ground instead of flying up
    -- at a jumping player. Projectile aiming still uses real toPlayer.
    local toPlayerH = (dx>=0) and 0 or math.pi
    b.hitTimer=math.max(0,b.hitTimer-dt)
    b.spinAngle=b.spinAngle+dt*(2.8+(b.phase-1)*1.4)
    b.timer=b.timer-dt
    -- Telepathy line decay (drawn screen-space). Stays bright until 'hold',
    -- then fades. Cleared once it has been "played" and the timer ran out
    -- so it doesn't linger forever between patterns.
    if b.telepath then
        b.telepath.t = math.max(0, b.telepath.t - dt)
        if b.telepath.t <= 0 and b.telepath.played then
            b.telepath = nil
        end
    end

    if b.state=="intro" then
        b.vx=b.vx*0.85; b.vy=b.vy*0.85
        -- Slow rumble of forks during the wind-up: scaled with how close the
        -- timer is to the reveal so the buildup intensifies.
        local rev = 1 - math.max(0, math.min(1, b.timer/1.8))
        if math.random() < dt * (4 + rev*8) then
            local a=math.random()*math.pi*2
            local r=60 + rev*60
            Fx.lightning(b.x,b.y, b.x+math.cos(a)*r, b.y+math.sin(a)*r, 0.22)
        end
        -- subtle ambient quake during the buildup (decays away post-reveal)
        if rev > 0.3 then Fx.shake(rev * 4, 0.05) end
        if b.timer<=0 then
            -- staged reveal: huge red flash, two consecutive stronger shakes,
            -- then the name in larger text. Reads as "the floor cracks open".
            Fx.flash(1, 0.05, 0.05, 0.85, 0.32)
            Fx.shake(48, 0.55)
            Fx.floatText(b.x-90, b.y-b.size-60, "어둠의 군주", 1, 0.30, 0.10, 30)
            for i = 1, 32 do
                local ba = math.random()*math.pi*2
                local sp = 200 + math.random()*420
                Fx.particle(b.x, b.y, math.cos(ba)*sp, math.sin(ba)*sp - 80,
                    0.50 + math.random()*0.25, 4+math.random()*4,
                    0.85, 0.05, 0.10, 1.0)
            end
            -- emit a fan of forks outward from the boss centre
            for i = 0, 7 do
                local fa = i * math.pi/4 + (math.random()-0.5)*0.2
                Fx.lightning(b.x, b.y, b.x+math.cos(fa)*180, b.y+math.sin(fa)*180, 0.30)
            end
            addHitStop(0.18)
            b.state="idle"; b.timer=0.8
        end

    elseif b.state=="idle" then
        b.vx=b.vx*0.82; b.vy=b.vy*0.82
        -- ── 전음 (telepathy) roll ────────────────────────────────────
        -- Phase 2+ has a chance per idle roll to deliver a voiceline-style
        -- attack. The line itself is the warning (no in-world telegraph),
        -- which puts pressure on the player to read the words and react.
        -- Cooldown so we don't spam two in a row.
        b.telepathCD = math.max(0, (b.telepathCD or 0) - dt)
        -- Phase-aware odds: phase 1 also gets the lines so the mechanic is
        -- visible early. Higher phases are noisier overall.
        local odds = (b.phase == 1) and 0.28 or 0.40
        local canTelepath = (b.telepathCD <= 0) and (math.random() < odds)
        if canTelepath then
            local pick = TELEPATHY[math.random(#TELEPATHY)]
            b.telepath = {
                text = pick.line, sub = pick.subtitle,
                t = 1.20, T = 1.20, hold = 0.45,
                color = pick.color,
                next = pick.kind, played = false,
            }
            b.telepathCD = 7.0 + math.random()*4.0
            b.state = "telepathLine"; b.timer = 1.20
            -- audio + screen flash so the line lands hard
            Sfx.play("telepath", {volume = 0.95, pitch = 0.95 + math.random()*0.10})
            Fx.flash(pick.color[1]*0.45, pick.color[2]*0.25, pick.color[3]*0.45, 0.42, 0.30)
            Fx.shake(8, 0.18)
            return
        end

        -- Ultimate trigger: once per phase, when row stack drops below 30%.
        -- Bypasses normal pattern selection; ult sets its own state/timer.
        local ultThreshold = math.max(1, math.floor((b.rowsInitial or 1) * 0.30))
        if (b.rowsLeft or 0) <= ultThreshold and b.ultFired
           and not b.ultFired[b.phase] then
            b.ultFired[b.phase] = true
            if b.phase == 1 then
                -- ult1: 검우 (sword rain). Spawns N falling-blade rune marks
                -- across the floor; each rune erupts a vertical sword strike.
                b.swordRain = {}
                local ground = WORLD_W - 160
                for i = 1, 9 do
                    -- 9 swords (down from 12) with longer staggered telegraphs.
                    -- Each rune sits ~25% of arena apart, so a calm sidestep
                    -- is enough to escape the next column.
                    local px = 80 + (ground/9)*(i-0.5) + (math.random()-0.5)*30
                    b.swordRain[i] = {
                        x = px,
                        telegraphT = 0.95 + (i-1)*0.10,
                        eruptT = 0, ERUPT_DUR = 0.30, hit = false,
                    }
                end
                Fx.flash(1, 0.35, 0.20, 0.45, 0.30)
                Fx.shake(20, 0.25)
                Fx.floatText(b.x-90, b.y-b.size-90, "▼ 검우 (劍雨)", 1, 0.40, 0.20, 28)
                b.state = "ultSwordRain"; b.timer = 3.2
            elseif b.phase == 2 then
                -- ult2: 어둠의 잠식 (creeping dark). Concentric rings of
                -- shadow projectiles emanate from the boss in 4 waves with
                -- gaps so a careful player can slip through.
                b.darkRings = {wave=0, fired=0, gap=math.random()*math.pi*2}
                Fx.flash(0.55, 0.20, 0.85, 0.55, 0.30)
                Fx.shake(22, 0.30)
                Fx.floatText(b.x-90, b.y-b.size-90, "▼ 어둠의 잠식", 0.85, 0.45, 1.00, 28)
                b.state = "ultDarkRings"; b.timer = 4.5
            else
                -- ult3: 종언의 일격. Boss telegraphs 3 cross-charges across
                -- the arena (left→right, then right→left, etc).
                b.crossDash = {step = 0, dir = 1, total = 4}
                Fx.flash(1, 0.85, 0.30, 0.65, 0.35)
                Fx.shake(28, 0.40)
                Fx.floatText(b.x-100, b.y-b.size-90, "▼ 종언의 일격", 1, 0.85, 0.30, 28)
                b.state = "ultCrossDash"; b.timer = 0.9
            end
        else
            local r = math.random()
            -- Per-phase pattern pools. Phase 1 keeps it physical; phase 2
            -- mixes in magic; phase 3 is aerial-only since the boss flies.
            local pool
            if     b.phase == 1 then
                pool = {"dash","slam","burst","pillarcast","spinShot",
                        "meteor","shockwave","mirror","grab"}
            elseif b.phase == 2 then
                pool = {"dash","slam","burst","pillarcast","spinShot",
                        "shadowSpear","teleportStrike","crossLaser",
                        "meteor","shockwave","safezone","platformShatter",
                        "swordWave","mirror","grab","homing"}
            else
                pool = {"meteor","spinShot","shadowSpear","crossLaser",
                        "swordWave","homing","safezone","platformShatter",
                        "diveBomb","aerialBarrage","mirror"}
            end
            -- range filter — long-range patterns are picked when far, short-range when near
            local pick = pool[math.random(#pool)]
            if not b.flying then
                if dist > 450 and r < 0.55 then pick = "approach" end
                if dist <= 180 and r < 0.40 then pick = "retreat" end
            end

            if pick == "approach" then
                b.state = "approach"; b.timer = 1.0 + math.random()*0.5
            elseif pick == "retreat" then
                b.state = "retreat"; b.timer = 0.6 + math.random()*0.4
            elseif pick == "burst" then
                b.state = "burst"; b.timer = 0.55
            elseif pick == "dash" then
                b.state = "windup"; b.windupKind = "dash"
                b.dashCount = 1 + (b.phase >= 2 and 1 or 0)
                b.dashAngle = toPlayer; b.timer = 0.5
            elseif pick == "slam" then
                b.state = "windup"; b.windupKind = "slam"
                b.dashAngle = toPlayer; b.timer = 0.5
            elseif pick == "doubleDash" then
                b.state = "windup"; b.windupKind = "dash"
                b.dashCount = 3
                b.dashAngle = toPlayer; b.timer = 0.4
            elseif pick == "pillarcast" then
                -- Pillars now spread evenly across the arena instead of
                -- clustering on the player. Previous behavior trapped the
                -- player in a forest of swords with no clean dodge lane.
                local cnt = 4 + (math.random() < 0.5 and 1 or 0)
                b.pillars = {}
                local lo = 280
                local hi = WORLD_W - 280
                for i = 1, cnt do
                    local px = lo + (i-0.5)*(hi-lo)/cnt + (math.random()-0.5)*40
                    b.pillars[i] = {
                        x = px, telegraphT = 1.10, eruptT = 0,
                        ERUPT_DUR = 0.35, hit = false,
                    }
                end
                b.state = "pillarcast"; b.timer = 2.0
            elseif pick == "spinShot" then
                -- Spin in place 0.6s then fire a 12-orb ring outward.
                b.spinT = 0.65; b.state = "spinShot"; b.timer = 0.65
            elseif pick == "shadowSpear" then
                -- 4 telegraphed spear lines that fire after a 1.1s warning.
                b.spears = {}
                local cnt = 4
                for i = 1, cnt do
                    -- aim at player + spread fan, lines drawn from boss out
                    local ang = math.atan2(pl.y - b.y, pl.x - b.x)
                              + (i - (cnt+1)*0.5) * 0.22
                    b.spears[i] = {angle = ang, telegraphT = 1.10, fired = false}
                end
                b.state = "shadowSpear"; b.timer = 1.5
            elseif pick == "teleportStrike" then
                -- Boss vanishes, reappears beside player after a tell, slashes.
                b.state = "telePre"; b.timer = 0.55
            elseif pick == "crossLaser" then
                -- A horizontal + vertical laser beam from the boss after warmup.
                b.state = "crossLaserPre"; b.timer = 1.20
            elseif pick == "meteor" then
                -- 5 meteors fall onto random arena x's; platforms shield.
                b.meteors = {}
                local cnt = 5
                for i = 1, cnt do
                    local mx = 220 + (i-0.5)*((WORLD_W-440)/cnt)
                                   + (math.random()-0.5)*120
                    b.meteors[i] = {
                        x = mx, telegraphT = 1.20 + math.random()*0.25,
                        falling = false, fallY = 0, fallSpeed = 0,
                        impactT = 0, hit = false,
                    }
                end
                b.state = "meteor"; b.timer = 4.5
            elseif pick == "shockwave" then
                b.state = "shockwavePre"; b.timer = 0.90
            elseif pick == "safezone" then
                -- Storm everywhere except a small safe circle. Player must
                -- move to the indicated spot before the timer runs out.
                local sx = math.max(220, math.min(WORLD_W-220,
                              pl.x + (math.random()-0.5)*240))
                local sy = pl.y
                b.safeZone = {
                    x = sx, y = sy, r = 95,
                    telegraphT = 1.6, fired = false, aftermath = 0,
                }
                b.state = "safezone"; b.timer = 2.2
            elseif pick == "platformShatter" then
                -- Pick a random non-broken platform, telegraph red, then
                -- shatter it for ~4s. If the player stands on it they fall.
                local cands = {}
                if terrain.platforms then
                    for _, plt in ipairs(terrain.platforms) do
                        if not plt.broken then cands[#cands+1] = plt end
                    end
                end
                if #cands > 0 then
                    local pick2 = cands[math.random(#cands)]
                    pick2.warnT = 1.30
                    b.shatterPlat = pick2
                    b.state = "platformShatter"; b.timer = 1.40
                else
                    b.state = "idle"; b.timer = 0.4
                end
            elseif pick == "swordWave" then
                -- Two horizontal sword waves at a low band + a high band.
                -- Low one is jumped; high one is ducked/dropped under.
                b.state = "swordWavePre"; b.timer = 1.00
            elseif pick == "mirror" then
                -- Two flickering boss-shaped clones flank the boss; each
                -- fires a single shadow orb at the player. Pure visual
                -- pressure pattern — no extra HP threat, just dodge work.
                b.mirrors = {
                    {x = math.max(120, b.x - 320), y = b.y, fired = false, life = 2.4},
                    {x = math.min(WORLD_W-120, b.x + 320), y = b.y, fired = false, life = 2.4},
                }
                b.state = "idle"; b.timer = 0.6
            elseif pick == "grab" then
                -- Telegraph a long ground-grab toward the player's x. If
                -- the player is on the floor when the hand fires, grabbed
                -- + yanked toward boss. Jumping or platforming dodges.
                b.grabHand = {
                    x = b.x, y = b.y, tx = pl.x, ty = GROUND_Y - 30,
                    telegraphT = 0.90, fired = false, hit = false,
                    reachT = 0,
                }
                b.state = "idle"; b.timer = 1.6
            elseif pick == "homing" then
                -- 3 slow purple homing orbs that chase the player for ~5s.
                for i = -1, 1 do
                    b.projs[#b.projs+1] = {
                        x = b.x, y = b.y - 40,
                        vx = math.cos(toPlayer + i*0.5) * 140,
                        vy = math.sin(toPlayer + i*0.5) * 140,
                        size = 11, life = 5.5, trailT = 0,
                        dmg = DMG.bossProj, kind = "homing",
                        angle = toPlayer, homing = true,
                        homeSpeed = 220 + b.phase*20, homeTurn = 1.8,
                    }
                end
                Fx.flash(0.55, 0.20, 0.85, 0.20, 0.12)
                b.state = "idle"; b.timer = 0.8
            elseif pick == "diveBomb" then
                -- PHASE 3: climb high, hover above player, dive bomb.
                b.flyTargetX = pl.x
                b.flyTargetY = 120
                b.state = "diveBombClimb"; b.timer = 1.2
            elseif pick == "aerialBarrage" then
                -- PHASE 3: strafe high while raining orbs in a stream.
                b.flyTargetX = math.max(280, math.min(WORLD_W-280,
                                pl.x + (math.random()-0.5)*500))
                b.flyTargetY = 200 + math.random()*60
                b.barrageT   = 0.3
                b.state = "aerialBarrage"; b.timer = 2.4
            else
                b.state = "burst"; b.timer = 0.55
            end
        end

    elseif b.state=="approach" then
        local spd=195+(b.phase-1)*55
        b.vx=b.vx*0.88+math.cos(toPlayerH)*spd*0.18
        b.vy=0
        if dist<260 or b.timer<=0 then b.state="idle"; b.timer=0.25+math.random()*0.2 end

    elseif b.state=="windup" then
        -- pre-attack tell: pull back from player + glow purple. Longer
        -- telegraph (was 0.50 → set on entry; we now READ off b.timer/0.7
        -- for the danger-rect alpha so the windup reads slower).
        local pull = 320
        b.vx = b.vx*0.86 - math.cos(b.dashAngle)*pull*dt
        b.vy = 0
        b.parryGlow = math.max(b.parryGlow or 0, 0.5)
        b.timer = b.timer - dt
        if b.timer <= 0 then
            b.dashAngle = toPlayerH  -- horizontal commit
            if b.windupKind == "dash" then
                b.state="dash"; b.timer=0.20
            else
                b.state="slam"; b.timer=0.65
            end
        end

    elseif b.state=="strafe" then
        -- side-scroll: "strafe" becomes a back-and-forth shuffle that
        -- stays roughly broadside of the player while spitting projectiles.
        b.orbitAngle = b.orbitAngle + b.orbitDir*dt*(2.2+(b.phase-1)*0.9)
        local td = 260-(b.phase==2 and 40 or 0)
        local tx = pl.x + math.cos(b.orbitAngle)*td
        b.vx = b.vx*0.88 + (tx-b.x)*0.22
        b.vy = 0
        if math.random()<dt*(1.8+(b.phase-1)) then fireBossProj(toPlayer,1) end
        if b.timer<=0 then b.state="idle"; b.timer=0.2 end

    elseif b.state=="dash" then
        local dspd=1200+(b.phase-1)*220
        b.vx=math.cos(b.dashAngle)*dspd; b.vy=0
        b.trailT=b.trailT-dt
        if b.trailT<=0 then b.trailT=0.012; Fx.afterimage(b.x,b.y,b.size,0.75,0.08,0.08) end
        if pl.invTimer<=0 and not pl.dead and dist<b.size+pl.size+8 then
            local hitAngle = math.atan2(dy,dx)
            if tryParry(math.atan2(-dy,-dx), b.x, b.y) then
                local perfect = parry.lastPerfect
                local kb = perfect and 1000 or 700
                b.vx = -math.cos(b.dashAngle)*kb
                b.vy = 0
                b.dashCount = 0
                b.state="idle"; b.timer = perfect and 0.6 or 0.4
                stunBoss(perfect and 1.6 or 1.0)
            else
                damagePlayer(DMG.bossDash, hitAngle)
                Fx.qStrike(b.x,b.y,b.dashAngle)
                b.state="idle"; b.timer=0.4; b.vx=0; b.vy=0
            end
        elseif b.timer<=0 then
            b.dashCount=b.dashCount-1
            if b.dashCount>0 then
                -- recommit horizontal direction toward whichever side the
                -- player is now on, with a small jitter for variety.
                b.dashAngle = ((pl.x>b.x) and 0 or math.pi) + (math.random()-0.5)*0.10
                b.timer=0.14
            else
                b.vx=0; b.vy=0
                -- If the dash was scheduled as part of the cross-dash ultimate,
                -- bounce back to that state to queue the next pass instead of
                -- idling (which would re-roll into a normal pattern).
                if b.crossDash then
                    b.state = "ultCrossDash"; b.timer = 0.45
                else
                    b.state="idle"; b.timer=0.5
                end
            end
        end

    elseif b.state=="burst" then
        b.vx=b.vx*0.80; b.vy=0
        if b.timer<=0 then
            -- fewer projectiles + wider spread → easier to slip between.
            local count=5+(b.phase-1)
            for i=0,count-1 do
                fireBossProj(toPlayer+(i-(count-1)/2)*(math.pi*0.22),1)
            end
            Fx.wSlash2(b.x,b.y,toPlayer); Fx.shake(16,0.22)
            b.state="retreat"; b.timer=0.7+math.random()*0.4
        end

    elseif b.state=="slam" then
        local sspd=900+(b.phase-1)*150
        b.vx=math.cos(b.dashAngle)*sspd; b.vy=0
        b.trailT=b.trailT-dt
        if b.trailT<=0 then b.trailT=0.018; Fx.afterimage(b.x,b.y,b.size,0.75,0.08,0.08) end
        if b.timer<=0 or dist<b.size+pl.size+14 then
            if dist<240 and pl.invTimer<=0 and not pl.dead and tryParry(toPlayer+math.pi, b.x, b.y) then
                local perfect = parry.lastPerfect
                local kb = perfect and 900 or 600
                b.vx = -math.cos(b.dashAngle)*kb
                b.vy = 0
                stunBoss(perfect and 1.6 or 1.0)
                b.state="idle"; b.timer = perfect and 0.8 or 0.6
            else
                Fx.swordSwing(b.x,b.y); Fx.shake(26,0.35)
                if pl.invTimer<=0 and not pl.dead and dist<240 then
                    damagePlayer(DMG.bossSlam, toPlayer)
                end
                for i=0,5 do fireBossProj(i*math.pi/3, 0.85) end
                b.vx=0; b.vy=0; b.state="idle"; b.timer=0.9
            end
        end

    elseif b.state=="retreat" then
        local spd=320+(b.phase-1)*80
        b.vx=b.vx*0.88-math.cos(toPlayerH)*spd*0.18
        b.vy=0
        if b.timer<=0 then b.state="idle"; b.timer=0.25 end

    elseif b.state=="pillarcast" then
        -- Boss anchors and chants while sword pillars rise from the ground.
        -- Each pillar telegraphs (red glow) before erupting; the eruption
        -- damages the player on contact for a short window, then fades.
        b.vx = b.vx * 0.82; b.vy = 0
        if b.pillars then
            local stillBusy = false
            for _, pp in ipairs(b.pillars) do
                if pp.telegraphT > 0 then
                    pp.telegraphT = pp.telegraphT - dt
                    if pp.telegraphT <= 0 then
                        pp.eruptT = pp.ERUPT_DUR
                        Fx.shake(10, 0.10)
                        Fx.flash(0.95, 0.20, 0.30, 0.18, 0.10)
                        for k = 1, 14 do
                            local ka = -math.pi*0.5 + (math.random()-0.5)*0.8
                            local sp = 200 + math.random()*220
                            Fx.particle(pp.x, GROUND_Y - 4,
                                math.cos(ka)*sp, math.sin(ka)*sp,
                                0.45 + math.random()*0.20,
                                4+math.random()*3,
                                0.95, 0.55, 0.65, 1.0)
                        end
                    end
                    stillBusy = true
                elseif pp.eruptT and pp.eruptT > 0 then
                    pp.eruptT = pp.eruptT - dt
                    -- damage check while erupting (vertical strip 36px wide,
                    -- 320px tall above ground line)
                    if not pp.hit and pl.invTimer<=0 and not pl.dead then
                        local dxp = math.abs(pl.x - pp.x)
                        if dxp < 26 and pl.y > GROUND_Y - 320 then
                            damagePlayer(DMG.bossPillar,
                                math.atan2(pl.y - (GROUND_Y - 80), pl.x - pp.x))
                            pp.hit = true
                        end
                    end
                    stillBusy = true
                end
            end
            if not stillBusy or b.timer <= 0 then
                b.pillars = nil
                b.state = "idle"; b.timer = 0.6
            end
        else
            b.state = "idle"; b.timer = 0.4
        end

    elseif b.state=="phaseRoar" then
        -- Brief animation between phases — boss anchors and roars while a
        -- ring of forks erupts. Keeps the player from getting blender-cut
        -- by an attack the moment a phase swaps.
        b.vx = b.vx * 0.85; b.vy = 0
        if math.random() < dt*9 then
            local a = math.random()*math.pi*2
            Fx.lightning(b.x, b.y, b.x+math.cos(a)*120, b.y+math.sin(a)*120, 0.20)
        end
        if b.timer <= 0 then
            -- Phase 3 herald: lift off the ground. Pretty obvious tell that
            -- the encounter has shifted into its desperation/aerial finale.
            if b.phase == 3 and not b.flying then
                b.flying      = true
                b.flyTargetX  = b.x
                b.flyTargetY  = 200
                Fx.flash(0.85, 0.45, 1.0, 0.35, 0.25)
                Fx.shake(34, 0.40)
                for k = 1, 22 do
                    local ka = math.random()*math.pi*2
                    Fx.particle(b.x, b.y, math.cos(ka)*220, math.sin(ka)*220 - 60,
                        0.45, 5+math.random()*3, 0.85, 0.45, 1.0, 1.0)
                end
                Fx.floatText(b.x-100, b.y-b.size-90,
                    "▲ 비상 (飛上)", 0.85, 0.55, 1.0, 26)
            end
            b.state="idle"; b.timer = 0.5
        end

    elseif b.state=="spinShot" then
        -- Spin in place, emit a tornado of red sparks, then fire a 12-orb
        -- ring outward when the spin timer expires.
        b.vx = b.vx*0.78; b.vy = 0
        b.spinAngle = b.spinAngle + dt*14
        if math.random() < dt*30 then
            local a = math.random()*math.pi*2
            Fx.particle(b.x + math.cos(a)*30, b.y + math.sin(a)*30,
                math.cos(a)*120, math.sin(a)*120 - 40,
                0.30, 4, 1, 0.25, 0.30, 1.0)
        end
        if b.timer <= 0 then
            local n = 12 + (b.phase-1)*2
            for i = 0, n-1 do
                fireBossProj(i*math.pi*2/n, 0.95, DMG.bossProj, "orb")
            end
            Fx.flash(1, 0.30, 0.30, 0.40, 0.18); Fx.shake(20, 0.22)
            b.state = "idle"; b.timer = 0.6
        end

    elseif b.state=="shadowSpear" then
        -- Telegraph 5 spear lines emanating from the boss, then on fire
        -- replace each with a fast straight projectile along the lane.
        b.vx = b.vx*0.82; b.vy = 0
        if b.spears then
            local stillBusy = false
            for _, sp in ipairs(b.spears) do
                if sp.telegraphT > 0 then
                    sp.telegraphT = sp.telegraphT - dt
                    stillBusy = true
                    if sp.telegraphT <= 0 and not sp.fired then
                        sp.fired = true
                        fireBossProj(sp.angle, 1.45, DMG.bossSpear, "spear")
                    end
                end
            end
            if not stillBusy or b.timer <= 0 then
                b.spears = nil
                b.state = "idle"; b.timer = 0.5
            end
        else
            b.state = "idle"; b.timer = 0.4
        end

    elseif b.state=="telePre" then
        -- Boss vanishes (afterimage) before reappearing next to player.
        b.vx = b.vx*0.5; b.vy = 0
        if b.timer <= dt then
            -- pick a side of the player to teleport to (within arena bounds)
            local side = (pl.x < WORLD_W*0.5) and 1 or -1
            local tx = math.max(b.size+100, math.min(WORLD_W-b.size-100,
                                pl.x + side*120))
            -- afterimage at old position
            Fx.afterimage(b.x, b.y, b.size, 0.85, 0.30, 1.00)
            b.x = tx
            b.dashAngle = (pl.x >= b.x) and 0 or math.pi
            b.parryGlow = math.max(b.parryGlow or 0, 0.40)
            b.state = "teleStrike"; b.timer = 0.40
            Fx.flash(0.85, 0.45, 1.00, 0.30, 0.14)
        end

    elseif b.state=="teleStrike" then
        -- Tell-then-slash. Player has ~0.4s to reposition or parry.
        b.vx = b.vx*0.5; b.vy = 0
        if b.timer <= 0 then
            Fx.swordSwing(b.x, b.y); Fx.shake(18, 0.20)
            local hitAngle = b.dashAngle
            if pl.invTimer<=0 and not pl.dead and dist < 200 then
                if tryParry(hitAngle + math.pi, b.x, b.y) then
                    local perfect = parry.lastPerfect
                    stunBoss(perfect and 1.4 or 0.9)
                else
                    damagePlayer(DMG.bossDash, hitAngle)
                end
            end
            b.state = "idle"; b.timer = 0.6
        end

    elseif b.state=="crossLaserPre" then
        -- Warmup with cross-shaped charge particles before the beam fires.
        b.vx = b.vx*0.6; b.vy = 0
        if math.random() < dt*40 then
            -- inward charging particles along horizontal + vertical axes
            local axis = (math.random() < 0.5) and 0 or math.pi*0.5
            local sgn  = (math.random() < 0.5) and 1 or -1
            local d = 200 + math.random()*180
            Fx.particle(b.x + math.cos(axis)*d*sgn, b.y + math.sin(axis)*d*sgn,
                -math.cos(axis)*sgn*240, -math.sin(axis)*sgn*240,
                0.25, 4, 1, 0.55, 0.95, 1.0)
        end
        if b.timer <= 0 then
            -- fire the cross beams: store as transient state for the laser
            -- frame so the draw + hitcheck know about it.
            b.crossLaserT = 0.45
            b.state = "crossLaserFire"; b.timer = 0.45
            Fx.flash(0.85, 0.45, 1.00, 0.55, 0.18)
            Fx.shake(20, 0.25)
        end

    elseif b.state=="crossLaserFire" then
        -- Damage along horizontal corridor (any pl.y is hit) and vertical
        -- corridor (any pl.x within ±26 of boss.x is hit). Player has to
        -- be in a quadrant — i.e., off the boss's row AND column.
        b.vx = 0; b.vy = 0
        b.crossLaserT = (b.crossLaserT or 0) - dt
        if pl.invTimer<=0 and not pl.dead and not b.crossLaserHit then
            local rowHit = math.abs(pl.y - b.y) < 32
            local colHit = math.abs(pl.x - b.x) < 32
            if rowHit or colHit then
                damagePlayer(DMG.bossLaser, math.atan2(pl.y - b.y, pl.x - b.x))
                b.crossLaserHit = true
            end
        end
        if b.timer <= 0 then
            b.crossLaserT = 0
            b.crossLaserHit = false
            b.state = "idle"; b.timer = 0.7
        end

    elseif b.state=="ultSwordRain" then
        -- Field-wide blade rain. Each rune ticks down its telegraph and
        -- erupts a vertical strike that damages along its column.
        b.vx = b.vx*0.5; b.vy = 0
        if b.swordRain then
            local stillBusy = false
            for _, sr in ipairs(b.swordRain) do
                if sr.telegraphT > 0 then
                    sr.telegraphT = sr.telegraphT - dt
                    if sr.telegraphT <= 0 then
                        sr.eruptT = sr.ERUPT_DUR
                        Fx.shake(8, 0.06)
                    end
                    stillBusy = true
                elseif sr.eruptT and sr.eruptT > 0 then
                    sr.eruptT = sr.eruptT - dt
                    if not sr.hit and pl.invTimer<=0 and not pl.dead then
                        if math.abs(pl.x - sr.x) < 26 and pl.y > GROUND_Y - 320 then
                            damagePlayer(DMG.bossPillar,
                                math.atan2(pl.y-(GROUND_Y-80), pl.x - sr.x))
                            sr.hit = true
                        end
                    end
                    stillBusy = true
                end
            end
            if not stillBusy or b.timer <= 0 then
                b.swordRain = nil
                b.state = "idle"; b.timer = 0.8
            end
        else
            b.state = "idle"; b.timer = 0.4
        end

    elseif b.state=="ultDarkRings" then
        -- 3 expanding rings with a wider safe gap each. Ring projectiles
        -- fired in waves; the gap rotates so the player has to keep moving.
        b.vx = b.vx*0.6; b.vy = 0
        if b.darkRings then
            b.darkRings.fireT = (b.darkRings.fireT or 0) - dt
            if b.darkRings.fireT <= 0 and b.darkRings.wave < 3 then
                b.darkRings.wave = b.darkRings.wave + 1
                b.darkRings.fireT = 1.00
                local ringN = 14
                for i = 0, ringN-1 do
                    local ang = (i/ringN)*math.pi*2 + b.darkRings.gap
                    -- skip a wider arc so the gap is reachable, not framepick
                    local diff = ((ang - b.darkRings.gap) % (math.pi*2))
                    if diff > 0.95 then
                        fireBossProj(ang, 0.78, DMG.bossProj, "shadow")
                    end
                end
                b.darkRings.gap = b.darkRings.gap + math.pi*0.55  -- rotate gap
                Fx.flash(0.55, 0.20, 0.85, 0.22, 0.10)
                Fx.shake(12, 0.12)
            end
            if b.timer <= 0 then
                b.darkRings = nil
                b.state = "idle"; b.timer = 0.8
            end
        else
            b.state = "idle"; b.timer = 0.4
        end

    elseif b.state=="ultCrossDash" then
        -- 4-pass charge across the arena. Each pass is a long telegraphed
        -- horizontal lane the player must vacate / jump.
        b.vx = b.vx*0.7; b.vy = 0
        if b.timer <= 0 and b.crossDash then
            b.crossDash.step = b.crossDash.step + 1
            if b.crossDash.step > b.crossDash.total then
                b.crossDash = nil
                b.state = "idle"; b.timer = 0.8
            else
                b.crossDash.dir = -b.crossDash.dir
                b.dashAngle = (b.crossDash.dir > 0) and 0 or math.pi
                b.dashCount = 1
                -- snap to one edge before charging
                if b.crossDash.dir > 0 then
                    b.x = math.max(b.size + 80, b.x - 200)
                else
                    b.x = math.min(WORLD_W - b.size - 80, b.x + 200)
                end
                b.state = "windup"; b.windupKind = "dash"; b.timer = 0.40
                -- queue the next pass after this dash resolves
                b._pendingUltCross = true
            end
        end

    -- ── New patterns ─────────────────────────────────────────────
    elseif b.state == "meteor" then
        -- Boss anchors with arms raised while meteor state machine ticks
        -- the rocks (handled outside, on b.meteors). When all meteors are
        -- done OR the timer expires, return to idle.
        b.vx = b.vx * 0.85; b.vy = 0
        if math.random() < dt*8 then
            local ax = math.random()*math.pi*2
            Fx.particle(b.x + math.cos(ax)*30, b.y + math.sin(ax)*30 - 20,
                math.cos(ax)*60, -120 - math.random()*120,
                0.40, 4, 0.95, 0.55, 0.30, 1.0)
        end
        if not b.meteors or b.timer <= 0 then
            b.meteors = nil
            b.state = "idle"; b.timer = 0.7
        end

    elseif b.state == "shockwavePre" then
        -- Boss winds up an overhead slam. While timer > 0, hold + glow.
        b.vx = b.vx * 0.7; b.vy = 0
        if b.timer <= 0 then
            -- spawn 2 outgoing crescents
            b.shockwaves = {
                {x = b.x, vx = -460, life = 3.0, hit = false},
                {x = b.x, vx =  460, life = 3.0, hit = false},
            }
            Fx.shake(28, 0.32)
            Fx.flash(1, 0.65, 0.30, 0.30, 0.18)
            for i = 1, 16 do
                local ka = math.random()*math.pi
                Fx.particle(b.x, GROUND_Y - 4,
                    math.cos(ka-math.pi)*220, -math.sin(ka)*200 - 60,
                    0.45, 4+math.random()*3, 0.95, 0.55, 0.30, 1.0)
            end
            b.state = "idle"; b.timer = 0.7
        end

    elseif b.state == "safezone" then
        -- Just hold while the safeZone state ticks externally.
        b.vx = b.vx * 0.85; b.vy = 0
        if not b.safeZone then
            b.state = "idle"; b.timer = 0.7
        end

    elseif b.state == "platformShatter" then
        -- Boss anchors and sparks the targeted slab. When the warning ends,
        -- the slab "breaks" for 4s; standing-on-it players fall mid-pattern.
        b.vx = b.vx * 0.8; b.vy = 0
        if b.shatterPlat and (b.shatterPlat.warnT or 0) <= 0 then
            b.shatterPlat.broken  = true
            b.shatterPlat.brokenT = 4.0
            -- knock the player off if they were standing on it
            if pl._standingPlat == b.shatterPlat then
                pl._standingPlat = nil
                pl.onGround = false
                pl.vy = 60
            end
            Fx.shake(22, 0.28)
            for k = 1, 22 do
                local ka = math.random()*math.pi*2
                Fx.particle(b.shatterPlat.x + b.shatterPlat.w*0.5, b.shatterPlat.y,
                    math.cos(ka)*200, math.sin(ka)*200,
                    0.55, 5+math.random()*3, 0.40, 0.20, 0.45, 1.0)
            end
            b.shatterPlat = nil
        end
        if b.timer <= 0 then
            b.shatterPlat = nil
            b.state = "idle"; b.timer = 0.6
        end

    elseif b.state == "swordWavePre" then
        -- Two horizontal sword waves at distinct y's. Low band lands at
        -- ~GROUND_Y-32 (jumpable). High band sits at ~GROUND_Y-260 (drop
        -- onto ground or stay on a low platform to dodge).
        b.vx = b.vx * 0.6; b.vy = 0
        if b.timer <= 0 then
            local dirSign = (pl.x >= b.x) and 1 or -1
            local lowY  = GROUND_Y - 32
            local highY = GROUND_Y - 260
            local ang = (dirSign > 0) and 0 or math.pi
            for _, yy in ipairs({lowY, highY}) do
                b.projs[#b.projs+1] = {
                    x = b.x + dirSign*60, y = yy,
                    vx = dirSign * 480, vy = 0,
                    size = 22, life = 3.4, trailT = 0,
                    dmg = DMG.bossWave, kind = "swordwave", angle = ang,
                }
            end
            Fx.swordSwing(b.x, b.y); Fx.shake(14, 0.16)
            b.state = "idle"; b.timer = 0.7
        end

    elseif b.state == "diveBombClimb" then
        -- PHASE 3 ult-style approach: rise high, then hover over player.
        if b.timer <= 0.25 then b.flyTargetX = pl.x end
        if b.timer <= 0 then
            b.diveX  = pl.x
            b.diveVy = 0
            b.state  = "diveBombPlunge"; b.timer = 1.4
            Fx.flash(1, 0.65, 0.30, 0.30, 0.18)
            Fx.shake(18, 0.20)
        end

    elseif b.state == "diveBombPlunge" then
        -- accelerate downward toward GROUND_Y. Override flying ease.
        b.diveVy = (b.diveVy or 0) + 2400 * dt
        if b.diveVy > 1900 then b.diveVy = 1900 end
        b.x = b.diveX or b.x
        b.y = b.y + b.diveVy * dt
        if b.y >= GROUND_Y - b.size then
            b.y = GROUND_Y - b.size
            -- impact: shockwave + flash
            b.shockwaves = b.shockwaves or {}
            b.shockwaves[#b.shockwaves+1] = {x = b.x, vx = -520, life = 2.6, hit = false}
            b.shockwaves[#b.shockwaves+1] = {x = b.x, vx =  520, life = 2.6, hit = false}
            if pl.invTimer<=0 and not pl.dead then
                local feetOnFloor = (pl.y + pl.size) >= GROUND_Y - 6
                if feetOnFloor and math.abs(pl.x - b.x) < 110 then
                    damagePlayer(DMG.bossDive, math.atan2(0, pl.x - b.x))
                end
            end
            Fx.shake(40, 0.45)
            Fx.flash(1, 0.55, 0.30, 0.45, 0.30)
            for k = 1, 26 do
                local ka = math.random()*math.pi
                Fx.particle(b.x, GROUND_Y - 4,
                    math.cos(ka-math.pi)*240+(math.random()-0.5)*120,
                    -math.sin(ka)*260 - 80,
                    0.55, 5+math.random()*4, 0.95, 0.55, 0.30, 1.0)
            end
            b.diveVy = 0
            b.state = "diveBombRecover"; b.timer = 0.9
        end

    elseif b.state == "diveBombRecover" then
        -- briefly grounded after the dive, then climb back into the air.
        b.vx = b.vx * 0.85
        if b.timer <= 0 then
            b.flyTargetY = 200
            b.state = "idle"; b.timer = 0.6
        end

    elseif b.state == "aerialBarrage" then
        -- Hover and strafe while shooting orbs at the player every barrageT.
        b.barrageT = (b.barrageT or 0.3) - dt
        if b.barrageT <= 0 then
            b.barrageT = 0.30
            local ang = math.atan2(pl.y - b.y, pl.x - b.x)
            fireBossProj(ang + (math.random()-0.5)*0.10, 0.95, DMG.bossProj, "shadow")
        end
        if b.timer <= 0 then
            b.state = "idle"; b.timer = 0.7
        end

    -- ── 전음 (telepathy) line + no-telegraph patterns ──────────────
    elseif b.state == "telepathLine" then
        -- Boss anchors. Glowing aura. The full-screen line is drawn from
        -- Game.draw. When the timer drops past 'hold' we begin executing
        -- the pattern — but the line stays visible during the early hits
        -- so the player gets a brief read window after it appears.
        b.vx = b.vx * 0.55; b.vy = b.vy * 0.55
        b.parryGlow = math.max(b.parryGlow or 0, 0.55)
        if b.timer <= 0 and b.telepath and not b.telepath.played then
            b.telepath.played = true
            local nx = b.telepath.next
            -- Setup per-pattern state and transition. Each branch picks
            -- its own follow-up timer.
            if nx == "tpTriSweepLR" or nx == "tpTriSweepRL" then
                local lr = (nx == "tpTriSweepLR")
                b.tpSweep = {
                    -- 3 sweeps: directions encoded as +1 (right) / -1 (left)
                    dirs   = lr and {-1, 1, -1} or {1, -1, 1},
                    step   = 0,
                    delay  = 0.0,
                    speed  = 1500 + (b.phase-1)*200,
                    yOff   = 0,
                    spawnEdge = true,  -- snap to far edge before each pass
                }
                b.state = "tpTriSweep"; b.timer = 0.05
            elseif nx == "tpPhantomDive" then
                -- Boss vanishes (afterimage), reappears 90px above player y,
                -- 360px overhead and drops straight down. Single shadow on
                -- the floor as the only floor cue. Player must move sideways
                -- — no telegraph rectangle.
                Fx.afterimage(b.x, b.y, b.size, 0.85, 0.30, 1.00)
                Fx.flash(0.45, 0.20, 0.85, 0.35, 0.20)
                b.tpDive = {
                    targetX = pl.x,
                    fallSpeed = 0,
                    impactedT = 0,
                }
                b.x = pl.x
                b.y = 60
                b.state = "tpPhantomDive"; b.timer = 1.6
            elseif nx == "tpOmenStrike" then
                -- 5 rapid invisible explosions across the floor. ~0.30s
                -- before each one a faint dust puff is the ONLY tell.
                b.tpOmens = {}
                local n = 6
                for i = 1, n do
                    b.tpOmens[i] = {
                        x = 220 + (i-1)*(WORLD_W-440)/(n-1)
                              + (math.random()-0.5)*120,
                        delay = 0.20 + (i-1)*0.28,
                        fired = false, hit = false,
                    }
                end
                b.state = "tpOmenStrike"; b.timer = 2.6
            elseif nx == "tpRingPulse" then
                -- Boss inhales then bursts a 360° wave with NO ring telegraph.
                -- Players have to back off the moment the line ends.
                b.tpRing = {fired = false, count = 18 + (b.phase-1)*4}
                b.state = "tpRingPulse"; b.timer = 0.55
            elseif nx == "tpScarBurst" then
                -- Boss dashes leaving "scars" (faint marks) along its trail
                -- which detonate ~0.6s later for big damage. The dash itself
                -- is fast + has only a flicker tell.
                b.tpScars = {}
                b.state = "tpScarBurst"; b.timer = 0.30
                b.dashAngle = (pl.x >= b.x) and 0 or math.pi
            else
                b.state = "idle"; b.timer = 0.4
            end
        end

    elseif b.state == "tpTriSweep" then
        -- 3-sweep dash chain. NO range indicator — the player double-jumps
        -- to vacate the line. Each pass: snap to opposite edge, charge.
        b.vx = b.vx * 0.6; b.vy = 0
        local s = b.tpSweep
        if s then
            s.delay = s.delay - dt
            if s.delay <= 0 then
                s.step = s.step + 1
                if s.step > #s.dirs then
                    b.tpSweep = nil
                    b.state = "idle"; b.timer = 0.7
                else
                    local dir = s.dirs[s.step]
                    -- snap boss to opposite edge so the entire room is the lane
                    if dir > 0 then
                        b.x = b.size + 90
                    else
                        b.x = WORLD_W - b.size - 90
                    end
                    b.y = GROUND_Y - b.size
                    b.dashAngle = (dir > 0) and 0 or math.pi
                    -- short anticipation flicker (no rect, just a screen flash)
                    Fx.flash(0.95, 0.30, 0.30, 0.22, 0.10)
                    Fx.shake(10, 0.10)
                    Sfx.play("swing", {volume = 0.85, pitch = 0.85})
                    b._tpActive = true
                    s.delay = 0.55
                end
            end
            if b._tpActive then
                -- charge across, leave afterimages, hit on contact
                b.vx = math.cos(b.dashAngle) * s.speed
                b.trailT = b.trailT - dt
                if b.trailT <= 0 then
                    b.trailT = 0.014
                    Fx.afterimage(b.x, b.y, b.size, 0.95, 0.20, 0.30)
                end
                if pl.invTimer <= 0 and not pl.dead
                   and math.abs(pl.x - b.x) < b.size + pl.size
                   and math.abs(pl.y - b.y) < b.size + pl.size + 4 then
                    damagePlayer(DMG.bossDash, b.dashAngle)
                    Fx.qStrike(b.x, b.y, b.dashAngle)
                end
                -- exit when boss leaves the arena along its sweep direction
                local edgeL = b.size + 90
                local edgeR = WORLD_W - b.size - 90
                if (b.dashAngle == 0 and b.x >= edgeR - 4)
                   or (b.dashAngle == math.pi and b.x <= edgeL + 4) then
                    b._tpActive = false
                    b.vx = 0
                end
            end
        end

    elseif b.state == "tpPhantomDive" then
        -- Plummet straight down. Floor shows a soft growing shadow disc as
        -- the only impact cue. Player has to move OFF that x.
        b.vx = 0
        if b.tpDive then
            b.tpDive.fallSpeed = (b.tpDive.fallSpeed or 0) + 2400 * dt
            if b.tpDive.fallSpeed > 2200 then b.tpDive.fallSpeed = 2200 end
            b.x = b.tpDive.targetX
            b.y = b.y + b.tpDive.fallSpeed * dt
            if b.y >= GROUND_Y - b.size then
                b.y = GROUND_Y - b.size
                Fx.shake(40, 0.50)
                Fx.flash(0.55, 0.15, 0.85, 0.55, 0.30)
                Sfx.play("boom", {pitch = 0.7, volume = 1.1})
                if pl.invTimer <= 0 and not pl.dead
                   and math.abs(pl.x - b.x) < 130 then
                    damagePlayer(DMG.bossDive, math.atan2(0, pl.x - b.x))
                end
                for k = 1, 28 do
                    local ka = math.random()*math.pi
                    Fx.particle(b.x, GROUND_Y - 4,
                        math.cos(ka-math.pi)*220+(math.random()-0.5)*120,
                        -math.sin(ka)*240 - 90,
                        0.55, 5+math.random()*4, 0.55, 0.20, 0.85, 1.0)
                end
                b.tpDive = nil
                b.state = "idle"; b.timer = 0.85
            end
        else
            b.state = "idle"; b.timer = 0.4
        end

    elseif b.state == "tpOmenStrike" then
        -- Detonations along the floor. Each one fires ~0.30s after a tiny
        -- dust cue. Player learns the cadence and side-hops between hits.
        b.vx = b.vx * 0.85; b.vy = 0
        if b.tpOmens then
            local stillBusy = false
            for _, om in ipairs(b.tpOmens) do
                if not om.fired then
                    stillBusy = true
                    om.delay = om.delay - dt
                    -- soft warning puff in the last 0.30s — easy to miss if
                    -- you're not paying attention; deliberate ambiguity.
                    if om.delay > 0 and om.delay < 0.30 and math.random() < dt*30 then
                        local px = om.x + (math.random()-0.5)*30
                        Fx.particle(px, GROUND_Y - 2,
                            (math.random()-0.5)*60, -90 - math.random()*60,
                            0.25, 3+math.random()*2, 0.85, 0.55, 0.20, 0.85)
                    end
                    if om.delay <= 0 then
                        om.fired = true
                        Fx.shake(18, 0.18)
                        Fx.flash(1, 0.55, 0.15, 0.35, 0.18)
                        Sfx.play("boom", {pitch = 1.05, volume = 0.85})
                        if pl.invTimer <= 0 and not pl.dead
                           and math.abs(pl.x - om.x) < 70
                           and pl.y > GROUND_Y - 80 then
                            damagePlayer(DMG.bossPillar,
                                math.atan2(pl.y - GROUND_Y, pl.x - om.x))
                        end
                        for k = 1, 18 do
                            local ka = math.random()*math.pi
                            Fx.particle(om.x, GROUND_Y - 4,
                                math.cos(ka-math.pi)*220+(math.random()-0.5)*120,
                                -math.sin(ka)*220 - 60,
                                0.45, 4+math.random()*3, 1.0, 0.55, 0.20, 1.0)
                        end
                    end
                end
            end
            if (not stillBusy) or b.timer <= 0 then
                b.tpOmens = nil
                b.state = "idle"; b.timer = 0.7
            end
        end

    elseif b.state == "tpRingPulse" then
        -- Inhale (0.55s) then a single full-circle wave. No ring outline
        -- shown; you back off when you hear the line.
        b.vx = b.vx * 0.7; b.vy = 0
        if math.random() < dt*40 then
            local a = math.random()*math.pi*2
            Fx.particle(b.x + math.cos(a)*120, b.y + math.sin(a)*120,
                -math.cos(a)*240, -math.sin(a)*240,
                0.30, 4, 0.65, 0.20, 0.95, 1.0)
        end
        if b.timer <= 0 and b.tpRing and not b.tpRing.fired then
            b.tpRing.fired = true
            local n = b.tpRing.count
            for i = 0, n-1 do
                fireBossProj(i*math.pi*2/n + math.random()*0.04, 0.95,
                             DMG.bossProj, "shadow")
            end
            Fx.flash(0.65, 0.25, 1.00, 0.55, 0.25)
            Fx.shake(22, 0.25)
            Sfx.play("roar", {volume = 0.85, pitch = 1.05})
            b.tpRing = nil
            b.state = "idle"; b.timer = 0.85
        end

    elseif b.state == "tpScarBurst" then
        -- Boss dashes once horizontally; every 60px it stamps a "scar" mark
        -- on the floor. After the dash ends, all scars detonate together.
        local s = b.tpScars
        if s and not s.dashing then
            s.dashing = true
            s.lastX = b.x
            s.spawnEvery = 70
            Fx.flash(1, 0.30, 0.30, 0.30, 0.16)
            Sfx.play("swing", {volume = 0.75, pitch = 1.10})
        end
        if s and s.dashing and not s.dashDone then
            local dspd = 1300
            b.vx = math.cos(b.dashAngle)*dspd; b.vy = 0
            b.trailT = b.trailT - dt
            if b.trailT <= 0 then
                b.trailT = 0.012
                Fx.afterimage(b.x, b.y, b.size, 0.95, 0.25, 0.30)
            end
            if math.abs(b.x - s.lastX) >= s.spawnEvery then
                s.lastX = b.x
                s[#s+1] = {x = b.x, t = 0.55, fired = false}
            end
            -- end conditions: hit a wall or 0.55s elapsed since dash start
            local edgeL = b.size + 90
            local edgeR = WORLD_W - b.size - 90
            s.dashTime = (s.dashTime or 0) + dt
            if (b.x <= edgeL+4) or (b.x >= edgeR-4) or s.dashTime >= 0.55 then
                s.dashDone = true
                b.vx = 0
            end
        end
        -- detonate scars
        if s and s.dashDone then
            local stillBusy = false
            for _, sc in ipairs(s) do
                if type(sc) == "table" then
                    if not sc.fired then
                        sc.t = sc.t - dt
                        if sc.t <= 0 then
                            sc.fired = true
                            Fx.shake(14, 0.14)
                            Fx.flash(1, 0.55, 0.20, 0.30, 0.16)
                            Sfx.play("boom", {pitch = 0.9, volume = 0.75})
                            if pl.invTimer<=0 and not pl.dead
                               and math.abs(pl.x - sc.x) < 80
                               and pl.y > GROUND_Y - 90 then
                                damagePlayer(DMG.bossPillar,
                                    math.atan2(pl.y - GROUND_Y, pl.x - sc.x))
                            end
                            for k = 1, 14 do
                                local ka = math.random()*math.pi
                                Fx.particle(sc.x, GROUND_Y - 4,
                                    math.cos(ka-math.pi)*200+(math.random()-0.5)*120,
                                    -math.sin(ka)*200 - 60,
                                    0.45, 4+math.random()*3, 1.0, 0.55, 0.20, 1.0)
                            end
                        else
                            stillBusy = true
                        end
                    end
                end
            end
            if not stillBusy then
                b.tpScars = nil
                b.state = "idle"; b.timer = 0.7
            end
        end
    end

    -- ── Ground / fly anchor ──────────────────────────────────────
    -- Phase 1+2 boss is locked to the floor like before. Phase 3 (b.flying)
    -- eases toward (b.flyTargetX, b.flyTargetY) so it can drift over the
    -- arena. The diveBomb plunge state owns its own y so we skip the ease
    -- while it's running.
    if b.state == "diveBombPlunge" then
        b.x = math.max(b.size+90, math.min(WORLD_W-b.size-90, b.x))
        b.vx = 0
    elseif b.flying then
        local tx = b.flyTargetX or b.x
        local ty = b.flyTargetY or 200
        local k = math.min(1, dt*3.4)
        b.vx = b.vx + ((tx - b.x)*3.0 - b.vx) * k
        b.vy = b.vy + ((ty - b.y)*3.0 - b.vy) * k
        b.vx = math.max(-560, math.min(560, b.vx))
        b.vy = math.max(-560, math.min(560, b.vy))
        b.x = b.x + b.vx*dt
        b.y = b.y + b.vy*dt
        b.x = math.max(b.size+90, math.min(WORLD_W-b.size-90, b.x))
        b.y = math.max(80, math.min(GROUND_Y-b.size-30, b.y))
    else
        b.x=math.max(b.size+90, math.min(WORLD_W-b.size-90, b.x+b.vx*dt))
        b.y=GROUND_Y - b.size
        b.vy=0
    end
end

-- ── Enemy projectiles (simple red orbs) ─────────────────────────
local enemyProjs = {}

local function spawnEnemyProj(ex, ey, angle, speed, kind)
    enemyProjs[#enemyProjs+1] = {
        x=ex, y=ey,
        vx=math.cos(angle)*(speed or 240),
        vy=math.sin(angle)*(speed or 240),
        angle=angle, kind=kind or "orb",
        size=(kind == "arrow") and 5 or 8,
        life=2.2, trailT=0,
        dmg = (kind == "arrow") and DMG.enemyArrow or DMG.enemyProj,
    }
end

-- ── Room loader ──────────────────────────────────────────────────
-- Side-scroll: y here is the FOOT line (typically GROUND_Y). The
-- enemy's body-center y is foot - size so its sprite (drawn centered)
-- lands with feet on the ground.
local function spawnEnemyAt(x, y, opts)
    opts = opts or {}
    local kind = opts.kind or "melee"  -- "melee" | "archer" | "brute" | "bomber" | "wraith"
    local size, speed, hp, scale
    if kind == "archer" then
        size  = opts.size or 16
        speed = opts.speed or 24      -- mostly stationary
        hp    = opts.hp or 2
        scale = opts.spriteScale or 4
    elseif kind == "brute" then
        size  = opts.size or 26
        speed = opts.speed or 36      -- slow but commits hard
        hp    = opts.hp or 7
        scale = opts.spriteScale or 5
    elseif kind == "bomber" then
        size  = opts.size or 18
        speed = opts.speed or 110     -- chases fast
        hp    = opts.hp or 2
        scale = opts.spriteScale or 4
    elseif kind == "wraith" then
        size  = opts.size or 18
        speed = opts.speed or 80      -- normal walk; teleports for the rest
        hp    = opts.hp or 3
        scale = opts.spriteScale or 4
    else  -- melee goblin (existing behavior)
        size  = opts.size or (16+math.floor(math.random()*8))
        speed = opts.speed or (44+math.random()*54)
        hp    = opts.hp or 3
        scale = opts.spriteScale or 4
    end
    local e = {
        x=x, y=y - size, vx=0, vy=0, speed=speed,
        size=size,
        hp=hp, maxHp=hp,
        hitTimer=0, dead=false, respawn=999,
        wAngle=math.random()*math.pi*2, wTimer=0,
        kind=kind,
        special=opts.special or false,
        spriteScale=scale,
        atk = {state="idle", timer=0, cd=1.0+math.random()*1.5,
               kind=nil, angle=0, parryable=false},
        parryGlow = 0,
    }
    if kind == "bomber" then
        -- internal fuse — explodes when timer drops to 0 OR on contact
        e.fuse = 4.5 + math.random()*1.5
    elseif kind == "wraith" then
        -- short cooldown between blink-teleports
        e.blinkT = 1.5 + math.random()*1.0
    end
    -- archer prefers to stay rooted; brute stays close and slams.
    e.homeX = x
    return e
end

local function clearRoomEntities()
    Fx.reset()
    enemies = {}; boss = nil; rproj = nil; enemyProjs = {}
    portals = {}; npcs = {}; hazards = {}
    game.pickups = {}; game.toasts = {}
    -- reset transient skill state
    qsk.lunging=false; qsk.cd=0
    wsk.freeze=0; wsk.cd=0; wsk.followT=0
    esk.active=false; esk.hit=0; esk.timer=0; esk.hitSet={}; esk.cd=0
    rsk.cd=0; rsk.casting=0
    dsh.active=false; dsh.cd=0
    norm.freeze=0; norm.cd=0
    smash.cd=0; smash.freeze=0
    smashStomp.cd=0; smashStomp.dashing=false; smashStomp.freeze=0; smashStomp.dashT=0
    smashTwin.cd=0; smashTwin.state="idle"; smashTwin.timer=0
    smashLumin.cd=0; smashLumin.freeze=0
    smashTriple.cd=0;  smashTriple.state="idle";  smashTriple.timer=0; smashTriple.step=0
    smashClone.cd=0;   smashClone.freeze=0
    smashEternal.cd=0; smashEternal.state="idle"; smashEternal.timer=0; smashEternal.step=0
    smashEternal.prevTipX=nil; smashEternal.prevTipY=nil
    lightTrails  = {}
    lightPillars = {}
    craters      = {}
    cloneGhosts  = {}
    tripleConst  = nil
    parry.active=false; parry.timer=0; parry.cd=0
    combo.n=0; combo.timer=0; combo.scale=1
end

-- forward declared below; loadRoom may call spawnBoss
local loadRoom

local function addPortal(x, y, target, label, palette)
    portals[#portals+1] = {
        x=x, y=y, r=42, target=target, label=label,
        palette=palette or PAL_PORTAL_BLUE,
        bobT=math.random()*math.pi*2,
    }
end

loadRoom = function(area, key, floor)
    clearRoomEntities()
    game.area    = area
    game.roomKey = key
    game.floor   = floor or game.floor
    game.cleared = false
    game.title   = (area=="dungeon" and (game.floor.."층  ") or "")..(ROOM_NAMES[key] or key)
    game.titleT  = 2.4
    game.portalCD= 0.50
    game.eventMsg= nil
    -- Default: side-scroll play mode. The dungeon "entry" key flips this
    -- into "map" mode (handled below).
    game.mode    = "play"

    -- side-scroll: world is always one-screen tall, length varies by room.
    -- The ground line (GROUND_Y) is fixed; everything walkable rests on it.
    WORLD_H = 720
    if area == "town" then
        WORLD_W = 2400
    elseif key == "boss" then
        WORLD_W = 3200
    elseif key == "entry" then
        WORLD_W = 3200
    else
        WORLD_W = 4000
    end

    -- player always spawns on the ground; entry side depends on room.
    pl.x = (area == "town") and WORLD_W*0.18 or (WORLD_W*0.10)
    pl.y = GROUND_Y - pl.size
    pl.vx, pl.vy = 0, 0
    pl.invTimer = 0.6
    pl.onGround = true
    pl.jumpsLeft = SS.MAX_JUMPS
    pl.facing = 0  -- enter facing right
    cam.x = math.max(0, math.min(WORLD_W-W, pl.x - W/2))
    cam.y = 0

    -- per-entity y so the SPRITE BOTTOM ends up on GROUND_Y. Sprites in
    -- this game are drawn centered at their entity y, so we sink the y
    -- by half the sprite's display height.
    local NPC_Y    = GROUND_Y - 16   -- SPR_NPC is 8 rows × scale 4 → 32 tall
    local PORTAL_Y = GROUND_Y - 28   -- SPR_PORTAL is 8 rows × scale 7 → 56 tall

    if area == "town" then
        genTownTerrain()
        addPortal(WORLD_W*0.85, PORTAL_Y, {area="dungeon",key="entry",floor=1},
                  "지하 던전 입구", PAL_PORTAL_PURPLE)
        npcs[#npcs+1] = {x=WORLD_W*0.36, y=NPC_Y, sprite=SPR_NPC, palette=PAL_NPC, label="여관주인"}
        npcs[#npcs+1] = {x=WORLD_W*0.46, y=NPC_Y, sprite=SPR_NPC, palette=PAL_NPC, label="떠돌이 학자"}
        npcs[#npcs+1] = {x=WORLD_W*0.60, y=NPC_Y, sprite=SPR_NPC, palette=PAL_NPC, label="대장장이"}
        npcs[#npcs+1] = {x=WORLD_W*0.74, y=NPC_Y, sprite=SPR_NPC, palette=PAL_NPC, label="문지기"}
        return
    end

    -- area == "dungeon"
    genDungeonTerrain()

    if key == "entry" then
        -- Entry no longer renders a side-scroll portal grid. We swap into
        -- map mode and render the layer-graph instead. The map persists
        -- across rooms within a floor; a new floor regenerates it.
        if (not game.map) or (game.map.floor ~= game.floor) then
            game.generateMap(game.floor)
        end
        game.mode = "map"
        game.title = (game.floor.."층  지도")
        game.titleT = 1.4
        return

    elseif key == "rest" then
        -- Campfire room: heal 30% HP on touch of the bonfire pickup, then
        -- a return portal opens. Empty otherwise.
        game.pickups[#game.pickups+1] = {
            x = WORLD_W*0.50, y = GROUND_Y - 22, r = 32,
            kind = "rest",
            taken = false, openT = 0,
            label = "모닥불에 손을 쬔다",
        }
        addPortal(WORLD_W*0.92, PORTAL_Y, {area="dungeon",key="entry"},
                  "복귀", PAL_PORTAL_PURPLE)

    elseif key == "combat" then
        -- Combat rooms mix: melee goblins, 1-2 archers, 0-1 brutes,
        -- bombers from floor 2, wraiths from floor 3. Spread along the
        -- room rather than clumped so the player has to traverse + reposition.
        local fl    = game.floor
        local nMel  = 3 + fl
        local nArch = (fl >= 1) and (1 + math.floor(fl/3)) or 0
        local nBrut = (fl >= 2) and 1 or 0
        local nBomb = (fl >= 2) and 1 + math.floor((fl-2)/2) or 0
        local nWrai = (fl >= 3) and 1 + math.floor((fl-3)/2) or 0
        local hpBuff = math.floor(fl/2)
        local span = WORLD_W * 0.55
        local startX = WORLD_W * 0.32
        for i = 1, nMel do
            local px = startX + (i-1)*(span/math.max(1, nMel)) + math.random()*40
            enemies[#enemies+1] = spawnEnemyAt(px, GROUND_Y,
                {kind="melee", hp=3+hpBuff})
        end
        for i = 1, nArch do
            -- archers anchor at back-half of the room
            local px = WORLD_W * (0.62 + (i-1)*0.10) + math.random()*30
            enemies[#enemies+1] = spawnEnemyAt(px, GROUND_Y,
                {kind="archer", hp=2+hpBuff})
        end
        for i = 1, nBrut do
            local px = WORLD_W * 0.78 + math.random()*60
            enemies[#enemies+1] = spawnEnemyAt(px, GROUND_Y,
                {kind="brute", hp=7+hpBuff*2})
        end
        for i = 1, nBomb do
            local px = WORLD_W * (0.50 + (i-1)*0.12) + math.random()*40
            enemies[#enemies+1] = spawnEnemyAt(px, GROUND_Y,
                {kind="bomber", hp=2+hpBuff})
        end
        for i = 1, nWrai do
            local px = WORLD_W * (0.40 + (i-1)*0.15) + math.random()*40
            enemies[#enemies+1] = spawnEnemyAt(px, GROUND_Y,
                {kind="wraith", hp=3+hpBuff})
        end

    elseif key == "trap" then
        -- spike strips along the floor; jump over them
        for i = 1, 6 do
            hazards[#hazards+1] = {
                x = 380 + (i-1)*(WORLD_W-760)/5 + math.random()*40,
                y = GROUND_Y - 6,
                r = 70 + math.random()*30,
                dmg = DMG.spike, t = math.random()*math.pi*2,
            }
        end
        -- 2 weak goblin sentries patrolling between the spike strips. They
        -- are squishier than combat-room melee so the trap room rewards
        -- jump-timing rather than turning into pure DPS check.
        for i = 1, 2 do
            local px = WORLD_W * (0.40 + (i-1)*0.22) + math.random()*40
            enemies[#enemies+1] = spawnEnemyAt(px, GROUND_Y,
                {kind="melee", hp=2, speed=60})
        end
        -- Treasure chest at the far end (just before the return portal).
        -- Touching it grants a normal scroll. Single use per room load.
        game.pickups[#game.pickups+1] = {
            x = WORLD_W*0.85, y = GROUND_Y - 18, r = 28,
            kind = "chest",
            reward = {id="scroll", count=1},
            rewardName = (ITEM_DEFS["scroll"] and ITEM_DEFS["scroll"].name) or "scroll",
            taken = false, openT = 0,
            label = "보물상자",
        }
        addPortal(WORLD_W*0.95, PORTAL_Y, {area="dungeon",key="entry"},
                  "복귀", PAL_PORTAL_PURPLE)

    elseif key == "merchant" then
        npcs[#npcs+1] = {x=WORLD_W*0.50, y=NPC_Y, sprite=SPR_NPC, palette=PAL_NPC, label="떠돌이 상인"}
        addPortal(WORLD_W*0.92, PORTAL_Y, {area="dungeon",key="entry"},
                  "복귀", PAL_PORTAL_PURPLE)

    elseif key == "event" then
        game.eventMsg = "오래된 제단이 있다. 닿으면 무엇이 일어날지 모른다..."
        -- Altar pickup. Rolls a random buff or debuff on touch via game.altarRoll.
        game.pickups[#game.pickups+1] = {
            x = WORLD_W*0.50, y = GROUND_Y - 36, r = 32,
            kind = "altar",
            taken = false, openT = 0,
            label = "수상한 제단",
        }
        addPortal(WORLD_W*0.92, PORTAL_Y, {area="dungeon",key="entry"},
                  "복귀", PAL_PORTAL_PURPLE)

    elseif key == "special" then
        enemies[#enemies+1] = spawnEnemyAt(WORLD_W*0.65, GROUND_Y,
            {hp=10+game.floor*3, size=26, special=true, spriteScale=6, speed=70})

    elseif key == "boss" then
        spawnBoss()
        -- Floor scaling: extra rows on phase 1 + phase 2 the deeper you go,
        -- so floor 5 has roughly +50% boss HP. Phase 3 stays compact so the
        -- desperation phase doesn't outstay its welcome.
        local fl = game.floor
        boss.rowsPerPhase = {10 + fl, 12 + math.floor(fl*1.5), 8 + math.floor(fl*0.5)}
        boss.rowsInitial  = boss.rowsPerPhase[1]
        boss.rowsLeft     = boss.rowsInitial
        -- MapleStory-style platforms: 6 jump-through slabs at varied heights
        -- across the arena. Layout is symmetric around the center so neither
        -- side gives an advantage. Heights cluster around 180 / 320 / 440 px
        -- above the floor so the player has 2nd-jump targets at every band.
        terrain.platforms = {}
        local cx = WORLD_W*0.5
        local function addPlat(x, y, w)
            terrain.platforms[#terrain.platforms+1] = {
                x=x, y=y, w=w, broken=false, brokenT=0, warnT=0,
            }
        end
        addPlat(cx-720, GROUND_Y-180, 220)   -- low-left
        addPlat(cx+500, GROUND_Y-180, 220)   -- low-right
        addPlat(cx-200, GROUND_Y-300, 400)   -- mid-center (wide)
        addPlat(cx-820, GROUND_Y-380, 200)   -- high-left
        addPlat(cx+620, GROUND_Y-380, 200)   -- high-right
        addPlat(cx-90,  GROUND_Y-470, 180)   -- top-center (perch)
    end
end

-- ── State ────────────────────────────────────────────────────────
function Game.enter()
    pl.hp=pl.maxHp; pl.dead=false; pl.deathTimer=0; pl.facing=0
    pl.onGround=true; pl.jumpsLeft=SS.MAX_JUMPS; pl.vx=0; pl.vy=0
    game.floor = 1
    -- reset run-stats whenever the game is freshly entered.
    game.stats = {perfectParries=0, scrollsUsed=0, kills=0, bossKills=0, deaths=0}
    -- starting items
    inventory = { {id="scroll", count=100}, {id="scroll2", count=100} }
    -- default skill loadout so the game is playable on first launch;
    -- the player can still rebind freely from the K menu.
    if not (loadout.Q or loadout.W or loadout.E or loadout.R) then
        loadout.Q = "dash"
        loadout.W = "xcross"
        loadout.E = "spin"
        loadout.R = "smash"
    end
    -- side-scroll uses keyboard for combat; mouse is needed for menus.
    love.mouse.setVisible(true)
    loadRoom("town", "town", 1)
end

function Game.leave()
    Fx.reset()
    love.mouse.setVisible(true)
end

-- SFX dispatch routed through `game` so Game.update doesn't have to capture
-- `Sfx` as a direct upvalue (it sits at Lua's 60-upvalue cap). Helpers
-- attached to `game` see Sfx via THEIR upvalue chain instead.
game.sfx = function(name, pitch, volume)
    Sfx.play(name, {pitch = pitch, volume = volume})
end

-- Ambient particle emitter for atmosphere. Called once per frame from
-- Game.update; spawns leaves/embers/butterflies/etc. based on current area.
-- Lives on `game` so Game.update doesn't add Fx/terrain/cam upvalues.
game._ambientT = 0
game.tickAmbient = function(dt)
    game._ambientT = (game._ambientT or 0) + dt
    -- bounds of the visible window
    local x1, x2 = cam.x - 80, cam.x + W + 80
    if terrain.kind == "town" then
        -- Drifting leaves: gentle horizontal drift + slow fall
        if math.random() < dt * 6 then
            local lx = x1 + math.random() * (x2 - x1)
            local ly = 60 + math.random() * 200
            local leafCol = math.random(3)
            local r, g, b = 0.45, 0.78, 0.30
            if leafCol == 2 then r, g, b = 1.00, 0.65, 0.30 end
            if leafCol == 3 then r, g, b = 0.95, 0.85, 0.45 end
            Fx.particle(lx, ly,
                (math.random()-0.5)*60 - 24,
                30 + math.random()*40,
                3.0 + math.random()*1.5, 3+math.random()*2,
                r, g, b, 0.85)
        end
        -- Pollen / fireflies (warm motes)
        if math.random() < dt * 8 then
            local lx = x1 + math.random() * (x2 - x1)
            local ly = GROUND_Y - 30 - math.random() * 220
            Fx.particle(lx, ly,
                (math.random()-0.5)*40,
                -10 - math.random()*30,
                2.0, 2 + math.random()*1.5,
                1.00, 0.92 + math.random()*0.08, 0.55, 0.85)
        end
        -- Distant bird silhouettes (rare): tiny dots that drift across
        if math.random() < dt * 0.7 then
            local lx = x1 - 30
            local ly = 80 + math.random() * 80
            Fx.particle(lx, ly,
                180 + math.random()*60, (math.random()-0.5)*20,
                6.0, 2, 0.10, 0.10, 0.12, 0.85)
        end
        -- Chimney smoke: emit from house chimneys (positioned via terrain.props)
        if terrain.props and math.random() < dt * 5 then
            for _, pp in ipairs(terrain.props) do
                if pp.kind == "house" and pp.x > x1 and pp.x < x2 and math.random() < 0.35 then
                    local cx = pp.x + 18
                    local cy = GROUND_Y - 110
                    Fx.particle(cx, cy,
                        (math.random()-0.5)*20 + 10,
                        -22 - math.random()*16,
                        2.5, 4 + math.random()*3,
                        0.55, 0.55, 0.55, 0.55)
                    break  -- only one chimney smoke per tick
                end
            end
        end
    elseif terrain.kind == "dungeon" then
        -- Dungeon: drifting dust motes + faint embers
        if math.random() < dt * 5 then
            local lx = x1 + math.random() * (x2 - x1)
            local ly = GROUND_Y - 20 - math.random() * 320
            Fx.particle(lx, ly,
                (math.random()-0.5)*30, (math.random()-0.5)*15,
                3.0, 2 + math.random(), 0.45, 0.40, 0.50, 0.45)
        end
        if math.random() < dt * 1.6 then
            local lx = x1 + math.random() * (x2 - x1)
            local ly = GROUND_Y - 4 - math.random() * 80
            Fx.particle(lx, ly,
                (math.random()-0.5)*30, -40 - math.random()*40,
                1.8, 3, 1.0, 0.45, 0.20, 0.85)
        end
    end
end

-- ── Roguelike layer-graph map ────────────────────────────────────
-- Generated per floor. The graph is laid out in 5 layers:
--   layer 1 = entry (single root node)
--   layers 2..4 = procedural mix of combat/elite/event/shop/treasure/rest
--   layer 5 = boss (single node)
-- Each node has .next = {indices in next layer} for connections, and a .type
-- and .visited flag. The player starts at the root; clicking any reachable
-- node loads the matching room.
game.generateMap = function(floor)
    local LAYERS    = 5
    local layers    = {}
    -- root
    layers[1] = {{type="start", x=0.50, y=0.92, next={}}}
    -- procedural middle layers
    for L = 2, LAYERS-1 do
        local nNodes = (L == 3) and 4 or 3   -- middle layer is widest
        local row = {}
        for i = 1, nNodes do
            -- Each layer biases its type pool a bit so deeper layers feel
            -- different; e.g., last middle layer skews to elites/treasure.
            local pool
            if L == 2 then
                pool = {"combat","combat","event","shop","rest","treasure"}
            elseif L == 3 then
                pool = {"combat","combat","elite","event","treasure","rest"}
            else
                pool = {"combat","elite","elite","treasure","shop","rest"}
            end
            -- ensure variety in a single layer — avoid 3 of the same type
            local pickType = pool[math.random(#pool)]
            local same = 0
            for _, prev in ipairs(row) do
                if prev.type == pickType then same = same + 1 end
            end
            if same >= 2 then
                pickType = pool[math.random(#pool)]
            end
            row[i] = {
                type = pickType,
                x    = 0.10 + (i-0.5) * (0.80 / nNodes)
                       + (math.random()-0.5)*0.04,
                y    = 0.92 - (L-1) * (0.80 / (LAYERS-1)),
                next = {},
                visited = false, locked = false,
            }
        end
        layers[L] = row
    end
    -- boss layer
    layers[LAYERS] = {{type="boss", x=0.50, y=0.10, next={}, boss=true}}

    -- connect: each node in layer L picks 1-2 neighbors in layer L+1.
    -- We force at least 1 connection from every L node and at least 1
    -- incoming connection to every L+1 node so the graph is fully reachable.
    for L = 1, LAYERS-1 do
        local cur, nxt = layers[L], layers[L+1]
        local incoming = {}
        for j = 1, #nxt do incoming[j] = 0 end
        for i, node in ipairs(cur) do
            local pickN = (L == LAYERS-1) and #nxt
                          or (1 + (math.random() < 0.45 and 1 or 0))
            -- prefer closer-x neighbors so the graph reads cleanly
            local order = {}
            for j = 1, #nxt do order[j] = j end
            table.sort(order, function(a, b)
                return math.abs(nxt[a].x - node.x) < math.abs(nxt[b].x - node.x)
            end)
            for k = 1, math.min(pickN, #order) do
                local j = order[k]
                node.next[#node.next+1] = j
                incoming[j] = incoming[j] + 1
            end
        end
        -- if any L+1 node has no incoming, connect from the closest L node
        for j = 1, #nxt do
            if incoming[j] == 0 then
                local best, bestDx = 1, 1e9
                for i = 1, #cur do
                    local dx = math.abs(cur[i].x - nxt[j].x)
                    if dx < bestDx then best, bestDx = i, dx end
                end
                cur[best].next[#cur[best].next+1] = j
                incoming[j] = incoming[j] + 1
            end
        end
    end

    game.map = {
        floor       = floor,
        layers      = layers,
        currentLayer = 1,
        currentNode  = 1,
        mapTime     = 0,
    }
    layers[1][1].visited = true
end

-- Click → reachable node? load corresponding room. Otherwise SFX cue.
game.mapClick = function(mx, my, button)
    if not game.map then return end
    if button ~= 1 then return end
    local m = game.map
    local layer = m.layers[m.currentLayer]
    local cur   = layer[m.currentNode]
    if not cur then return end
    -- Hit-test: only nodes in next layer that we are connected to.
    local nextL = m.layers[m.currentLayer + 1]
    if not nextL then return end
    -- screen layout matches game.drawMap — keep these in sync.
    local mw = W - 220
    local mh = H - 200
    local mx0 = (W - mw) * 0.5
    local my0 = (H - mh) * 0.5 + 30
    for _, idx in ipairs(cur.next) do
        local n = nextL[idx]
        if n then
            local cx = mx0 + n.x * mw
            local cy = my0 + n.y * mh
            local dx = mx - cx; local dy = my - cy
            if dx*dx + dy*dy < 30*30 then
                m.currentLayer = m.currentLayer + 1
                m.currentNode  = idx
                n.visited = true
                game.mode = "play"
                game.sfx("portal", 1.05, 0.85)
                local key = NODE_TO_KEY[n.type] or "combat"
                if n.type == "boss" then key = "boss" end
                loadRoom("dungeon", key, m.floor)
                return
            end
        end
    end
    -- click on empty area / non-reachable node
    game.sfx("ui", 0.6, 0.4)
end

game.updateMap = function(dt)
    if not game.map then game.generateMap(game.floor) end
    game.map.mapTime = (game.map.mapTime or 0) + dt
    -- track hover for highlight
    local mx, my = Screen.mouse()
    game.mapHover = nil
    local m = game.map
    local layer = m.layers[m.currentLayer]
    local cur   = layer[m.currentNode]
    local nextL = m.layers[m.currentLayer + 1]
    if not cur or not nextL then return end
    local mw = W - 220
    local mh = H - 200
    local mx0 = (W - mw) * 0.5
    local my0 = (H - mh) * 0.5 + 30
    for _, idx in ipairs(cur.next) do
        local n = nextL[idx]
        if n then
            local cx = mx0 + n.x * mw
            local cy = my0 + n.y * mh
            local dx = mx - cx; local dy = my - cy
            if dx*dx + dy*dy < 32*32 then
                game.mapHover = {layer = m.currentLayer + 1, idx = idx}
                return
            end
        end
    end
end

game.drawMap = function()
    if not game.map then game.generateMap(game.floor) end
    local m = game.map
    local time = m.mapTime or 0

    -- Atmospheric backdrop: dark cave gradient + rune glow at the edges.
    for y = 0, H, 4 do
        local t = y / H
        local r = 0.04 + t*0.02
        local g = 0.02 + t*0.02
        local b = 0.06 + t*0.06
        love.graphics.setColor(r, g, b, 1)
        love.graphics.rectangle("fill", 0, y, W, 4)
    end
    -- Drifting embers (procedural, not retained).
    for i = 0, 36 do
        local seed = i*1.7 + time*0.3
        local x = (math.sin(seed*1.3) * 0.5 + 0.5) * W
        local y = ((seed*40) % H)
        local a = 0.18 + 0.18 * math.sin(time*1.2 + i)
        love.graphics.setColor(1.0, 0.55 + 0.15*math.sin(seed), 0.20, a)
        love.graphics.circle("fill", x, H - y, 1.6)
    end

    -- Title bar
    love.graphics.setColor(0, 0, 0, 0.55)
    love.graphics.rectangle("fill", 0, 0, W, 56)
    love.graphics.setFont(Font.new(28))
    love.graphics.setColor(0.95, 0.85, 0.55, 1)
    love.graphics.printf("지하 던전 — "..m.floor.."층", 0, 14, W, "center")
    love.graphics.setFont(Font.new(14))
    love.graphics.setColor(0.65, 0.65, 0.78, 0.85)
    love.graphics.printf("진행할 방을 선택하세요  ·  ESC 마을로 돌아가기",
                         0, 42, W, "center")

    -- Layout area
    local mw = W - 220
    local mh = H - 200
    local mx0 = (W - mw) * 0.5
    local my0 = (H - mh) * 0.5 + 30

    -- Edges (parchment lines): drawn before nodes so nodes overlay.
    love.graphics.setLineWidth(2)
    for L = 1, #m.layers - 1 do
        local layer = m.layers[L]
        local nextL = m.layers[L+1]
        for _, node in ipairs(layer) do
            for _, idx in ipairs(node.next) do
                local n2 = nextL[idx]
                if n2 then
                    local x1 = mx0 + node.x * mw
                    local y1 = my0 + node.y * mh
                    local x2 = mx0 + n2.x * mw
                    local y2 = my0 + n2.y * mh
                    -- color: bright if it's a path the player just took
                    local active = (L == m.currentLayer
                                    and node == layer[m.currentNode])
                    if node.visited and n2.visited then
                        love.graphics.setColor(1.00, 0.85, 0.35, 0.85)
                    elseif active then
                        local pulse = 0.55 + 0.45*math.sin(time*3 + idx)
                        love.graphics.setColor(0.95, 0.85, 0.35, 0.40 + 0.30*pulse)
                    else
                        love.graphics.setColor(0.55, 0.45, 0.35, 0.30)
                    end
                    -- dashed vibe: draw segments
                    local dx, dy = x2-x1, y2-y1
                    local len = math.sqrt(dx*dx+dy*dy)
                    local nx, ny = dx/len, dy/len
                    local dashLen = 12
                    local gap = 8
                    local d = 0
                    while d < len do
                        local dE = math.min(d + dashLen, len)
                        love.graphics.line(x1 + nx*d, y1 + ny*d,
                                           x1 + nx*dE, y1 + ny*dE)
                        d = dE + gap
                    end
                end
            end
        end
    end
    love.graphics.setLineWidth(1)

    -- Nodes
    local cur = m.layers[m.currentLayer][m.currentNode]
    for L, layer in ipairs(m.layers) do
        for i, node in ipairs(layer) do
            local cx = mx0 + node.x * mw
            local cy = my0 + node.y * mh
            local def = NODE_TYPES[node.type]
            local reachable = false
            if cur and L == m.currentLayer + 1 then
                for _, idx in ipairs(cur.next) do
                    if idx == i then reachable = true; break end
                end
            end
            -- backing disc — bigger if reachable so it pops
            local rr = reachable and 28 or 22
            if node.visited then rr = 26 end
            -- glow halo for current/reachable
            if reachable then
                local pulse = 0.55 + 0.45*math.sin(time*4 + i)
                love.graphics.setColor((def and def.color[1] or 1)*0.7,
                                      (def and def.color[2] or 1)*0.7,
                                      (def and def.color[3] or 1)*0.7,
                                      0.20 + 0.30*pulse)
                love.graphics.circle("fill", cx, cy, rr + 14)
                love.graphics.setColor((def and def.color[1] or 1),
                                      (def and def.color[2] or 1),
                                      (def and def.color[3] or 1),
                                      0.45 + 0.30*pulse)
                love.graphics.circle("line", cx, cy, rr + 6)
            end
            -- shadow
            love.graphics.setColor(0, 0, 0, 0.65)
            love.graphics.circle("fill", cx + 2, cy + 3, rr)
            -- fill
            if node.visited then
                love.graphics.setColor(0.20, 0.18, 0.18, 1)
            elseif node.type == "start" then
                love.graphics.setColor(0.20, 0.55, 0.95, 1)
            elseif node.type == "boss" then
                love.graphics.setColor(0.55, 0.05, 0.10, 1)
            elseif reachable then
                love.graphics.setColor(0.18, 0.16, 0.22, 1)
            else
                love.graphics.setColor(0.10, 0.10, 0.14, 1)
            end
            love.graphics.circle("fill", cx, cy, rr)
            -- border
            local cr, cg, cb = 0.55, 0.55, 0.65
            if def then cr, cg, cb = def.color[1], def.color[2], def.color[3] end
            if not reachable and not node.visited and node.type ~= "start" and node.type ~= "boss" then
                cr, cg, cb = cr*0.45, cg*0.45, cb*0.45
            end
            love.graphics.setColor(cr, cg, cb, 1)
            love.graphics.setLineWidth(reachable and 3 or 2)
            love.graphics.circle("line", cx, cy, rr)
            love.graphics.setLineWidth(1)
            -- icon + label
            love.graphics.setFont(Font.new(node.type == "boss" and 30 or 22))
            love.graphics.setColor(1, 1, 1, node.visited and 0.55 or 1)
            local icon = (def and def.icon) or "•"
            if node.type == "start" then icon = "★" end
            love.graphics.printf(icon, cx - rr, cy - 14, rr*2, "center")
            -- name underneath (smaller)
            love.graphics.setFont(Font.new(11))
            local nameCol = (def and def.color) or {0.9, 0.9, 0.9}
            love.graphics.setColor(nameCol[1], nameCol[2], nameCol[3], reachable and 1 or 0.55)
            love.graphics.printf((def and def.name) or "", cx - 60, cy + rr + 6, 120, "center")
            -- visited check
            if node.visited and node ~= cur then
                love.graphics.setFont(Font.new(20))
                love.graphics.setColor(0.55, 0.95, 0.55, 0.85)
                love.graphics.printf("✓", cx - rr, cy - 14, rr*2, "center")
            end
            -- current marker arrow
            if node == cur then
                local b = 8 + math.sin(time*5)*2
                love.graphics.setColor(1, 0.95, 0.30, 1)
                love.graphics.polygon("fill",
                    cx, cy - rr - 14 - b,
                    cx - 8, cy - rr - 4 - b,
                    cx + 8, cy - rr - 4 - b)
            end
        end
    end

    -- Hover tooltip
    if game.mapHover then
        local mxh = game.mapHover
        local node = m.layers[mxh.layer][mxh.idx]
        local def  = NODE_TYPES[node.type]
        local mxs, mys = Screen.mouse()
        local tw = 220
        local th = 78
        local tx = math.min(W - tw - 12, mxs + 16)
        local ty = math.min(H - th - 12, mys + 16)
        love.graphics.setColor(0.06, 0.05, 0.10, 0.95)
        love.graphics.rectangle("fill", tx, ty, tw, th, 6, 6)
        love.graphics.setColor(def and def.color[1] or 1,
                              def and def.color[2] or 1,
                              def and def.color[3] or 1, 0.85)
        love.graphics.setLineWidth(2)
        love.graphics.rectangle("line", tx, ty, tw, th, 6, 6)
        love.graphics.setLineWidth(1)
        love.graphics.setFont(Font.new(18))
        love.graphics.setColor(1, 0.95, 0.85, 1)
        love.graphics.printf((def and def.name) or "?", tx + 8, ty + 6, tw - 16, "left")
        love.graphics.setFont(Font.new(12))
        love.graphics.setColor(0.78, 0.78, 0.85, 0.95)
        local desc = ({
            combat   = "잡몹들과 전투. 보상: 일반 두루마리.",
            elite    = "강한 정예와 전투. 보상: 빛나는 두루마리.",
            event    = "수상한 제단. 운에 맡겨라.",
            shop    = "떠돌이 상인이 있다.",
            treasure = "함정 + 보물상자.",
            rest     = "체력을 30% 회복한다.",
            boss     = "이 층의 지배자. 진행 불가.",
        })[node.type] or ""
        love.graphics.printf(desc, tx + 8, ty + 30, tw - 16, "left")
    end
end

-- Screen-space draw of the boss 전음 line. Called from Game.draw AFTER the
-- world transform pops so the text is HUD-anchored. Lives on `game` so
-- Game.draw doesn't have to capture extra locals.
game.drawTelepath = function()
    if not boss or not boss.telepath then return end
    local tp = boss.telepath
    local frac = tp.t / tp.T            -- 1 → 0 over the line lifetime
    if frac <= 0 then return end
    -- Bright while frac > hold/T, then fades down.
    local holdFrac = (tp.hold or 0) / tp.T
    local alpha
    if frac > holdFrac then
        alpha = 1.0
    else
        local k = math.max(0, frac / math.max(0.0001, holdFrac))
        alpha = k
    end
    local cx, cy = W/2, H*0.30

    -- Backing band — broad dark gradient so the line reads on any background
    local bandH = 110
    for i = 0, bandH do
        local t = i / bandH
        local edge = 1 - math.abs(0.5 - t) * 2
        local a = alpha * 0.55 * edge
        love.graphics.setColor(0.04, 0.02, 0.06, a)
        love.graphics.rectangle("fill", 0, cy - bandH*0.5 + i, W, 1)
    end

    -- Two faint glitch ghosts behind the main text (red+cyan offset)
    local r, g, b = tp.color[1], tp.color[2], tp.color[3]
    local time = love.timer.getTime()
    local jitter = (1 - alpha) * 6 + math.sin(time*40) * 1.5

    love.graphics.setFont(Font.new(48))
    local label = tp.text or ""
    local tx, ty = -W/2, -28
    -- Pulse scale: punches in slightly when first appearing, settles to 1.
    local appearK = math.min(1, (tp.T - tp.t) / 0.20)
    local sc = 1.0 + (1 - appearK) * 0.35

    love.graphics.push()
    love.graphics.translate(cx, cy)
    love.graphics.scale(sc, sc)

    -- glitch under-ghosts
    love.graphics.setColor(0.05, 0.85, 1.00, alpha*0.30)
    love.graphics.printf(label, tx + jitter, ty, W, "center")
    love.graphics.setColor(1.00, 0.10, 0.20, alpha*0.30)
    love.graphics.printf(label, tx - jitter, ty + 1, W, "center")

    -- bold black backdrop for legibility
    love.graphics.setColor(0, 0, 0, alpha*0.85)
    for ox = -2, 2 do
        for oy = -2, 2 do
            if ox ~= 0 or oy ~= 0 then
                love.graphics.printf(label, tx + ox, ty + oy, W, "center")
            end
        end
    end

    -- main text
    local glow = 0.55 + 0.45 * math.sin(time * 6)
    love.graphics.setColor(r * (0.85 + glow*0.20),
                          g * (0.85 + glow*0.20),
                          b * (0.85 + glow*0.20), alpha)
    love.graphics.printf(label, tx, ty, W, "center")

    love.graphics.pop()

    -- subtitle ([좌-우-좌] etc.) — slightly smaller, just under the line
    if tp.sub then
        love.graphics.setFont(Font.new(20))
        love.graphics.setColor(0, 0, 0, alpha*0.85)
        love.graphics.printf(tp.sub, 1, cy + 36, W, "center")
        love.graphics.setColor(r*0.9, g*0.9, b*0.9, alpha*0.85)
        love.graphics.printf(tp.sub, 0, cy + 35, W, "center")
    end

    -- corner brackets that pulse in with the line
    local bw = 220 + math.sin(time*8) * 8
    local by = cy
    love.graphics.setColor(r, g, b, alpha*0.85)
    love.graphics.setLineWidth(2)
    love.graphics.line(W/2 - bw, by - 36, W/2 - bw + 24, by - 36)
    love.graphics.line(W/2 - bw, by - 36, W/2 - bw,      by - 16)
    love.graphics.line(W/2 + bw, by + 36, W/2 + bw - 24, by + 36)
    love.graphics.line(W/2 + bw, by + 36, W/2 + bw,      by + 16)
    love.graphics.setLineWidth(1)
end

-- Jump-through platform collision. Lives on `game` so Game.update can call
-- it without referencing `terrain` / `Fx` / `SS` directly — Game.update is
-- already at Lua's 60-upvalue cap, and routing through a `game` method
-- keeps those names as upvalues of THIS function instead. Returns true if
-- the player landed on a platform this tick.
game.platformCollide = function(prevFootY, dt)
    if (pl._dropThru or 0) > 0 then
        pl._dropThru = pl._dropThru - dt
    end
    if pl.vy < 0 or not terrain.platforms or (pl._dropThru or 0) > 0 then
        return false
    end
    local foot = pl.y + pl.size
    for _, plt in ipairs(terrain.platforms) do
        if (not plt.broken) and pl.x > plt.x - 8 and pl.x < plt.x + plt.w + 8 then
            if prevFootY <= plt.y + 1 and foot >= plt.y then
                if not pl.onGround and pl.vy > 320 then
                    Fx.runDust(pl.x-10, plt.y - 2, -120, -40)
                    Fx.runDust(pl.x+10, plt.y - 2,  120, -40)
                    Sfx.play("land", {pitch = 0.95 + math.random()*0.20, volume = 0.55})
                end
                pl.y           = plt.y - pl.size
                pl.vy          = 0
                pl.onGround    = true
                pl.jumpsLeft   = SS.MAX_JUMPS
                pl._standingPlat = plt
                return true
            end
        end
    end
    return false
end

function Game.update(dt)
    if ui.open then return end  -- menu open → game paused
    -- Map mode: dungeon entry replaces the side-scroll world with a layer
    -- graph. The map updater handles hover + advance; clicks come in via
    -- Game.mousepressed → game.mapClick.
    if game.mode == "map" then
        game.updateMap(dt)
        return
    end
    -- hit-stop: brief global freeze right after damaging hits, so the
    -- impact frame stays visible and weighty before knockback resumes.
    if game.hitStop > 0 then
        game.hitStop = game.hitStop - dt
        return
    end
    if pl.dead then
        pl.deathTimer=pl.deathTimer-dt
        if pl.deathTimer<=0 then
            pl.x=WORLD_W/2; pl.y=GROUND_Y - pl.size
            pl.vx=0; pl.vy=0; pl.hp=pl.maxHp; pl.dead=false; pl.invTimer=1.8
            pl.onGround=true; pl.jumpsLeft=SS.MAX_JUMPS
        end
        updateBoss(dt); Fx.update(dt); return
    end
    pl.invTimer=math.max(0,pl.invTimer-dt)
    -- side-scroll: facing only updates when an arrow key is held.
    pl.facing=aimAngle()
    -- parry locks facing so the shield doesn't spin
    if parry.active then pl.facing = parry.angle end

    if qsk.lunging then
        pl.vx=qsk.vx; pl.vy=qsk.vy
        qsk.trailT=qsk.trailT-dt
        if qsk.trailT<=0 then qsk.trailT=0.011; Fx.trailDots(pl.x,pl.y,pl.vx,pl.vy) end
        qsk.imgT=qsk.imgT-dt
        if qsk.imgT<=0 then qsk.imgT=0.015; Fx.afterimage(pl.x,pl.y,pl.size,0.42,0.80,1.0) end
        for i,e in ipairs(enemies) do
            if not e.dead and not qsk.hitSet[i] then
                local ddx=e.x-pl.x; local ddy=e.y-pl.y
                if math.sqrt(ddx*ddx+ddy*ddy)<pl.size+e.size+7 then
                    qsk.hitSet[i]=true; qsk.hitAny=true
                    hitEnemy(e,qsk.angle,1.25); Fx.qStrike(pl.x,pl.y,qsk.angle); qsk.timer=0
                end
            end
        end
        if boss and not boss.dead and not qsk.hitSet["boss"] then
            local ddx=boss.x-pl.x; local ddy=boss.y-pl.y
            if math.sqrt(ddx*ddx+ddy*ddy)<pl.size+boss.size+7 then
                qsk.hitSet["boss"]=true; qsk.hitAny=true
                hitBoss(qsk.angle,1.25); Fx.qStrike(pl.x,pl.y,qsk.angle); qsk.timer=0
            end
        end
        qsk.timer=qsk.timer-dt
        if qsk.timer<=0 then
            qsk.lunging=false; qsk.cd=qsk.CD
            if not qsk.hitAny then Fx.qStrike(pl.x,pl.y,qsk.angle) end
        end

    elseif parry.active then
        getMovement(); pl.vx=0; pl.vy=0
        -- parry.timer/active are decremented in the cooldown block below

    elseif norm.freeze>0 then
        getMovement(); pl.vx=0; pl.vy=0
        norm.freeze=norm.freeze-dt

    elseif smash.freeze>0 then
        getMovement(); pl.vx=0; pl.vy=0
        smash.freeze=smash.freeze-dt

    elseif smashStomp.dashing then
        -- ride forward while dashing; spew an earth-tan dust trail every few
        -- frames so the dash reads as a ground-charging stomp, not just a slide.
        pl.vx = smashStomp.dvx; pl.vy = smashStomp.dvy
        smashStomp.dashT = smashStomp.dashT - dt
        smashStomp.imgT  = smashStomp.imgT  - dt
        if smashStomp.imgT <= 0 then
            smashStomp.imgT = 0.020
            Fx.afterimage(pl.x, pl.y, pl.size, 0.92, 0.74, 0.42)
            -- dust puff at feet, kicked backward
            local back = smashStomp.angle + math.pi
            for i = 1, 3 do
                local sa = back + (math.random()-0.5)*0.7
                local sp = 100 + math.random()*120
                Fx.particle(pl.x, pl.y + pl.size*0.4,
                    math.cos(sa)*sp, math.sin(sa)*sp - 30,
                    0.30, 4+math.random()*3, 0.70, 0.52, 0.28, 1.0)
            end
        end
        if smashStomp.dashT <= 0 then
            smashStomp.dashing = false
            local a = smashStomp.angle
            -- white horizontal slash
            Fx.wSlash2(pl.x, pl.y, a)
            -- earth-shattering impact: forking spider-web cracks + crater
            -- mark on the ground that lingers as a visible footprint.
            local gx, gy = pl.x, pl.y + pl.size*0.35
            local cn = 8
            for i = 1, cn do
                local ca = (i-1)/cn*math.pi*2 + (math.random()-0.5)*0.30
                local cl = 70 + math.random()*70
                local x0 = gx + math.cos(ca)*18
                local y0 = gy + math.sin(ca)*18
                Fx.streak(x0, y0, ca, cl, 3, 0.50, 0.34, 0.18, 0.40)
                -- mid-fork (smaller branch off to the side) — gives a "spider-web" feel
                local fa = ca + (math.random()<0.5 and -1 or 1) * (0.6 + math.random()*0.5)
                local fl = 22 + math.random()*30
                local fx = x0 + math.cos(ca)*cl*0.5
                local fy = y0 + math.sin(ca)*cl*0.5
                Fx.streak(fx, fy, fa, fl, 2, 0.45, 0.30, 0.18, 0.34)
                -- tiny end-fork on the main crack
                local ea = ca + (math.random()-0.5)*0.6
                local el = 14 + math.random()*16
                Fx.streak(x0 + math.cos(ca)*cl*0.95, y0 + math.sin(ca)*cl*0.95,
                          ea, el, 2, 0.40, 0.28, 0.16, 0.30)
            end
            -- 2 expanding dust rings centered at feet
            Fx.swingArc(gx, gy,  72, 0, math.pi*2, 16, 0.78, 0.58, 0.32, 0.46)
            Fx.swingArc(gx, gy, 116, 0, math.pi*2,  8, 0.62, 0.46, 0.26, 0.32)
            -- big dust cloud
            for i = 1, 30 do
                local da = math.random()*math.pi*2
                local sp = 120 + math.random()*220
                Fx.particle(gx, gy,
                    math.cos(da)*sp, math.sin(da)*sp - (60 + math.random()*70),
                    0.36, 5+math.random()*5, 0.68, 0.50, 0.26, 1.0)
            end
            -- crater scuff on the ground (lingers ~1.4s, fades)
            craters[#craters+1] = {x=gx, y=gy, t=1.4, T=1.4, r=58}
            Fx.flash(0.78, 0.62, 0.36, 0.32, 0.14)
            Fx.shake(20, 0.26)
            checkCone(pl.x, pl.y, a, math.pi*0.55, 170, 1.80)
            smashStomp.freeze = smashStomp.FREEZE
        end

    elseif smashStomp.freeze>0 then
        getMovement(); pl.vx=0; pl.vy=0
        smashStomp.freeze = smashStomp.freeze - dt

    elseif smashTwin.state ~= "idle" then
        getMovement(); pl.vx=0; pl.vy=0
        smashTwin.timer = smashTwin.timer - dt
        if smashTwin.timer <= 0 then
            local a = smashTwin.angle
            if smashTwin.state == "first" then
                smashTwin.state = "gap"
                smashTwin.timer = smashTwin.GAP
            elseif smashTwin.state == "gap" then
                -- second stroke: left swing (dir = -1) — same size as 강타
                smashTwinStrike(a, -1)
                smashTwin.state = "second"
                smashTwin.timer = smashTwin.FREEZE
            else  -- "second" finished
                smashTwin.state = "idle"
                smashTwin.timer = 0
            end
        end

    elseif smashLumin.freeze>0 then
        getMovement(); pl.vx=0; pl.vy=0
        smashLumin.freeze = smashLumin.freeze - dt

    elseif smashTriple.state ~= "idle" then
        -- 삼월참: 우→좌→우 3연속 횡베기. step은 다음에 칠 회차 번호.
        getMovement(); pl.vx=0; pl.vy=0
        smashTriple.timer = smashTriple.timer - dt
        if smashTriple.timer <= 0 then
            local a = smashTriple.angle
            if smashTriple.state == "first" or smashTriple.state == "second" then
                -- gap finished previously is rolled into FREEZE/GAP alternation.
                -- Use a tiny FSM: first/second/third are post-strike freezes;
                -- after each non-final freeze, fire next stroke + small gap.
                smashTriple.state = (smashTriple.state == "first") and "gap1" or "gap2"
                smashTriple.timer = smashTriple.GAP
            elseif smashTriple.state == "gap1" then
                -- 2nd stroke: left, moon centered straight ahead
                smashTripleStrike(a, -1, 2)
                smashTriple.step  = 2
                smashTriple.state = "second"
                smashTriple.timer = smashTriple.FREEZE
            elseif smashTriple.state == "gap2" then
                -- 3rd stroke: right, moon offset to the left side
                smashTripleStrike(a + 0.30, 1, 3)
                smashTriple.step  = 3
                smashTriple.state = "third"
                smashTriple.timer = smashTriple.FREEZE
                -- after final moon is drawn, schedule constellation lines
                if smashTriple.moons and #smashTriple.moons == 3 then
                    tripleConst = {
                        p1 = smashTriple.moons[1],
                        p2 = smashTriple.moons[2],
                        p3 = smashTriple.moons[3],
                        t = 0.75, T = 0.75,
                    }
                end
            else  -- "third" finished
                smashTriple.state = "idle"
                smashTriple.timer = 0
            end
        end

    elseif smashClone.freeze>0 then
        getMovement(); pl.vx=0; pl.vy=0
        smashClone.freeze = smashClone.freeze - dt

    elseif smashEternal.state ~= "idle" then
        -- 영겁참: 5연속 호 베기, 짧은 GAP으로 부드럽게 이어짐.
        getMovement(); pl.vx=0; pl.vy=0
        smashEternal.timer = smashEternal.timer - dt
        if smashEternal.timer <= 0 then
            local a = smashEternal.angle
            if smashEternal.state == "freeze" or smashEternal.state == "first" then
                if smashEternal.step >= 5 then
                    smashEternal.state = "idle"
                    smashEternal.timer = 0
                else
                    smashEternal.state = "gap"
                    smashEternal.timer = smashEternal.GAP
                end
            elseif smashEternal.state == "gap" then
                smashEternal.step = smashEternal.step + 1
                local dir = (smashEternal.step % 2 == 1) and 1 or -1
                smashEternalStrike(a, dir)
                smashEternal.state = "freeze"
                smashEternal.timer = smashEternal.FREEZE
            end
        end

    elseif wsk.freeze>0 then
        getMovement(); pl.vx=0; pl.vy=0
        wsk.freeze=wsk.freeze-dt
        if wsk.followT>0 then
            wsk.followT = wsk.followT - dt
            if wsk.followT<=0 then
                local fa = wsk.followAngle
                local tx, ty = wsk.followX, wsk.followY
                Fx.wSlash3Stroke(tx, ty, fa, -math.pi*0.25)
                local x1,y1,x2,y2 = wSlash3Geom(tx, ty, fa, -math.pi*0.25)
                local hs2 = {}
                checkLine(x1, y1, x2, y2, W3_HALFW, 1.10, hs2)
            end
        end

    elseif esk.active then
        getMovement(); pl.vx=0; pl.vy=0
        esk.timer=esk.timer-dt
        if esk.timer<=0 then
            esk.hit=esk.hit+1
            if esk.hit==1 then
                Fx.swordSwing(pl.x,pl.y); checkRadius(pl.x,pl.y,60,205,1.0,esk.hitSet); esk.timer=0.22
            elseif esk.hit==2 then
                Fx.swordSwing(pl.x,pl.y); checkRadius(pl.x,pl.y,60,225,1.2)
                esk.active=false; esk.cd=esk.CD
            end
        end

    elseif dsh.active then
        pl.vx=dsh.vx; pl.vy=dsh.vy
        dsh.timer=dsh.timer-dt
        if dsh.timer<=0 then dsh.active=false end
        dsh.imgT=dsh.imgT-dt
        if dsh.imgT<=0 then dsh.imgT=0.022; Fx.afterimage(pl.x,pl.y,pl.size,0.18,0.70,1.0) end

    elseif rsk.casting>0 then
        getMovement(); pl.vx=0; pl.vy=0
        rsk.casting=rsk.casting-dt

    else
        local mvx,mvy=getMovement(); pl.vx=mvx*pl.speed
        -- (vy is governed by gravity below — never overwritten in free move)
        if mvx ~= 0 and pl.onGround then
            pl.dustT = pl.dustT - dt
            if pl.dustT <= 0 then
                pl.dustT = 0.055
                Fx.runDust(pl.x, pl.y + pl.size*0.5, pl.vx, 0)
            end
        else
            pl.dustT = 0
        end
    end

    -- ── Gravity & ground collision ────────────────────────────────
    -- Gravity is suppressed during horizontal-lunge skills so they
    -- track in a straight line through the air (like a hover-dash).
    -- Everything else — idle, walking, attack-freeze, parry — is still
    -- subject to gravity, which is what gives jumps + falls weight.
    local airborne = not (qsk.lunging or smashStomp.dashing or dsh.active)
    if airborne then
        pl.vy = pl.vy + SS.GRAVITY * dt
        if pl.vy > SS.FALL_CAP then pl.vy = SS.FALL_CAP end
    end

    local prevFootY = pl._prevFootY or (pl.y + pl.size)
    pl.x = math.max(pl.size, math.min(WORLD_W-pl.size, pl.x + pl.vx*dt))
    pl.y = pl.y + pl.vy*dt
    -- pl.y is body-center; feet sit pl.size below. Ground when feet ≥ GROUND_Y.
    -- Platform collision is delegated to game.platformCollide so the local
    -- `terrain` table doesn't need to be an upvalue of Game.update — it's
    -- already at Lua's 60-upvalue cap.
    local landedOnPlat = game.platformCollide(prevFootY, dt)
    if not landedOnPlat and pl.y + pl.size >= GROUND_Y then
        if not pl.onGround and pl.vy > 320 then
            Fx.runDust(pl.x-10, GROUND_Y - 2, -120, -40)
            Fx.runDust(pl.x+10, GROUND_Y - 2,  120, -40)
            game.sfx("land", 0.85 + math.random()*0.20, 0.55)
        end
        pl.y = GROUND_Y - pl.size
        pl.vy = 0
        pl.onGround = true
        pl.jumpsLeft = SS.MAX_JUMPS
        pl._standingPlat = nil
    elseif not landedOnPlat then
        pl.onGround = false
        pl._standingPlat = nil
    end
    pl._prevFootY = pl.y + pl.size
    if pl.y < pl.size then
        pl.y = pl.size
        if pl.vy < 0 then pl.vy = 0 end
    end

    -- camera: smooth horizontal follow with look-ahead toward facing.
    -- Look-ahead lets the player see ~120px more into the room they're
    -- moving into — important on a 1280-wide camera since otherwise an
    -- enemy attack from offscreen telegraphs late.
    local lookOffset = math.cos(pl.facing) * 120
    if cam._look == nil then cam._look = lookOffset end
    cam._look = cam._look + (lookOffset - cam._look) * math.min(1, dt*4)
    local tcx = math.max(0, math.min(WORLD_W-W, pl.x + cam._look - W/2))
    local tcy = math.max(0, math.min(WORLD_H-H, 0))
    cam.x = cam.x + (tcx-cam.x)*math.min(1, dt*8)
    cam.y = cam.y + (tcy-cam.y)*math.min(1, dt*4)

    norm.cd=math.max(0,norm.cd-dt); qsk.cd=math.max(0,qsk.cd-dt)
    norm.window=math.max(0,norm.window-dt)
    if norm.window<=0 and norm.freeze<=0 then norm.step=0 end
    wsk.cd=math.max(0,wsk.cd-dt);   esk.cd=math.max(0,esk.cd-dt)
    dsh.cd=math.max(0,dsh.cd-dt);   smash.cd=math.max(0,smash.cd-dt)
    smashStomp.cd   = math.max(0, smashStomp.cd   - dt)
    smashTwin.cd    = math.max(0, smashTwin.cd    - dt)
    smashLumin.cd   = math.max(0, smashLumin.cd   - dt)
    smashTriple.cd  = math.max(0, smashTriple.cd  - dt)
    smashClone.cd   = math.max(0, smashClone.cd   - dt)
    smashEternal.cd = math.max(0, smashEternal.cd - dt)
    -- light trails (광휘참): tick DoT every 0.30s for 3s, then expire.
    -- Swap-pop removal avoids the O(n) shift of table.remove. Pass nil for
    -- the hitSet so checkLine doesn't dedupe — the trail damages each tick.
    do
        local n = #lightTrails
        local i = 1
        while i <= n do
            local lt = lightTrails[i]
            lt.t     = lt.t     - dt
            lt.tickT = lt.tickT - dt
            if lt.tickT <= 0 then
                lt.tickT = 0.30
                checkLine(lt.x1, lt.y1, lt.x2, lt.y2, lt.halfW, 0.50, nil)
            end
            if lt.t <= 0 then
                lightTrails[i] = lightTrails[n]; lightTrails[n] = nil; n = n - 1
            else
                i = i + 1
            end
        end
    end
    -- clone ghosts (분신난무): tick down lifetime, swap-pop on expire
    do
        local n = #cloneGhosts
        local i = 1
        while i <= n do
            local g = cloneGhosts[i]
            g.t = g.t - dt
            if g.t <= 0 then
                cloneGhosts[i] = cloneGhosts[n]; cloneGhosts[n] = nil; n = n - 1
            else
                i = i + 1
            end
        end
    end
    -- light pillars (광휘참 임팩트 빛기둥)
    do
        local n = #lightPillars
        local i = 1
        while i <= n do
            local p = lightPillars[i]
            p.t = p.t - dt
            if p.t <= 0 then
                lightPillars[i] = lightPillars[n]; lightPillars[n] = nil; n = n - 1
            else
                i = i + 1
            end
        end
    end
    -- craters (진각참 지면 자국)
    do
        local n = #craters
        local i = 1
        while i <= n do
            local c = craters[i]
            c.t = c.t - dt
            if c.t <= 0 then
                craters[i] = craters[n]; craters[n] = nil; n = n - 1
            else
                i = i + 1
            end
        end
    end
    -- 삼월참 별자리 연결선
    if tripleConst then
        tripleConst.t = tripleConst.t - dt
        if tripleConst.t <= 0 then tripleConst = nil end
    end
    parry.cd=math.max(0,parry.cd-dt)
    if parry.active then
        parry.timer = parry.timer - dt
        if parry.timer <= 0 then parry.active=false end
    end

    -- Ambient atmospheric particles (leaves, embers, motes). Routed via
    -- a `game` helper so Game.update doesn't have to capture cam/terrain
    -- as additional upvalues.
    game.tickAmbient(dt)

    -- ── Room: hazards / clear conditions / portals ───────────────
    game.titleT  = math.max(0, game.titleT - dt)
    game.portalCD= math.max(0, game.portalCD - dt)

    -- hazard ticks
    if #hazards > 0 then
        for _,hz in ipairs(hazards) do
            hz.t = hz.t + dt
            local dx=pl.x-hz.x; local dy=pl.y-hz.y
            if math.sqrt(dx*dx+dy*dy) < hz.r and pl.invTimer<=0 then
                damagePlayer(hz.dmg, math.atan2(dy,dx))
            end
        end
    end

    -- pickups: chests open on touch, push the reward into inventory + a toast.
    -- The chest stays drawn briefly afterwards in an "open" state so the player
    -- visually confirms they grabbed the loot.
    for _,pk in ipairs(game.pickups) do
        if pk.openT and pk.openT > 0 then pk.openT = pk.openT - dt end
        if not pk.taken then
            local dx = pl.x - pk.x; local dy = pl.y - pk.y
            if dx*dx + dy*dy < (pk.r + pl.size)^2 then
                pk.taken = true
                pk.openT = 1.6
                if pk.kind == "rest" then
                    -- Campfire heal: restore 30% of max HP, capped to max.
                    local heal = math.floor(pl.maxHp * 0.30)
                    pl.hp = math.min(pl.maxHp, pl.hp + heal)
                    game.toasts[#game.toasts+1] = {
                        text = "체력 +"..heal.." 회복!",
                        r=0.55, g=1, b=0.65, t=2.4, T=2.4,
                    }
                    -- Mark room cleared so the return portal is the only thing
                    -- left to do (already added on load). Saving the flag also
                    -- prevents the boss-room post-cleared cleanup branches.
                    game.cleared = true
                elseif pk.kind == "altar" then
                    -- Altar rolls and applies a random buff/debuff in one go;
                    -- the helper pushes its own toast describing the outcome.
                    game.altarRoll()
                elseif pk.reward then
                    -- Routed through `game.grant` (set up below) so this loop
                    -- doesn't have to capture _grantInventory as a separate
                    -- upvalue — Game.update is at Lua's 60-upvalue cap.
                    game.grant(pk.reward.id, pk.reward.count or 1)
                    -- Pickup pre-stamps the display name on creation so this
                    -- inner update loop doesn't have to capture ITEM_DEFS as
                    -- another upvalue (Game.update is at Lua's 60-upvalue cap).
                    game.toasts[#game.toasts+1] = {
                        text = "획득: "..(pk.rewardName or pk.reward.id)..
                               " ×"..(pk.reward.count or 1),
                        r=1, g=0.95, b=0.55, t=2.4, T=2.4,
                    }
                end
                Fx.flash(1, 0.92, 0.45, 0.30, 0.18)
                Fx.shake(8, 0.12)
                game.sfx("pickup", 1.0, 0.85)
                for i = 1, 18 do
                    local ba = math.random()*math.pi*2
                    local sp = 100 + math.random()*220
                    Fx.particle(pk.x, pk.y, math.cos(ba)*sp, math.sin(ba)*sp - 80,
                        0.45, 4+math.random()*3, 1.0, 0.85, 0.30, 1.0)
                end
            end
        end
    end

    -- clear-conditions for combat / special / boss rooms
    if not game.cleared and game.area == "dungeon" then
        if game.roomKey == "combat" or game.roomKey == "special" then
            local alive = false
            for _,e in ipairs(enemies) do if not e.dead then alive=true; break end end
            if not alive and #enemies>0 then
                game.cleared = true
                addPortal(WORLD_W*0.92, GROUND_Y - 12, {area="dungeon",key="entry"},
                          "복귀", PAL_PORTAL_PURPLE)
                Fx.flash(0.5,1,0.5,0.30,0.4)
                -- special rooms drop a 빛나는 스크롤 (better odds for the elite
                -- fight); plain combat rooms drop a regular scroll. The chest
                -- spawns near the room center so the player has to walk back
                -- past the danger to claim it.
                local isSpecial = (game.roomKey == "special")
                -- Names resolved through `game._itemNames` (set up at file scope)
                -- so this branch doesn't have to capture ITEM_DEFS as another
                -- upvalue — Game.update is at Lua's 60-upvalue cap.
                local rewardId = isSpecial and "scroll2" or "scroll"
                game.pickups[#game.pickups+1] = {
                    x = WORLD_W*0.55, y = GROUND_Y - 18, r = 28,
                    kind = "chest",
                    reward = {id = rewardId, count = 1},
                    rewardName = (game._itemNames and game._itemNames[rewardId]) or rewardId,
                    taken = false, openT = 0,
                    label = isSpecial and "엘리트의 보상" or "보물상자",
                }
                game.toasts[#game.toasts+1] = {
                    text="방 클리어! 복귀 포탈이 열렸다",
                    r=0.65, g=1, b=0.65, t=2.4, T=2.4,
                }
            end
        elseif game.roomKey == "boss" then
            if boss and boss.dead and boss.deathTimer<=2.5 then
                game.cleared = true
                addPortal(WORLD_W*0.60, GROUND_Y - 12, {area="dungeon",key="entry",floor=game.floor+1},
                          (game.floor+1).."층으로", PAL_PORTAL_GOLD)
                addPortal(WORLD_W*0.40, GROUND_Y - 12, {area="town",key="town"},
                          "마을 귀환", PAL_PORTAL_PURPLE)
            end
        end
    end

    -- portal collisions (after cooldown so we don't immediately retransition)
    if game.portalCD<=0 then
        for _,p in ipairs(portals) do
            local dx=p.x-pl.x; local dy=p.y-pl.y
            if dx*dx+dy*dy < (p.r+pl.size)*(p.r+pl.size) then
                local tg = p.target
                Fx.flash(0.6,0.8,1,0.40,0.18)
                game.sfx("portal", 1.0, 0.75)
                loadRoom(tg.area, tg.key, tg.floor or game.floor)
                return
            end
        end
    end

    -- portal bob animation
    for _,p in ipairs(portals) do p.bobT = p.bobT + dt*3.0 end

    -- toast lifetime — drop expired entries so the bottom-of-screen stack
    -- doesn't grow unbounded. Each toast fades in/out via remaining-life.
    do
        local list = game.toasts
        local n = #list
        local i = 1
        while i <= n do
            list[i].t = list[i].t - dt
            if list[i].t <= 0 then
                list[i] = list[n]; list[n] = nil; n = n - 1
            else
                i = i + 1
            end
        end
    end

    if combo.timer>0 then
        combo.timer=combo.timer-dt
        combo.scale=1+(combo.scale-1)*math.max(0,1-dt*15)
        if combo.timer<=0 then combo.n=0 end
    end

    for _,e in ipairs(enemies) do
        if e.dead then
            e.respawn=e.respawn-dt
        else
            if e.hitTimer>0 then e.hitTimer=e.hitTimer-dt end
            if (e.parryGlow or 0) > 0 then e.parryGlow = e.parryGlow - dt end

            local edx = pl.x-e.x; local edy = pl.y-e.y
            local edist = math.sqrt(edx*edx+edy*edy)
            local toPl = math.atan2(edy, edx)
            local atk = e.atk

            -- ── Bomber: kamikaze charger ──
            -- Sprints toward the player. Detonates on contact OR when its
            -- internal fuse hits 0. Detonation does AOE damage and self-kill.
            if e.kind == "bomber" and not e.dead then
                e.fuse = (e.fuse or 4) - dt
                local sgn = (pl.x > e.x) and 1 or -1
                e.vx = e.vx*0.86 + sgn * 280 * dt
                e.vy = 0
                -- pulse spawn ember every few frames
                if math.random() < dt*30 then
                    Fx.particle(e.x + (math.random()-0.5)*10,
                        e.y - e.size*0.6, (math.random()-0.5)*40,
                        -40 - math.random()*40, 0.40, 3,
                        1.0, 0.55 + math.random()*0.30, 0.20, 1.0)
                end
                local explode = (e.fuse <= 0) or (edist < pl.size + e.size + 4)
                if explode then
                    e.dead = true; e.respawn = 2.2
                    game.stats.kills = game.stats.kills + 1
                    Fx.shake(28, 0.32)
                    Fx.flash(1, 0.55, 0.20, 0.45, 0.25)
                    game.sfx("boom", 0.95, 1.0)
                    for k = 1, 28 do
                        local ka = math.random()*math.pi*2
                        Fx.particle(e.x, e.y - e.size*0.5,
                            math.cos(ka)*220, math.sin(ka)*220 - 80,
                            0.55, 5+math.random()*4, 1.0, 0.55, 0.20, 1.0)
                    end
                    if pl.invTimer <= 0 and not pl.dead and edist < 100 then
                        damagePlayer(18, toPl)
                    end
                end
                -- e.x/e.y advance is the unconditional block after this chain
            -- ── Wraith: blink-assassin ──
            -- Walks toward the player. Periodically vanishes (afterimage) and
            -- reappears just behind them, immediately swinging.
            elseif e.kind == "wraith" and not e.dead then
                e.blinkT = (e.blinkT or 1.5) - dt
                if e.blinkT <= 0 then
                    -- teleport to the opposite side of the player
                    local side = (pl.x < WORLD_W*0.5) and 1 or -1
                    Fx.afterimage(e.x, e.y, e.size, 0.85, 0.30, 1.00)
                    e.x = math.max(e.size, math.min(WORLD_W-e.size,
                                    pl.x + side * (40 + math.random()*40)))
                    e.blinkT = 2.0 + math.random()*1.5
                    -- queue an immediate lunge
                    atk.state = "telegraph"; atk.kind = "lunge"; atk.parryable = true
                    atk.angle = (pl.x > e.x) and 0 or math.pi
                    atk.timer = 0.30
                    atk.maxTimer = 0.30
                    e.parryGlow = 0.55
                    game.sfx("swing", 1.30, 0.65)
                else
                    -- glide toward player on the floor
                    local sgn = (pl.x > e.x) and 1 or -1
                    e.vx = e.vx*0.86 + sgn * 160 * dt
                    e.vy = 0
                    -- shadow trail
                    if math.random() < dt*8 then
                        Fx.particle(e.x + (math.random()-0.5)*10,
                            e.y - e.size*0.5, (math.random()-0.5)*30,
                            -10 - math.random()*30, 0.40, 3,
                            0.45, 0.20, 0.85, 0.85)
                    end
                end
            elseif atk.state == "idle" then
                -- per-kind idle movement
                if e.kind == "archer" then
                    -- archer stays near home; only retreats if player gets close
                    local toHome = (e.homeX or e.x) - e.x
                    e.vx = e.vx*0.86 + toHome*0.6*dt
                    if edist < 140 then
                        -- back-pedal away from player along the ground
                        local back = (pl.x > e.x) and -1 or 1
                        e.vx = e.vx + back * 220 * dt
                    end
                    e.vy = 0
                elseif e.kind == "brute" then
                    -- brute trudges toward player slowly
                    local sgn = (pl.x > e.x) and 1 or -1
                    local acc = e.speed*0.06*60
                    e.vx = e.vx*0.92 + sgn*acc*dt
                    e.vy = 0
                else
                    -- melee goblin: existing wander
                    e.wTimer = e.wTimer - dt
                    if e.wTimer <= 0 then
                        e.wTimer = 0.65+math.random()*0.9
                        e.wAngle = toPl + (math.random()-0.5)*math.pi*0.85
                    end
                    local acc = e.speed*0.08*60
                    e.vx = e.vx*0.90 + math.cos(e.wAngle)*acc*dt
                    e.vy = e.vy*0.90 + math.sin(e.wAngle)*acc*dt
                end
                -- decide to attack
                atk.cd = atk.cd - dt
                local detectRange = (e.kind == "archer") and 700 or 460
                if atk.cd<=0 and edist<detectRange and not pl.dead then
                    atk.angle = toPl
                    if e.kind == "archer" then
                        atk.kind = "shoot"
                        atk.parryable = false
                        atk.state = "telegraph"
                        atk.timer = 0.6
                    elseif e.kind == "brute" then
                        atk.kind = "lunge"
                        atk.parryable = true
                        atk.state = "telegraph"
                        atk.timer = 0.75
                        e.parryGlow = 0.75
                    else
                        if edist < 70 then
                            atk.kind = "melee"
                        else
                            local roll = math.random()
                            if roll < 0.55 then atk.kind = "lunge" else atk.kind = "shoot" end
                        end
                        atk.parryable = (atk.kind == "lunge")
                        atk.state = "telegraph"
                        atk.timer = atk.parryable and 0.5 or 0.35
                        if atk.parryable then e.parryGlow = 0.5 end
                    end
                    -- Remember the full windup so the danger-rect telegraph can
                    -- show the right progress fraction even when each kind uses
                    -- a different telegraph duration.
                    atk.maxTimer = atk.timer
                end

            elseif atk.state == "telegraph" then
                if atk.parryable then
                    -- pull back from player + keep glowing
                    local pull = 220
                    e.vx = e.vx*0.84 - math.cos(atk.angle)*pull*dt
                    e.vy = e.vy*0.84 - math.sin(atk.angle)*pull*dt
                    e.parryGlow = math.max(e.parryGlow or 0, 0.5)
                else
                    e.vx = e.vx*0.78; e.vy = e.vy*0.78
                end
                atk.timer = atk.timer - dt
                if atk.timer <= 0 then
                    -- side-scroll: lunges/melee commit to horizontal facing.
                    -- Only ranged "shoot" keeps the real angle so projectiles
                    -- can fire upward at a jumping player.
                    if atk.kind == "shoot" then
                        atk.angle = toPl
                    else
                        atk.angle = (pl.x > e.x) and 0 or math.pi
                    end
                    if atk.kind == "lunge" then
                        atk.state = "lunge"; atk.timer = 0.32
                        local lspd = 520
                        e.vx = math.cos(atk.angle)*lspd
                        e.vy = 0
                        Fx.streak(e.x, e.y, atk.angle, 30, 6, 1, 0.4, 0.4, 0.16)
                    elseif atk.kind == "shoot" then
                        if e.kind == "archer" then
                            -- 2-arrow split volley, faster and longer-living
                            spawnEnemyProj(e.x, e.y - 6, atk.angle - 0.08, 360, "arrow")
                            spawnEnemyProj(e.x, e.y - 6, atk.angle + 0.08, 360, "arrow")
                        else
                            for k = -1, 1 do
                                spawnEnemyProj(e.x, e.y, atk.angle + k*0.18, 240)
                            end
                        end
                        Fx.flash(0.95, 0.30, 0.30, 0.15, 0.06)
                        atk.state = "recover"; atk.timer = 0.5
                    else  -- melee
                        if edist < 80 then
                            local sx = e.x + math.cos(atk.angle)*22
                            local sy = e.y + math.sin(atk.angle)*22
                            Fx.streak(sx, sy, atk.angle, 40, 9, 1, 0.4, 0.20, 0.18)
                            Fx.shake(5, 0.06)
                            if pl.invTimer<=0 and not pl.dead then
                                -- literal (DMG table not captured by Game.update —
                                -- it's at Lua's 60-upvalue cap; see project memory).
                                damagePlayer(10, atk.angle)
                            end
                        end
                        atk.state = "recover"; atk.timer = 0.4
                    end
                end

            elseif atk.state == "lunge" then
                atk.timer = atk.timer - dt
                -- collision with player → parry check, else damage
                if pl.invTimer<=0 and not pl.dead and edist < pl.size+e.size+4 then
                    if tryParry(atk.angle+math.pi, e.x, e.y) then
                        local perfect = parry.lastPerfect
                        local kb = perfect and 600 or 380
                        e.vx = -math.cos(atk.angle)*kb
                        e.vy = -math.sin(atk.angle)*kb
                        -- perfect parry stuns the goblin in place much longer
                        atk.state = "recover"
                        atk.timer = perfect and 2.0 or 1.2
                    else
                        -- brutes hit harder than goblins. Literals avoid having
                        -- to capture DMG as another upvalue in Game.update.
                        local d = (e.kind == "brute") and 16 or 10
                        damagePlayer(d, toPl)
                        e.vx = e.vx*0.4; e.vy = e.vy*0.4
                        atk.state = "recover"; atk.timer = 0.5
                    end
                elseif atk.timer <= 0 then
                    e.vx = e.vx*0.6; e.vy = e.vy*0.6
                    atk.state = "recover"; atk.timer = 0.35
                end

            elseif atk.state == "recover" then
                e.vx = e.vx * 0.85; e.vy = e.vy * 0.85
                atk.timer = atk.timer - dt
                if atk.timer <= 0 then
                    atk.state = "idle"
                    atk.cd = 1.4 + math.random()*1.4
                end
            end

            e.x = math.max(e.size, math.min(WORLD_W-e.size, e.x+e.vx*dt))
            -- ground lock — enemies don't jump or fly in side-scroll
            e.y  = GROUND_Y - e.size
            e.vy = 0
        end
    end

    -- enemy projectiles
    for i = #enemyProjs, 1, -1 do
        local p = enemyProjs[i]
        p.x = p.x + p.vx*dt; p.y = p.y + p.vy*dt
        p.life = p.life - dt
        p.trailT = p.trailT - dt
        if p.trailT <= 0 then
            p.trailT = 0.05
            local ba = math.random()*math.pi*2
            if p.kind == "arrow" then
                -- amber dust trailing the arrow's flight
                Fx.particle(p.x, p.y, math.cos(ba)*30, math.sin(ba)*30,
                    0.12, 2, 0.95, 0.78, 0.30, 0.85)
            else
                Fx.particle(p.x, p.y, math.cos(ba)*40, math.sin(ba)*40,
                    0.10, 3, 0.85, 0.30, 0.18, 0.85)
            end
        end
        local oob = p.x<-50 or p.x>WORLD_W+50 or p.y<-50 or p.y>WORLD_H+50
        if p.life<=0 or oob then
            table.remove(enemyProjs, i)
        elseif pl.invTimer<=0 and not pl.dead then
            local pdx = pl.x-p.x; local pdy = pl.y-p.y
            if math.sqrt(pdx*pdx+pdy*pdy) < pl.size+p.size then
                -- literal fallback (DMG table not an upvalue in Game.update)
                damagePlayer(p.dmg or 8, math.atan2(pdy, pdx))
                table.remove(enemyProjs, i)
            end
        end
    end

    rsk.cd=math.max(0,rsk.cd-dt)
    if rproj then
        rproj.x=rproj.x+rproj.vx*dt; rproj.y=rproj.y+rproj.vy*dt
        rproj.dist=rproj.dist+RSPEED*dt
        rproj.trailT=rproj.trailT-dt
        if rproj.trailT<=0 then
            rproj.trailT=0.030
            for j=1,5 do
                local ba=math.random()*math.pi*2
                Fx.particle(rproj.x,rproj.y,math.cos(ba)*90,math.sin(ba)*90,0.09,3,0.60,0.82,1,1.0)
            end
            -- crescent blade trail ghost — fades behind the projectile
            local ts=math.pi*0.95
            Fx.bladeArc(rproj.x,rproj.y,62,66,rproj.angle-ts/2,rproj.angle+ts/2,0.72,0.90,1,0.18)
            Fx.bladeArc(rproj.x,rproj.y,98,16,rproj.angle-ts/2-0.10,rproj.angle+ts/2+0.10,0.85,0.95,1,0.16)
        end
        rproj.ltT=rproj.ltT-dt
        if rproj.ltT<=0 then
            rproj.ltT=0.075
            -- side bolt arcing off the blade edge
            local ta=rproj.angle+(math.random()-0.5)*1.8
            local tipX=rproj.x+math.cos(ta)*58; local tipY=rproj.y+math.sin(ta)*58
            local jl=28+math.random()*44
            local jaA=ta+math.pi/2*(math.random()<0.5 and 1 or -1)
            Fx.lightning(tipX,tipY, tipX+math.cos(jaA)*jl, tipY+math.sin(jaA)*jl, 0.14)
        end
        for i,e in ipairs(enemies) do
            if not e.dead and not rproj.hitSet[i] then
                local ddx=e.x-rproj.x; local ddy=e.y-rproj.y
                if math.sqrt(ddx*ddx+ddy*ddy)<RSIZE+e.size then
                    rproj.hitSet[i]=true; hitEnemy(e,rproj.angle,1.5)
                    Fx.lightning(pl.x,pl.y,e.x,e.y,0.22)
                end
            end
        end
        if boss and not boss.dead and not rproj.hitSet["boss"] then
            local ddx=boss.x-rproj.x; local ddy=boss.y-rproj.y
            if math.sqrt(ddx*ddx+ddy*ddy)<RSIZE+boss.size then
                rproj.hitSet["boss"]=true; hitBoss(rproj.angle,1.5)
                Fx.lightning(pl.x,pl.y,boss.x,boss.y,0.22)
            end
        end
        local oob=rproj.x<-50 or rproj.x>WORLD_W+50 or rproj.y<-50 or rproj.y>WORLD_H+50
        if rproj.dist>=RRANGE or oob then
            Fx.rImpact(rproj.x,rproj.y,rproj.angle)
            -- main bolt back to player
            Fx.lightning(pl.x,pl.y,rproj.x,rproj.y,0.30)
            -- ambient strikes radiating out from impact
            for j=1,5 do
                local aa=math.random()*math.pi*2
                local r0=10+math.random()*25
                local r1=r0+50+math.random()*90
                Fx.lightning(rproj.x+math.cos(aa)*r0, rproj.y+math.sin(aa)*r0,
                             rproj.x+math.cos(aa)*r1, rproj.y+math.sin(aa)*r1, 0.22)
            end
            -- crawling secondary bolts on the ground around impact
            for j=1,2 do
                local aa=math.random()*math.pi*2
                local r0=40+math.random()*60
                Fx.lightning(rproj.x+math.cos(aa)*r0, rproj.y+math.sin(aa)*r0,
                             rproj.x+math.cos(aa+math.pi*0.6)*r0, rproj.y+math.sin(aa+math.pi*0.6)*r0,
                             0.18)
            end
            rproj=nil
        end
    end

    updateBoss(dt)
    Fx.update(dt)
end

-- ── Menu overlays (I = inventory, K = skills, O = stats) ────────
-- Each menu draws into screen-space and rebuilds its hit-rects so
-- ui.click can route mouse input to the right action.
-- Pixel-art panel frame: chunky black outline → cool slate body with bevel
-- highlights → corner rivets → notched title bar. Style cribbed from
-- old-school dungeon UIs (chunky outlines, deliberate bevels, rivet
-- ornaments) so the menu doesn't read as a generic rounded modal.
local function drawMenuFrame(title)
    -- darken world behind the menu
    love.graphics.setColor(0, 0, 0, 0.66)
    love.graphics.rectangle("fill", 0, 0, W, H)

    local pw, ph = 820, 640
    local px = math.floor((W-pw)/2)
    local py = math.floor((H-ph)/2)

    -- drop shadow
    love.graphics.setColor(0, 0, 0, 0.55)
    love.graphics.rectangle("fill", px+5, py+6, pw, ph)

    -- 3px hard outer border (pure black for crispness)
    love.graphics.setColor(0, 0, 0, 1)
    love.graphics.rectangle("fill", px-3, py-3, pw+6, ph+6)

    -- frame body — cool slate with a brighter top half (subtle gradient)
    love.graphics.setColor(0.13, 0.14, 0.20, 1)
    love.graphics.rectangle("fill", px, py, pw, ph)
    love.graphics.setColor(0.18, 0.20, 0.28, 1)
    love.graphics.rectangle("fill", px, py, pw, math.floor(ph*0.45))

    -- top-left bevel highlight (1px steel)
    love.graphics.setColor(0.42, 0.52, 0.74, 0.95)
    love.graphics.rectangle("fill", px, py,    pw, 2)
    love.graphics.rectangle("fill", px, py,     2, ph)
    -- bottom-right bevel shadow (1px near-black)
    love.graphics.setColor(0.04, 0.05, 0.09, 1)
    love.graphics.rectangle("fill", px, py+ph-2, pw, 2)
    love.graphics.rectangle("fill", px+pw-2, py,  2, ph)

    -- inset frame line (steel-blue, then darker inner) for double-line look
    love.graphics.setColor(0.32, 0.42, 0.62, 0.95)
    love.graphics.rectangle("line", px+6, py+6, pw-12, ph-12)
    love.graphics.setColor(0.10, 0.14, 0.22, 1)
    love.graphics.rectangle("line", px+7, py+7, pw-14, ph-14)

    -- 4 corner rivets (pixel-bolt ornaments)
    local function rivet(rx, ry)
        love.graphics.setColor(0.04, 0.05, 0.08, 1)
        love.graphics.rectangle("fill", rx-4, ry-4, 8, 8)
        love.graphics.setColor(0.32, 0.45, 0.68, 1)
        love.graphics.rectangle("fill", rx-3, ry-3, 6, 6)
        love.graphics.setColor(0.62, 0.78, 1.00, 1)
        love.graphics.rectangle("fill", rx-2, ry-2, 4, 4)
        love.graphics.setColor(1, 1, 1, 1)
        love.graphics.rectangle("fill", rx-2, ry-2, 1, 1)  -- top-left highlight
    end
    rivet(px+16, py+16);     rivet(px+pw-16, py+16)
    rivet(px+16, py+ph-16);  rivet(px+pw-16, py+ph-16)

    -- title bar — navy strip with notch arrow decorations on each side
    local tbY = py + 18
    local tbH = 30
    love.graphics.setColor(0.06, 0.10, 0.18, 1)
    love.graphics.rectangle("fill", px+34, tbY, pw-68, tbH)
    -- top/bottom 1px accent lines on the strip
    love.graphics.setColor(0.55, 0.72, 0.98, 1)
    love.graphics.rectangle("fill", px+34, tbY,         pw-68, 1)
    love.graphics.rectangle("fill", px+34, tbY+tbH-1,   pw-68, 1)
    -- pixel-art notch decorations pointing inward
    love.graphics.setColor(0.40, 0.55, 0.92, 1)
    love.graphics.rectangle("fill", px+26, tbY + tbH/2 - 3, 6, 6)  -- left block
    love.graphics.rectangle("fill", px+22, tbY + tbH/2 - 2, 4, 4)
    love.graphics.rectangle("fill", px+pw-32, tbY + tbH/2 - 3, 6, 6)
    love.graphics.rectangle("fill", px+pw-26, tbY + tbH/2 - 2, 4, 4)
    -- title text
    love.graphics.setFont(Font.new(18))
    love.graphics.setColor(0, 0, 0, 0.55)
    love.graphics.printf(title, px+35, tbY + (tbH-18)/2 + 1, pw-68, "center")
    love.graphics.setColor(1, 0.92, 0.62, 1)
    love.graphics.printf(title, px+34, tbY + (tbH-18)/2,     pw-68, "center")

    -- footer separator (thin steel line above hint area)
    love.graphics.setColor(0.30, 0.42, 0.64, 0.85)
    love.graphics.rectangle("fill", px+14, py+ph-32, pw-28, 1)

    -- close hint
    love.graphics.setFont(Font.new(11))
    love.graphics.setColor(0.72, 0.80, 0.96, 0.85)
    love.graphics.printf("[ESC] 닫기", px+14, py+ph-22, pw-28, "right")

    return px, py, pw, ph
end

-- Tab strip drawn just under the title bar. Each main menu calls this and
-- registers per-tab hit-rects in ui.tabRects so the click router can switch
-- ui.open without using only keyboard shortcuts.
local MENU_TABS = {
    {key="inventory", label="소지품"},
    {key="skills",    label="스킬"},
    {key="stats",     label="상태"},
}
local function drawTabs(px, py, pw, activeKey)
    local tw, th, gap = 132, 32, 4
    local totalW = #MENU_TABS*tw + (#MENU_TABS-1)*gap
    local sx = math.floor(px + (pw - totalW)/2)
    local sy = py + 56
    ui.tabRects = {}
    for i, t in ipairs(MENU_TABS) do
        local tx = sx + (i-1)*(tw+gap)
        local active = (t.key == activeKey)
        -- outline + body
        love.graphics.setColor(0, 0, 0, 1)
        love.graphics.rectangle("fill", tx, sy, tw, th)
        if active then
            love.graphics.setColor(0.18, 0.26, 0.46, 1)
        else
            love.graphics.setColor(0.10, 0.12, 0.18, 1)
        end
        love.graphics.rectangle("fill", tx+1, sy+1, tw-2, th-2)
        -- bevel highlights
        love.graphics.setColor(active and 0.55 or 0.30, active and 0.72 or 0.40, active and 0.95 or 0.60, 0.85)
        love.graphics.rectangle("fill", tx+1, sy+1, tw-2, 1)
        love.graphics.rectangle("fill", tx+1, sy+1, 1, th-2)
        love.graphics.setColor(0.02, 0.03, 0.05, 1)
        love.graphics.rectangle("fill", tx+1, sy+th-2, tw-2, 1)
        love.graphics.rectangle("fill", tx+tw-2, sy+1, 1, th-2)
        -- bottom underline indicator on the active tab
        if active then
            love.graphics.setColor(1, 0.92, 0.50, 1)
            love.graphics.rectangle("fill", tx+10, sy+th-3, tw-20, 2)
        end
        -- label (with shadow)
        love.graphics.setFont(Font.new(14))
        love.graphics.setColor(0, 0, 0, 0.65)
        love.graphics.printf(t.label, tx+1, sy+8, tw, "center")
        if active then
            love.graphics.setColor(1, 0.95, 0.65, 1)
        else
            love.graphics.setColor(0.65, 0.72, 0.86, 1)
        end
        love.graphics.printf(t.label, tx, sy+7, tw, "center")
        ui.tabRects[#ui.tabRects+1] = {x=tx, y=sy, w=tw, h=th, key=t.key}
    end
end

-- Beveled inventory slot — chunky pixel-art well with top-left highlight
-- and bottom-right shadow so each cell reads as an inset socket.
local function drawInvSlot(cx, cy, cell)
    -- outer hard outline (1px black)
    love.graphics.setColor(0, 0, 0, 1)
    love.graphics.rectangle("fill", cx,   cy,   cell, cell)
    -- darker frame ring
    love.graphics.setColor(0.06, 0.07, 0.12, 1)
    love.graphics.rectangle("fill", cx+1, cy+1, cell-2, cell-2)
    -- inner well (slightly lighter)
    love.graphics.setColor(0.12, 0.14, 0.20, 1)
    love.graphics.rectangle("fill", cx+3, cy+3, cell-6, cell-6)
    -- top-left bevel highlight
    love.graphics.setColor(0.36, 0.44, 0.62, 0.85)
    love.graphics.rectangle("fill", cx+3, cy+3, cell-6, 1)
    love.graphics.rectangle("fill", cx+3, cy+3, 1, cell-6)
    -- bottom-right bevel shadow
    love.graphics.setColor(0.02, 0.03, 0.06, 1)
    love.graphics.rectangle("fill", cx+3, cy+cell-4, cell-6, 1)
    love.graphics.rectangle("fill", cx+cell-4, cy+3, 1, cell-6)
end

local function drawInventoryMenu()
    local px, py, pw, ph = drawMenuFrame("소지품")
    drawTabs(px, py, pw, "inventory")
    local cols, rows = 6, 4
    local cell = 84
    local gridW = cols*cell + (cols-1)*6
    local gx = math.floor(px + (pw-gridW)/2)
    local gy = py + 110
    ui.invRects = {}
    local mxv, myv = Screen.mouse()
    local hoverItem, hoverDef
    for r = 0, rows-1 do
        for c = 0, cols-1 do
            local idx = r*cols + c + 1
            local cx = gx + c*(cell+6)
            local cy = gy + r*(cell+6)
            local item = inventory[idx]
            ui.invRects[#ui.invRects+1] = {x=cx, y=cy, w=cell, h=cell, idx=idx}
            local hot = (mxv >= cx and mxv <= cx+cell and myv >= cy and myv <= cy+cell)
            if hot and item then hoverItem, hoverDef = item, ITEM_DEFS[item.id] end
            drawInvSlot(cx, cy, cell)
            if hot then
                love.graphics.setColor(1, 0.92, 0.55, 0.95)
                love.graphics.setLineWidth(2)
                love.graphics.rectangle("line", cx-1, cy-1, cell+2, cell+2)
                love.graphics.setLineWidth(1)
            end
            if item then
                local def = ITEM_DEFS[item.id]
                local img = itemImage(item.id)
                if img then
                    local pad = 12
                    local maxW, maxH = cell-pad*2, cell-pad*2
                    local iw, ih = img:getWidth(), img:getHeight()
                    local s = math.min(maxW/iw, maxH/ih)
                    love.graphics.setColor(1, 1, 1, 1)
                    love.graphics.draw(img,
                        math.floor(cx + cell/2 - iw*s/2),
                        math.floor(cy + cell/2 - ih*s/2), 0, s, s)
                else
                    love.graphics.setFont(Font.new(20))
                    love.graphics.setColor(0.85, 0.90, 1.0, 0.95)
                    love.graphics.printf("?", cx, cy+cell/2-12, cell, "center")
                end
                -- count badge (chunky pixel pill, bottom-right)
                if item.count and item.count > 1 then
                    local font = Font.new(12)
                    local txt  = tostring(item.count)
                    local fw   = font:getWidth(txt)
                    local bw, bh = fw+8, 14
                    local bx, by = cx+cell-bw-3, cy+cell-bh-3
                    love.graphics.setColor(0, 0, 0, 1)
                    love.graphics.rectangle("fill", bx, by, bw, bh)
                    love.graphics.setColor(0.18, 0.22, 0.34, 1)
                    love.graphics.rectangle("fill", bx+1, by+1, bw-2, bh-2)
                    love.graphics.setColor(0.40, 0.55, 0.85, 1)
                    love.graphics.rectangle("fill", bx+1, by+1, bw-2, 1)
                    love.graphics.setFont(font)
                    love.graphics.setColor(1, 0.95, 0.55, 1)
                    love.graphics.print(txt, bx+4, by+1)
                end
                -- (item name appears only in the hover tooltip — keeping the
                -- slot itself visually clean so the icon isn't crowded)
            end
        end
    end
    -- footer summary + hint (positioned above the frame's separator/ESC line)
    local count = 0
    for _, it in ipairs(inventory) do count = count + 1 end
    love.graphics.setFont(Font.new(13))
    love.graphics.setColor(0.78, 0.85, 0.98, 0.85)
    love.graphics.printf(count.." / "..(cols*rows).." 칸 사용", px, py+ph-72, pw, "center")
    love.graphics.setFont(Font.new(11))
    love.graphics.setColor(0.70, 0.78, 0.95, 0.70)
    love.graphics.printf("스크롤을 클릭해 스킬에 사용", px, py+ph-54, pw, "center")

    -- ── Hover tooltip card ───────────────────────────────────────
    if hoverItem and hoverDef then
        local title = hoverDef.name or hoverItem.id
        local desc  = hoverDef.desc or ""
        local titleFont = Font.new(14)
        local descFont  = Font.new(12)
        local maxW   = 260
        local titleW = titleFont:getWidth(title)
        local descLines = 0
        if desc ~= "" then
            local _, lines = descFont:getWrap(desc, maxW - 16)
            descLines = (type(lines) == "table") and #lines or lines or 0
        end
        local cardW = math.min(maxW, math.max(titleW + 16, 180))
        local cardH = 26 + (descLines > 0 and (descLines * 16 + 8) or 0)
        local tx = math.min(W - cardW - 8, mxv + 14)
        local ty = math.min(H - cardH - 8, myv + 14)
        -- shadow + outline + body
        love.graphics.setColor(0, 0, 0, 0.55)
        love.graphics.rectangle("fill", tx+3, ty+4, cardW, cardH)
        love.graphics.setColor(0, 0, 0, 1)
        love.graphics.rectangle("fill", tx, ty, cardW, cardH)
        love.graphics.setColor(0.10, 0.12, 0.20, 1)
        love.graphics.rectangle("fill", tx+1, ty+1, cardW-2, cardH-2)
        love.graphics.setColor(0.30, 0.40, 0.62, 0.85)
        love.graphics.rectangle("fill", tx+1, ty+1, cardW-2, 1)
        love.graphics.rectangle("fill", tx+1, ty+1, 1, cardH-2)
        love.graphics.setColor(0.02, 0.03, 0.05, 1)
        love.graphics.rectangle("fill", tx+1, ty+cardH-2, cardW-2, 1)
        love.graphics.rectangle("fill", tx+cardW-2, ty+1, 1, cardH-2)
        -- title strip
        love.graphics.setColor(0.18, 0.28, 0.50, 1)
        love.graphics.rectangle("fill", tx+3, ty+3, cardW-6, 22)
        love.graphics.setFont(titleFont)
        love.graphics.setColor(0, 0, 0, 0.65)
        love.graphics.printf(title, tx+1, ty+7, cardW, "center")
        love.graphics.setColor(1, 0.92, 0.62, 1)
        love.graphics.printf(title, tx,   ty+6, cardW, "center")
        -- description
        if descLines > 0 then
            love.graphics.setFont(descFont)
            love.graphics.setColor(0.85, 0.92, 1.0, 0.95)
            love.graphics.printf(desc, tx+8, ty+30, cardW-16, "left")
        end
    end
end

-- Tiny pixel-art glyph drawn from a string-pattern (same encoding as drawPx)
-- so we can put little icons next to stat rows without registering full sprites.
local STAT_ICON_PALETTE = {
    R = {0.95, 0.30, 0.36, 1},  -- red (heart)
    H = {1.00, 0.65, 0.40, 1},  -- highlight
    G = {0.45, 0.92, 0.55, 1},  -- green (speed)
    Y = {1.00, 0.92, 0.40, 1},  -- yellow
    B = {0.55, 0.78, 1.00, 1},  -- blue
    W = {1.00, 1.00, 1.00, 1},  -- white
    K = {0.10, 0.10, 0.14, 1},  -- outline
    o = {0.62, 0.50, 0.30, 1},  -- bronze
}
local STAT_ICONS = {
    heart = {  -- HP
        ".KK.KK.",
        "KRRKRRK",
        "KRHRRRK",
        "KRRRRRK",
        ".KRRRK.",
        "..KRK..",
        "...K...",
    },
    boot = {  -- speed
        "...KKK.",
        "..KGGGK",
        ".KGGGGK",
        "KGGGGK.",
        "KGGGK..",
        "KKKK...",
        ".K.K...",
    },
    sword = {  -- combo / attack
        ".....KW",
        "....KWW",
        "...KWWK",
        "..KWWK.",
        ".KWWK..",
        "KWoK...",
        "Ko.....",
    },
    shield = {  -- parry
        ".KKKKK.",
        "KBBBBBK",
        "KBYWBBK",
        "KBBWBBK",
        "KBBBBBK",
        ".KBBBK.",
        "..KKK..",
    },
    boots2 = {  -- dash
        "..KKKK.",
        ".KGGGGK",
        "KGGGGK.",
        ".KKKK..",
    },
}
local function drawStatIcon(x, y, name, scale)
    scale = scale or 3
    local sp = STAT_ICONS[name]
    if not sp then return end
    drawPx(x + (#sp[1]*scale)/2, y + (#sp*scale)/2, sp, STAT_ICON_PALETTE, scale)
end

-- Beveled card row used by the stats menu. Holds an icon + label + value.
local function drawStatRow(x, y, w, h, icon, label, value, valueColor)
    love.graphics.setColor(0, 0, 0, 1)
    love.graphics.rectangle("fill", x, y, w, h)
    love.graphics.setColor(0.10, 0.12, 0.18, 1)
    love.graphics.rectangle("fill", x+1, y+1, w-2, h-2)
    love.graphics.setColor(0.30, 0.40, 0.58, 0.55)
    love.graphics.rectangle("fill", x+1, y+1, w-2, 1)
    love.graphics.rectangle("fill", x+1, y+1, 1, h-2)
    love.graphics.setColor(0.02, 0.03, 0.05, 1)
    love.graphics.rectangle("fill", x+1, y+h-2, w-2, 1)
    love.graphics.rectangle("fill", x+w-2, y+1, 1, h-2)
    -- icon well (left)
    local iw = h - 6
    local ix, iy = x + 4, y + 3
    love.graphics.setColor(0.05, 0.06, 0.10, 1)
    love.graphics.rectangle("fill", ix, iy, iw, iw)
    if icon then drawStatIcon(ix+2, iy+2, icon, math.max(2, math.floor((iw-4)/7))) end
    -- label
    love.graphics.setFont(Font.new(13))
    love.graphics.setColor(0.70, 0.80, 0.96, 0.92)
    love.graphics.print(label, x + iw + 14, y + (h-13)/2 - 1)
    -- value (right-aligned)
    love.graphics.setFont(Font.new(15))
    local vc = valueColor or {1, 0.95, 0.78, 1}
    love.graphics.setColor(0, 0, 0, 0.65)
    love.graphics.printf(value, x+1, y + (h-15)/2 + 1, w-12, "right")
    love.graphics.setColor(vc[1], vc[2], vc[3], vc[4] or 1)
    love.graphics.printf(value, x,   y + (h-15)/2,     w-12, "right")
end

local function drawStatsMenu()
    local px, py, pw, ph = drawMenuFrame("상태")
    drawTabs(px, py, pw, "stats")

    local listX = px + 40
    local listY = py + 110
    local listW = pw - 80

    -- ── Section: 캐릭터 정보 ─────────────────────────────────────
    love.graphics.setFont(Font.new(13))
    love.graphics.setColor(0.55, 0.72, 0.95, 0.85)
    love.graphics.print("◆  캐릭터 정보", listX, listY)
    local rowH, rowGap = 32, 4
    local y = listY + 22
    drawStatRow(listX, y, listW, rowH, nil, "이름", "떠돌이 기사")
    y = y + rowH + rowGap
    local areaText = (game.area == "town") and "마을"
        or ("지하 던전 "..game.floor.."층 ・ "..(ROOM_NAMES[game.roomKey] or ""))
    drawStatRow(listX, y, listW, rowH, nil, "현재 위치", areaText)
    y = y + rowH + rowGap

    -- ── Section: 전투 능력 ───────────────────────────────────────
    y = y + 8
    love.graphics.setFont(Font.new(13))
    love.graphics.setColor(0.55, 0.72, 0.95, 0.85)
    love.graphics.print("◆  전투 능력", listX, y)
    y = y + 22
    -- HP row with a chunky pixel bar
    do
        local x, w = listX, listW
        love.graphics.setColor(0, 0, 0, 1); love.graphics.rectangle("fill", x, y, w, rowH)
        love.graphics.setColor(0.10, 0.12, 0.18, 1); love.graphics.rectangle("fill", x+1, y+1, w-2, rowH-2)
        love.graphics.setColor(0.30, 0.40, 0.58, 0.55); love.graphics.rectangle("fill", x+1, y+1, w-2, 1); love.graphics.rectangle("fill", x+1, y+1, 1, rowH-2)
        love.graphics.setColor(0.02, 0.03, 0.05, 1); love.graphics.rectangle("fill", x+1, y+rowH-2, w-2, 1); love.graphics.rectangle("fill", x+w-2, y+1, 1, rowH-2)
        local iw = rowH - 6
        local ix, iy = x + 4, y + 3
        love.graphics.setColor(0.05, 0.06, 0.10, 1); love.graphics.rectangle("fill", ix, iy, iw, iw)
        drawStatIcon(ix+2, iy+2, "heart", math.max(2, math.floor((iw-4)/7)))
        love.graphics.setFont(Font.new(13))
        love.graphics.setColor(0.72, 0.82, 0.97, 0.95)
        love.graphics.print("체력", x + iw + 14, y + (rowH-13)/2 - 1)
        -- HP bar: 200px wide on right
        local barW, barH = 180, 14
        local bx = x + w - barW - 60
        local by = y + (rowH-barH)/2
        love.graphics.setColor(0, 0, 0, 1); love.graphics.rectangle("fill", bx, by, barW, barH)
        love.graphics.setColor(0.20, 0.06, 0.06, 1); love.graphics.rectangle("fill", bx+1, by+1, barW-2, barH-2)
        local frac = math.max(0, pl.hp/pl.maxHp)
        love.graphics.setColor(0.95, 0.30, 0.36, 1); love.graphics.rectangle("fill", bx+1, by+1, math.floor((barW-2)*frac), barH-2)
        love.graphics.setColor(1, 0.65, 0.65, 0.40); love.graphics.rectangle("fill", bx+1, by+1, math.floor((barW-2)*frac), math.floor((barH-2)*0.45))
        -- 25%-step ticks (4 segments) — readable for any maxHp
        for i = 1, 3 do
            local tx = bx + 1 + math.floor((barW-2) * (i*0.25))
            love.graphics.setColor(0, 0, 0, 0.55); love.graphics.rectangle("fill", tx-1, by+2, 2, barH-4)
        end
        love.graphics.setFont(Font.new(13))
        love.graphics.setColor(1, 0.95, 0.78, 1)
        love.graphics.printf(math.floor(pl.hp).."/"..pl.maxHp, x, y + (rowH-13)/2 - 1, w-12, "right")
    end
    y = y + rowH + rowGap
    drawStatRow(listX, y, listW, rowH, "boot",   "이동 속도",   tostring(pl.speed))
    y = y + rowH + rowGap
    drawStatRow(listX, y, listW, rowH, "sword",  "기본공격 콤보", "3단 (오→왼→찌르기)")
    y = y + rowH + rowGap
    drawStatRow(listX, y, listW, rowH, "shield", "패링 윈도우",  string.format("%.2fs", parry.WINDOW))
    y = y + rowH + rowGap
    drawStatRow(listX, y, listW, rowH, "boots2", "대시",         math.floor(dsh.SPEED*dsh.DUR).." (CD "..string.format("%.1fs", dsh.CD)..")")
    y = y + rowH + rowGap

    -- ── Section: 등록 스킬 ───────────────────────────────────────
    y = y + 8
    love.graphics.setFont(Font.new(13))
    love.graphics.setColor(0.55, 0.72, 0.95, 0.85)
    love.graphics.print("◆  등록 스킬", listX, y)
    y = y + 22
    local slotKeys = {"Q","W","E","R"}
    for _, k in ipairs(slotKeys) do
        local id = loadout[k]
        local label
        local color
        if id then
            label = SKILLS_BY_ID[id].label
            if id == "smash" then
                local v = activeVariantId("smash")
                if v and SMASH_VARIANT_LABEL[v] then label = SMASH_VARIANT_LABEL[v] end
            end
            local col = SKILLS_BY_ID[id].col
            color = {col[1], col[2], col[3], 1}
        else
            label = "(비어있음)"
            color = {0.60, 0.65, 0.78, 0.90}
        end
        drawStatRow(listX, y, listW, 28, nil, "  ["..k.."]", label, color)
        y = y + 28 + 2
    end

    -- ── Section: 이번 모험 ───────────────────────────────────────
    -- Per-run counters (reset on Game.enter). Helps the player see how the
    -- run is going at a glance — perfect-parry count is especially useful
    -- because the bonus is otherwise only visible at the moment of execution.
    y = y + 8
    local s = game.stats or {}
    love.graphics.setFont(Font.new(13))
    love.graphics.setColor(0.55, 0.72, 0.95, 0.85)
    love.graphics.print("◆  이번 모험", listX, y)
    y = y + 22
    drawStatRow(listX, y, listW, 26, nil, "처치한 적", tostring(s.kills or 0))
    y = y + 28
    drawStatRow(listX, y, listW, 26, nil, "처치한 보스", tostring(s.bossKills or 0))
    y = y + 28
    drawStatRow(listX, y, listW, 26, "shield", "퍼펙트 패링",
        tostring(s.perfectParries or 0), {1, 0.85, 0.30, 1})
    y = y + 28
    drawStatRow(listX, y, listW, 26, nil, "사용한 스크롤", tostring(s.scrollsUsed or 0))
    y = y + 28
    drawStatRow(listX, y, listW, 26, "heart", "사망 횟수", tostring(s.deaths or 0))
end

local function drawSkillsMenu()
    local px, py, pw, ph = drawMenuFrame("스킬 등록")
    drawTabs(px, py, pw, "skills")

    -- ── Slot row (Q / W / E / R) ─────────────────────────────────
    local slots = {{key="Q"}, {key="W"}, {key="E"}, {key="R"}}
    local slotW, slotH, slotGap = 138, 96, 14
    local rowW = #slots*slotW + (#slots-1)*slotGap
    local rx = math.floor(px + (pw-rowW)/2)
    local ry = py + 102
    ui.skillRects.slots = {}
    for i, sl in ipairs(slots) do
        local sx, sy = rx + (i-1)*(slotW+slotGap), ry
        local id = loadout[sl.key]
        local s  = id and SKILLS_BY_ID[id] or nil
        local selected = (ui.skillSlot == sl.key)

        -- outer hard outline + inner well (beveled)
        love.graphics.setColor(0, 0, 0, 1)
        love.graphics.rectangle("fill", sx, sy, slotW, slotH)
        local bgR, bgG, bgB
        if sl.locked then           bgR,bgG,bgB = 0.06, 0.06, 0.10
        elseif selected then        bgR,bgG,bgB = 0.18, 0.24, 0.42
        else                        bgR,bgG,bgB = 0.12, 0.14, 0.20 end
        love.graphics.setColor(bgR, bgG, bgB, 1)
        love.graphics.rectangle("fill", sx+2, sy+2, slotW-4, slotH-4)
        -- bevel highlights
        love.graphics.setColor(0.36, 0.46, 0.66, 0.85)
        love.graphics.rectangle("fill", sx+2, sy+2, slotW-4, 1)
        love.graphics.rectangle("fill", sx+2, sy+2, 1, slotH-4)
        love.graphics.setColor(0.02, 0.03, 0.05, 1)
        love.graphics.rectangle("fill", sx+2, sy+slotH-3, slotW-4, 1)
        love.graphics.rectangle("fill", sx+slotW-3, sy+2, 1, slotH-4)

        -- border accent
        if selected then
            love.graphics.setColor(1, 0.88, 0.42, 1)
            love.graphics.setLineWidth(2)
            love.graphics.rectangle("line", sx-1, sy-1, slotW+2, slotH+2)
            love.graphics.setLineWidth(1)
        elseif s and not sl.locked then
            love.graphics.setColor(s.col[1], s.col[2], s.col[3], 0.92)
            love.graphics.rectangle("line", sx+1, sy+1, slotW-2, slotH-2)
        end

        -- key label (top), with shadow
        love.graphics.setFont(Font.new(18))
        love.graphics.setColor(0, 0, 0, 0.65)
        love.graphics.printf(sl.key, sx+1, sy+8, slotW, "center")
        love.graphics.setColor(1, 1, 1, sl.locked and 0.40 or 1)
        love.graphics.printf(sl.key, sx,   sy+7, slotW, "center")

        -- thumbnail in middle
        if s then
            local thumb = skillThumb(s.id)
            if thumb then
                local tSize = slotH - 56
                local tx = sx + (slotW - tSize)*0.5
                local ty = sy + 30
                local iw, ih = thumb:getWidth(), thumb:getHeight()
                local sc = math.min(tSize/iw, tSize/ih)
                love.graphics.setColor(1, 1, 1, 1)
                love.graphics.draw(thumb,
                    math.floor(tx + (tSize-iw*sc)*0.5),
                    math.floor(ty + (tSize-ih*sc)*0.5), 0, sc, sc)
            end
        end

        -- skill name (bottom)
        love.graphics.setFont(Font.new(13))
        local lr, lg, lb, la
        if sl.locked then     lr,lg,lb,la = 0.55, 0.55, 0.62, 0.90
        elseif s then         lr,lg,lb,la = s.col[1], s.col[2], s.col[3], 1
        else                  lr,lg,lb,la = 0.60, 0.65, 0.78, 0.85 end
        love.graphics.setColor(0, 0, 0, 0.65)
        love.graphics.printf(sl.locked and "잠김" or (s and s.label or "비어있음"),
            sx+1, sy+slotH-23, slotW, "center")
        love.graphics.setColor(lr, lg, lb, la)
        love.graphics.printf(sl.locked and "잠김" or (s and s.label or "비어있음"),
            sx,   sy+slotH-24, slotW, "center")

        if not sl.locked then
            ui.skillRects.slots[#ui.skillRects.slots+1] = {x=sx, y=sy, w=slotW, h=slotH, key=sl.key}
        end
    end

    -- ── Skill list ───────────────────────────────────────────────
    local listX = px + 40
    local listY = ry + slotH + 24
    local listW = pw - 80
    local rowH  = 50
    ui.skillRects.list = {}
    -- helper: which slot (if any) currently holds this skill id
    local function slotOf(id)
        for _, k in ipairs({"Q","W","E","R"}) do
            if loadout[k] == id then return k end
        end
        return nil
    end
    for i, sk in ipairs(SKILLS) do
        local rxr = listX
        local ryr = listY + (i-1)*(rowH+8)
        local equipped = slotOf(sk.id)

        -- row body: hard outline → bevel
        love.graphics.setColor(0, 0, 0, 1)
        love.graphics.rectangle("fill", rxr, ryr, listW, rowH)
        local bgR = equipped and 0.14 or 0.10
        local bgG = equipped and 0.16 or 0.11
        love.graphics.setColor(bgR, bgG, 0.20, 1)
        love.graphics.rectangle("fill", rxr+2, ryr+2, listW-4, rowH-4)
        love.graphics.setColor(0.30, 0.40, 0.58, 0.55)
        love.graphics.rectangle("fill", rxr+2, ryr+2, listW-4, 1)
        love.graphics.rectangle("fill", rxr+2, ryr+2, 1, rowH-4)
        love.graphics.setColor(0.02, 0.03, 0.05, 1)
        love.graphics.rectangle("fill", rxr+2, ryr+rowH-3, listW-4, 1)
        love.graphics.rectangle("fill", rxr+listW-3, ryr+2, 1, rowH-4)
        -- accent border in skill color (brighter when equipped)
        love.graphics.setColor(sk.col[1], sk.col[2], sk.col[3], equipped and 0.95 or 0.45)
        love.graphics.rectangle("line", rxr+1, ryr+1, listW-2, rowH-2)

        -- portrait cell (left): inset square holding the thumbnail or color
        local pSize = rowH - 10
        local pX, pY = rxr + 6, ryr + 5
        love.graphics.setColor(0, 0, 0, 1)
        love.graphics.rectangle("fill", pX, pY, pSize, pSize)
        love.graphics.setColor(0.05, 0.06, 0.10, 1)
        love.graphics.rectangle("fill", pX+1, pY+1, pSize-2, pSize-2)
        local thumb = skillThumb(sk.id)
        if thumb then
            local iw, ih = thumb:getWidth(), thumb:getHeight()
            local sc = math.min((pSize-6)/iw, (pSize-6)/ih)
            love.graphics.setColor(1, 1, 1, 1)
            love.graphics.draw(thumb,
                math.floor(pX + (pSize - iw*sc)/2),
                math.floor(pY + (pSize - ih*sc)/2), 0, sc, sc)
        else
            love.graphics.setColor(sk.col[1], sk.col[2], sk.col[3], 0.92)
            love.graphics.rectangle("fill", pX+pSize/2-3, pY+6, 6, pSize-12)
        end
        -- portrait corner ticks (cyan pixel-corners)
        love.graphics.setColor(0.55, 0.72, 0.95, 0.75)
        love.graphics.rectangle("fill", pX, pY, 3, 1); love.graphics.rectangle("fill", pX, pY, 1, 3)
        love.graphics.rectangle("fill", pX+pSize-3, pY+pSize-1, 3, 1)
        love.graphics.rectangle("fill", pX+pSize-1, pY+pSize-3, 1, 3)

        local textX = rxr + pSize + 14
        -- name
        love.graphics.setFont(Font.new(17))
        love.graphics.setColor(0, 0, 0, 0.65)
        love.graphics.print(sk.label, textX+1, ryr+9)
        love.graphics.setColor(1, 0.95, 0.75, 1)
        love.graphics.print(sk.label, textX,   ryr+8)
        -- desc
        love.graphics.setFont(Font.new(12))
        love.graphics.setColor(0.75, 0.85, 0.98, 0.85)
        love.graphics.print(sk.desc, textX, ryr+32)
        -- equipped tag (chunky cyan badge, top-right)
        if equipped then
            local bw, bh = 38, 24
            local bx, by = rxr + listW - bw - 6, ryr + 6
            love.graphics.setColor(0, 0, 0, 1)
            love.graphics.rectangle("fill", bx, by, bw, bh)
            love.graphics.setColor(0.18, 0.32, 0.62, 1)
            love.graphics.rectangle("fill", bx+1, by+1, bw-2, bh-2)
            love.graphics.setColor(0.55, 0.75, 1, 1)
            love.graphics.rectangle("fill", bx+1, by+1, bw-2, 1)
            love.graphics.setFont(Font.new(13))
            love.graphics.setColor(1, 0.95, 0.55, 1)
            love.graphics.printf(equipped, bx, by + 4, bw, "center")
        end
        ui.skillRects.list[#ui.skillRects.list+1] = {x=rxr, y=ryr, w=listW, h=rowH, id=sk.id}
    end

    -- footer hint (above the debug button, so it sits in the panel proper)
    love.graphics.setFont(Font.new(11))
    love.graphics.setColor(0.78, 0.85, 0.98, 0.80)
    love.graphics.printf("슬롯을 클릭한 뒤 스킬을 클릭해 등록 ・ 우클릭으로 슬롯 비우기",
        px, py+ph-110, pw, "center")

    -- ── Debug: skill-tree reset button ─────────────────────────────
    -- Lets the player wipe all picked variant paths so they can re-test
    -- different scroll outcomes without restarting the game.
    do
        local btnW, btnH = 180, 30
        local btnX = math.floor(px + (pw - btnW)/2)
        local btnY = py + ph - 80
        love.graphics.setColor(0, 0, 0, 1)
        love.graphics.rectangle("fill", btnX, btnY, btnW, btnH)
        love.graphics.setColor(0.30, 0.10, 0.12, 1)
        love.graphics.rectangle("fill", btnX+2, btnY+2, btnW-4, btnH-4)
        love.graphics.setColor(0.62, 0.30, 0.30, 0.85)
        love.graphics.rectangle("fill", btnX+2, btnY+2, btnW-4, 1)
        love.graphics.rectangle("fill", btnX+2, btnY+2, 1, btnH-4)
        love.graphics.setColor(0.10, 0.04, 0.06, 1)
        love.graphics.rectangle("fill", btnX+2, btnY+btnH-3, btnW-4, 1)
        love.graphics.rectangle("fill", btnX+btnW-3, btnY+2, 1, btnH-4)
        love.graphics.setColor(0.85, 0.45, 0.40, 0.92)
        love.graphics.rectangle("line", btnX+1, btnY+1, btnW-2, btnH-2)
        love.graphics.setFont(Font.new(13))
        love.graphics.setColor(0, 0, 0, 0.65)
        love.graphics.printf("[디버그] 강화 초기화", btnX+1, btnY+8, btnW, "center")
        love.graphics.setColor(1, 0.92, 0.62, 1)
        love.graphics.printf("[디버그] 강화 초기화", btnX,   btnY+7, btnW, "center")
        ui.skillRects.resetBtn = {x=btnX, y=btnY, w=btnW, h=btnH}
    end
end

-- DEBUG: wipe every skill's chosen variant path AND clear any in-flight
-- variant state (cooldowns/freezes/FSMs) so the player isn't locked
-- mid-cast after the reset.
local function resetAllSkillTrees()
    for _, st in pairs(skillTree) do st.path = {} end
    smash.cd       = 0; smash.freeze       = 0
    smashStomp.cd  = 0; smashStomp.dashing = false; smashStomp.freeze = 0; smashStomp.dashT = 0
    smashTwin.cd   = 0; smashTwin.state    = "idle"; smashTwin.timer  = 0
    smashLumin.cd  = 0; smashLumin.freeze  = 0
    smashTriple.cd  = 0; smashTriple.state  = "idle"; smashTriple.timer  = 0; smashTriple.step  = 0
    smashClone.cd   = 0; smashClone.freeze  = 0
    smashEternal.cd = 0; smashEternal.state = "idle"; smashEternal.timer = 0; smashEternal.step = 0
    smashEternal.prevTipX = nil; smashEternal.prevTipY = nil
end

-- Returns the list of skill ids that have at least one un-picked next-depth node.
local function scrollableSkills()
    local out = {}
    for _, sk in ipairs(SKILLS) do
        local opts = nextDepthOptions(sk.id)
        if opts and #opts > 0 then out[#out+1] = sk end
    end
    return out
end

local function consumeInventoryItem(idx)
    local it = inventory[idx]
    if not it then return end
    it.count = (it.count or 1) - 1
    if it.count <= 0 then table.remove(inventory, idx) end
end

local function applyAndShowVariant(skillId, variantId, isRandom)
    applySkillVariant(skillId, variantId)
    local sk = SKILLS_BY_ID[skillId]
    local label = SMASH_VARIANT_LABEL[variantId] or variantId
    local prefix = isRandom and "무작위 강화 ・ " or "강화 적용 ・ "
    local msg = prefix..(sk and sk.label or skillId).." → "..label
    game.stats.scrollsUsed = game.stats.scrollsUsed + 1
    Fx.floatText(pl.x-80, pl.y-pl.size-44, msg, 1, 0.95, 0.50, 18)
    pushToast(msg, 1, 0.95, 0.50)
end

-- ── Scroll: skill selection modal ────────────────────────────────
local function drawScrollSkillMenu()
    local kind = ui.scroll and ui.scroll.kind or "normal"
    local title = (kind == "shining") and "빛나는 스크롤 ・ 스킬 선택" or "스크롤 ・ 스킬 선택"
    local px, py, pw, ph = drawMenuFrame(title)
    ui.scrollRects = {}

    local list = scrollableSkills()
    local listX = px + 40
    local listY = py + 80
    local listW = pw - 80
    local rowH  = 60

    if #list == 0 then
        love.graphics.setFont(Font.new(15))
        love.graphics.setColor(0.85, 0.88, 0.95, 0.85)
        love.graphics.printf("강화 가능한 스킬이 없습니다.", px, listY+20, pw, "center")
    else
        for i, sk in ipairs(list) do
            local rxr = listX
            local ryr = listY + (i-1)*(rowH+8)
            -- beveled row body
            love.graphics.setColor(0, 0, 0, 1)
            love.graphics.rectangle("fill", rxr, ryr, listW, rowH)
            love.graphics.setColor(0.10, 0.12, 0.20, 1)
            love.graphics.rectangle("fill", rxr+2, ryr+2, listW-4, rowH-4)
            love.graphics.setColor(0.30, 0.40, 0.58, 0.55)
            love.graphics.rectangle("fill", rxr+2, ryr+2, listW-4, 1)
            love.graphics.rectangle("fill", rxr+2, ryr+2, 1, rowH-4)
            love.graphics.setColor(0.02, 0.03, 0.05, 1)
            love.graphics.rectangle("fill", rxr+2, ryr+rowH-3, listW-4, 1)
            love.graphics.rectangle("fill", rxr+listW-3, ryr+2, 1, rowH-4)
            love.graphics.setColor(sk.col[1], sk.col[2], sk.col[3], 0.85)
            love.graphics.rectangle("line", rxr+1, ryr+1, listW-2, rowH-2)
            -- portrait cell
            local pSize = rowH - 12
            local pX, pY = rxr + 6, ryr + 6
            love.graphics.setColor(0, 0, 0, 1)
            love.graphics.rectangle("fill", pX, pY, pSize, pSize)
            love.graphics.setColor(0.05, 0.06, 0.10, 1)
            love.graphics.rectangle("fill", pX+1, pY+1, pSize-2, pSize-2)
            local thumb = skillThumb(sk.id)
            if thumb then
                local iw, ih = thumb:getWidth(), thumb:getHeight()
                local sc = math.min((pSize-6)/iw, (pSize-6)/ih)
                love.graphics.setColor(1, 1, 1, 1)
                love.graphics.draw(thumb,
                    math.floor(pX + (pSize - iw*sc)/2),
                    math.floor(pY + (pSize - ih*sc)/2), 0, sc, sc)
            else
                love.graphics.setColor(sk.col[1], sk.col[2], sk.col[3], 0.92)
                love.graphics.rectangle("fill", pX+pSize/2-3, pY+6, 6, pSize-12)
            end
            local textX = rxr + pSize + 14
            love.graphics.setFont(Font.new(17))
            love.graphics.setColor(0, 0, 0, 0.65)
            love.graphics.print(sk.label, textX+1, ryr+11)
            love.graphics.setColor(1, 0.95, 0.75, 1)
            love.graphics.print(sk.label, textX,   ryr+10)
            love.graphics.setFont(Font.new(12))
            love.graphics.setColor(0.78, 0.85, 0.98, 0.85)
            love.graphics.print(sk.desc, textX, ryr+34)
            ui.scrollRects[#ui.scrollRects+1] = {x=rxr, y=ryr, w=listW, h=rowH, id=sk.id}
        end
    end

    love.graphics.setFont(Font.new(12))
    love.graphics.setColor(0.78, 0.85, 0.98, 0.80)
    local hint = (kind == "shining")
        and "강화할 스킬을 선택하세요. 다음 단계에서 강화 종류를 직접 고를 수 있습니다."
        or  "강화할 스킬을 선택하세요. 다음 단계 강화 중 하나가 무작위로 적용됩니다."
    love.graphics.printf(hint, px+24, py+ph-58, pw-48, "center")
end

-- ── Scroll: variant selection modal (shining only) ───────────────
local function drawScrollVariantMenu()
    local skillId = ui.scroll and ui.scroll.targetSkillId or nil
    local sk = skillId and SKILLS_BY_ID[skillId] or nil
    local title = "강화 선택" .. (sk and (" ・ "..sk.label) or "")
    local px, py, pw, ph = drawMenuFrame(title)
    ui.scrollRects = {}
    local opts = skillId and nextDepthOptions(skillId) or nil
    if not opts or #opts == 0 then
        love.graphics.setFont(Font.new(15))
        love.graphics.setColor(0.85, 0.88, 0.95, 0.85)
        love.graphics.printf("선택 가능한 강화가 없습니다.", px, py+120, pw, "center")
        return
    end

    local listX = px + 40
    local listY = py + 80
    local listW = pw - 80
    local rowH  = 76
    for i, opt in ipairs(opts) do
        local rxr = listX
        local ryr = listY + (i-1)*(rowH+10)
        -- beveled row body
        love.graphics.setColor(0, 0, 0, 1)
        love.graphics.rectangle("fill", rxr, ryr, listW, rowH)
        love.graphics.setColor(0.10, 0.12, 0.20, 1)
        love.graphics.rectangle("fill", rxr+2, ryr+2, listW-4, rowH-4)
        love.graphics.setColor(0.30, 0.40, 0.58, 0.55)
        love.graphics.rectangle("fill", rxr+2, ryr+2, listW-4, 1)
        love.graphics.rectangle("fill", rxr+2, ryr+2, 1, rowH-4)
        love.graphics.setColor(0.02, 0.03, 0.05, 1)
        love.graphics.rectangle("fill", rxr+2, ryr+rowH-3, listW-4, 1)
        love.graphics.rectangle("fill", rxr+listW-3, ryr+2, 1, rowH-4)
        love.graphics.setColor(0.85, 0.92, 1.00, 0.85)
        love.graphics.rectangle("line", rxr+1, ryr+1, listW-2, rowH-2)
        -- gold accent stripe (denotes a variant choice)
        love.graphics.setColor(1, 0.92, 0.50, 1)
        love.graphics.rectangle("fill", rxr+6, ryr+8, 4, rowH-16)
        love.graphics.setFont(Font.new(18))
        love.graphics.setColor(0, 0, 0, 0.65)
        love.graphics.print(opt.label, rxr+19, ryr+11)
        love.graphics.setColor(1, 0.95, 0.75, 1)
        love.graphics.print(opt.label, rxr+18, ryr+10)
        love.graphics.setFont(Font.new(12))
        love.graphics.setColor(0.78, 0.85, 0.98, 0.85)
        love.graphics.printf(opt.desc, rxr+18, ryr+38, listW-32, "left")
        ui.scrollRects[#ui.scrollRects+1] = {x=rxr, y=ryr, w=listW, h=rowH, id=opt.id}
    end
    love.graphics.setFont(Font.new(12))
    love.graphics.setColor(0.78, 0.85, 0.98, 0.80)
    love.graphics.printf("강화를 선택해 즉시 적용 ・ ESC로 취소",
        px+24, py+ph-58, pw-48, "center")
end

-- Returns true if the click hit a tab strip button and switched menus.
local function handleTabClick(mx, my, button)
    if button ~= 1 then return false end
    for _, r in ipairs(ui.tabRects or {}) do
        if mx >= r.x and mx <= r.x+r.w and my >= r.y and my <= r.y+r.h then
            ui.open = r.key
            ui.scroll = nil
            return true
        end
    end
    return false
end

ui.click = function(mx, my, button)
    if ui.open == "skills" then
        if handleTabClick(mx, my, button) then return end
        if button == 1 then
            local rb = ui.skillRects.resetBtn
            if rb and mx >= rb.x and mx <= rb.x+rb.w and my >= rb.y and my <= rb.y+rb.h then
                resetAllSkillTrees()
                return
            end
        end
        for _, r in ipairs(ui.skillRects.slots or {}) do
            if mx >= r.x and mx <= r.x+r.w and my >= r.y and my <= r.y+r.h then
                if button == 2 then
                    loadout[r.key] = nil
                else
                    ui.skillSlot = r.key
                end
                return
            end
        end
        for _, r in ipairs(ui.skillRects.list or {}) do
            if mx >= r.x and mx <= r.x+r.w and my >= r.y and my <= r.y+r.h then
                local target = ui.skillSlot
                if not target then
                    for _, k in ipairs({"Q","W","E","R"}) do
                        if loadout[k] == nil then target = k; break end
                    end
                end
                if target then
                    assignSkill(target, r.id)
                    ui.skillSlot = target
                end
                return
            end
        end
        return
    end

    if ui.open == "inventory" then
        if handleTabClick(mx, my, button) then return end
        if button ~= 1 then return end
        for _, r in ipairs(ui.invRects or {}) do
            if mx >= r.x and mx <= r.x+r.w and my >= r.y and my <= r.y+r.h then
                local item = inventory[r.idx]
                if item and (item.id == "scroll" or item.id == "scroll2") then
                    ui.scroll = {
                        kind   = (item.id == "scroll2") and "shining" or "normal",
                        invIdx = r.idx,
                    }
                    ui.open = "scroll_skill"
                end
                return
            end
        end
        return
    end

    if ui.open == "scroll_skill" then
        if button ~= 1 then return end
        for _, r in ipairs(ui.scrollRects or {}) do
            if mx >= r.x and mx <= r.x+r.w and my >= r.y and my <= r.y+r.h then
                local skillId = r.id
                local opts    = nextDepthOptions(skillId)
                if not opts or #opts == 0 or not ui.scroll then return end
                if ui.scroll.kind == "shining" then
                    ui.scroll.targetSkillId = skillId
                    ui.open = "scroll_variant"
                else
                    -- normal: pick a random option, apply, consume, close
                    local pick = opts[math.random(#opts)]
                    applyAndShowVariant(skillId, pick.id, true)
                    consumeInventoryItem(ui.scroll.invIdx)
                    ui.scroll = nil
                    ui.open = nil
                end
                return
            end
        end
        return
    end

    if ui.open == "scroll_variant" then
        if button ~= 1 then return end
        for _, r in ipairs(ui.scrollRects or {}) do
            if mx >= r.x and mx <= r.x+r.w and my >= r.y and my <= r.y+r.h then
                if not ui.scroll or not ui.scroll.targetSkillId then return end
                applyAndShowVariant(ui.scroll.targetSkillId, r.id, false)
                consumeInventoryItem(ui.scroll.invIdx)
                ui.scroll = nil
                ui.open = nil
                return
            end
        end
        return
    end

    -- Stats menu only handles tab clicks (no other interaction).
    if ui.open == "stats" then
        handleTabClick(mx, my, button)
        return
    end
end

-- ── Draw ─────────────────────────────────────────────────────────
function Game.draw()
    -- Map mode: render the layer-graph via the helper, then bail. The helper
    -- captures W/H/Font itself so Game.draw avoids the upvalues.
    if game.mode == "map" then
        love.graphics.setBackgroundColor(0.04, 0.03, 0.06)
        game.drawMap()
        return
    end
    if terrain.kind == "dungeon" then
        love.graphics.setBackgroundColor(0.06,0.05,0.08)
    else
        love.graphics.setBackgroundColor(0.18,0.42,0.14)
    end

    local sx,sy=Fx.getShake()
    love.graphics.push()
    love.graphics.translate(math.floor(sx-cam.x), math.floor(sy-cam.y))

    local vx1=cam.x-80; local vx2=cam.x+W+80
    local vy1=cam.y-80; local vy2=cam.y+H+80
    Fx.setCullRect(vx1, vy1, vx2, vy2)

    -- ── Sky (gradient, 4-band fake) ───────────────────────────────
    do
        local skyTop, skyBot
        if terrain.kind == "dungeon" then
            skyTop = {0.04, 0.03, 0.06}
            skyBot = {0.10, 0.07, 0.13}
        else
            skyTop = {0.42, 0.62, 0.92}
            skyBot = {0.78, 0.84, 0.95}
        end
        local skyH = GROUND_Y
        local bands = 6
        for i = 0, bands-1 do
            local t = i/(bands-1)
            local r = skyTop[1]*(1-t) + skyBot[1]*t
            local g = skyTop[2]*(1-t) + skyBot[2]*t
            local b = skyTop[3]*(1-t) + skyBot[3]*t
            love.graphics.setColor(r, g, b)
            love.graphics.rectangle("fill", 0, math.floor(i*skyH/bands),
                                    WORLD_W, math.ceil(skyH/bands)+1)
        end
    end

    -- ── Far/back silhouettes (parallax-light: shift slightly with cam) ─
    local par = cam.x * 0.45  -- background scrolls slower than world
    if terrain.kind == "town" then
        for _, h in ipairs(terrain.hills) do
            local hx = h.x - par*0.4
            if hx+h.rx>vx1-par and hx-h.rx<vx2-par then
                love.graphics.setColor(0.18, 0.34, 0.18, 0.88)
                love.graphics.ellipse("fill", hx, h.y, h.rx, h.ry, 18)
                love.graphics.setColor(0.30, 0.54, 0.26, 0.55)
                love.graphics.ellipse("fill", hx, h.y - h.ry*0.20, h.rx*0.78, h.ry*0.55, 14)
            end
        end
    else  -- dungeon
        for _, d in ipairs(terrain.dark) do
            local dx = d.x - par*0.4
            love.graphics.setColor(0.04, 0.03, 0.06, 0.85)
            love.graphics.ellipse("fill", dx, d.y, d.rx, d.ry, 14)
        end
    end

    -- ── Ground band (the walkable floor + a thicker band beneath) ─
    if terrain.kind == "dungeon" then
        love.graphics.setColor(0.18, 0.13, 0.18)
        love.graphics.rectangle("fill", 0, GROUND_Y, WORLD_W, WORLD_H - GROUND_Y)
        love.graphics.setColor(0.06, 0.05, 0.07)
        love.graphics.rectangle("fill", 0, GROUND_Y, WORLD_W, 4)
        for _, c in ipairs(terrain.cobble) do
            if c.x>vx1 and c.x<vx2 then
                love.graphics.setColor(0.32, 0.28, 0.34, c.a)
                love.graphics.rectangle("fill", math.floor(c.x), math.floor(c.y), c.s, c.s)
                love.graphics.setColor(0.50, 0.44, 0.55, c.a*0.55)
                love.graphics.rectangle("fill", math.floor(c.x), math.floor(c.y), c.s,
                                        math.max(1, math.floor(c.s/3)))
            end
        end
        -- Jump-through stone platforms (boss room). Each slab is a 14px tall
        -- chunk of dark masonry. Broken slabs render as scattered debris that
        -- dust-fades while the platform regenerates.
        if terrain.platforms then
            local now = love.timer.getTime()
            for _, plt in ipairs(terrain.platforms) do
                if plt.x+plt.w > vx1 and plt.x < vx2 then
                    if not plt.broken then
                        -- slab shadow on the floor for depth read
                        love.graphics.setColor(0, 0, 0, 0.30)
                        love.graphics.ellipse("fill", plt.x+plt.w*0.5,
                            math.min(GROUND_Y-2, plt.y+38), plt.w*0.45, 5, 12)
                        -- slab body
                        love.graphics.setColor(0.22, 0.18, 0.24, 1)
                        love.graphics.rectangle("fill", plt.x, plt.y, plt.w, 14)
                        love.graphics.setColor(0.38, 0.32, 0.42, 1)
                        love.graphics.rectangle("fill", plt.x, plt.y, plt.w, 4)
                        love.graphics.setColor(0.10, 0.07, 0.12, 1)
                        love.graphics.rectangle("fill", plt.x, plt.y+11, plt.w, 3)
                        -- lichen flecks for texture (deterministic from x)
                        love.graphics.setColor(0.45, 0.55, 0.30, 0.40)
                        local sx = math.floor(plt.x*0.5)%8
                        for ix = sx, plt.w-2, 18 do
                            love.graphics.rectangle("fill", plt.x+ix, plt.y+1, 2, 2)
                        end
                        -- shatter telegraph: pulsing red overlay
                        if (plt.warnT or 0) > 0 then
                            local p = 0.55 + 0.45*math.sin(now*22)
                            love.graphics.setColor(1.0, 0.30, 0.30, 0.30 + p*0.40)
                            love.graphics.rectangle("fill", plt.x-2, plt.y-3, plt.w+4, 18)
                            love.graphics.setColor(1.0, 0.55, 0.55, 0.55+p*0.30)
                            love.graphics.setLineWidth(2)
                            love.graphics.rectangle("line", plt.x-2, plt.y-3, plt.w+4, 18)
                            love.graphics.setLineWidth(1)
                        end
                    else
                        -- broken: scattered debris near where the slab was
                        local frac = math.max(0, math.min(1, (plt.brokenT or 0)/4.0))
                        love.graphics.setColor(0.30, 0.25, 0.30, 0.45*frac)
                        for ix = 0, plt.w, 24 do
                            local jy = math.sin(plt.x*0.13 + ix*0.27)*4
                            love.graphics.rectangle("fill",
                                plt.x+ix + (now*30+ix)%6 - 3,
                                plt.y + 16 + jy*(1-frac)*4, 4, 3)
                        end
                    end
                end
            end
        end
    else
        love.graphics.setColor(0.24, 0.50, 0.20)
        love.graphics.rectangle("fill", 0, GROUND_Y, WORLD_W, WORLD_H - GROUND_Y)
        love.graphics.setColor(0.32, 0.62, 0.26)
        love.graphics.rectangle("fill", 0, GROUND_Y, WORLD_W, 6)
        love.graphics.setColor(0.10, 0.28, 0.10)
        love.graphics.rectangle("fill", 0, GROUND_Y+6, WORLD_W, 3)
        for _, t in ipairs(terrain.tufts) do
            if t.x>vx1 and t.x<vx2 then
                love.graphics.setColor(0.28, 0.66, 0.22, t.a)
                love.graphics.ellipse("fill", t.x, t.y, t.s, t.s*0.45, 5)
                love.graphics.setColor(0.40, 0.78, 0.30, t.a*0.65)
                love.graphics.ellipse("fill", t.x+t.s*0.4, t.y-t.s*0.18, t.s*0.55, t.s*0.30, 5)
            end
        end
        -- Town props: lantern post, well, crates, barrel. Drawn here so they
        -- sit between ground decoration and NPCs in render order.
        if terrain.props then
            for _, pp in ipairs(terrain.props) do
                if pp.x > vx1-80 and pp.x < vx2+80 then
                    local px, py = pp.x, GROUND_Y
                    if pp.kind == "lantern" then
                        -- ground shadow + post + cap + glowing orb
                        love.graphics.setColor(0, 0, 0, 0.40)
                        love.graphics.ellipse("fill", px, py-1, 12, 3, 6)
                        love.graphics.setColor(0.20, 0.13, 0.06, 1)
                        love.graphics.rectangle("fill", px-2, py-44, 4, 44)
                        -- top arm + lamp housing
                        love.graphics.setColor(0.30, 0.22, 0.14, 1)
                        love.graphics.rectangle("fill", px-8, py-50, 16, 6)
                        love.graphics.rectangle("fill", px-7, py-58, 14, 8)
                        -- glowing orb
                        local glow = 0.55 + 0.45*math.sin(love.timer.getTime()*4 + pp.x*0.013)
                        love.graphics.setColor(1.0, 0.85, 0.45, 0.30 + 0.25*glow)
                        love.graphics.circle("fill", px, py-55, 14)
                        love.graphics.setColor(1.0, 0.92, 0.55, 0.85)
                        love.graphics.circle("fill", px, py-55, 5)
                        love.graphics.setColor(1, 1, 1, 1)
                        love.graphics.circle("fill", px, py-55, 2)
                    elseif pp.kind == "well" then
                        -- shadow, stone ring, posts, peaked roof
                        love.graphics.setColor(0, 0, 0, 0.45)
                        love.graphics.ellipse("fill", px, py, 30, 6, 10)
                        love.graphics.setColor(0.40, 0.40, 0.45, 1)
                        love.graphics.rectangle("fill", px-26, py-12, 52, 12)
                        love.graphics.setColor(0.55, 0.55, 0.62, 1)
                        love.graphics.rectangle("fill", px-26, py-12, 52, 3)
                        love.graphics.setColor(0.06, 0.06, 0.10, 1)
                        love.graphics.rectangle("fill", px-22, py-10, 44, 6)  -- water shaft
                        love.graphics.setColor(0.18, 0.34, 0.55, 1)
                        love.graphics.rectangle("fill", px-22, py-10, 44, 2)  -- water surface
                        -- support posts
                        love.graphics.setColor(0.34, 0.22, 0.12, 1)
                        love.graphics.rectangle("fill", px-22, py-46, 4, 36)
                        love.graphics.rectangle("fill", px+18, py-46, 4, 36)
                        -- roof
                        love.graphics.setColor(0.45, 0.20, 0.12, 1)
                        love.graphics.polygon("fill",
                            px-30, py-44, px+30, py-44, px+10, py-58, px-10, py-58)
                        love.graphics.setColor(0.62, 0.30, 0.18, 1)
                        love.graphics.polygon("fill",
                            px-26, py-46, px+26, py-46, px+8, py-56, px-8, py-56)
                    elseif pp.kind == "crates" then
                        love.graphics.setColor(0, 0, 0, 0.40)
                        love.graphics.ellipse("fill", px, py, 22, 4, 8)
                        -- bottom crate
                        love.graphics.setColor(0.40, 0.26, 0.14, 1)
                        love.graphics.rectangle("fill", px-18, py-18, 36, 18)
                        love.graphics.setColor(0.22, 0.14, 0.06, 1)
                        love.graphics.rectangle("fill", px-18, py-18, 36, 2)
                        love.graphics.rectangle("fill", px-18, py-2, 36, 2)
                        love.graphics.rectangle("fill", px-1, py-18, 2, 18)
                        -- top crate (offset)
                        love.graphics.setColor(0.46, 0.30, 0.16, 1)
                        love.graphics.rectangle("fill", px-12, py-32, 28, 14)
                        love.graphics.setColor(0.22, 0.14, 0.06, 1)
                        love.graphics.rectangle("fill", px-12, py-32, 28, 2)
                        love.graphics.rectangle("fill", px-12, py-20, 28, 2)
                    elseif pp.kind == "barrel" then
                        love.graphics.setColor(0, 0, 0, 0.40)
                        love.graphics.ellipse("fill", px, py, 16, 3, 8)
                        love.graphics.setColor(0.36, 0.22, 0.10, 1)
                        love.graphics.rectangle("fill", px-12, py-24, 24, 24)
                        love.graphics.setColor(0.26, 0.16, 0.08, 1)
                        love.graphics.rectangle("fill", px-12, py-24, 24, 2)
                        love.graphics.rectangle("fill", px-12, py-2, 24, 2)
                        -- iron bands
                        love.graphics.setColor(0.20, 0.20, 0.24, 1)
                        love.graphics.rectangle("fill", px-12, py-18, 24, 2)
                        love.graphics.rectangle("fill", px-12, py-8,  24, 2)
                    elseif pp.kind == "tree" then
                        -- shadow + trunk + canopy of overlapping discs
                        love.graphics.setColor(0, 0, 0, 0.40)
                        love.graphics.ellipse("fill", px, py, 26, 5, 10)
                        local h = pp.h or 80
                        love.graphics.setColor(0.30, 0.18, 0.10, 1)
                        love.graphics.rectangle("fill", px-4, py-h, 8, h)
                        -- canopy: dark backing, mid green, highlight
                        love.graphics.setColor(0.10, 0.28, 0.10, 1)
                        love.graphics.circle("fill", px,    py-h-2, 28)
                        love.graphics.circle("fill", px-18, py-h+8, 22)
                        love.graphics.circle("fill", px+18, py-h+6, 24)
                        love.graphics.setColor(0.25, 0.55, 0.22, 1)
                        love.graphics.circle("fill", px-4,  py-h-6, 22)
                        love.graphics.circle("fill", px+12, py-h+2, 18)
                        love.graphics.setColor(0.45, 0.78, 0.30, 0.9)
                        love.graphics.circle("fill", px-2,  py-h-12, 12)
                    elseif pp.kind == "house" then
                        -- rectangular cottage with thatched roof + window
                        local col = pp.color or {0.55, 0.32, 0.18}
                        love.graphics.setColor(0, 0, 0, 0.45)
                        love.graphics.ellipse("fill", px, py, 60, 6, 10)
                        -- walls
                        love.graphics.setColor(col[1]*0.55, col[2]*0.55, col[3]*0.55, 1)
                        love.graphics.rectangle("fill", px-50, py-72, 100, 72)
                        love.graphics.setColor(col[1], col[2], col[3], 1)
                        love.graphics.rectangle("fill", px-48, py-70, 96, 4)
                        -- door
                        love.graphics.setColor(0.20, 0.12, 0.06, 1)
                        love.graphics.rectangle("fill", px-12, py-36, 24, 36)
                        love.graphics.setColor(0.35, 0.20, 0.10, 1)
                        love.graphics.rectangle("fill", px-10, py-34, 20, 34)
                        love.graphics.setColor(1.0, 0.85, 0.45, 0.85)
                        love.graphics.rectangle("fill", px+5, py-22, 2, 3)  -- knob
                        -- window (warm glow, soft pulse)
                        local glow = 0.55 + 0.45*math.sin(love.timer.getTime()*1.5 + pp.x*0.01)
                        love.graphics.setColor(0.06, 0.05, 0.04, 1)
                        love.graphics.rectangle("fill", px-36, py-54, 18, 18)
                        love.graphics.rectangle("fill", px+18, py-54, 18, 18)
                        love.graphics.setColor(1.0, 0.78, 0.40, 0.55 + 0.30*glow)
                        love.graphics.rectangle("fill", px-34, py-52, 14, 14)
                        love.graphics.rectangle("fill", px+20, py-52, 14, 14)
                        love.graphics.setColor(0.20, 0.12, 0.06, 1)
                        love.graphics.rectangle("fill", px-27, py-54, 2, 18)
                        love.graphics.rectangle("fill", px+27, py-54, 2, 18)
                        love.graphics.rectangle("fill", px-36, py-46, 18, 2)
                        love.graphics.rectangle("fill", px+18, py-46, 18, 2)
                        -- roof (triangle)
                        love.graphics.setColor(0.32, 0.18, 0.10, 1)
                        love.graphics.polygon("fill",
                            px-58, py-72, px+58, py-72, px+30, py-104, px-30, py-104)
                        love.graphics.setColor(0.50, 0.28, 0.16, 1)
                        love.graphics.polygon("fill",
                            px-54, py-74, px+54, py-74, px+28, py-100, px-28, py-100)
                        -- chimney
                        love.graphics.setColor(0.24, 0.22, 0.20, 1)
                        love.graphics.rectangle("fill", px+14, py-110, 8, 16)
                        love.graphics.setColor(0.32, 0.28, 0.26, 1)
                        love.graphics.rectangle("fill", px+13, py-110, 10, 3)
                    elseif pp.kind == "flowers" then
                        -- soft cluster of mixed-color blooms
                        love.graphics.setColor(0, 0, 0, 0.30)
                        love.graphics.ellipse("fill", px, py, 22, 3, 8)
                        local FCOL = {{1.0,0.55,0.65}, {1.0,0.85,0.45}, {0.80,0.60,1.0}, {1.0,1.0,0.85}}
                        for k = 0, 7 do
                            local fx = px + (math.sin(pp.x*0.31 + k)*16)
                            local fy = py - 3 - math.abs(math.cos(pp.x*0.13 + k)*4)
                            local col = FCOL[(k % #FCOL) + 1]
                            love.graphics.setColor(0.20, 0.40, 0.18, 1)
                            love.graphics.rectangle("fill", fx, fy-6, 1, 6)
                            love.graphics.setColor(col[1], col[2], col[3], 1)
                            love.graphics.circle("fill", fx, fy-6, 2.5)
                            love.graphics.setColor(1, 1, 0.85, 1)
                            love.graphics.circle("fill", fx, fy-6, 0.8)
                        end
                    elseif pp.kind == "stall" then
                        -- canopied market stall: counter + striped awning
                        love.graphics.setColor(0, 0, 0, 0.45)
                        love.graphics.ellipse("fill", px, py, 36, 5, 10)
                        love.graphics.setColor(0.36, 0.22, 0.10, 1)
                        love.graphics.rectangle("fill", px-30, py-26, 60, 26)  -- counter
                        love.graphics.setColor(0.50, 0.30, 0.14, 1)
                        love.graphics.rectangle("fill", px-30, py-26, 60, 3)
                        love.graphics.setColor(0.30, 0.18, 0.08, 1)
                        love.graphics.rectangle("fill", px-26, py-46, 4, 20)  -- L post
                        love.graphics.rectangle("fill", px+22, py-46, 4, 20)  -- R post
                        -- striped awning
                        for s = 0, 5 do
                            local sx = px - 30 + s*12
                            local stripe = (s % 2 == 0)
                            love.graphics.setColor(stripe and 0.92 or 0.55, 0.20, 0.20, 1)
                            love.graphics.polygon("fill",
                                sx, py-46, sx+12, py-46,
                                sx+12-2, py-54, sx+2, py-54)
                        end
                        -- wares: little colored orbs on the counter
                        love.graphics.setColor(1.0, 0.85, 0.30, 1)
                        love.graphics.circle("fill", px-18, py-30, 3)
                        love.graphics.setColor(0.55, 0.85, 1.0, 1)
                        love.graphics.circle("fill", px-6, py-32, 4)
                        love.graphics.setColor(1.0, 0.45, 0.55, 1)
                        love.graphics.circle("fill", px+8, py-30, 3)
                        love.graphics.setColor(0.85, 0.55, 1.0, 1)
                        love.graphics.circle("fill", px+22, py-32, 4)
                    elseif pp.kind == "campfire" then
                        love.graphics.setColor(0, 0, 0, 0.45)
                        love.graphics.ellipse("fill", px, py, 22, 4, 8)
                        -- log ring
                        love.graphics.setColor(0.30, 0.18, 0.10, 1)
                        love.graphics.rectangle("fill", px-14, py-6, 28, 5)
                        love.graphics.setColor(0.20, 0.12, 0.06, 1)
                        love.graphics.rectangle("fill", px-14, py-6, 28, 1)
                        -- flame (animated)
                        local t  = love.timer.getTime()
                        local fh = 18 + math.sin(t*9 + pp.x*0.03) * 3
                        love.graphics.setColor(1.0, 0.60, 0.20, 0.85)
                        love.graphics.polygon("fill",
                            px-8, py-6, px+8, py-6,
                            px+5, py-fh*0.6, px-5, py-fh*0.5)
                        love.graphics.setColor(1.0, 0.85, 0.40, 1)
                        love.graphics.polygon("fill",
                            px-5, py-6, px+5, py-6,
                            px+2, py-fh, px-2, py-fh*0.85)
                        love.graphics.setColor(1, 1, 0.85, 1)
                        love.graphics.circle("fill", px, py-fh*0.55, 2)
                    elseif pp.kind == "sign" and pp.lines then
                        -- Wooden post + plank with control hints. Drawn as
                        -- a tall sign so first-time players can read the
                        -- mapping before entering the dungeon.
                        love.graphics.setColor(0, 0, 0, 0.45)
                        love.graphics.ellipse("fill", px, py, 18, 3, 8)
                        -- post
                        love.graphics.setColor(0.30, 0.18, 0.10, 1)
                        love.graphics.rectangle("fill", px-2, py-50, 4, 50)
                        -- plank
                        local pw, ph = 220, 80
                        local plx, ply = px - pw/2, py - 50 - ph
                        love.graphics.setColor(0, 0, 0, 0.55)
                        love.graphics.rectangle("fill", plx+3, ply+3, pw, ph)
                        love.graphics.setColor(0.42, 0.28, 0.16, 1)
                        love.graphics.rectangle("fill", plx, ply, pw, ph)
                        love.graphics.setColor(0.55, 0.36, 0.18, 1)
                        love.graphics.rectangle("fill", plx, ply, pw, 4)
                        love.graphics.setColor(0.22, 0.14, 0.06, 1)
                        love.graphics.rectangle("fill", plx, ply+ph-4, pw, 4)
                        love.graphics.rectangle("fill", plx, ply, 4, ph)
                        love.graphics.rectangle("fill", plx+pw-4, ply, 4, ph)
                        -- nail rivets at corners
                        love.graphics.setColor(0.20, 0.20, 0.24, 1)
                        love.graphics.rectangle("fill", plx+6,    ply+6,    3, 3)
                        love.graphics.rectangle("fill", plx+pw-9, ply+6,    3, 3)
                        love.graphics.rectangle("fill", plx+6,    ply+ph-9, 3, 3)
                        love.graphics.rectangle("fill", plx+pw-9, ply+ph-9, 3, 3)
                        -- text lines
                        local fSign = Font.new(11)
                        love.graphics.setFont(fSign)
                        for li, line in ipairs(pp.lines) do
                            love.graphics.setColor(0, 0, 0, 0.65)
                            love.graphics.printf(line, plx+1, ply + 9 + (li-1)*15+1, pw, "center")
                            love.graphics.setColor(1, 0.95, 0.78, 1)
                            love.graphics.printf(line, plx,   ply + 9 + (li-1)*15,   pw, "center")
                        end
                    end
                end
            end
        end
    end

    -- thin world boundary (left + right) so the level edges read clearly
    love.graphics.setColor(0, 0, 0, 0.55)
    love.graphics.rectangle("fill", -10, 0, 10, WORLD_H)
    love.graphics.rectangle("fill", WORLD_W, 0, 10, WORLD_H)

    Fx.drawWorld()

    -- 진각참 craters: dark scuff marks on the ground that fade out
    if #craters > 0 then
        for _, c in ipairs(craters) do
            local frac = c.t / c.T
            if frac > 0 then
                love.graphics.setColor(0.10, 0.07, 0.04, 0.55 * frac)
                love.graphics.ellipse("fill", c.x, c.y, c.r, c.r*0.42, 14)
                love.graphics.setColor(0.30, 0.20, 0.10, 0.55 * frac)
                love.graphics.ellipse("fill", c.x, c.y, c.r*0.78, c.r*0.32, 12)
                love.graphics.setColor(0.04, 0.03, 0.02, 0.70 * frac)
                love.graphics.ellipse("fill", c.x, c.y+c.r*0.05, c.r*0.42, c.r*0.16, 10)
            end
        end
    end

    -- 광휘참 light trails: glowing oblong that lingers on the ground.
    -- Geometry is precomputed at spawn; only fade/pulse vary per frame.
    if #lightTrails > 0 then
        local pulse = 0.85 + 0.15 * math.sin(love.timer.getTime() * 8)
        for _, lt in ipairs(lightTrails) do
            local frac = lt.t / lt.T
            if frac > 0 then
                local len, hw = lt.len, lt.halfW
                love.graphics.push()
                love.graphics.translate(lt.cx, lt.cy)
                love.graphics.rotate(lt.angle)
                love.graphics.setColor(0.65, 0.85, 1.0, 0.18 * frac * pulse)
                love.graphics.rectangle("fill", -len*0.5, -hw, len, hw*2, hw, hw)
                love.graphics.setColor(0.80, 0.93, 1.0, 0.32 * frac * pulse)
                love.graphics.rectangle("fill", -len*0.5, -hw*0.6, len, hw*1.2, hw*0.6, hw*0.6)
                love.graphics.setColor(1.0, 1.0, 1.0, 0.55 * frac)
                love.graphics.rectangle("fill", -len*0.5, -hw*0.18, len, hw*0.36, hw*0.18, hw*0.18)
                love.graphics.pop()
            end
        end
    end

    -- 삼월참 별자리 연결선: 3개의 푸른 초승달이 모두 그어진 직후 잠깐 등장
    if tripleConst and tripleConst.t > 0 then
        local frac = tripleConst.t / tripleConst.T
        local p1, p2, p3 = tripleConst.p1, tripleConst.p2, tripleConst.p3
        if p1 and p2 and p3 then
            love.graphics.setColor(0.55, 0.78, 1.00, 0.55 * frac)
            love.graphics.setLineWidth(2)
            love.graphics.line(p1.x, p1.y, p2.x, p2.y)
            love.graphics.line(p2.x, p2.y, p3.x, p3.y)
            love.graphics.setColor(0.85, 0.95, 1.00, 0.85 * frac)
            love.graphics.setLineWidth(1)
            love.graphics.line(p1.x, p1.y, p2.x, p2.y)
            love.graphics.line(p2.x, p2.y, p3.x, p3.y)
            -- four-pixel star at each moon center
            for _, p in ipairs({p1, p2, p3}) do
                love.graphics.setColor(1, 1, 1, 0.85 * frac)
                love.graphics.rectangle("fill", p.x-3, p.y-1, 6, 2)
                love.graphics.rectangle("fill", p.x-1, p.y-3, 2, 6)
            end
            love.graphics.setLineWidth(1)
        end
    end

    -- 광휘참 임팩트 빛기둥: 슬래시 끝 지점에서 잠깐 솟아오르는 수직 빛 막대
    if #lightPillars > 0 then
        for _, p in ipairs(lightPillars) do
            local frac = p.t / p.T
            if frac > 0 then
                local h = 240 * (0.55 + frac*0.45)
                love.graphics.setColor(0.65, 0.85, 1.0, 0.30 * frac)
                love.graphics.rectangle("fill", p.x-22, p.y-h, 44, h)
                love.graphics.setColor(0.85, 0.95, 1.0, 0.45 * frac)
                love.graphics.rectangle("fill", p.x-12, p.y-h, 24, h)
                love.graphics.setColor(1, 1, 1, 0.85 * frac)
                love.graphics.rectangle("fill", p.x-3, p.y-h, 6, h)
                -- top sparkle
                love.graphics.setColor(1, 1, 1, 0.95 * frac)
                love.graphics.circle("fill", p.x, p.y-h, 4 + 6*frac, 10)
                love.graphics.setColor(0.85, 0.95, 1.0, 0.55 * frac)
                love.graphics.circle("fill", p.x, p.y-h, 9 + 8*frac, 12)
            end
        end
    end

    -- hazards (spike zones — pulsing red disc)
    for _,hz in ipairs(hazards) do
        local pulse = 0.5+0.5*math.sin(hz.t*4)
        love.graphics.setColor(0.6,0.1,0.1, 0.18+pulse*0.10)
        love.graphics.circle("fill", hz.x, hz.y, hz.r)
        love.graphics.setColor(0.95,0.30,0.20, 0.55+pulse*0.30)
        love.graphics.setLineWidth(2)
        love.graphics.circle("line", hz.x, hz.y, hz.r)
        -- pixel spikes around perimeter
        for k=0,7 do
            local sa = k * math.pi/4
            local sx = hz.x+math.cos(sa)*(hz.r*0.65)
            local sy = hz.y+math.sin(sa)*(hz.r*0.65)
            love.graphics.setColor(0.85,0.85,0.92,0.85)
            love.graphics.rectangle("fill", math.floor(sx)-2, math.floor(sy)-3, 4, 6)
        end
        love.graphics.setLineWidth(1)
    end

    -- pickups (treasure chest): drawn as a wooden box with a glowing rune
    -- on its lid. After grabbed, the lid pops open and a fading glow lingers.
    for _,pk in ipairs(game.pickups) do
        if pk.kind == "chest" then
            local cx, cy = pk.x, pk.y
            local opened = pk.taken
            local breath = 0.5 + 0.5*math.sin(love.timer.getTime()*3.4)
            -- glow halo (pulses while sealed, fades after opening)
            local haloA = opened and (0.35 * math.max(0, pk.openT/1.6))
                                or  (0.35 + 0.15*breath)
            love.graphics.setColor(1.00, 0.82, 0.30, haloA)
            love.graphics.circle("fill", cx, cy-2, 28 + (opened and 16 or 4*breath))
            -- ground shadow
            love.graphics.setColor(0, 0, 0, 0.45)
            love.graphics.ellipse("fill", cx, cy+14, 22, 6, 8)
            -- chest body (wood + iron bands)
            love.graphics.setColor(0.34, 0.20, 0.10, 1)
            love.graphics.rectangle("fill", cx-18, cy-2, 36, 18)
            love.graphics.setColor(0.20, 0.12, 0.06, 1)
            love.graphics.rectangle("fill", cx-18, cy-2, 36, 2)   -- top lip
            love.graphics.rectangle("fill", cx-18, cy+14, 36, 2)  -- bottom lip
            love.graphics.setColor(0.12, 0.10, 0.06, 1)
            love.graphics.rectangle("fill", cx-3, cy-2, 6, 18)    -- center band
            -- lid
            love.graphics.setColor(0.46, 0.28, 0.14, 1)
            if opened then
                -- lid rotated up + ajar (rough silhouette)
                love.graphics.rectangle("fill", cx-18, cy-22, 36, 6)
                love.graphics.setColor(0.20, 0.12, 0.06, 1)
                love.graphics.rectangle("fill", cx-3, cy-22, 6, 6)
                -- inside glow when open
                love.graphics.setColor(1.0, 0.95, 0.50, 0.85)
                love.graphics.rectangle("fill", cx-14, cy-1, 28, 4)
            else
                love.graphics.rectangle("fill", cx-18, cy-12, 36, 12)
                love.graphics.setColor(0.20, 0.12, 0.06, 1)
                love.graphics.rectangle("fill", cx-3, cy-12, 6, 12)
                -- rune (glowing diamond) on the lid
                love.graphics.setColor(1.0, 0.92, 0.40, 0.55 + 0.45*breath)
                love.graphics.rectangle("fill", cx-2, cy-9, 4, 4)
                love.graphics.rectangle("fill", cx-3, cy-8, 6, 2)
                love.graphics.rectangle("fill", cx-1, cy-10, 2, 6)
            end
            -- label above (only while sealed)
            if not opened and pk.label then
                love.graphics.setColor(1, 0.95, 0.55, 0.92)
                local f = Font.new(12)
                love.graphics.setFont(f)
                local lw = f:getWidth(pk.label)
                love.graphics.print(pk.label, math.floor(cx - lw/2), math.floor(cy - 36))
            end
        elseif pk.kind == "altar" then
            local cx, cy = pk.x, pk.y
            local breath = 0.5 + 0.5*math.sin(love.timer.getTime()*2.6)
            local consumed = pk.taken
            -- glowing aura — purple while sealed, fades after touch
            local auraA = consumed and (0.40 * math.max(0, pk.openT/1.6))
                                    or (0.35 + 0.25*breath)
            love.graphics.setColor(0.65, 0.45, 1.0, auraA)
            love.graphics.circle("fill", cx, cy+6, 50 + (consumed and 10 or 6*breath))
            love.graphics.setColor(0.85, 0.65, 1.0, auraA*0.85)
            love.graphics.circle("fill", cx, cy+6, 28 + 4*breath)
            -- ground shadow
            love.graphics.setColor(0, 0, 0, 0.45)
            love.graphics.ellipse("fill", cx, cy+34, 30, 6, 8)
            -- pillar / altar block (3-stage column with rune face)
            love.graphics.setColor(0.16, 0.12, 0.22, 1)
            love.graphics.rectangle("fill", cx-22, cy-10, 44, 44)  -- base
            love.graphics.setColor(0.30, 0.22, 0.40, 1)
            love.graphics.rectangle("fill", cx-22, cy-10, 44, 4)
            love.graphics.setColor(0.10, 0.06, 0.14, 1)
            love.graphics.rectangle("fill", cx-22, cy+30, 44, 4)
            -- top capstone
            love.graphics.setColor(0.22, 0.16, 0.30, 1)
            love.graphics.rectangle("fill", cx-26, cy-18, 52, 8)
            -- rune carved face
            love.graphics.setColor(0.85, 0.55, 1.0, 0.35 + 0.55*breath)
            -- diamond rune
            love.graphics.rectangle("fill", cx-2, cy+2,  4, 4)
            love.graphics.rectangle("fill", cx-4, cy+4,  8, 4)
            love.graphics.rectangle("fill", cx-2, cy+8,  4, 4)
            -- pulsing motes drifting upward when sealed
            if not consumed then
                love.graphics.setColor(0.85, 0.75, 1.0, 0.65)
                local t = love.timer.getTime() * 1.4
                for i = 0, 3 do
                    local px = cx + math.sin(t + i*1.7) * 18
                    local py = cy + 18 - ((t*40 + i*20) % 70)
                    love.graphics.rectangle("fill", math.floor(px), math.floor(py), 2, 2)
                end
            end
            -- label
            if not consumed and pk.label then
                love.graphics.setColor(0.85, 0.75, 1.0, 0.92)
                local f = Font.new(12)
                love.graphics.setFont(f)
                local lw = f:getWidth(pk.label)
                love.graphics.print(pk.label, math.floor(cx - lw/2), math.floor(cy - 50))
            end
        elseif pk.kind == "rest" then
            -- Campfire: stones + animated flame + warm halo. Once "taken"
            -- (heal applied), flame dies down to coals and the label hides.
            local cx, cy = pk.x, pk.y
            local consumed = pk.taken
            local time = love.timer.getTime()
            -- warm halo
            local breath = 0.5 + 0.5*math.sin(time*2.6)
            local haloA = consumed and (0.20 * math.max(0, pk.openT/1.6))
                                    or (0.35 + 0.20*breath)
            love.graphics.setColor(1.0, 0.55, 0.20, haloA)
            love.graphics.circle("fill", cx, cy+4, 60 + 6*breath)
            love.graphics.setColor(1.0, 0.85, 0.40, haloA*0.85)
            love.graphics.circle("fill", cx, cy+4, 30 + 4*breath)
            -- ground shadow
            love.graphics.setColor(0, 0, 0, 0.45)
            love.graphics.ellipse("fill", cx, cy+18, 26, 5, 8)
            -- log ring
            love.graphics.setColor(0.30, 0.18, 0.10, 1)
            for k = -1, 1 do
                love.graphics.rectangle("fill", cx-16 + k*4, cy+8 + k, 30 - math.abs(k)*4, 4)
            end
            -- stones
            love.graphics.setColor(0.55, 0.55, 0.62, 1)
            love.graphics.circle("fill", cx-18, cy+14, 4)
            love.graphics.circle("fill", cx+16, cy+14, 4)
            love.graphics.setColor(0.40, 0.40, 0.46, 1)
            love.graphics.circle("fill", cx-22, cy+16, 3)
            love.graphics.circle("fill", cx+22, cy+16, 3)
            -- flame (alive while sealed; embers when consumed)
            if not consumed then
                local fh = 24 + math.sin(time*9)*4
                love.graphics.setColor(1.0, 0.55, 0.20, 0.85)
                love.graphics.polygon("fill",
                    cx-12, cy+6, cx+12, cy+6,
                    cx+6, cy-fh*0.6, cx-6, cy-fh*0.55)
                love.graphics.setColor(1.0, 0.85, 0.40, 1)
                love.graphics.polygon("fill",
                    cx-7, cy+6, cx+7, cy+6,
                    cx+3, cy-fh, cx-3, cy-fh*0.85)
                love.graphics.setColor(1, 1, 0.85, 1)
                love.graphics.circle("fill", cx, cy-fh*0.55, 3)
            else
                -- coals
                love.graphics.setColor(0.65, 0.30, 0.10, 0.85)
                love.graphics.rectangle("fill", cx-10, cy+4, 20, 4)
                love.graphics.setColor(1.0, 0.55, 0.20, 0.55*breath)
                love.graphics.rectangle("fill", cx-6, cy+4, 12, 2)
            end
            -- label
            if not consumed and pk.label then
                love.graphics.setColor(1.0, 0.85, 0.40, 0.92)
                local f = Font.new(12)
                love.graphics.setFont(f)
                local lw = f:getWidth(pk.label)
                love.graphics.print(pk.label, math.floor(cx - lw/2), math.floor(cy - 60))
            end
        end
    end

    -- portals (pixel rune ring + bobbing label)
    for _,p in ipairs(portals) do
        local bob = math.sin(p.bobT)*3
        love.graphics.setColor(p.palette.P[1], p.palette.P[2], p.palette.P[3], 0.45)
        love.graphics.circle("fill", p.x, p.y, p.r+8)
        drawPx(p.x, p.y+bob, SPR_PORTAL, p.palette, 7)
        love.graphics.setColor(1,1,1,0.85)
        love.graphics.setFont(Font.new(14))
        local lw = Font.new(14):getWidth(p.label)
        love.graphics.print(p.label, math.floor(p.x-lw/2), math.floor(p.y - p.r - 30 + bob))
    end

    -- npcs (pixel sprite + label)
    for _,n in ipairs(npcs) do
        love.graphics.setColor(0,0,0,0.30)
        love.graphics.ellipse("fill", n.x, n.y+pl.size-2, pl.size*0.85, pl.size*0.30, 8)
        drawPx(n.x, n.y, n.sprite, n.palette, 4)
        if n.label then
            love.graphics.setColor(1,1,1,0.85)
            love.graphics.setFont(Font.new(12))
            local lw = Font.new(12):getWidth(n.label)
            love.graphics.print(n.label, math.floor(n.x-lw/2), math.floor(n.y - 36))
        end
    end

    -- enemies (pixel sprites)
    for _,e in ipairs(enemies) do
        if not e.dead then
            -- attack telegraph: red danger zone aimed at current player position,
            -- intensifying as the wind-up nears completion. dur tracks the
            -- per-kind telegraph length stored when the wind-up began so brute
            -- (0.75s) and archer (0.6s) tells fill in correctly.
            if e.atk and e.atk.state == "telegraph" then
                local atk = e.atk
                local dur = atk.maxTimer or (atk.parryable and 0.5 or 0.35)
                local prog = math.max(0, math.min(1, 1 - atk.timer/dur))
                local ang = math.atan2(pl.y - e.y, pl.x - e.x)
                if atk.kind == "lunge" then
                    -- brutes get a wider, longer-reach danger zone.
                    local rlen = (e.kind == "brute") and 240 or 200
                    local rW   = (e.kind == "brute") and 36  or 22
                    Fx.drawDangerRect(e.x, e.y, ang, rlen, rW, prog)
                elseif atk.kind == "shoot" then
                    -- archers fire a 2-arrow volley (split fan); melee goblins
                    -- fire 3 in a tight spread (existing behavior).
                    if e.kind == "archer" then
                        for _, k in ipairs({-0.10, 0.10}) do
                            Fx.drawDangerRect(e.x, e.y, ang + k, 600, 5, prog*0.95)
                        end
                    else
                        for k = -1, 1 do
                            Fx.drawDangerRect(e.x, e.y, ang + k*0.18, 460, 4, prog*0.9)
                        end
                    end
                else  -- melee
                    Fx.drawDangerCone(e.x, e.y, ang, 84, math.pi*0.30, prog)
                end
            end
            local bww=e.size*2.7; local bx=math.floor(e.x-bww/2); local by=math.floor(e.y-e.size-15)
            love.graphics.setColor(0.06,0.04,0.04); love.graphics.rectangle("fill",bx,by,bww,4)
            local hf=e.hp/e.maxHp
            love.graphics.setColor(1-hf*0.4,hf*0.45,0.08); love.graphics.rectangle("fill",bx,by,bww*hf,4)
            -- ground shadow
            love.graphics.setColor(0,0,0,0.30)
            love.graphics.ellipse("fill",e.x,e.y+e.size-3,e.size*0.85,e.size*0.30,8)
            -- parry telegraph: pulsing purple aura BEHIND the sprite
            if (e.parryGlow or 0) > 0 then
                local pulse = 0.5 + 0.5*math.sin(love.timer.getTime()*22)
                love.graphics.setColor(0.62, 0.18, 1.0, 0.40 + pulse*0.30)
                love.graphics.circle("fill", e.x, e.y, e.size+8+pulse*5)
                love.graphics.setColor(0.92, 0.45, 1.0, 0.70 + pulse*0.20)
                love.graphics.setLineWidth(2)
                love.graphics.circle("line", e.x, e.y, e.size+12+pulse*4)
                love.graphics.setLineWidth(1)
            end
            -- pixel sprite (flash white when hit / purple while telegraphing).
            -- Sprite + palette pick by kind so archers/brutes read distinctly.
            local kv = KIND_VIS[e.kind]
            local sprite, pal
            if kv then
                sprite, pal = kv.sprite, kv.palette
            else
                sprite = SPR_ENEMY
                pal = e.special and PAL_SPECIAL or PAL_ENEMY
            end
            local sc  = e.spriteScale or 4
            if e.hitTimer>0 then
                local k=math.min(1, 0.4+e.hitTimer*4)
                drawPx(e.x, e.y-2, sprite, pal, sc, {1+k, 1+k, 1+k})
            elseif (e.parryGlow or 0) > 0 then
                drawPx(e.x, e.y-2, sprite, pal, sc, {0.85, 0.55, 1.30})
            else
                drawPx(e.x, e.y-2, sprite, pal, sc)
            end
        end
    end

    -- enemy projectiles
    for _,p in ipairs(enemyProjs) do
        if p.kind == "arrow" then
            -- pixel arrow: shaft + fletching + amber head, drawn rotated
            love.graphics.push()
            love.graphics.translate(p.x, p.y)
            love.graphics.rotate(p.angle or math.atan2(p.vy, p.vx))
            -- shaft
            love.graphics.setColor(0.55, 0.40, 0.22, 1)
            love.graphics.rectangle("fill", -10, -1, 18, 2)
            -- fletching (back)
            love.graphics.setColor(0.85, 0.85, 0.92, 1)
            love.graphics.polygon("fill", -10, -3, -6, 0, -10, 3)
            love.graphics.setColor(0.55, 0.55, 0.65, 1)
            love.graphics.polygon("fill", -12, -2, -8, 0, -12, 2)
            -- arrow head (front)
            love.graphics.setColor(0.95, 0.78, 0.30, 1)
            love.graphics.polygon("fill", 8, -3, 13, 0, 8, 3)
            -- bright tip
            love.graphics.setColor(1, 0.95, 0.55, 1)
            love.graphics.rectangle("fill", 12, 0, 2, 1)
            love.graphics.pop()
        else
            love.graphics.setColor(0.55, 0.10, 0.10, 0.45); love.graphics.circle("fill",p.x,p.y,p.size+5)
            love.graphics.setColor(0.92, 0.18, 0.18);       love.graphics.circle("fill",p.x,p.y,p.size)
            love.graphics.setColor(1, 0.65, 0.55, 0.85);    love.graphics.circle("fill",p.x,p.y,p.size*0.40)
        end
    end

    -- boss
    if boss then
        for _,p in ipairs(boss.projs) do
            local kind = p.kind or "orb"
            if kind == "spear" then
                -- lance-shaped purple projectile, rotated to its angle
                love.graphics.push()
                love.graphics.translate(p.x, p.y)
                love.graphics.rotate(p.angle or math.atan2(p.vy, p.vx))
                love.graphics.setColor(0.55, 0.20, 0.85, 0.35)
                love.graphics.polygon("fill", -16, -8, 18, 0, -16, 8)  -- soft halo
                love.graphics.setColor(0.85, 0.45, 1.00, 1)
                love.graphics.polygon("fill", -12, -5, 14, 0, -12, 5)
                love.graphics.setColor(1, 1, 1, 1)
                love.graphics.polygon("fill", -5, -2, 12, 0, -5, 2)
                love.graphics.setColor(0.40, 0.15, 0.65, 1)
                love.graphics.rectangle("fill", -16, -1, 6, 2)        -- shaft butt
                love.graphics.pop()
            elseif kind == "shadow" then
                -- inky black orb with violet glow
                love.graphics.setColor(0.20, 0.05, 0.30, 0.45)
                love.graphics.circle("fill", p.x, p.y, p.size+10)
                love.graphics.setColor(0.10, 0.04, 0.18, 1)
                love.graphics.circle("fill", p.x, p.y, p.size)
                love.graphics.setColor(0.85, 0.45, 1.00, 0.85)
                love.graphics.circle("fill", p.x, p.y, p.size*0.4)
            elseif kind == "homing" then
                -- pulsing purple eye-orb with a tail wisp behind it
                local pT = 0.55 + 0.45*math.sin(love.timer.getTime()*8 + p.x*0.01)
                love.graphics.setColor(0.45, 0.15, 0.85, 0.30 + pT*0.20)
                love.graphics.circle("fill", p.x, p.y, p.size+12)
                love.graphics.setColor(0.28, 0.08, 0.45, 1)
                love.graphics.circle("fill", p.x, p.y, p.size)
                love.graphics.setColor(1, 1, 1, 0.85)
                love.graphics.circle("fill", p.x, p.y, p.size*0.40)
                love.graphics.setColor(0.85, 0.55, 1.0, 0.95)
                love.graphics.circle("fill", p.x, p.y, p.size*0.18)
            elseif kind == "swordwave" then
                -- horizontal sword-wind crescent. Long red-orange streak
                -- with a bright white core, oriented along its travel.
                local dirSign = (p.vx >= 0) and 1 or -1
                love.graphics.push()
                love.graphics.translate(p.x, p.y)
                love.graphics.scale(dirSign, 1)
                love.graphics.setColor(1.0, 0.45, 0.30, 0.40)
                love.graphics.polygon("fill", -36,-22, 22,-6, 22,6, -36,22)
                love.graphics.setColor(1.0, 0.78, 0.42, 0.90)
                love.graphics.polygon("fill", -28,-14, 18,-4, 18,4, -28,14)
                love.graphics.setColor(1, 1, 1, 1)
                love.graphics.polygon("fill", -22,-5, 16,-2, 16,2, -22,5)
                love.graphics.setColor(1, 0.95, 0.75, 0.55)
                love.graphics.rectangle("fill", -50, -2, 26, 4)
                love.graphics.pop()
            else  -- orb (default red)
                love.graphics.setColor(0.60,0.05,0.08,0.40); love.graphics.circle("fill",p.x,p.y,p.size+9)
                love.graphics.setColor(0.88,0.12,0.15);      love.graphics.circle("fill",p.x,p.y,p.size)
                love.graphics.setColor(1,0.55,0.55,0.85);    love.graphics.circle("fill",p.x,p.y,p.size*0.40)
            end
        end

        if not boss.dead then
            local t=love.timer.getTime()
            local pulse=0.5+0.5*math.sin(t*3.8)
            local p2=boss.phase==2

            -- attack telegraph: red danger zone for wind-up moves.
            -- Dash/slam commit to horizontal-only on launch (b.dashAngle = toPlayerH),
            -- so the tell must mirror that — using the live vertical-aware angle
            -- here would lie to the player when they're mid-air.
            if boss.state == "windup" then
                local prog = math.max(0, math.min(1, 1 - boss.timer/0.5))
                local horiz = (pl.x >= boss.x) and 0 or math.pi
                if boss.windupKind == "dash" then
                    -- Dash telegraph reaches the actual sweep distance.
                    -- speed = 1200 + 220*(phase-1); duration = 0.20s.
                    local dspd  = 1200 + (boss.phase - 1) * 220
                    local reach = dspd * 0.20 * 1.05
                    Fx.drawDangerRect(boss.x, boss.y, horiz, reach, 48, prog)
                else  -- slam
                    local sspd  = 900 + (boss.phase - 1) * 150
                    local reach = math.min(sspd * 0.65, 520)
                    Fx.drawDangerRect(boss.x, boss.y, horiz, reach, 64, prog)
                end
                -- Attack name floats above the boss head so the player can
                -- decide whether to parry, jump, or run before the commit.
                local label = (boss.windupKind == "dash") and "DASH"
                              or "SLAM"
                love.graphics.setFont(Font.new(18))
                love.graphics.setColor(0, 0, 0, 0.65)
                love.graphics.printf(label, math.floor(boss.x)-99, math.floor(boss.y - boss.size - 60)+1, 200, "center")
                love.graphics.setColor(1, 0.55, 0.55, 0.85 + prog*0.15)
                love.graphics.printf(label, math.floor(boss.x)-100, math.floor(boss.y - boss.size - 60), 200, "center")
            elseif boss.state == "burst" then
                local prog = math.max(0, math.min(1, 1 - boss.timer/0.55))
                local ang = math.atan2(pl.y - boss.y, pl.x - boss.x)
                local count = 7 + (boss.phase-1)*2
                for i = 0, count-1 do
                    local fa = ang + (i - (count-1)/2) * (math.pi*0.20)
                    Fx.drawDangerRect(boss.x, boss.y, fa, 540, 5, prog*0.85)
                end
                love.graphics.setFont(Font.new(18))
                love.graphics.setColor(0, 0, 0, 0.65)
                love.graphics.printf("BURST", math.floor(boss.x)-99, math.floor(boss.y - boss.size - 60)+1, 200, "center")
                love.graphics.setColor(1, 0.55, 0.55, 0.95)
                love.graphics.printf("BURST", math.floor(boss.x)-100, math.floor(boss.y - boss.size - 60), 200, "center")
            elseif boss.state == "pillarcast" and boss.pillars then
                love.graphics.setFont(Font.new(18))
                love.graphics.setColor(0, 0, 0, 0.65)
                love.graphics.printf("PILLARS", math.floor(boss.x)-99, math.floor(boss.y - boss.size - 60)+1, 200, "center")
                love.graphics.setColor(1, 0.55, 0.55, 0.95)
                love.graphics.printf("PILLARS", math.floor(boss.x)-100, math.floor(boss.y - boss.size - 60), 200, "center")
                -- pillar cast visuals: while telegraphing, paint a red
                -- "danger column" that brightens as time runs out. While
                -- erupting, draw a tall sword-shaped white-hot blade.
                for _, pp in ipairs(boss.pillars) do
                    if pp.telegraphT and pp.telegraphT > 0 then
                        local prog = math.max(0, math.min(1, 1 - pp.telegraphT/0.85))
                        -- ground rune disc (telegraph footprint)
                        love.graphics.setColor(0.95, 0.20, 0.30, 0.20 + prog*0.45)
                        love.graphics.ellipse("fill", pp.x, GROUND_Y, 30, 8, 12)
                        love.graphics.setColor(1, 0.55, 0.55, 0.30 + prog*0.55)
                        love.graphics.setLineWidth(2)
                        love.graphics.ellipse("line", pp.x, GROUND_Y, 30, 8, 12)
                        love.graphics.setLineWidth(1)
                        -- vertical danger bar that fills from ground upward
                        local fillH = 280 * prog
                        love.graphics.setColor(0.95, 0.18, 0.30, 0.25 + prog*0.30)
                        love.graphics.rectangle("fill", pp.x-12, GROUND_Y-fillH, 24, fillH)
                        love.graphics.setColor(1, 0.40, 0.50, 0.55 + prog*0.30)
                        love.graphics.rectangle("fill", pp.x-2, GROUND_Y-fillH, 4, fillH)
                    elseif pp.eruptT and pp.eruptT > 0 then
                        local frac = pp.eruptT / pp.ERUPT_DUR
                        local h = 320
                        -- outer red glow
                        love.graphics.setColor(1, 0.30, 0.32, 0.55*frac)
                        love.graphics.rectangle("fill", pp.x-22, GROUND_Y-h, 44, h)
                        -- mid white-hot
                        love.graphics.setColor(1, 0.85, 0.85, 0.85*frac)
                        love.graphics.rectangle("fill", pp.x-10, GROUND_Y-h, 20, h)
                        -- bright center
                        love.graphics.setColor(1, 1, 1, 0.95*frac)
                        love.graphics.rectangle("fill", pp.x-3, GROUND_Y-h, 6, h)
                        -- pommel diamond at tip
                        love.graphics.setColor(1, 0.92, 0.55, frac)
                        love.graphics.rectangle("fill", pp.x-6, GROUND_Y-h-4, 12, 4)
                        love.graphics.rectangle("fill", pp.x-3, GROUND_Y-h-8, 6, 4)
                        -- crossguard near ground
                        love.graphics.setColor(0.85, 0.30, 0.32, 0.85*frac)
                        love.graphics.rectangle("fill", pp.x-22, GROUND_Y-22, 44, 5)
                    end
                end
            -- ── Spin-shot windup ─────────────────────────────────
            elseif boss.state == "spinShot" then
                local prog = math.max(0, math.min(1, 1 - boss.timer/0.65))
                love.graphics.setFont(Font.new(18))
                love.graphics.setColor(0, 0, 0, 0.65)
                love.graphics.printf("SPIN-SHOT", math.floor(boss.x)-99, math.floor(boss.y - boss.size - 60)+1, 200, "center")
                love.graphics.setColor(1, 0.55, 0.55, 0.95)
                love.graphics.printf("SPIN-SHOT", math.floor(boss.x)-100, math.floor(boss.y - boss.size - 60), 200, "center")
                -- charging ring around the boss
                local rr = 60 + prog*60
                love.graphics.setColor(1, 0.30, 0.35, 0.30 + prog*0.50)
                love.graphics.setLineWidth(3)
                love.graphics.circle("line", boss.x, boss.y, rr)
                love.graphics.setLineWidth(1)
                love.graphics.setColor(1, 0.55, 0.55, 0.20 + prog*0.40)
                love.graphics.circle("fill", boss.x, boss.y, rr*0.55)
            -- ── Shadow-spear telegraph ───────────────────────────
            elseif boss.state == "shadowSpear" and boss.spears then
                love.graphics.setFont(Font.new(18))
                love.graphics.setColor(0, 0, 0, 0.65)
                love.graphics.printf("SPEARS", math.floor(boss.x)-99, math.floor(boss.y - boss.size - 60)+1, 200, "center")
                love.graphics.setColor(0.85, 0.55, 1.0, 0.95)
                love.graphics.printf("SPEARS", math.floor(boss.x)-100, math.floor(boss.y - boss.size - 60), 200, "center")
                for _, sp in ipairs(boss.spears) do
                    if sp.telegraphT and sp.telegraphT > 0 then
                        local prog = math.max(0, math.min(1, 1 - sp.telegraphT/0.80))
                        Fx.drawDangerRect(boss.x, boss.y, sp.angle, 1100, 8, prog*0.95)
                    end
                end
            -- ── Tele-strike telegraph ────────────────────────────
            elseif boss.state == "teleStrike" then
                local prog = math.max(0, math.min(1, 1 - boss.timer/0.40))
                Fx.drawDangerRect(boss.x, boss.y, boss.dashAngle, 220, 38, prog)
                love.graphics.setFont(Font.new(18))
                love.graphics.setColor(0, 0, 0, 0.65)
                love.graphics.printf("TELE-STRIKE", math.floor(boss.x)-99, math.floor(boss.y - boss.size - 60)+1, 200, "center")
                love.graphics.setColor(0.85, 0.55, 1.0, 0.95)
                love.graphics.printf("TELE-STRIKE", math.floor(boss.x)-100, math.floor(boss.y - boss.size - 60), 200, "center")
            -- ── Cross-laser pre-warm + fire ──────────────────────
            elseif boss.state == "crossLaserPre" then
                local prog = math.max(0, math.min(1, 1 - boss.timer/0.85))
                -- horizontal corridor warning
                love.graphics.setColor(0.85, 0.45, 1.0, 0.18 + prog*0.40)
                love.graphics.rectangle("fill", 0, boss.y-32, WORLD_W, 64)
                -- vertical corridor warning
                love.graphics.rectangle("fill", boss.x-32, 0, 64, WORLD_H)
                love.graphics.setFont(Font.new(18))
                love.graphics.setColor(0, 0, 0, 0.65)
                love.graphics.printf("CROSS-LASER", math.floor(boss.x)-99, math.floor(boss.y - boss.size - 60)+1, 200, "center")
                love.graphics.setColor(0.85, 0.55, 1.0, 0.95)
                love.graphics.printf("CROSS-LASER", math.floor(boss.x)-100, math.floor(boss.y - boss.size - 60), 200, "center")
            elseif boss.state == "crossLaserFire" then
                local frac = (boss.crossLaserT or 0) / 0.45
                if frac < 0 then frac = 0 end
                -- bright horizontal beam
                love.graphics.setColor(0.85, 0.45, 1.0, 0.55*frac)
                love.graphics.rectangle("fill", 0, boss.y-30, WORLD_W, 60)
                love.graphics.setColor(1, 1, 1, 0.85*frac)
                love.graphics.rectangle("fill", 0, boss.y-6, WORLD_W, 12)
                -- bright vertical beam
                love.graphics.setColor(0.85, 0.45, 1.0, 0.55*frac)
                love.graphics.rectangle("fill", boss.x-30, 0, 60, WORLD_H)
                love.graphics.setColor(1, 1, 1, 0.85*frac)
                love.graphics.rectangle("fill", boss.x-6, 0, 12, WORLD_H)
            -- ── Sword Rain ult ───────────────────────────────────
            elseif boss.state == "ultSwordRain" and boss.swordRain then
                love.graphics.setFont(Font.new(20))
                love.graphics.setColor(0, 0, 0, 0.65)
                love.graphics.printf("ULT — 검우", math.floor(boss.x)-99, math.floor(boss.y - boss.size - 60)+1, 200, "center")
                love.graphics.setColor(1, 0.45, 0.30, 1)
                love.graphics.printf("ULT — 검우", math.floor(boss.x)-100, math.floor(boss.y - boss.size - 60), 200, "center")
                for _, sr in ipairs(boss.swordRain) do
                    if sr.telegraphT and sr.telegraphT > 0 then
                        local prog = math.max(0, math.min(1, 1 - sr.telegraphT/0.55))
                        love.graphics.setColor(0.95, 0.30, 0.25, 0.25 + prog*0.50)
                        love.graphics.ellipse("fill", sr.x, GROUND_Y, 26, 7, 12)
                        local fillH = 220 * prog
                        love.graphics.setColor(0.95, 0.18, 0.20, 0.20 + prog*0.30)
                        love.graphics.rectangle("fill", sr.x-9, GROUND_Y-fillH, 18, fillH)
                    elseif sr.eruptT and sr.eruptT > 0 then
                        local frac = sr.eruptT / sr.ERUPT_DUR
                        local h = 280
                        love.graphics.setColor(1, 0.30, 0.30, 0.55*frac)
                        love.graphics.rectangle("fill", sr.x-16, GROUND_Y-h, 32, h)
                        love.graphics.setColor(1, 0.85, 0.85, 0.85*frac)
                        love.graphics.rectangle("fill", sr.x-7, GROUND_Y-h, 14, h)
                        love.graphics.setColor(1, 1, 1, 0.95*frac)
                        love.graphics.rectangle("fill", sr.x-2, GROUND_Y-h, 4, h)
                    end
                end
            -- ── Dark Rings ult ───────────────────────────────────
            elseif boss.state == "ultDarkRings" then
                love.graphics.setFont(Font.new(20))
                love.graphics.setColor(0, 0, 0, 0.65)
                love.graphics.printf("ULT — 어둠의 잠식", math.floor(boss.x)-149, math.floor(boss.y - boss.size - 60)+1, 300, "center")
                love.graphics.setColor(0.85, 0.45, 1.0, 1)
                love.graphics.printf("ULT — 어둠의 잠식", math.floor(boss.x)-150, math.floor(boss.y - boss.size - 60), 300, "center")
                -- pulsating dark aura
                local p = 0.55 + 0.45*math.sin(love.timer.getTime()*8)
                love.graphics.setColor(0.40, 0.10, 0.65, 0.30*p)
                love.graphics.circle("fill", boss.x, boss.y, boss.size + 30 + p*8)
            -- ── Cross Dash ult ───────────────────────────────────
            elseif boss.state == "ultCrossDash" then
                love.graphics.setFont(Font.new(20))
                love.graphics.setColor(0, 0, 0, 0.65)
                love.graphics.printf("ULT — 종언의 일격", math.floor(boss.x)-149, math.floor(boss.y - boss.size - 60)+1, 300, "center")
                love.graphics.setColor(1, 0.85, 0.30, 1)
                love.graphics.printf("ULT — 종언의 일격", math.floor(boss.x)-150, math.floor(boss.y - boss.size - 60), 300, "center")
            -- ── New patterns ─────────────────────────────────────
            elseif boss.state == "meteor" then
                love.graphics.setFont(Font.new(18))
                love.graphics.setColor(0, 0, 0, 0.65)
                love.graphics.printf("METEOR", math.floor(boss.x)-99, math.floor(boss.y - boss.size - 60)+1, 200, "center")
                love.graphics.setColor(1, 0.55, 0.45, 0.95)
                love.graphics.printf("METEOR", math.floor(boss.x)-100, math.floor(boss.y - boss.size - 60), 200, "center")
            elseif boss.state == "shockwavePre" then
                local prog = math.max(0, math.min(1, 1 - boss.timer/0.90))
                love.graphics.setFont(Font.new(18))
                love.graphics.setColor(0, 0, 0, 0.65)
                love.graphics.printf("SHOCKWAVE", math.floor(boss.x)-99, math.floor(boss.y - boss.size - 60)+1, 200, "center")
                love.graphics.setColor(1, 0.55, 0.45, 0.95)
                love.graphics.printf("SHOCKWAVE", math.floor(boss.x)-100, math.floor(boss.y - boss.size - 60), 200, "center")
                -- ground danger band underneath the boss → spreads outward
                love.graphics.setColor(1, 0.40, 0.30, 0.18 + prog*0.40)
                love.graphics.rectangle("fill", 0, GROUND_Y-12, WORLD_W, 16)
            elseif boss.state == "safezone" then
                love.graphics.setFont(Font.new(18))
                love.graphics.setColor(0, 0, 0, 0.65)
                love.graphics.printf("SAFE ZONE", math.floor(boss.x)-99, math.floor(boss.y - boss.size - 60)+1, 200, "center")
                love.graphics.setColor(0.85, 1.0, 0.55, 0.95)
                love.graphics.printf("SAFE ZONE", math.floor(boss.x)-100, math.floor(boss.y - boss.size - 60), 200, "center")
            elseif boss.state == "platformShatter" then
                love.graphics.setFont(Font.new(18))
                love.graphics.setColor(0, 0, 0, 0.65)
                love.graphics.printf("PLATFORM SHATTER", math.floor(boss.x)-149, math.floor(boss.y - boss.size - 60)+1, 300, "center")
                love.graphics.setColor(1, 0.45, 0.55, 0.95)
                love.graphics.printf("PLATFORM SHATTER", math.floor(boss.x)-150, math.floor(boss.y - boss.size - 60), 300, "center")
                if boss.shatterPlat then
                    local plt = boss.shatterPlat
                    -- bolt of energy from boss to platform centre
                    local cx = plt.x + plt.w*0.5
                    Fx.lightning(boss.x, boss.y, cx, plt.y+6, 0.06)
                end
            elseif boss.state == "swordWavePre" then
                local prog = math.max(0, math.min(1, 1 - boss.timer/1.00))
                local dirSign = (pl.x >= boss.x) and 1 or -1
                love.graphics.setFont(Font.new(18))
                love.graphics.setColor(0, 0, 0, 0.65)
                love.graphics.printf("SWORD-WIND", math.floor(boss.x)-99, math.floor(boss.y - boss.size - 60)+1, 200, "center")
                love.graphics.setColor(1, 0.78, 0.40, 0.95)
                love.graphics.printf("SWORD-WIND", math.floor(boss.x)-100, math.floor(boss.y - boss.size - 60), 200, "center")
                -- two telegraph bands: low (jumpable) + high
                love.graphics.setColor(1, 0.55, 0.30, 0.20 + prog*0.40)
                local span = 1100
                local x1 = boss.x + (dirSign>0 and 0 or -span)
                love.graphics.rectangle("fill", x1, GROUND_Y-44, span, 22)
                love.graphics.rectangle("fill", x1, GROUND_Y-272, span, 22)
            elseif boss.state == "diveBombClimb" then
                love.graphics.setFont(Font.new(20))
                love.graphics.setColor(0, 0, 0, 0.65)
                love.graphics.printf("DIVE BOMB", math.floor(boss.x)-99, math.floor(boss.y - boss.size - 60)+1, 200, "center")
                love.graphics.setColor(1, 0.55, 0.45, 1)
                love.graphics.printf("DIVE BOMB", math.floor(boss.x)-100, math.floor(boss.y - boss.size - 60), 200, "center")
            elseif boss.state == "diveBombPlunge" then
                -- vertical danger column from boss → ground
                love.graphics.setColor(1, 0.30, 0.30, 0.45)
                love.graphics.rectangle("fill", boss.x-30, boss.y, 60, GROUND_Y - boss.y)
                love.graphics.setColor(1, 0.85, 0.55, 0.85)
                love.graphics.rectangle("fill", boss.x-6,  boss.y, 12, GROUND_Y - boss.y)
            elseif boss.state == "aerialBarrage" then
                love.graphics.setFont(Font.new(18))
                love.graphics.setColor(0, 0, 0, 0.65)
                love.graphics.printf("BARRAGE", math.floor(boss.x)-99, math.floor(boss.y - boss.size - 60)+1, 200, "center")
                love.graphics.setColor(0.85, 0.55, 1.0, 0.95)
                love.graphics.printf("BARRAGE", math.floor(boss.x)-100, math.floor(boss.y - boss.size - 60), 200, "center")
            end

            -- ── Active-pattern world overlays (run regardless of state)
            -- These pieces of state out-live the source pattern's state
            -- (e.g. shockwaves keep traveling after the boss has moved on),
            -- so they paint outside the elseif chain.
            if boss.meteors then
                for _, m in ipairs(boss.meteors) do
                    if m.telegraphT and m.telegraphT > 0 then
                        local prog = math.max(0, math.min(1, 1 - m.telegraphT/1.4))
                        love.graphics.setColor(0.95, 0.20, 0.30, 0.20 + prog*0.55)
                        love.graphics.ellipse("fill", m.x, GROUND_Y, 60+prog*30, 12, 14)
                        love.graphics.setColor(1, 0.55, 0.55, 0.55+prog*0.30)
                        love.graphics.setLineWidth(2)
                        love.graphics.ellipse("line", m.x, GROUND_Y, 60+prog*30, 12, 14)
                        love.graphics.setLineWidth(1)
                    elseif m.falling then
                        local mx, my = m.x, m.fallY
                        love.graphics.setColor(0.55, 0.10, 0.05, 0.45)
                        love.graphics.circle("fill", mx, my, 22)
                        love.graphics.setColor(0.85, 0.30, 0.18, 1)
                        love.graphics.circle("fill", mx, my, 16)
                        love.graphics.setColor(1, 0.65, 0.30, 1)
                        love.graphics.circle("fill", mx-3, my-3, 7)
                        -- trailing flame streak
                        love.graphics.setColor(1, 0.45, 0.20, 0.55)
                        love.graphics.polygon("fill", mx-12, my-30, mx+12, my-30, mx, my-6)
                    elseif (m.impactT or 0) > 0 then
                        local frac = m.impactT/0.35
                        love.graphics.setColor(1, 0.45, 0.30, 0.55*frac)
                        love.graphics.ellipse("fill", m.x, GROUND_Y-2, 90, 16, 14)
                        love.graphics.setColor(1, 0.85, 0.55, 0.85*frac)
                        love.graphics.ellipse("fill", m.x, GROUND_Y-2, 50, 9, 12)
                    end
                end
            end
            if boss.shockwaves then
                for _, sw in ipairs(boss.shockwaves) do
                    -- crescent-shaped ground wave
                    love.graphics.setColor(1, 0.45, 0.25, 0.45)
                    love.graphics.rectangle("fill", sw.x-30, GROUND_Y-30, 60, 30)
                    love.graphics.setColor(1, 0.85, 0.55, 0.85)
                    love.graphics.rectangle("fill", sw.x-12, GROUND_Y-22, 24, 22)
                    love.graphics.setColor(1, 1, 1, 0.95)
                    love.graphics.rectangle("fill", sw.x-3,  GROUND_Y-18, 6, 18)
                end
            end
            if boss.safeZone then
                local sz = boss.safeZone
                if sz.telegraphT and sz.telegraphT > 0 then
                    local prog = math.max(0, math.min(1, 1 - sz.telegraphT/1.6))
                    -- red storm wash everywhere
                    love.graphics.setColor(0.85, 0.20, 0.25, 0.18 + prog*0.30)
                    love.graphics.rectangle("fill", 0, 0, WORLD_W, WORLD_H)
                    -- safe circle shows green glow
                    local pT = 0.55 + 0.45*math.sin(love.timer.getTime()*8)
                    love.graphics.setColor(0.55, 1.0, 0.45, 0.30 + pT*0.25)
                    love.graphics.circle("fill", sz.x, sz.y, sz.r+10)
                    love.graphics.setColor(0.85, 1.0, 0.55, 0.85)
                    love.graphics.setLineWidth(3)
                    love.graphics.circle("line", sz.x, sz.y, sz.r)
                    love.graphics.setLineWidth(1)
                    -- safe-zone label
                    love.graphics.setFont(Font.new(13))
                    love.graphics.setColor(0, 0, 0, 0.65)
                    love.graphics.printf("SAFE", sz.x-49, sz.y-7, 100, "center")
                    love.graphics.setColor(0.85, 1.0, 0.55, 0.95)
                    love.graphics.printf("SAFE", sz.x-50, sz.y-8, 100, "center")
                elseif (sz.aftermath or 0) > 0 then
                    local frac = sz.aftermath/0.35
                    love.graphics.setColor(0.95, 0.30, 0.30, 0.50*frac)
                    love.graphics.rectangle("fill", 0, 0, WORLD_W, WORLD_H)
                end
            end
            if boss.grabHand then
                local g = boss.grabHand
                if g.telegraphT and g.telegraphT > 0 then
                    local prog = math.max(0, math.min(1, 1 - g.telegraphT/0.90))
                    -- ground-strip danger between boss.x and g.tx
                    local x1, x2 = math.min(boss.x, g.tx), math.max(boss.x, g.tx)
                    love.graphics.setColor(0.30, 0.10, 0.40, 0.25 + prog*0.45)
                    love.graphics.rectangle("fill", x1-30, GROUND_Y-44, x2-x1+60, 44)
                    love.graphics.setColor(0.85, 0.45, 1.0, 0.55+prog*0.30)
                    love.graphics.setLineWidth(2)
                    love.graphics.rectangle("line", x1-30, GROUND_Y-44, x2-x1+60, 44)
                    love.graphics.setLineWidth(1)
                elseif (g.reachT or 0) > 0 then
                    -- shadow arm extending from boss to target x at ground
                    local x1 = boss.x
                    local x2 = g.tx
                    love.graphics.setColor(0.10, 0.04, 0.18, 0.95)
                    love.graphics.rectangle("fill",
                        math.min(x1,x2), GROUND_Y-26,
                        math.abs(x2-x1)+8, 24)
                    love.graphics.setColor(0.85, 0.45, 1.0, 0.85)
                    -- claw at the far tip
                    local cx = (x1<x2) and (x2+4) or (x2-4)
                    love.graphics.polygon("fill",
                        cx, GROUND_Y-28,
                        cx + ((x1<x2) and 22 or -22), GROUND_Y-40,
                        cx + ((x1<x2) and 22 or -22), GROUND_Y-2,
                        cx, GROUND_Y-2)
                end
            end
            if boss.mirrors then
                for _, mr in ipairs(boss.mirrors) do
                    local frac = math.max(0, math.min(1, mr.life/2.4))
                    -- ghost copy of boss body — translucent purple ringed silhouette
                    love.graphics.setColor(0.55, 0.20, 0.85, 0.30*frac)
                    love.graphics.circle("fill", mr.x, mr.y, boss.size+12)
                    love.graphics.setColor(0.85, 0.45, 1.0, 0.55*frac)
                    love.graphics.circle("line", mr.x, mr.y, boss.size+8)
                    drawPx(mr.x, mr.y, SPR_BOSS, PAL_BOSS, 6, {0.40*frac, 0.20*frac, 0.85*frac})
                end
            end

            -- Phase-flavored aura color. Phase 1: red/orange. Phase 2:
            -- magenta/violet. Phase 3: searing white-orange + sky-blue rim.
            local p3 = boss.phase >= 3
            local auraR, auraG, auraB
            if     p3 then auraR, auraG, auraB = 1.00, 0.45, 0.20
            elseif p2 then auraR, auraG, auraB = 0.90, 0.04, 0.38
            else           auraR, auraG, auraB = 0.80, 0.04, 0.08
            end
            love.graphics.setColor(auraR, auraG, auraB, 0.22+pulse*0.14)
            love.graphics.circle("fill",boss.x,boss.y,boss.size+18+pulse*8)

            -- orbit ring
            local ringR, ringG, ringB
            if     p3 then ringR, ringG, ringB = 1.00, 0.85, 0.45
            elseif p2 then ringR, ringG, ringB = 1.00, 0.12, 0.55
            else           ringR, ringG, ringB = 0.90, 0.12, 0.18
            end
            love.graphics.setColor(ringR, ringG, ringB, 0.58)
            love.graphics.setLineWidth(2.5); love.graphics.circle("line",boss.x,boss.y,boss.size+8)

            -- rotating spikes
            for i=0,5 do
                local sa=boss.spinAngle+i*math.pi/3
                love.graphics.setColor(ringR, ringG*0.7, ringB*0.7, 0.72)
                love.graphics.setLineWidth(2)
                love.graphics.line(boss.x+math.cos(sa)*(boss.size+2), boss.y+math.sin(sa)*(boss.size+2),
                                   boss.x+math.cos(sa)*(boss.size+14+pulse*5), boss.y+math.sin(sa)*(boss.size+14+pulse*5))
            end

            -- Phase 2: jagged horns rising off the head silhouette.
            if p2 and not p3 then
                love.graphics.setColor(0.40, 0.10, 0.50, 1)
                love.graphics.polygon("fill",
                    boss.x-22, boss.y-boss.size+6,
                    boss.x-30, boss.y-boss.size-26,
                    boss.x-12, boss.y-boss.size-6)
                love.graphics.polygon("fill",
                    boss.x+22, boss.y-boss.size+6,
                    boss.x+30, boss.y-boss.size-26,
                    boss.x+12, boss.y-boss.size-6)
                love.graphics.setColor(0.85, 0.45, 1.0, 1)
                love.graphics.polygon("fill",
                    boss.x-22, boss.y-boss.size+6,
                    boss.x-26, boss.y-boss.size-18,
                    boss.x-15, boss.y-boss.size-4)
                love.graphics.polygon("fill",
                    boss.x+22, boss.y-boss.size+6,
                    boss.x+26, boss.y-boss.size-18,
                    boss.x+15, boss.y-boss.size-4)
            end

            -- Phase 3: bat-style wings + glowing rune halo + crown spikes.
            -- The wings flap with `boss.spinAngle` so they animate alongside
            -- the rotating spikes. Wings are drawn behind the body so the
            -- pixel boss reads cleanly in front.
            if p3 then
                local flap = math.sin(boss.spinAngle*0.6) * 6
                local wL = boss.size + 14
                local wH = boss.size + 22 + flap
                -- left wing
                love.graphics.setColor(0.20, 0.05, 0.10, 0.95)
                love.graphics.polygon("fill",
                    boss.x-12, boss.y-10,
                    boss.x-wL, boss.y-wH,
                    boss.x-wL-14, boss.y-12,
                    boss.x-wL-4, boss.y+18,
                    boss.x-wL+8, boss.y+10)
                love.graphics.setColor(0.55, 0.10, 0.10, 1)
                love.graphics.polygon("fill",
                    boss.x-12, boss.y-10,
                    boss.x-wL+6, boss.y-wH+8,
                    boss.x-wL+2, boss.y-wH+24,
                    boss.x-wL+10, boss.y-2)
                -- right wing
                love.graphics.setColor(0.20, 0.05, 0.10, 0.95)
                love.graphics.polygon("fill",
                    boss.x+12, boss.y-10,
                    boss.x+wL, boss.y-wH,
                    boss.x+wL+14, boss.y-12,
                    boss.x+wL+4, boss.y+18,
                    boss.x+wL-8, boss.y+10)
                love.graphics.setColor(0.55, 0.10, 0.10, 1)
                love.graphics.polygon("fill",
                    boss.x+12, boss.y-10,
                    boss.x+wL-6, boss.y-wH+8,
                    boss.x+wL-2, boss.y-wH+24,
                    boss.x+wL-10, boss.y-2)
                -- crown of horns
                love.graphics.setColor(0.10, 0.05, 0.10, 1)
                for i = -2, 2 do
                    local hx = boss.x + i*10
                    local hy0 = boss.y - boss.size
                    love.graphics.polygon("fill",
                        hx-4, hy0+4,
                        hx,   hy0-22 - math.abs(i)*-2,
                        hx+4, hy0+4)
                end
                love.graphics.setColor(1, 0.78, 0.45, 0.95)
                for i = -2, 2 do
                    local hx = boss.x + i*10
                    local hy0 = boss.y - boss.size
                    love.graphics.polygon("fill",
                        hx-2, hy0+2,
                        hx,   hy0-14,
                        hx+2, hy0+2)
                end
                -- glowing rune halo overhead
                local hp = 0.55 + 0.45*math.sin(love.timer.getTime()*4)
                love.graphics.setColor(1, 0.85, 0.45, 0.30 + hp*0.30)
                love.graphics.circle("line", boss.x, boss.y - boss.size - 38, 22+hp*4)
                love.graphics.setColor(1, 0.95, 0.65, 0.85)
                love.graphics.setLineWidth(2)
                love.graphics.circle("line", boss.x, boss.y - boss.size - 38, 22)
                love.graphics.setLineWidth(1)
            end

            -- parry telegraph: pulsing purple aura behind body
            if (boss.parryGlow or 0) > 0 then
                local pulse = 0.5 + 0.5*math.sin(love.timer.getTime()*22)
                love.graphics.setColor(0.62, 0.18, 1.0, 0.45 + pulse*0.30)
                love.graphics.circle("fill", boss.x, boss.y, boss.size+14+pulse*8)
                love.graphics.setColor(0.92, 0.45, 1.0, 0.75 + pulse*0.20)
                love.graphics.setLineWidth(3)
                love.graphics.circle("line", boss.x, boss.y, boss.size+18+pulse*6)
                love.graphics.setLineWidth(1)
            end
            -- pixel boss body — phase-tinted so the encounter visibly
            -- shifts between phases. Phase 1: default. Phase 2: violet.
            -- Phase 3: searing red-orange (corruption form).
            local bodyTint
            if boss.hitTimer>0 then
                local k=math.min(1,boss.hitTimer*5)
                bodyTint = {1+k, 1+k, 1+k}
            elseif (boss.parryGlow or 0) > 0 then
                bodyTint = {0.80, 0.50, 1.25}
            elseif p3 then
                bodyTint = {1.55, 0.65, 0.55}
            elseif p2 then
                bodyTint = {1.15, 0.85, 1.10}
            end
            drawPx(boss.x, boss.y, SPR_BOSS, PAL_BOSS, 6, bodyTint)

            -- 헤롱헤롱: dizzy stars + tweety birds when stunned
            if (boss.stun or 0) > 0 then
                local sa = love.timer.getTime() * 6
                local headY = boss.y - boss.size - 28
                for i = 0, 2 do
                    local a  = sa + i * (math.pi*2/3)
                    local sx = math.floor(boss.x + math.cos(a) * 36)
                    local sy = math.floor(headY + math.sin(a) * 10)
                    -- 4-pixel cross (yellow star)
                    love.graphics.setColor(1, 0.95, 0.30, 0.95)
                    love.graphics.rectangle("fill", sx-3, sy-1, 6, 2)
                    love.graphics.rectangle("fill", sx-1, sy-3, 2, 6)
                    love.graphics.setColor(1, 0.75, 0.10, 0.85)
                    love.graphics.rectangle("fill", sx-1, sy-1, 2, 2)
                end
            end

            love.graphics.setLineWidth(1)
        else
            local fade=math.min(1, boss.deathTimer/3.5)
            love.graphics.setColor(1,0.5,0.2,fade*0.75)
            love.graphics.circle("fill",boss.x,boss.y,boss.size*(1+(1-fade)*2.5))
        end
    end

    -- player (blink on invincibility) — pixel sprite
    local showPl=not pl.dead and (pl.invTimer<=0 or math.floor(pl.invTimer*10)%2==0)
    if showPl then
        -- ground shadow — pinned to GROUND_Y so it stays on the floor
        -- while the player jumps. Shrinks slightly with airtime height.
        local shadowFloorY = GROUND_Y - 2
        local airHeight    = math.max(0, (GROUND_Y - pl.size) - pl.y)
        local shrink       = math.max(0.40, 1 - airHeight/240)
        love.graphics.setColor(0,0,0,0.30 * (0.5 + shrink*0.5))
        love.graphics.ellipse("fill", pl.x, shadowFloorY,
            pl.size*0.95*shrink, pl.size*0.32*shrink, 8)
        -- parry shield — bright white energy barrier in front of the player
        if parry.active then
            local now     = love.timer.getTime()
            local elapsed = parry.WINDOW - parry.timer
            -- pop-in: shield scales 0 → 1 over the first ~70 ms then settles
            local pop  = math.min(1, elapsed / 0.07)
            local ease = 1 - (1-pop)*(1-pop)
            local pulse = 0.85 + 0.15*math.sin(now*24)
            local fa = parry.angle
            local R  = 30 * ease
            local sx = pl.x + math.cos(fa) * (pl.size + 18)
            local sy = pl.y + math.sin(fa) * (pl.size + 18)
            -- outer cyan-white halo (soft glow)
            love.graphics.setColor(0.85, 0.95, 1.0, 0.30*pulse)
            love.graphics.circle("fill", sx, sy, R*1.55)
            love.graphics.setColor(0.92, 0.98, 1.0, 0.55*pulse)
            love.graphics.circle("fill", sx, sy, R*1.20)
            -- shield body — bright translucent white
            love.graphics.setColor(1, 1, 1, 0.78*pulse)
            love.graphics.circle("fill", sx, sy, R)
            -- inner brilliant core
            love.graphics.setColor(1, 1, 1, 1.0)
            love.graphics.circle("fill", sx, sy, R*0.45)
            -- crisp white rim
            love.graphics.setLineWidth(3)
            love.graphics.setColor(1, 1, 1, 0.98)
            love.graphics.circle("line", sx, sy, R)
            -- secondary outer rim
            love.graphics.setLineWidth(1.5)
            love.graphics.setColor(0.92, 0.98, 1.0, 0.75*pulse)
            love.graphics.circle("line", sx, sy, R*1.18)
            love.graphics.setLineWidth(1)
            -- 6 hex-grid energy nodes rotating along the rim
            local hexSpin = now * 1.4
            for i = 0, 5 do
                local hexA = i * math.pi/3 + hexSpin
                local hx = sx + math.cos(hexA) * R*0.78
                local hy = sy + math.sin(hexA) * R*0.78
                love.graphics.setColor(1, 1, 1, 0.95)
                love.graphics.circle("fill", hx, hy, math.max(1.5, R*0.09))
            end
            -- 4-pointed star burst at center, slowly rotating
            local sa = now * 1.1
            love.graphics.push()
            love.graphics.translate(sx, sy)
            love.graphics.rotate(sa)
            local th = math.max(2, R*0.14)
            love.graphics.setColor(1, 1, 1, 0.95)
            love.graphics.rectangle("fill", -R*0.78, -th*0.5, R*1.56, th)
            love.graphics.rectangle("fill", -th*0.5, -R*0.78, th, R*1.56)
            -- secondary star at 45° (slimmer)
            love.graphics.rotate(math.pi/4)
            local th2 = math.max(1.5, R*0.08)
            love.graphics.setColor(0.92, 0.98, 1.0, 0.70)
            love.graphics.rectangle("fill", -R*0.62, -th2*0.5, R*1.24, th2)
            love.graphics.rectangle("fill", -th2*0.5, -R*0.62, th2, R*1.24)
            love.graphics.pop()
        end
        local tint = qsk.lunging and {1.4,1.4,1.4} or nil
        local idleImg = playerIdleSprite()
        local feetY   = pl.y + pl.size  -- visual ground contact point
        if idleImg then
            local fi   = (math.floor(love.timer.getTime() * PL_IDLE_FPS)
                          % PL_IDLE_FRAMES) + 1
            local quad = _plIdleQuads[fi]
            local s    = PL_IDLE_HEIGHT / _plIdleFH
            local sx   = (math.cos(pl.facing) < 0) and -s or s
            local r,g,b = 1,1,1
            if tint then r,g,b = tint[1], tint[2], tint[3] end
            love.graphics.setColor(r, g, b, 1)
            -- origin is sprite-bottom-center so feetY anchors to ground
            love.graphics.draw(idleImg, quad,
                math.floor(pl.x), math.floor(feetY),
                0, sx, s, _plIdleFW/2, _plIdleFH)
            love.graphics.setColor(1,1,1,1)
        else
            -- fallback knight: 9 rows × scale 4 = 36 tall, half = 18
            drawPx(pl.x, feetY - 18, SPR_PLAYER, PAL_PLAYER, 4, tint)
        end
        -- side-scroll: facing is communicated by the sprite flip, no pip.
    end

    -- 분신난무 ghost clones: rush-in animation interpolated from far spawn
    -- to slash position, then linger fading. Trail particles spawn during
    -- the dash phase to read as "분신이 모여드는" motion.
    for _, g in ipairs(cloneGhosts) do
        local frac = g.t / g.T
        if frac > 0 then
            -- progress 0..1 of the inrush: 0 at spawn, 1 once dashT elapsed
            local elapsed = g.T - g.t
            local p = math.min(1, elapsed / (g.dashT or 0.16))
            local ex, ey = g.ex, g.ey
            local sx, sy = g.sx or ex, g.sy or ey
            local cx = sx + (ex - sx) * p
            local cy = sy + (ey - sy) * p
            -- ground shadow (faint)
            love.graphics.setColor(0, 0, 0, 0.22*frac)
            love.graphics.ellipse("fill", cx, cy+pl.size-2, pl.size*0.85, pl.size*0.30, 8)
            -- cyan-ghost player sprite
            local k = 0.55 + frac*0.45
            drawPx(cx, cy-2, SPR_PLAYER, PAL_PLAYER, 4, {0.55*k, 0.95*k, 1.40*k})
        end
    end

    if rproj then
        local span=math.pi*0.95
        local a1=rproj.angle-span/2; local a2=rproj.angle+span/2
        -- soft outer cyan glow blade
        Fx.drawBlade(rproj.x,rproj.y, 82, 90, a1-0.10, a2+0.10, 0.55, 0.82, 1, 0.55)
        -- main wide white-edged crescent body
        Fx.drawBlade(rproj.x,rproj.y, 62, 70, a1, a2, 0.78, 0.92, 1, 0.92)
        -- bright white inner core blade
        Fx.drawBlade(rproj.x,rproj.y, 62, 30, a1+0.05, a2-0.05, 1, 1, 1, 1.0)
        -- thin trailing sliver behind the back edge
        Fx.drawBlade(rproj.x,rproj.y,108, 18, a1-0.18, a2+0.18, 0.85, 0.95, 1, 0.55)
    end

    if norm.cd<=0 and not anySkillActive() and not pl.dead then
        local ang=pl.facing
        love.graphics.setColor(1,1,1,0.28); love.graphics.setLineWidth(2)
        love.graphics.line(pl.x+math.cos(ang)*(pl.size+3),pl.y+math.sin(ang)*(pl.size+3),
                           pl.x+math.cos(ang)*(pl.size+32),pl.y+math.sin(ang)*(pl.size+32))
        love.graphics.setLineWidth(1)
    end

    -- Float texts are emitted in world coordinates (pl.x/pl.y/etc.), so we
    -- have to draw them BEFORE popping the world transform — otherwise a
    -- text at world (3000, 1500) renders far off the visible screen.
    Fx.drawTexts(Font.new(20))

    love.graphics.pop()

    Fx.drawFlash(W,H)

    -- ── Boss-room atmosphere vignette ───────────────────────────
    -- Faint dark-red vignette only while in the boss room. Adds dread
    -- without competing with the low-HP signal further down.
    if game.roomKey == "boss" then
        local edge = 80
        for i = 0, edge do
            local t = i / edge
            local a = 0.30 * (1 - t) * (1 - t)
            love.graphics.setColor(0.20, 0.02, 0.05, a)
            love.graphics.rectangle("fill", 0, i, W, 1)
            love.graphics.rectangle("fill", 0, H-1-i, W, 1)
            love.graphics.rectangle("fill", i, 0, 1, H)
            love.graphics.rectangle("fill", W-1-i, 0, 1, H)
        end
    end

    -- ── Low-HP red vignette ──────────────────────────────────────
    -- Fades in as HP drops below 50% and pulses to a heartbeat.
    -- Provides peripheral feedback so the player feels the threat
    -- without having to glance at the HP number.
    if not pl.dead then
        local hpFrac = pl.hp / pl.maxHp
        if hpFrac < 0.50 then
            -- intensity: 0 at 50% HP, 1 at 0% HP
            local danger = math.min(1, (0.50 - hpFrac) / 0.50)
            local pulse  = 0.55 + 0.45 * math.sin(love.timer.getTime() * (4 + danger * 4))
            local edge   = math.floor(120 * (0.45 + danger * 0.55))
            local alpha  = 0.30 + danger * 0.50
            local vR, vG, vB = 0.85, 0.10, 0.10
            -- top + bottom strips
            for i = 0, edge do
                local t = i / edge
                local a = alpha * (1 - t) * (1 - t) * pulse
                love.graphics.setColor(vR, vG, vB, a)
                love.graphics.rectangle("fill", 0, i, W, 1)
                love.graphics.rectangle("fill", 0, H-1-i, W, 1)
            end
            -- left + right strips
            for i = 0, edge do
                local t = i / edge
                local a = alpha * (1 - t) * (1 - t) * pulse
                love.graphics.setColor(vR, vG, vB, a)
                love.graphics.rectangle("fill", i, 0, 1, H)
                love.graphics.rectangle("fill", W-1-i, 0, 1, H)
            end
        end
    end

    -- ── Boss 전음 (telepathy) line ──────────────────────────────
    -- Drawn via game.drawTelepath so Game.draw doesn't add Font/boss as
    -- additional upvalues (it's already at Lua's 60-upvalue cap).
    game.drawTelepath()

    -- ── Boss HP bar — 3-phase layered/row stack ─────────────────
    -- Top: name + phase pips (●●○ etc).
    -- Middle: current row HP draining (recolored per-row from a cycling
    --         palette tinted by phase, so peeling rows feels distinctly
    --         "another layer broken" instead of just "bar shorter").
    -- Bottom: rows-remaining counter ("× 12").
    if boss and not boss.dead then
        local bw2 = 540
        local bh  = 18
        local bx  = (W-bw2)/2
        local by  = 26

        -- Cycling palette for individual rows (replayed every #ROW_COLORS).
        local ROW_COLORS = {
            {0.95, 0.20, 0.30},   -- crimson
            {1.00, 0.55, 0.20},   -- orange
            {1.00, 0.85, 0.30},   -- gold
            {0.55, 0.92, 0.40},   -- lime
            {0.30, 0.82, 0.95},   -- cyan
            {0.55, 0.65, 1.00},   -- azure
            {0.85, 0.45, 1.00},   -- violet
            {1.00, 0.40, 0.70},   -- pink
        }
        -- Phase tint multiplier — Phase 1 neutral, Phase 2 cooler/darker,
        -- Phase 3 desperate/bright.
        local PHASE_TINTS = {
            {1.00, 1.00, 1.00},
            {0.85, 0.65, 1.10},
            {1.20, 0.95, 0.85},
        }
        local phaseTint = PHASE_TINTS[boss.phase] or PHASE_TINTS[1]

        -- The current row index counts down: row 1 is the FIRST row drained,
        -- row N is the last (toughest). Map to a palette color.
        local rowIdx = (boss.rowsInitial - boss.rowsLeft) + 1
        local pal    = ROW_COLORS[((rowIdx-1) % #ROW_COLORS) + 1]
        local rR = pal[1] * phaseTint[1]
        local rG = pal[2] * phaseTint[2]
        local rB = pal[3] * phaseTint[3]

        local rowFrac = math.max(0, boss.rowHp / boss.ROW_MAX)

        -- frame shadow
        love.graphics.setColor(0.06, 0.03, 0.03, 0.92)
        love.graphics.rectangle("fill", bx-3, by-3, bw2+6, bh+6, 4, 4)
        -- empty backing
        love.graphics.setColor(0.16, 0.04, 0.04)
        love.graphics.rectangle("fill", bx, by, bw2, bh, 3, 3)
        -- current-row fill (drains from full→empty as rowHp goes 100→0)
        love.graphics.setColor(rR, rG, rB, 0.95)
        love.graphics.rectangle("fill", bx, by, bw2 * rowFrac, bh, 3, 3)
        -- top sheen
        love.graphics.setColor(1, 1, 1, 0.20)
        love.graphics.rectangle("fill", bx, by, bw2 * rowFrac, bh*0.40, 3, 3)
        -- row-break flash (white blink right after a row pops)
        if (boss.rowFlash or 0) > 0 then
            love.graphics.setColor(1, 1, 1, math.min(1, boss.rowFlash * 2.5))
            love.graphics.rectangle("fill", bx, by, bw2, bh, 3, 3)
        end
        -- 25% notch ticks for readability
        for i = 1, 3 do
            local tx = bx + bw2*(i*0.25)
            love.graphics.setColor(0, 0, 0, 0.55)
            love.graphics.rectangle("fill", tx-1, by+3, 2, bh-6)
        end
        -- frame outline (recolors per-phase so the wrap reads as a tier)
        local outR, outG, outB
        if     boss.phase == 1 then outR, outG, outB = 0.85, 0.30, 0.30
        elseif boss.phase == 2 then outR, outG, outB = 0.85, 0.55, 1.00
        else                        outR, outG, outB = 1.00, 0.85, 0.40 end
        love.graphics.setColor(outR, outG, outB, 0.92)
        love.graphics.setLineWidth(2)
        love.graphics.rectangle("line", bx-2, by-2, bw2+4, bh+4, 4, 4)
        love.graphics.setLineWidth(1)

        -- name + phase pips (●●○) above the bar
        love.graphics.setFont(Font.new(14))
        love.graphics.setColor(1, 0.78, 0.78, 0.95)
        love.graphics.printf("어둠의 군주", bx, by-24, bw2, "center")
        local pipsX = bx + bw2 - 4
        for p = boss.maxPhase, 1, -1 do
            local filled = (p <= boss.phase)
            local cur    = (p == boss.phase)
            local pcol   = PHASE_TINTS[p] or PHASE_TINTS[1]
            love.graphics.setColor(pcol[1]*0.85, pcol[2]*0.85, pcol[3]*0.85,
                                   filled and (cur and 1.0 or 0.65) or 0.30)
            love.graphics.circle("fill", pipsX, by-14, 5)
            if cur then
                love.graphics.setColor(1, 1, 1, 0.85)
                love.graphics.circle("line", pipsX, by-14, 6)
            end
            pipsX = pipsX - 14
        end

        -- rows-remaining counter — the "× 12 줄" satisfaction line
        love.graphics.setFont(Font.new(13))
        local cText = string.format("× %d 줄", math.max(0, boss.rowsLeft))
        love.graphics.setColor(0, 0, 0, 0.65)
        love.graphics.printf(cText, bx+1, by+bh+5, bw2, "right")
        love.graphics.setColor(rR, rG, rB, 1)
        love.graphics.printf(cText, bx,   by+bh+4, bw2, "right")
        -- left side: phase + small HP-of-row readout
        love.graphics.setColor(0.85, 0.78, 0.85, 0.95)
        love.graphics.setFont(Font.new(11))
        love.graphics.printf(
            string.format("PHASE %d/%d  ・  %d / %d",
                boss.phase, boss.maxPhase,
                math.max(0, math.floor(boss.rowHp)), boss.ROW_MAX),
            bx, by+bh+5, bw2, "left")
    end
    if boss and boss.dead and boss.deathTimer>0 then
        local fade=math.min(1.0, boss.deathTimer)
        if boss.deathTimer<1.0 then fade=boss.deathTimer end
        love.graphics.setFont(Font.new(42))
        love.graphics.setColor(1,0.82,0.30,fade*0.92)
        love.graphics.printf("VICTORY!",0,H/2-40,W,"center")
    end

    -- Player defeat overlay: dim the screen and surface a "DEFEATED"
    -- title with a respawn countdown, replacing the silent respawn that
    -- previously gave no feedback. Fades in over the first ~0.5s and
    -- holds until pl.deathTimer expires (≈2.5s).
    if pl.dead and pl.deathTimer > 0 then
        local appear = math.min(1, (2.5 - pl.deathTimer) / 0.5)
        love.graphics.setColor(0.05, 0, 0, 0.62 * appear)
        love.graphics.rectangle("fill", 0, 0, W, H)
        love.graphics.setFont(Font.new(56))
        love.graphics.setColor(0, 0, 0, 0.65 * appear)
        love.graphics.printf("DEFEATED", 2, H*0.40 + 2, W, "center")
        love.graphics.setColor(0.95, 0.20, 0.25, appear)
        love.graphics.printf("DEFEATED", 0, H*0.40,     W, "center")
        love.graphics.setFont(Font.new(16))
        love.graphics.setColor(0.85, 0.85, 0.92, 0.85 * appear)
        love.graphics.printf(string.format("부활까지 %.1f초", math.max(0, pl.deathTimer)),
            0, H*0.40 + 70, W, "center")
    end

    -- room title banner (fades after entry)
    if game.titleT > 0 then
        local fade = math.min(1, game.titleT*1.4)
        love.graphics.setFont(Font.new(36))
        love.graphics.setColor(0,0,0,fade*0.55); love.graphics.printf(game.title,2,H*0.18+2,W,"center")
        love.graphics.setColor(1,0.95,0.70,fade); love.graphics.printf(game.title,0,H*0.18,W,"center")
    end
    -- event flavor text
    if game.eventMsg then
        love.graphics.setFont(Font.new(16))
        love.graphics.setColor(0,0,0,0.55); love.graphics.printf(game.eventMsg,2,H*0.30+2,W,"center")
        love.graphics.setColor(0.85,0.95,1,0.92); love.graphics.printf(game.eventMsg,0,H*0.30,W,"center")
    end
    -- ── HP panel (top-left) ───────────────────────────────────────
    do
        local px, py = 16, 14
        local pw, ph = 260, 64
        love.graphics.setColor(0.05, 0.06, 0.12, 0.90)
        love.graphics.rectangle("fill", px, py, pw, ph, 8, 8)
        love.graphics.setColor(0.45, 0.62, 0.92, 0.80)
        love.graphics.setLineWidth(2)
        love.graphics.rectangle("line", px, py, pw, ph, 8, 8)
        -- heart icon (two circles + triangle)
        local hx, hy = px+22, py+26
        love.graphics.setColor(0.70, 0.10, 0.18, 0.85)
        love.graphics.circle("fill", hx-5, hy-4, 8); love.graphics.circle("fill", hx+5, hy-4, 8)
        love.graphics.polygon("fill", hx-11, hy-1, hx+11, hy-1, hx, hy+12)
        love.graphics.setColor(1.00, 0.30, 0.40, 1)
        love.graphics.circle("fill", hx-5, hy-4, 6); love.graphics.circle("fill", hx+5, hy-4, 6)
        love.graphics.polygon("fill", hx-9, hy-1, hx+9, hy-1, hx, hy+9)
        love.graphics.setColor(1, 0.85, 0.85, 0.85)
        love.graphics.circle("fill", hx-6, hy-6, 2)
        -- HP label + numeric
        love.graphics.setFont(Font.new(12))
        love.graphics.setColor(0.85, 0.92, 1.0, 0.85); love.graphics.print("HP", px+44, py+8)
        love.graphics.setFont(Font.new(15))
        love.graphics.setColor(1, 1, 1, 1)
        love.graphics.printf(math.floor(pl.hp).."/"..pl.maxHp, px, py+8, pw-12, "right")
        -- HP bar
        local bx, by, bw, bh = px+44, py+30, pw-58, 20
        love.graphics.setColor(0.18, 0.05, 0.07, 0.92)
        love.graphics.rectangle("fill", bx, by, bw, bh, 4, 4)
        local hf = math.max(0, pl.hp/pl.maxHp)
        local cr, cg, cb = 0.95, 0.25, 0.30
        if hf < 0.34 then cr, cg, cb = 1.0, 0.45, 0.20 end
        love.graphics.setColor(cr, cg, cb, 0.95)
        love.graphics.rectangle("fill", bx, by, bw*hf, bh, 4, 4)
        love.graphics.setColor(1, 0.65, 0.65, 0.40)
        love.graphics.rectangle("fill", bx, by, bw*hf, bh*0.45, 4, 4)
        -- 25%-step ticks (4 segments) — much cleaner than per-HP ticks now
        -- that maxHp = 100.
        for i = 1, 3 do
            local tx = bx + bw * (i*0.25)
            love.graphics.setColor(0, 0, 0, 0.45)
            love.graphics.rectangle("fill", tx-1, by+2, 2, bh-4)
        end
        love.graphics.setColor(0.65, 0.20, 0.25, 0.85)
        love.graphics.setLineWidth(1.5)
        love.graphics.rectangle("line", bx, by, bw, bh, 4, 4)
        love.graphics.setLineWidth(1)
    end

    -- ── Side-scroll mini-strip (top-right) ────────────────────────
    -- A horizontal bar showing the player's position along the level.
    -- Top-down minimap is removed — the world is now ~1D so a strip is
    -- the right form factor.
    do
        local mmW, mmH = 260, 36
        local mmX, mmY = W - mmW - 16, 14
        love.graphics.setColor(0.05, 0.06, 0.12, 0.90)
        love.graphics.rectangle("fill", mmX, mmY, mmW, mmH, 6, 6)
        love.graphics.setColor(0.45, 0.62, 0.92, 0.80)
        love.graphics.setLineWidth(2)
        love.graphics.rectangle("line", mmX, mmY, mmW, mmH, 6, 6)
        love.graphics.setLineWidth(1)
        -- area / floor label
        love.graphics.setFont(Font.new(11))
        love.graphics.setColor(1, 0.95, 0.85, 0.95)
        local areaLine = (game.area == "town")
            and "마을"
            or ("지하 던전  "..game.floor.."층  -  "..(ROOM_NAMES[game.roomKey] or ""))
        love.graphics.printf(areaLine, mmX+4, mmY+2, mmW-8, "left")
        -- bar showing horizontal traversal
        local barX, barY = mmX+8, mmY+20
        local barW, barH = mmW-16, 10
        love.graphics.setColor(0.10, 0.13, 0.20, 0.95)
        love.graphics.rectangle("fill", barX, barY, barW, barH, 3, 3)
        local function ix(wx) return barX + (wx/WORLD_W)*barW end
        -- portals
        for _, p in ipairs(portals) do
            love.graphics.setColor(p.palette.P[1], p.palette.P[2], p.palette.P[3], 0.95)
            love.graphics.circle("fill", ix(p.x), barY+barH*0.5, 2.5)
        end
        -- enemies
        for _, e in ipairs(enemies) do
            if not e.dead then
                love.graphics.setColor(1, 0.30, 0.30, 0.95)
                love.graphics.circle("fill", ix(e.x), barY+barH*0.5, 2)
            end
        end
        -- boss
        if boss and not boss.dead then
            local pulseB = 0.6 + 0.4*math.sin(love.timer.getTime()*5)
            love.graphics.setColor(1, 0.10, 0.40, 0.95)
            love.graphics.circle("fill", ix(boss.x), barY+barH*0.5, 3.2 + pulseB)
        end
        -- player marker
        love.graphics.setColor(0.55, 0.92, 1, 1)
        love.graphics.rectangle("fill", math.floor(ix(pl.x))-1, barY-2, 3, barH+4)
    end

    -- combo
    if combo.n>=2 then
        local fade=math.min(1,combo.timer*1.8); local sc=combo.scale
        local pulse=0.5+0.5*math.sin(love.timer.getTime()*20)
        local cr,cg,cb=1.0,0.82,0.10
        if combo.n>=10 then cr,cg,cb=1.0,0.18,0.92 end
        if combo.n>=20 then cr,cg,cb=0.22,1.0,1.0  end
        love.graphics.push(); love.graphics.translate(W/2,66); love.graphics.scale(sc,sc)
        love.graphics.setFont(Font.new(42))
        love.graphics.setColor(0,0,0,0.55*fade); love.graphics.printf(combo.n.." HIT!!",-202,-21,404,"center")
        love.graphics.setColor(cr,cg,cb,fade*(0.78+pulse*0.22)); love.graphics.printf(combo.n.." HIT!!",-200,-22,400,"center")
        love.graphics.pop()
    end

    -- ── Skill HUD (top-center, compact) ───────────────────────────
    -- Compact strip just under the HP panel / mini-strip. Easier to read
    -- mid-fight than the previous bottom-of-screen tray, which got hidden
    -- by hit FX and float-text. Boss HP bar (centered y=24) sits ABOVE
    -- this tray when active so they don't overlap.
    do
        local function slotEntry(slotKey, keyLabel)
            local id = loadout[slotKey]
            if not id then
                return {label="비어있음", key=keyLabel,
                        cd=0, maxCd=1, col={0.30,0.30,0.42}, empty=true}
            end
            local s = SKILLS_BY_ID[id]
            local cd, maxCd = skillCd(id)
            local label = s.label
            if id == "smash" then
                local v = activeVariantId("smash")
                if v and SMASH_VARIANT_LABEL[v] then label = SMASH_VARIANT_LABEL[v] end
            end
            return {id=id, label=label, key=keyLabel, cd=cd, maxCd=maxCd, col=s.col}
        end
        local skills = {
            {label="기본공격", key="Ctrl",  cd=norm.cd,  maxCd=norm.CD,  col={0.85,0.85,1.00}},
            slotEntry("Q", "Q"),
            slotEntry("W", "W"),
            slotEntry("E", "E"),
            slotEntry("R", "R"),
            {label="패링",     key="Shift", cd=parry.cd, maxCd=parry.CD, col={0.78,0.95,1.00}},
            {label="점프",     key="Space", cd=0,        maxCd=1,        col={0.55,0.95,0.65}},
        }
        local iconW, iconH, gap = 44, 44, 4
        local totalW = #skills*(iconW+gap)-gap
        -- Anchor to top-center, just under the boss HP bar / HP panel area.
        local hx = math.floor(W/2 - totalW/2)
        local hy = (boss and not boss.dead) and 92 or 86
        -- light backing tray
        love.graphics.setColor(0.04, 0.05, 0.10, 0.78)
        love.graphics.rectangle("fill", hx-6, hy-4, totalW+12, iconH+8, 6, 6)
        love.graphics.setColor(0.40, 0.55, 0.85, 0.45)
        love.graphics.setLineWidth(1.5)
        love.graphics.rectangle("line", hx-6, hy-4, totalW+12, iconH+8, 6, 6)
        love.graphics.setLineWidth(1)
        local kFont   = Font.new(11)
        local cdFont  = Font.new(10)
        local labFont = Font.new(9)
        for i, sk in ipairs(skills) do
            local ix, iy = hx+(i-1)*(iconW+gap), hy
            local ready  = sk.cd<=0 and not sk.empty and not sk.locked
            local c = sk.col
            -- slot bg
            love.graphics.setColor(sk.empty and 0.05 or 0.08,
                                   sk.empty and 0.05 or 0.08,
                                   sk.empty and 0.10 or 0.18, 0.95)
            love.graphics.rectangle("fill", ix, iy, iconW, iconH, 5, 5)
            -- cd overlay (rises from bottom)
            if not sk.empty and sk.cd > 0 then
                local frac = 1 - sk.cd/sk.maxCd
                love.graphics.setColor(c[1]*0.35, c[2]*0.35, c[3]*0.35, 0.70)
                love.graphics.rectangle("fill", ix, iy+iconH*(1-frac), iconW, iconH*frac, 5, 5)
            elseif ready then
                love.graphics.setColor(c[1], c[2], c[3], 0.18)
                love.graphics.rectangle("fill", ix, iy, iconW, iconH, 5, 5)
            end
            -- border
            love.graphics.setColor(ready and c[1] or 0.32,
                                   ready and c[2] or 0.32,
                                   ready and c[3] or 0.45, ready and 0.95 or 0.85)
            love.graphics.setLineWidth(ready and 2 or 1.5)
            love.graphics.rectangle("line", ix, iy, iconW, iconH, 5, 5)
            love.graphics.setLineWidth(1)
            -- skill thumbnail behind the labels (faded so the key glyph reads)
            local thumb = sk.id and skillThumb(sk.id) or nil
            if thumb then
                local tSize = iconH - 22
                local iw, ih = thumb:getWidth(), thumb:getHeight()
                local sc = math.min(tSize/iw, tSize/ih)
                love.graphics.setColor(1, 1, 1, ready and 0.65 or 0.40)
                love.graphics.draw(thumb,
                    ix + (iconW - iw*sc)*0.5,
                    iy + 12 + (tSize - ih*sc)*0.5, 0, sc, sc)
            end
            -- key label (top)
            love.graphics.setFont(kFont)
            local kr = ready and c[1] or 0.55
            local kg = ready and c[2] or 0.55
            local kb = ready and c[3] or 0.62
            love.graphics.setColor(0, 0, 0, 0.65)
            love.graphics.printf(sk.key, ix+1, iy+3, iconW, "center")
            love.graphics.setColor(kr, kg, kb, 1)
            love.graphics.printf(sk.key, ix,   iy+2, iconW, "center")
            -- cd readout if any (centered)
            if not sk.empty and sk.cd > 0 then
                love.graphics.setFont(cdFont)
                love.graphics.setColor(0, 0, 0, 0.65)
                love.graphics.printf(string.format("%.1f", sk.cd), ix+1, iy+iconH-13+1, iconW, "center")
                love.graphics.setColor(1, 0.95, 0.80, 1)
                love.graphics.printf(string.format("%.1f", sk.cd), ix,   iy+iconH-13,   iconW, "center")
            elseif sk.empty then
                love.graphics.setFont(labFont)
                love.graphics.setColor(0.65, 0.65, 0.78, 0.80)
                love.graphics.printf("―", ix, iy+iconH-13, iconW, "center")
            end
        end
        -- menu hint just below the tray
        love.graphics.setFont(Font.new(10))
        love.graphics.setColor(0.70, 0.78, 0.95, 0.70)
        love.graphics.printf("[I] 소지품   [K] 스킬   [O] 상태",
            0, hy + iconH + 4, W, "center")
    end
    -- ── Toast stack (bottom-center, above the skill HUD) ─────────
    -- Newest toast is drawn at the top of the stack so it doesn't get
    -- covered by older entries. Ease-in/ease-out via remaining-life.
    -- Anchor sits just above the skill HUD tray (iconH 60 + tray padding).
    if #game.toasts > 0 then
        local f = Font.new(15)
        love.graphics.setFont(f)
        local rowH = 32
        -- Skill HUD moved to the top, so toasts anchor near the bottom of
        -- the screen now (with a small margin).
        local baseY = H - 60
        for idx = 1, #game.toasts do
            local t = game.toasts[idx]
            local frac = t.t / t.T
            local appearing = (1 - frac) * 4   -- 0..1 over first 0.25 of life
            local fading    = frac * 5         -- 1 at start of fade, 0 at end
            local a = math.min(1, math.min(appearing, fading))
            if a > 0 then
                local txt   = t.text
                local tw    = f:getWidth(txt)
                local pad   = 16
                local boxW  = tw + pad*2
                local boxH  = 24
                local bx    = math.floor((W - boxW)/2)
                local by    = baseY - (idx-1) * (rowH+4) - boxH
                love.graphics.setColor(0, 0, 0, 0.62 * a)
                love.graphics.rectangle("fill", bx-2, by+3, boxW+4, boxH)
                love.graphics.setColor(0.06, 0.08, 0.14, 0.92 * a)
                love.graphics.rectangle("fill", bx, by, boxW, boxH, 4, 4)
                love.graphics.setColor(0.30, 0.42, 0.62, 0.85 * a)
                love.graphics.rectangle("line", bx, by, boxW, boxH, 4, 4)
                love.graphics.setColor(0, 0, 0, 0.55 * a)
                love.graphics.print(txt, bx+pad+1, by+4)
                love.graphics.setColor(t.r, t.g, t.b, a)
                love.graphics.print(txt, bx+pad,   by+3)
            end
        end
    end

    -- menu overlays (drawn on top of HUD when open)
    if     ui.open == "inventory"      then drawInventoryMenu()
    elseif ui.open == "skills"         then drawSkillsMenu()
    elseif ui.open == "stats"          then drawStatsMenu()
    elseif ui.open == "scroll_skill"   then drawScrollSkillMenu()
    elseif ui.open == "scroll_variant" then drawScrollVariantMenu() end

    -- side-scroll: no aim crosshair. Only show the menu pointer arrow
    -- when an overlay is open so the player can click skill slots / items.
    if ui.open then
        local mx, my = Screen.mouse()
        love.graphics.setColor(0, 0, 0, 0.65)
        love.graphics.polygon("fill", mx+1, my+1, mx+15, my+11, mx+9, my+11, mx+9, my+19, mx+5, my+19, mx+5, my+11, mx+1, my+11)
        love.graphics.setColor(1, 1, 1, 0.95)
        love.graphics.polygon("fill", mx, my, mx+14, my+10, mx+8, my+10, mx+8, my+18, mx+4, my+18, mx+4, my+10, mx, my+10)
    end

    love.graphics.setColor(1,1,1)
end

-- ── Input ─────────────────────────────────────────────────────────
function Game.keypressed(key)
    -- menu toggles work whether a menu is already open or not
    if key=="i" then ui.open = (ui.open=="inventory") and nil or "inventory"; ui.scroll=nil; return end
    if key=="k" then ui.open = (ui.open=="skills")    and nil or "skills";    ui.scroll=nil; return end
    if key=="o" then ui.open = (ui.open=="stats")     and nil or "stats";     ui.scroll=nil; return end

    if ui.open then
        if key=="escape" then
            -- escape unwinds the scroll flow one step at a time, then closes menus
            if ui.open == "scroll_variant" then
                ui.open = "scroll_skill"
                if ui.scroll then ui.scroll.targetSkillId = nil end
            elseif ui.open == "scroll_skill" then
                ui.open  = "inventory"
                ui.scroll = nil
            else
                ui.open = nil
                ui.scroll = nil
            end
        elseif ui.open=="skills" then
            if     key=="q" or key=="w" or key=="e" or key=="r" then
                ui.skillSlot = key:upper()
            elseif key=="1" or key=="2" or key=="3" or key=="4" or key=="5" then
                local s = SKILLS[tonumber(key)]
                if s and ui.skillSlot then assignSkill(ui.skillSlot, s.id) end
            elseif key=="x" or key=="delete" then
                if ui.skillSlot then loadout[ui.skillSlot] = nil end
            end
        end
        return  -- swallow gameplay keys while a menu is open
    end

    if game.mode == "map" then
        if key == "escape" or key == "backspace" then
            -- Bail out of the dungeon entirely: back to town.
            game.mode = "play"
            loadRoom("town", "town", 1)
            game.sfx("portal", 0.85, 0.7)
        end
        return
    end

    if     key=="escape" or key=="backspace" then Game.goto("menu")
    elseif key=="down"                       then
        -- drop-through: pressing Down while standing on a jump-through
        -- platform releases the player into the gap below for a brief window.
        if pl._standingPlat and not pl.dead then
            pl.y = pl._standingPlat.y + 1
            pl._dropThru = 0.18
            pl._standingPlat = nil
            pl.onGround = false
        end
    elseif key=="up"     or key=="space"     then doJump()
    elseif key=="lctrl"  or key=="rctrl"     then doNormal()
    elseif key=="lshift" or key=="rshift"    then doParry()
    elseif key=="q"                          then doSkill("Q")
    elseif key=="w"                          then doSkill("W")
    elseif key=="e"                          then doSkill("E")
    elseif key=="r"                          then doSkill("R")
    end
end

function Game.mousepressed(x,y,button)
    if ui.open then
        ui.click(x, y, button)
        return
    end
    if game.mode == "map" then
        game.mapClick(x, y, button)
        return
    end
    -- side-scroll: mouse is for menus only — no LMB attack.
end


return Game
