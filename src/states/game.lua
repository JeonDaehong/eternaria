local Input  = require("src.input")
local Font   = require("src.font")
local Fx     = require("src.fx")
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
local terrain = {kind="town", hills={}, path={}, tufts={}, dark={}, cobble={}}

local function genTownTerrain()
    terrain.kind="town"
    terrain.hills={}; terrain.path={}; terrain.tufts={}; terrain.dark={}; terrain.cobble={}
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
end

local function genDungeonTerrain()
    terrain.kind="dungeon"
    terrain.hills={}; terrain.path={}; terrain.tufts={}; terrain.dark={}; terrain.cobble={}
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

local portals = {}       -- {x,y,r,target={area=,key=,floor=},label=,palette=}
local npcs    = {}       -- {x,y,sprite,palette,label}
local hazards = {}       -- {x,y,r,dmg,active=true}

local ROOM_NAMES = {
    town     = "고요한 마을",
    entry    = "층 입구",
    combat   = "잡몹 구역",
    trap     = "함정의 방",
    merchant = "떠돌이 상인",
    event    = "수상한 사건",
    special  = "특수 적 출현",
    boss     = "보스의 방",
}
local SIDE_ROOM_TYPES = {"combat","trap","merchant","event","special"}

-- ── Player ───────────────────────────────────────────────────────
-- facing is constrained to {0, math.pi} (right / left). All cone/line/
-- projectile math from the top-down build still works because sin(0) =
-- sin(pi) = 0, so "directional" attacks become naturally horizontal.
local pl = {
    x=0, y=0, vx=0, vy=0, speed=460, size=16, facing=0,
    hp=5, maxHp=5, invTimer=0, dead=false, deathTimer=0,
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
        vx=0, vy=0, hp=60, maxHp=60, size=size,
        hitTimer=0, state="intro", timer=1.8,
        phase=1, angle=math.pi,
        projs={}, orbitAngle=0, orbitDir=1,
        dashCount=0, dashAngle=0, spinAngle=0,
        dead=false, deathTimer=0, trailT=0,
        stun=0, parryGlow=0, windupKind=nil,
    }
end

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
    if pl.hp <= 0 then
        pl.dead=true; pl.deathTimer=2.5
        Fx.deathBurst(pl.x, pl.y)
        Fx.flash(1, 0.05, 0.05, 0.95, 0.55)
        Fx.shake(46, 0.65)
        addHitStop(0.16)
    end
end

local function hitEnemy(e, angle, power)
    power = power or 1
    e.hp=e.hp-1; e.hitTimer=0.22
    local kb=(300+combo.n*14)*power
    e.vx=math.cos(angle)*kb; e.vy=math.sin(angle)*kb
    addCombo()
    -- impact spark at hit point (slightly inside the enemy from attack angle)
    local hx = e.x - math.cos(angle)*e.size*0.4
    local hy = e.y - math.sin(angle)*e.size*0.4
    Fx.hitSpark(hx, hy, angle, false)
    Fx.shake(8, 0.10)
    addHitStop(0.045)
    -- damage number (red) + smaller combo tag below
    Fx.floatText(e.x-6+(math.random()-0.5)*16, e.y-e.size-14, "1", 1, 0.92, 0.30, 22)
    Fx.floatText(e.x-14, e.y-e.size-32, combo.n.."HIT", 1, 0.78, 0.20, 14)
    if e.hp<=0 then
        e.dead=true; e.respawn=2.2
        Fx.deathBurst(e.x, e.y); Fx.shake(14, 0.18); addHitStop(0.07)
    end
end

local function hitBoss(angle, power)
    if not boss or boss.dead then return end
    power = power or 1
    boss.hp = boss.hp-power; boss.hitTimer=0.20
    boss.vx = boss.vx+math.cos(angle)*60*power
    boss.vy = boss.vy+math.sin(angle)*60*power
    addCombo()
    -- big impact spark on the boss
    local hx = boss.x - math.cos(angle)*boss.size*0.5
    local hy = boss.y - math.sin(angle)*boss.size*0.5
    Fx.hitSpark(hx, hy, angle, true)
    Fx.shake(11, 0.12)
    addHitStop(0.06)
    Fx.floatText(boss.x-8+(math.random()-0.5)*18, boss.y-boss.size-14,
                 string.format("%d", math.max(1,math.floor(power+0.5))),
                 1, 0.92, 0.30, 24)
    Fx.floatText(boss.x-14, boss.y-boss.size-32, combo.n.."HIT", 1, 0.78, 0.20, 14)
    if boss.hp<=0 and not boss.dead then
        boss.dead=true; boss.state="dead"; boss.deathTimer=3.5
        boss.vx=0; boss.vy=0
        Fx.deathBurst(boss.x, boss.y)
        Fx.deathBurst(boss.x+40, boss.y-30)
        Fx.deathBurst(boss.x-30, boss.y+40)
        Fx.flash(1, 0.5, 0.1, 0.95, 0.55)
        Fx.shake(50, 0.85); addHitStop(0.18)
    elseif boss.hp<=boss.maxHp*0.5 and boss.phase==1 then
        boss.phase=2
        Fx.flash(1, 0.2, 0.05, 0.65, 0.35)
        Fx.shake(32, 0.45); addHitStop(0.12)
        Fx.swordSwing(boss.x, boss.y)
        Fx.floatText(boss.x-60, boss.y-boss.size-40, "PHASE 2", 1, 0.3, 0.1, 22)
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
local function tryParry(fromAngle, atX, atY)
    if not parry.active then return false end
    -- direction guard: source must be within ±90° of facing
    if atX and atY then
        local toSrc = math.atan2(atY-pl.y, atX-pl.x)
        local diff  = math.abs(((toSrc - pl.facing + math.pi) % (math.pi*2)) - math.pi)
        if diff > math.pi*0.5 then return false end
    end
    parry.active = false
    parry.timer  = 0
    -- successful parry refunds the cooldown so chained reads stay rewarding.
    parry.cd     = 0
    local px = atX or (pl.x + math.cos(fromAngle or 0)*30)
    local py = atY or (pl.y + math.sin(fromAngle or 0)*30)
    Fx.parryFlash((pl.x+px)*0.5, (pl.y+py)*0.5, fromAngle)
    Fx.floatText(pl.x-30, pl.y-pl.size-32, "PARRY!", 0.50, 1, 1, 26)
    addHitStop(0.12)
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
local function fireBossProj(angle, speedMult)
    speedMult = speedMult or 1
    local speed=(280+boss.phase*60)*speedMult
    boss.projs[#boss.projs+1]={
        x=boss.x,y=boss.y,
        vx=math.cos(angle)*speed,vy=math.sin(angle)*speed,
        size=12,life=4.0,trailT=0,
    }
end

local function updateBoss(dt)
    if not boss then return end
    local b=boss

    -- projectiles
    for i=#b.projs,1,-1 do
        local p=b.projs[i]
        p.x=p.x+p.vx*dt; p.y=p.y+p.vy*dt; p.life=p.life-dt
        p.trailT=p.trailT-dt
        if p.trailT<=0 then
            p.trailT=0.035
            for j=1,3 do
                local ba=math.random()*math.pi*2
                Fx.particle(p.x,p.y, math.cos(ba)*55, math.sin(ba)*55, 0.10,4,0.85,0.12,0.15,0.85)
            end
        end
        local oob=p.x<-100 or p.x>WORLD_W+100 or p.y<-100 or p.y>WORLD_H+100
        if p.life<=0 or oob then
            table.remove(b.projs,i)
        elseif pl.invTimer<=0 and not pl.dead then
            local pdx=pl.x-p.x; local pdy=pl.y-p.y
            if math.sqrt(pdx*pdx+pdy*pdy)<pl.size+p.size then
                damagePlayer(1,math.atan2(pdy,pdx))
                table.remove(b.projs,i)
            end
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

    if b.state=="intro" then
        b.vx=b.vx*0.85; b.vy=b.vy*0.85
        if math.random()<dt*5 then
            local a=math.random()*math.pi*2
            Fx.lightning(b.x,b.y, b.x+math.cos(a)*70, b.y+math.sin(a)*70, 0.22)
        end
        if b.timer<=0 then
            Fx.flash(0.9,0.1,0.05,0.45,0.22); Fx.shake(25,0.35)
            Fx.floatText(b.x-40,b.y-b.size-50,"어둠의 군주",1,0.3,0.1,22)
            b.state="idle"; b.timer=0.6
        end

    elseif b.state=="idle" then
        b.vx=b.vx*0.82; b.vy=b.vy*0.82
        if b.timer<=0 then
            local r=math.random()
            local p2=b.phase==2
            if dist>450 then
                if r<0.5 then b.state="approach"; b.timer=1.0+math.random()*0.5
                else           b.state="burst";   b.timer=0.55 end
            elseif dist>180 then
                local roll=math.random(6)+(p2 and 1 or 0)
                if     roll<=2 then b.state="windup";  b.windupKind="dash"; b.dashCount=1+(p2 and 1 or 0); b.dashAngle=toPlayer; b.timer=0.5
                elseif roll<=4 then b.state="strafe";  b.timer=1.4+math.random()*0.8; b.orbitDir=math.random()>0.5 and 1 or -1
                elseif roll<=5 then b.state="burst";   b.timer=0.55
                else               b.state="windup";  b.windupKind="slam"; b.dashAngle=toPlayer; b.timer=0.5 end
            else
                if r<0.45 then b.state="retreat"; b.timer=0.6+math.random()*0.4
                else           b.state="windup";  b.windupKind="slam"; b.dashAngle=toPlayer; b.timer=0.5 end
            end
        end

    elseif b.state=="approach" then
        local spd=195+(b.phase-1)*55
        b.vx=b.vx*0.88+math.cos(toPlayerH)*spd*0.18
        b.vy=0
        if dist<260 or b.timer<=0 then b.state="idle"; b.timer=0.25+math.random()*0.2 end

    elseif b.state=="windup" then
        -- pre-attack tell: pull back from player + glow purple
        local pull = 320
        b.vx = b.vx*0.86 - math.cos(b.dashAngle)*pull*dt
        b.vy = 0
        b.parryGlow = math.max(b.parryGlow or 0, 0.5)
        b.timer = b.timer - dt
        if b.timer <= 0 then
            b.dashAngle = toPlayerH  -- horizontal commit
            if b.windupKind == "dash" then
                b.state="dash"; b.timer=0.18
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
        local dspd=1500+(b.phase-1)*350
        b.vx=math.cos(b.dashAngle)*dspd; b.vy=0
        b.trailT=b.trailT-dt
        if b.trailT<=0 then b.trailT=0.012; Fx.afterimage(b.x,b.y,b.size,0.75,0.08,0.08) end
        if pl.invTimer<=0 and not pl.dead and dist<b.size+pl.size+8 then
            local hitAngle = math.atan2(dy,dx)
            if tryParry(math.atan2(-dy,-dx), b.x, b.y) then
                local kb = 700
                b.vx = -math.cos(b.dashAngle)*kb
                b.vy = 0
                b.dashCount = 0
                b.state="idle"; b.timer=0.4
                stunBoss(1.0)
            else
                damagePlayer(1,hitAngle)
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
                b.vx=0; b.vy=0; b.state="idle"; b.timer=0.5
            end
        end

    elseif b.state=="burst" then
        b.vx=b.vx*0.80; b.vy=0
        if b.timer<=0 then
            local count=7+(b.phase-1)*2
            for i=0,count-1 do
                fireBossProj(toPlayer+(i-(count-1)/2)*(math.pi*0.20),1)
            end
            Fx.wSlash2(b.x,b.y,toPlayer); Fx.shake(16,0.22)
            b.state="retreat"; b.timer=0.7+math.random()*0.4
        end

    elseif b.state=="slam" then
        local sspd=1100+(b.phase-1)*200
        b.vx=math.cos(b.dashAngle)*sspd; b.vy=0
        b.trailT=b.trailT-dt
        if b.trailT<=0 then b.trailT=0.018; Fx.afterimage(b.x,b.y,b.size,0.75,0.08,0.08) end
        if b.timer<=0 or dist<b.size+pl.size+14 then
            if dist<240 and pl.invTimer<=0 and not pl.dead and tryParry(toPlayer+math.pi, b.x, b.y) then
                local kb = 600
                b.vx = -math.cos(b.dashAngle)*kb
                b.vy = 0
                stunBoss(1.0)
                b.state="idle"; b.timer=0.6
            else
                Fx.swordSwing(b.x,b.y); Fx.shake(26,0.35)
                if pl.invTimer<=0 and not pl.dead and dist<240 then
                    damagePlayer(1,toPlayer)
                end
                for i=0,5 do fireBossProj(i*math.pi/3,0.85) end
                b.vx=0; b.vy=0; b.state="idle"; b.timer=0.9
            end
        end

    elseif b.state=="retreat" then
        local spd=320+(b.phase-1)*80
        b.vx=b.vx*0.88-math.cos(toPlayerH)*spd*0.18
        b.vy=0
        if b.timer<=0 then b.state="idle"; b.timer=0.25 end
    end

    b.x=math.max(b.size+90, math.min(WORLD_W-b.size-90, b.x+b.vx*dt))
    b.y=GROUND_Y - b.size  -- ground lock
    b.vy=0
end

-- ── Enemy projectiles (simple red orbs) ─────────────────────────
local enemyProjs = {}

local function spawnEnemyProj(ex, ey, angle, speed)
    enemyProjs[#enemyProjs+1] = {
        x=ex, y=ey,
        vx=math.cos(angle)*(speed or 240),
        vy=math.sin(angle)*(speed or 240),
        size=8, life=2.2, trailT=0,
    }
end

-- ── Room loader ──────────────────────────────────────────────────
-- Side-scroll: y here is the FOOT line (typically GROUND_Y). The
-- enemy's body-center y is foot - size so its sprite (drawn centered)
-- lands with feet on the ground.
local function spawnEnemyAt(x, y, opts)
    opts = opts or {}
    local size = opts.size or (16+math.floor(math.random()*8))
    local e = {
        x=x, y=y - size, vx=0, vy=0, speed=opts.speed or (44+math.random()*54),
        size=size,
        hp=opts.hp or 3, maxHp=opts.hp or 3,
        hitTimer=0, dead=false, respawn=999,
        wAngle=math.random()*math.pi*2, wTimer=0,
        special=opts.special or false,
        spriteScale=opts.spriteScale or 4,
        atk = {state="idle", timer=0, cd=1.0+math.random()*1.5,
               kind=nil, angle=0, parryable=false},
        parryGlow = 0,
    }
    return e
end

local function clearRoomEntities()
    Fx.reset()
    enemies = {}; boss = nil; rproj = nil; enemyProjs = {}
    portals = {}; npcs = {}; hazards = {}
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
        npcs[#npcs+1] = {x=WORLD_W*0.40, y=NPC_Y, sprite=SPR_NPC, palette=PAL_NPC, label="여관주인"}
        npcs[#npcs+1] = {x=WORLD_W*0.60, y=NPC_Y, sprite=SPR_NPC, palette=PAL_NPC, label="대장장이"}
        return
    end

    -- area == "dungeon"
    genDungeonTerrain()

    if key == "entry" then
        local pool = {}
        for _,t in ipairs(SIDE_ROOM_TYPES) do pool[#pool+1] = t end
        for i = 1, 3 do
            local idx = math.random(#pool)
            local t   = table.remove(pool, idx)
            local px  = WORLD_W*0.28 + (i-1)*(WORLD_W*0.18)
            addPortal(px, PORTAL_Y, {area="dungeon",key=t}, ROOM_NAMES[t], PAL_PORTAL_BLUE)
        end
        addPortal(WORLD_W*0.92, PORTAL_Y, {area="dungeon",key="boss"},
                  "보스의 방", PAL_PORTAL_GOLD)
        addPortal(WORLD_W*0.06, PORTAL_Y, {area="town",key="town"},
                  "마을 귀환", PAL_PORTAL_PURPLE)

    elseif key == "combat" then
        local n = 4 + game.floor
        for i = 1, n do
            local px = WORLD_W*0.40 + (i-1)*180 + math.random()*60
            enemies[#enemies+1] = spawnEnemyAt(px, GROUND_Y,
                {hp=3+math.floor(game.floor/2)})
        end

    elseif key == "trap" then
        -- spike strips along the floor; jump over them
        for i = 1, 6 do
            hazards[#hazards+1] = {
                x = 380 + (i-1)*(WORLD_W-760)/5 + math.random()*40,
                y = GROUND_Y - 6,
                r = 70 + math.random()*30,
                dmg = 1, t = math.random()*math.pi*2,
            }
        end
        addPortal(WORLD_W*0.92, PORTAL_Y, {area="dungeon",key="entry"},
                  "복귀", PAL_PORTAL_PURPLE)

    elseif key == "merchant" then
        npcs[#npcs+1] = {x=WORLD_W*0.50, y=NPC_Y, sprite=SPR_NPC, palette=PAL_NPC, label="떠돌이 상인"}
        addPortal(WORLD_W*0.92, PORTAL_Y, {area="dungeon",key="entry"},
                  "복귀", PAL_PORTAL_PURPLE)

    elseif key == "event" then
        game.eventMsg = "오래된 제단이 있다. 무언가 속삭이는 듯하다..."
        addPortal(WORLD_W*0.92, PORTAL_Y, {area="dungeon",key="entry"},
                  "복귀", PAL_PORTAL_PURPLE)

    elseif key == "special" then
        enemies[#enemies+1] = spawnEnemyAt(WORLD_W*0.65, GROUND_Y,
            {hp=10+game.floor*3, size=26, special=true, spriteScale=6, speed=70})

    elseif key == "boss" then
        spawnBoss()
        boss.hp = boss.maxHp + (game.floor-1)*20
        boss.maxHp = boss.hp
    end
end

-- ── State ────────────────────────────────────────────────────────
function Game.enter()
    pl.hp=pl.maxHp; pl.dead=false; pl.deathTimer=0; pl.facing=0
    pl.onGround=true; pl.jumpsLeft=SS.MAX_JUMPS; pl.vx=0; pl.vy=0
    game.floor = 1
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

function Game.update(dt)
    if ui.open then return end  -- menu open → game paused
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

    pl.x = math.max(pl.size, math.min(WORLD_W-pl.size, pl.x + pl.vx*dt))
    pl.y = pl.y + pl.vy*dt
    -- pl.y is body-center; feet sit pl.size below. Ground when feet ≥ GROUND_Y.
    if pl.y + pl.size >= GROUND_Y then
        if not pl.onGround and pl.vy > 320 then
            Fx.runDust(pl.x-10, GROUND_Y - 2, -120, -40)
            Fx.runDust(pl.x+10, GROUND_Y - 2,  120, -40)
        end
        pl.y = GROUND_Y - pl.size
        pl.vy = 0
        pl.onGround = true
        pl.jumpsLeft = SS.MAX_JUMPS
    else
        pl.onGround = false
    end
    if pl.y < pl.size then
        pl.y = pl.size
        if pl.vy < 0 then pl.vy = 0 end
    end

    -- camera: smooth horizontal follow; vertical is mostly fixed (the
    -- world is only one screen tall) but we still clamp so resizes
    -- never expose the void.
    local tcx = math.max(0, math.min(WORLD_W-W, pl.x - W/2))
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
                loadRoom(tg.area, tg.key, tg.floor or game.floor)
                return
            end
        end
    end

    -- portal bob animation
    for _,p in ipairs(portals) do p.bobT = p.bobT + dt*3.0 end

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

            if atk.state == "idle" then
                -- wander toward player
                e.wTimer = e.wTimer - dt
                if e.wTimer <= 0 then
                    e.wTimer = 0.65+math.random()*0.9
                    e.wAngle = toPl + (math.random()-0.5)*math.pi*0.85
                end
                local acc = e.speed*0.08*60
                e.vx = e.vx*0.90 + math.cos(e.wAngle)*acc*dt
                e.vy = e.vy*0.90 + math.sin(e.wAngle)*acc*dt
                -- decide to attack
                atk.cd = atk.cd - dt
                if atk.cd<=0 and edist<460 and not pl.dead then
                    atk.angle = toPl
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
                        for k = -1, 1 do
                            spawnEnemyProj(e.x, e.y, atk.angle + k*0.18, 240)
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
                                damagePlayer(1, atk.angle)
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
                        local kb = 380
                        e.vx = -math.cos(atk.angle)*kb
                        e.vy = -math.sin(atk.angle)*kb
                        atk.state = "recover"; atk.timer = 1.2
                    else
                        damagePlayer(1, toPl)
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
            Fx.particle(p.x, p.y, math.cos(ba)*40, math.sin(ba)*40,
                0.10, 3, 0.85, 0.30, 0.18, 0.85)
        end
        local oob = p.x<-50 or p.x>WORLD_W+50 or p.y<-50 or p.y>WORLD_H+50
        if p.life<=0 or oob then
            table.remove(enemyProjs, i)
        elseif pl.invTimer<=0 and not pl.dead then
            local pdx = pl.x-p.x; local pdy = pl.y-p.y
            if math.sqrt(pdx*pdx+pdy*pdy) < pl.size+p.size then
                damagePlayer(1, math.atan2(pdy, pdx))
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
        for i = 1, pl.maxHp-1 do
            local tx = bx + 1 + math.floor((barW-2) * (i/pl.maxHp))
            love.graphics.setColor(0, 0, 0, 0.55); love.graphics.rectangle("fill", tx-1, by+2, 2, barH-4)
        end
        love.graphics.setFont(Font.new(13))
        love.graphics.setColor(1, 0.95, 0.78, 1)
        love.graphics.printf(pl.hp.."/"..pl.maxHp, x, y + (rowH-13)/2 - 1, w-12, "right")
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

-- Korean labels for the smash variants (used by HUD + scroll modals).
local SMASH_VARIANT_LABEL = {
    stomp   = "진각참", twin    = "쌍섬",   lumin   = "광휘참",
    triple  = "삼월참", clone   = "분신난무", eternal = "영겁참",
}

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
    Fx.floatText(pl.x-80, pl.y-pl.size-44, prefix..(sk and sk.label or skillId).." → "..label,
                 1, 0.95, 0.50, 18)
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
            -- intensifying as the wind-up nears completion.
            if e.atk and e.atk.state == "telegraph" then
                local atk = e.atk
                local dur = atk.parryable and 0.5 or 0.35
                local prog = math.max(0, math.min(1, 1 - atk.timer/dur))
                local ang = math.atan2(pl.y - e.y, pl.x - e.x)
                if atk.kind == "lunge" then
                    Fx.drawDangerRect(e.x, e.y, ang, 200, 22, prog)
                elseif atk.kind == "shoot" then
                    for k = -1, 1 do
                        Fx.drawDangerRect(e.x, e.y, ang + k*0.18, 460, 4, prog*0.9)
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
            -- pixel sprite (flash white when hit / purple while telegraphing)
            local pal = e.special and PAL_SPECIAL or PAL_ENEMY
            local sc  = e.spriteScale or 4
            if e.hitTimer>0 then
                local k=math.min(1, 0.4+e.hitTimer*4)
                drawPx(e.x, e.y-2, SPR_ENEMY, pal, sc, {1+k, 1+k, 1+k})
            elseif (e.parryGlow or 0) > 0 then
                drawPx(e.x, e.y-2, SPR_ENEMY, pal, sc, {0.85, 0.55, 1.30})
            else
                drawPx(e.x, e.y-2, SPR_ENEMY, pal, sc)
            end
        end
    end

    -- enemy projectiles
    for _,p in ipairs(enemyProjs) do
        love.graphics.setColor(0.55, 0.10, 0.10, 0.45); love.graphics.circle("fill",p.x,p.y,p.size+5)
        love.graphics.setColor(0.92, 0.18, 0.18);       love.graphics.circle("fill",p.x,p.y,p.size)
        love.graphics.setColor(1, 0.65, 0.55, 0.85);    love.graphics.circle("fill",p.x,p.y,p.size*0.40)
    end

    -- boss
    if boss then
        for _,p in ipairs(boss.projs) do
            love.graphics.setColor(0.60,0.05,0.08,0.40); love.graphics.circle("fill",p.x,p.y,p.size+9)
            love.graphics.setColor(0.88,0.12,0.15);      love.graphics.circle("fill",p.x,p.y,p.size)
            love.graphics.setColor(1,0.55,0.55,0.85);    love.graphics.circle("fill",p.x,p.y,p.size*0.40)
        end

        if not boss.dead then
            local t=love.timer.getTime()
            local pulse=0.5+0.5*math.sin(t*3.8)
            local p2=boss.phase==2

            -- attack telegraph: red danger zone for wind-up moves
            if boss.state == "windup" then
                local prog = math.max(0, math.min(1, 1 - boss.timer/0.5))
                local ang = math.atan2(pl.y - boss.y, pl.x - boss.x)
                if boss.windupKind == "dash" then
                    Fx.drawDangerRect(boss.x, boss.y, ang, 360, 44, prog)
                else  -- slam
                    Fx.drawDangerRect(boss.x, boss.y, ang, 300, 64, prog)
                end
            elseif boss.state == "burst" then
                local prog = math.max(0, math.min(1, 1 - boss.timer/0.55))
                local ang = math.atan2(pl.y - boss.y, pl.x - boss.x)
                local count = 7 + (boss.phase-1)*2
                for i = 0, count-1 do
                    local fa = ang + (i - (count-1)/2) * (math.pi*0.20)
                    Fx.drawDangerRect(boss.x, boss.y, fa, 540, 5, prog*0.85)
                end
            end

            -- aura
            love.graphics.setColor(p2 and 0.9 or 0.8, 0.04, p2 and 0.38 or 0.08, 0.22+pulse*0.14)
            love.graphics.circle("fill",boss.x,boss.y,boss.size+18+pulse*8)

            -- orbit ring
            love.graphics.setColor(p2 and 1.0 or 0.9, 0.12, p2 and 0.55 or 0.18, 0.58)
            love.graphics.setLineWidth(2.5); love.graphics.circle("line",boss.x,boss.y,boss.size+8)

            -- rotating spikes
            for i=0,5 do
                local sa=boss.spinAngle+i*math.pi/3
                love.graphics.setColor(p2 and 1 or 0.9, 0.15, p2 and 0.65 or 0.20, 0.72)
                love.graphics.setLineWidth(2)
                love.graphics.line(boss.x+math.cos(sa)*(boss.size+2), boss.y+math.sin(sa)*(boss.size+2),
                                   boss.x+math.cos(sa)*(boss.size+14+pulse*5), boss.y+math.sin(sa)*(boss.size+14+pulse*5))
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
            -- pixel boss body
            if boss.hitTimer>0 then
                local k=math.min(1,boss.hitTimer*5)
                drawPx(boss.x, boss.y, SPR_BOSS, PAL_BOSS, 6, {1+k,1+k,1+k})
            elseif (boss.parryGlow or 0) > 0 then
                drawPx(boss.x, boss.y, SPR_BOSS, PAL_BOSS, 6, {0.80, 0.50, 1.25})
            else
                drawPx(boss.x, boss.y, SPR_BOSS, PAL_BOSS, 6, p2 and {1.15,0.85,1.10} or nil)
            end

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

    -- boss HP bar
    if boss and not boss.dead then
        local bw2=480; local bh=16; local bx=(W-bw2)/2; local by=22
        local hf=math.max(0,boss.hp/boss.maxHp)
        love.graphics.setColor(0.08,0.04,0.04,0.90); love.graphics.rectangle("fill",bx-2,by-2,bw2+4,bh+4,4,4)
        love.graphics.setColor(0.18,0.04,0.04);       love.graphics.rectangle("fill",bx,by,bw2,bh,3,3)
        local r=0.85+(1-hf)*0.15; local g=hf<0.25 and 0.35 or 0.08; local b2=0.05
        love.graphics.setColor(r,g,b2,0.95); love.graphics.rectangle("fill",bx,by,bw2*hf,bh,3,3)
        love.graphics.setColor(1,0.5,0.5,0.25);       love.graphics.rectangle("fill",bx,by,bw2*hf,bh/3,3,3)
        love.graphics.setColor(0.7,0.2,0.2,0.85); love.graphics.setLineWidth(1.5)
        love.graphics.rectangle("line",bx-2,by-2,bw2+4,bh+4,4,4); love.graphics.setLineWidth(1)
        love.graphics.setFont(Font.new(14)); love.graphics.setColor(1,0.75,0.75,0.90)
        love.graphics.printf("어둠의 군주",bx,by-20,bw2,"center")
        if boss.phase==2 then
            love.graphics.setFont(Font.new(11)); love.graphics.setColor(1,0.35,0.55,0.90)
            love.graphics.printf("▲ PHASE 2",bx,by+bh+4,bw2,"center")
        end
    end
    if boss and boss.dead and boss.deathTimer>0 then
        local fade=math.min(1.0, boss.deathTimer)
        if boss.deathTimer<1.0 then fade=boss.deathTimer end
        love.graphics.setFont(Font.new(42))
        love.graphics.setColor(1,0.82,0.30,fade*0.92)
        love.graphics.printf("VICTORY!",0,H/2-40,W,"center")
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
        love.graphics.printf(pl.hp.."/"..pl.maxHp, px, py+8, pw-12, "right")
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
        -- segment ticks
        for i = 1, pl.maxHp-1 do
            local tx = bx + bw * (i/pl.maxHp)
            love.graphics.setColor(0, 0, 0, 0.35)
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

    -- ── Skill HUD (bottom-center) ─────────────────────────────────
    do
        local function slotEntry(slotKey, keyLabel)
            local id = loadout[slotKey]
            if not id then
                return {label="비어있음", sub="K로 등록", key=keyLabel,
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
            {label="기본공격", key="Ctrl", cd=norm.cd,  maxCd=norm.CD,  col={0.85,0.85,1.00}},
            slotEntry("Q", "Q"),
            slotEntry("W", "W"),
            slotEntry("E", "E"),
            slotEntry("R", "R"),
            {label="패링",     key="Shift", cd=parry.cd, maxCd=parry.CD, col={0.78,0.95,1.00}},
            {label="점프",     key="Space", cd=0,        maxCd=1,        col={0.55,0.95,0.65}},
        }
        local iconW, iconH, gap = 76, 60, 8
        local totalW = #skills*(iconW+gap)-gap
        local hx = W/2 - totalW/2
        local hy = H - iconH - 36
        -- menu hint above the tray
        love.graphics.setFont(Font.new(11))
        love.graphics.setColor(0.70, 0.78, 0.95, 0.70)
        love.graphics.printf("[I] 소지품   [K] 스킬   [O] 상태", 0, hy-18, W, "center")
        -- backing tray
        love.graphics.setColor(0.04, 0.05, 0.10, 0.85)
        love.graphics.rectangle("fill", hx-10, hy-8, totalW+20, iconH+16, 10, 10)
        love.graphics.setColor(0.40, 0.55, 0.85, 0.50)
        love.graphics.setLineWidth(2)
        love.graphics.rectangle("line", hx-10, hy-8, totalW+20, iconH+16, 10, 10)
        love.graphics.setLineWidth(1)
        for i, sk in ipairs(skills) do
            local ix, iy = hx+(i-1)*(iconW+gap), hy
            local ready  = sk.cd<=0 and not sk.empty and not sk.locked
            local c = sk.col
            -- slot bg
            if sk.empty or sk.locked then
                love.graphics.setColor(0.05, 0.05, 0.10, 0.95)
            else
                love.graphics.setColor(0.08, 0.08, 0.18, 0.95)
            end
            love.graphics.rectangle("fill", ix, iy, iconW, iconH, 7, 7)
            -- cd overlay (rises from bottom)
            if not sk.empty and not sk.locked and sk.cd > 0 then
                local frac = 1 - sk.cd/sk.maxCd
                love.graphics.setColor(c[1]*0.35, c[2]*0.35, c[3]*0.35, 0.65)
                love.graphics.rectangle("fill", ix, iy+iconH*(1-frac), iconW, iconH*frac, 7, 7)
            elseif ready then
                love.graphics.setColor(c[1], c[2], c[3], 0.18)
                love.graphics.rectangle("fill", ix, iy, iconW, iconH, 7, 7)
            end
            -- border
            if ready then
                love.graphics.setColor(c[1], c[2], c[3], 0.95)
                love.graphics.setLineWidth(2)
            else
                love.graphics.setColor(0.32, 0.32, 0.45, 0.85)
                love.graphics.setLineWidth(1.5)
            end
            love.graphics.rectangle("line", ix, iy, iconW, iconH, 7, 7)
            love.graphics.setLineWidth(1)
            -- skill thumbnail (drawn behind the key label, faded so the label stays readable)
            local thumb = sk.id and skillThumb(sk.id) or nil
            if thumb then
                local tSize = iconH - 26
                local iw, ih = thumb:getWidth(), thumb:getHeight()
                local sc = math.min(tSize/iw, tSize/ih)
                local thumbAlpha = ready and 0.85 or 0.50
                love.graphics.setColor(1, 1, 1, thumbAlpha)
                love.graphics.draw(thumb,
                    ix + (iconW - iw*sc)*0.5,
                    iy + 18 + (tSize - ih*sc)*0.5, 0, sc, sc)
            end
            -- key label (top)
            love.graphics.setFont(Font.new(15))
            local kr = ready and c[1] or 0.55
            local kg = ready and c[2] or 0.55
            local kb = ready and c[3] or 0.62
            love.graphics.setColor(0, 0, 0, 0.55)
            love.graphics.printf(sk.key, ix+1, iy+6, iconW, "center")
            love.graphics.setColor(kr, kg, kb, 1)
            love.graphics.printf(sk.key, ix, iy+5, iconW, "center")
            -- skill label
            love.graphics.setFont(Font.new(11))
            local labelAlpha = ready and 0.92 or (sk.empty and 0.55 or 0.40)
            -- draw a darker drop shadow when sitting over a thumbnail for readability
            if thumb then
                love.graphics.setColor(0, 0, 0, 0.55)
                love.graphics.printf(sk.label, ix+1, iy+28, iconW, "center")
            end
            love.graphics.setColor(1, 1, 1, labelAlpha)
            love.graphics.printf(sk.label, ix, iy+27, iconW, "center")
            -- bottom subtext (cooldown OR hint)
            if sk.cd and sk.cd > 0 and not sk.empty and not sk.locked then
                love.graphics.setFont(Font.new(11))
                love.graphics.setColor(0.85, 0.88, 1.0)
                love.graphics.printf(string.format("%.1f", sk.cd), ix, iy+44, iconW, "center")
            elseif sk.sub then
                love.graphics.setFont(Font.new(10))
                love.graphics.setColor(0.65, 0.70, 0.85, 0.80)
                love.graphics.printf(sk.sub, ix, iy+45, iconW, "center")
            elseif sk.locked then
                love.graphics.setFont(Font.new(10))
                love.graphics.setColor(0.55, 0.55, 0.65, 0.85)
                love.graphics.printf("(추후 해금)", ix, iy+44, iconW, "center")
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

    if     key=="escape" or key=="backspace" then Game.goto("menu")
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
    -- side-scroll: mouse is for menus only — no LMB attack.
end


return Game
