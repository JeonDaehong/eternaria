local Fx = {}

-- Hot-path math/love locals: faster than global table lookups inside loops.
local cos, sin, sqrt = math.cos, math.sin, math.sqrt
local floor, ceil    = math.floor, math.ceil
local random, pi     = math.random, math.pi
local max, min, abs  = math.max, math.min, math.abs
local lg             = love.graphics

local _shake     = {x=0, y=0, dur=0, intensity=0}
local _flash     = {r=1, g=1, b=1, a=0, dur=0, maxDur=1, maxA=0}
local _parts     = {}
local _images    = {}
local _texts     = {}
local _streaks   = {}
local _arcs      = {}
local _blades    = {}
local _lightning = {}

-- Camera-space culling rect; set by Fx.setCullRect each frame.
local _cullX1, _cullY1, _cullX2, _cullY2 = -1e9, -1e9, 1e9, 1e9
function Fx.setCullRect(x1, y1, x2, y2)
    _cullX1, _cullY1, _cullX2, _cullY2 = x1, y1, x2, y2
end

-- ── Primitives ───────────────────────────────────────────────────

function Fx.shake(intensity, duration)
    if intensity > _shake.intensity then _shake.intensity = intensity end
    if duration  > _shake.dur       then _shake.dur       = duration  end
end

function Fx.flash(r, g, b, a, duration)
    _flash.r, _flash.g, _flash.b = r, g, b
    _flash.a = a; _flash.maxA = a
    _flash.dur = duration
    _flash.maxDur = math.max(duration, 0.001)
end

-- Free list for recycled particle tables — keeps GC quiet during big bursts.
local _partsFree = {}

function Fx.particle(x, y, vx, vy, life, size, r, g, b, a)
    local n = #_partsFree
    local p
    if n > 0 then
        p = _partsFree[n]; _partsFree[n] = nil
        p.x, p.y, p.vx, p.vy = x, y, vx, vy
        p.life, p.maxLife    = life, life
        p.size               = size
        p.r, p.g, p.b, p.a   = r, g, b, a or 1
    else
        p = {x=x, y=y, vx=vx, vy=vy,
             life=life, maxLife=life,
             size=size, r=r, g=g, b=b, a=a or 1}
    end
    _parts[#_parts+1] = p
end

function Fx.streak(x, y, angle, halfLen, halfW, r, g, b, life)
    _streaks[#_streaks+1] = {
        x=x, y=y, angle=angle,
        hl=halfLen, hw=halfW,
        r=r or 1, g=g or 1, b=b or 1,
        life=life or 0.22, maxLife=life or 0.22,
    }
end

-- sword swing arc trail
function Fx.swingArc(x, y, radius, a1, a2, lw, r, g, b, life)
    _arcs[#_arcs+1] = {
        x=x, y=y, radius=radius, a1=a1, a2=a2,
        lw=lw, r=r or 1, g=g or 1, b=b or 1,
        life=life or 0.22, maxLife=life or 0.22,
    }
end

-- tapered crescent blade — lens-shaped silhouette with sharp pointed ends
function Fx.bladeArc(x, y, radius, thickness, a1, a2, r, g, b, life)
    _blades[#_blades+1] = {
        x=x, y=y, radius=radius, thickness=thickness,
        a1=a1, a2=a2, r=r or 1, g=g or 1, b=b or 1,
        life=life or 0.26, maxLife=life or 0.26,
    }
end

-- immediate-mode tapered crescent blade (for objects drawn every frame).
-- Caller is responsible for calling between push/translate as needed.
function Fx.drawBlade(x, y, radius, thickness, a1, a2, r, g, b, alpha)
    local span = abs(a2 - a1)
    local segs = max(6, min(12, ceil(span * 7)))
    local da = (a2 - a1) / segs
    local th = thickness * 0.5
    lg.setColor(r, g, b, alpha)
    -- seed "previous" segment endpoint at i=0 (tp = sin(0) = 0 → ro = ri = radius)
    local cap = cos(a1); local sap = sin(a1)
    local roP, riP = radius, radius
    for i = 1, segs do
        local aa2 = a1 + da * i
        local ca2 = cos(aa2); local sa2 = sin(aa2)
        local tp2 = sin(i / segs * pi)
        local ro2 = radius + th * tp2
        local ri2 = radius - th * tp2
        lg.polygon("fill",
            x+cap*roP, y+sap*roP,
            x+ca2*ro2, y+sa2*ro2,
            x+ca2*ri2, y+sa2*ri2,
            x+cap*riP, y+sap*riP)
        cap, sap = ca2, sa2
        roP, riP = ro2, ri2
    end
end

-- Build a flat point array {x1,y1,x2,y2,...} for fast love.graphics.line()
-- and compute the bbox in one pass.
local function _packBolt(segs, life, branch)
    local pts = {}
    local minX, minY, maxX, maxY = 1e9, 1e9, -1e9, -1e9
    for i = 1, #segs do
        local sx, sy = segs[i][1], segs[i][2]
        pts[#pts+1] = sx; pts[#pts+1] = sy
        if sx<minX then minX=sx end; if sx>maxX then maxX=sx end
        if sy<minY then minY=sy end; if sy>maxY then maxY=sy end
    end
    _lightning[#_lightning+1] = {
        pts=pts, life=life, maxLife=life, branch=branch,
        minX=minX, minY=minY, maxX=maxX, maxY=maxY,
    }
end

-- zigzag lightning bolt from (x1,y1) to (x2,y2)
function Fx.lightning(x1, y1, x2, y2, life)
    life = life or 0.20
    local steps = 10 + math.random(6)
    local segs  = {}
    local dx = x2-x1; local dy = y2-y1
    local len = math.max(1, math.sqrt(dx*dx+dy*dy))
    local px = -dy/len; local py = dx/len
    segs[1] = {x1, y1}
    for i = 1, steps-1 do
        local t = i/steps
        local jitter = (math.random()-0.5) * math.min(len*0.34, 56)
        segs[#segs+1] = {x1+dx*t + px*jitter, y1+dy*t + py*jitter}
    end
    segs[#segs+1] = {x2, y2}
    _packBolt(segs, life, false)
    -- branch bolts — short forks for storm density
    local nbranch = 5 + math.random(4)
    for _ = 1, nbranch do
        if #segs >= 3 then
            local si = 2 + math.floor(math.random() * (#segs - 2))
            si = math.min(si, #segs - 1)
            local bx0 = segs[si][1]; local by0 = segs[si][2]
            local blen = 22 + math.random() * 60
            local ba   = math.random() * math.pi * 2
            local bsteps = 3 + math.random(3)
            local bsegs  = {{bx0, by0}}
            for j = 1, bsteps do
                local t2 = j / bsteps
                bsegs[#bsegs+1] = {
                    bx0 + math.cos(ba)*blen*t2 + (math.random()-0.5)*16,
                    by0 + math.sin(ba)*blen*t2 + (math.random()-0.5)*16,
                }
            end
            _packBolt(bsegs, life*0.65, true)
            -- sub-branches off some primary branches
            if math.random() < 0.35 and #bsegs >= 2 then
                local sbi = 1 + math.floor(math.random() * (#bsegs - 1))
                local sx0 = bsegs[sbi][1]; local sy0 = bsegs[sbi][2]
                local sblen = 10 + math.random() * 24
                local sba = math.random() * math.pi * 2
                _packBolt({{sx0, sy0},
                           {sx0 + math.cos(sba)*sblen*0.5 + (math.random()-0.5)*8, sy0 + math.sin(sba)*sblen*0.5 + (math.random()-0.5)*8},
                           {sx0 + math.cos(sba)*sblen + (math.random()-0.5)*10, sy0 + math.sin(sba)*sblen + (math.random()-0.5)*10}},
                          life*0.50, true)
            end
        end
    end
end

function Fx.afterimage(x, y, size, r, g, b)
    _images[#_images+1] = {x=x,y=y,size=size,r=r,g=g,b=b,a=0.60,life=0.18}
end

function Fx.floatText(x, y, text, r, g, b, size)
    _texts[#_texts+1] = {
        x=x,y=y,text=text,
        r=r or 1,g=g or 1,b=b or 0.25,
        a=1,vy=-95,life=0.85,maxLife=0.85,size=size or 22,
    }
end

-- ── Hit spark (lands on enemy/boss when struck) ─────────────────
function Fx.hitSpark(x, y, angle, big)
    local mul = big and 1.7 or 1.0
    -- bright instant flash patch
    Fx.flash(1, 1, 1, big and 0.28 or 0.18, 0.05)
    -- 4-pointed star streak through hit point
    for i = 0, 3 do
        local a = angle + i*math.pi/2 + math.pi/4
        Fx.streak(x, y, a, 26*mul, 5*mul, 1, 1, 1, 0.10)
    end
    -- forward shrapnel cone
    for i = 1, math.floor(16*mul) do
        local a  = angle + (math.random()-0.5)*1.0
        local sp = 220 + math.random()*360
        Fx.particle(x, y, math.cos(a)*sp, math.sin(a)*sp,
            0.10+math.random()*0.10, 3+math.random()*4*mul, 1, 1, 1, 1.0)
    end
    -- backward warm sparks (toward attacker)
    for i = 1, math.floor(8*mul) do
        local a  = angle + math.pi + (math.random()-0.5)*0.7
        local sp = 90 + math.random()*150
        Fx.particle(x, y, math.cos(a)*sp, math.sin(a)*sp,
            0.12, 2.5+math.random()*3, 1, 0.65+math.random()*0.30, 0.20, 1.0)
    end
    -- thin white impact ring
    Fx.swingArc(x, y, 14*mul, 0, math.pi*2, 6*mul, 1, 1, 1, 0.12)
end

-- ── Parry guard activation — bright white shield slam ───────────
-- Brief impact pulse + radial white energy burst. The active shield body
-- itself is drawn live by the game (see game.lua).
function Fx.parryGuard(x, y, facing)
    Fx.flash(1, 1, 1, 0.36, 0.10)
    Fx.shake(8, 0.10)
    local fx = x + math.cos(facing)*22
    local fy = y + math.sin(facing)*22
    -- forward shockwave: stacked bright arcs
    Fx.swingArc(fx, fy, 32, facing-math.pi*0.60, facing+math.pi*0.60, 18, 1, 1, 1, 0.40)
    Fx.swingArc(fx, fy, 52, facing-math.pi*0.50, facing+math.pi*0.50, 10, 1, 1, 1, 0.34)
    Fx.swingArc(fx, fy, 70, facing-math.pi*0.42, facing+math.pi*0.42,  5, 0.92, 0.98, 1, 0.28)
    -- two thin perpendicular wing streaks (like a shield's edge highlight)
    local wa = facing + math.pi/2
    Fx.streak(fx + math.cos(wa)*30, fy + math.sin(wa)*30, wa, 60, 4, 1, 1, 1, 0.30)
    Fx.streak(fx - math.cos(wa)*30, fy - math.sin(wa)*30, wa, 60, 4, 1, 1, 1, 0.30)
    -- side spark flecks along the shield rim — bright white
    for i = 1, 18 do
        local a  = facing + (math.random()-0.5)*1.8
        local sp = 140 + math.random()*240
        Fx.particle(fx, fy, math.cos(a)*sp, math.sin(a)*sp,
            0.18, 3+math.random()*3, 1, 1, 1, 1.0)
    end
    -- a few longer-lived twinkles trailing behind
    for i = 1, 8 do
        local a  = facing + (math.random()-0.5)*math.pi
        local sp = 60 + math.random()*120
        Fx.particle(fx, fy, math.cos(a)*sp, math.sin(a)*sp,
            0.32, 2+math.random()*2, 0.92, 0.98, 1, 1.0)
    end
end

-- ── Live attack telegraphs ──────────────────────────────────────
-- Drawn each frame during enemy/boss wind-up so the player can read
-- where the attack will land and how far it reaches.
-- alpha: 0..1 progress intensity (0 = barely visible, 1 = imminent)
function Fx.drawDangerRect(x, y, angle, length, halfW, alpha)
    local cs, sn = math.cos(angle), math.sin(angle)
    local px = -sn * halfW
    local py =  cs * halfW
    local x2 = x + cs * length
    local y2 = y + sn * length
    -- dim red fill
    love.graphics.setColor(1, 0.20, 0.20, 0.16 + 0.20*alpha)
    love.graphics.polygon("fill",
        x  + px, y  + py,
        x2 + px, y2 + py,
        x2 - px, y2 - py,
        x  - px, y  - py)
    -- bright red rim
    love.graphics.setColor(1, 0.32, 0.32, 0.55 + 0.40*alpha)
    love.graphics.setLineWidth(2)
    love.graphics.polygon("line",
        x  + px, y  + py,
        x2 + px, y2 + py,
        x2 - px, y2 - py,
        x  - px, y  - py)
    love.graphics.setLineWidth(1)
end

function Fx.drawDangerCone(x, y, angle, range, halfSpread, alpha)
    local a1 = angle - halfSpread
    local a2 = angle + halfSpread
    local x1 = x + math.cos(a1)*range
    local y1 = y + math.sin(a1)*range
    local x2 = x + math.cos(a2)*range
    local y2 = y + math.sin(a2)*range
    love.graphics.setColor(1, 0.20, 0.20, 0.16 + 0.22*alpha)
    love.graphics.polygon("fill", x, y, x1, y1, x2, y2)
    love.graphics.setColor(1, 0.34, 0.34, 0.55 + 0.40*alpha)
    love.graphics.setLineWidth(2)
    love.graphics.polygon("line", x, y, x1, y1, x2, y2)
    love.graphics.setLineWidth(1)
end

-- ── Parry success flash — bright white "팅!" burst ──────────────
function Fx.parryFlash(x, y, angle)
    -- pure white screen flash + chunky shake
    Fx.flash(1, 1, 1, 0.78, 0.22)
    Fx.shake(22, 0.22)
    -- three concentric expanding rings — pure white
    Fx.swingArc(x, y, 28, 0, math.pi*2, 22, 1, 1, 1, 0.55)
    Fx.swingArc(x, y, 60, 0, math.pi*2, 14, 1, 1, 1, 0.42)
    Fx.swingArc(x, y, 96, 0, math.pi*2, 8,  0.92, 0.98, 1, 0.32)
    -- 8-pointed bright star streak
    for i = 0, 7 do
        local a = i * math.pi/4
        Fx.streak(x, y, a, 80, 10, 1, 1, 1, 0.30)
        Fx.streak(x, y, a, 38, 4,  1, 1, 1, 0.34)
    end
    -- dense bright white sparks fanning outward
    for i = 1, 36 do
        local a  = math.random()*math.pi*2
        local sp = 240 + math.random()*420
        Fx.particle(x, y, math.cos(a)*sp, math.sin(a)*sp,
            0.20, 4+math.random()*4, 1, 1, 1, 1.0)
    end
    -- a softer cyan-white halo of slower particles
    for i = 1, 18 do
        local a  = math.random()*math.pi*2
        local sp = 100 + math.random()*200
        Fx.particle(x, y, math.cos(a)*sp, math.sin(a)*sp,
            0.30, 3+math.random()*3, 0.88, 0.96, 1, 1.0)
    end
    -- backward sparks toward attacker (direction the hit came from)
    if angle then
        for i = 1, 14 do
            local a  = angle + (math.random()-0.5)*1.2
            local sp = 180 + math.random()*260
            Fx.particle(x, y, math.cos(a)*sp, math.sin(a)*sp,
                0.20, 3+math.random()*3, 1, 1, 1, 1.0)
        end
    end
end

-- ── Player got hit ───────────────────────────────────────────────
function Fx.playerHit(x, y, fromAngle)
    -- big red flash
    Fx.flash(1, 0.10, 0.10, 0.65, 0.32)
    Fx.shake(28, 0.34)
    -- shockwave ring
    Fx.swingArc(x, y, 36, 0, math.pi*2, 22, 1, 0.18, 0.18, 0.32)
    Fx.swingArc(x, y, 60, 0, math.pi*2, 12, 1, 0.30, 0.30, 0.26)
    -- crescent slash silhouette FROM the damage source angle
    local span = math.pi * 0.95
    Fx.bladeArc(x, y, 56, 44, fromAngle-span/2, fromAngle+span/2, 1, 0.20, 0.20, 0.30)
    -- impact spark cluster pointing inward (where hit landed)
    for i = 1, 22 do
        local a  = fromAngle + math.pi + (math.random()-0.5)*1.6
        local sp = 120 + math.random()*340
        Fx.particle(x, y, math.cos(a)*sp, math.sin(a)*sp,
            0.18, 4+math.random()*5, 1, 0.18+math.random()*0.20, 0.18, 1.0)
    end
    -- white pop
    for i = 1, 14 do
        local a = math.random()*math.pi*2
        Fx.particle(x, y, math.cos(a)*220, math.sin(a)*220,
            0.14, 4+math.random()*3, 1, 1, 1, 1.0)
    end
end

-- ── Q: lunge trail & windup ──────────────────────────────────────

function Fx.trailDots(x, y, vx, vy)
    for i = 1, 12 do
        local ox = (math.random()-0.5)*20
        local oy = (math.random()-0.5)*20
        local dvx = -(vx or 0)*0.14 + (math.random()-0.5)*60
        local dvy = -(vy or 0)*0.14 + (math.random()-0.5)*60
        Fx.particle(x+ox, y+oy, dvx, dvy,
            0.09+math.random()*0.10, 4+math.random()*5.5, 1, 1, 1, 1.0)
    end
end

function Fx.attackWindup(x, y)
    for i = 1, 24 do
        local a  = math.random()*math.pi*2
        local sp = 70+math.random()*160
        Fx.particle(x, y, math.cos(a)*sp, math.sin(a)*sp,
            0.10, 3+math.random()*4, 1, 1, 1, 1.0)
    end
    Fx.flash(1, 1, 1, 0.22, 0.08)
end

-- ── LMB combo step 1/2: directional horizontal slash ──
-- dir = +1 → swing toward player's right (sparks/streak trail clockwise)
-- dir = -1 → swing toward player's left (counter-clockwise)
function Fx.normalSlashSide(x, y, angle, dir)
    local r    = 72
    local span = math.pi * 0.95
    local a1   = angle - span/2
    local a2   = angle + span/2
    -- 3 stacked blade layers — semicircle hook shape, all white
    Fx.bladeArc(x, y, r,     38, a1,       a2,       1, 1, 1, 0.32)
    Fx.bladeArc(x, y, r+18,  18, a1-0.08,  a2+0.08,  1, 1, 1, 0.26)
    Fx.bladeArc(x, y, r-15,  16, a1+0.08,  a2-0.08,  1, 1, 1, 0.22)
    -- tangential sparks along the arc edge — biased in the swing direction
    for i = 1, 22 do
        local a    = a1 + (a2-a1)*math.random()
        local tang = a + math.pi/2 * dir
        local sp   = 130+math.random()*240
        Fx.particle(x+math.cos(a)*r, y+math.sin(a)*r,
            math.cos(tang)*sp, math.sin(tang)*sp,
            0.12+math.random()*0.10, 2.5+math.random()*4, 1, 1, 1, 1.0)
    end
    -- bright impact embers
    for i = 1, 10 do
        local a = angle + (math.random()-0.5)*math.pi
        Fx.particle(x, y, math.cos(a)*70, math.sin(a)*70,
            0.13, 3.5+math.random()*3, 1, 1, 1, 1.0)
    end
    -- motion-blur streak biased toward the swing direction
    local sa = angle + math.pi/2 * dir
    Fx.streak(x + math.cos(sa)*22, y + math.sin(sa)*22,
              sa, 38, 7, 1, 1, 1, 0.30)
    Fx.flash(1, 1, 1, 0.32, 0.08)
    Fx.shake(6, 0.09)
end

-- ── LMB combo step 3: forward thrust — long stab streak ──
function Fx.normalThrust(x, y, angle)
    local len = 132
    local mx = x + math.cos(angle)*len*0.55
    local my = y + math.sin(angle)*len*0.55
    -- layered elongated streaks (outer halo → mid body → bright core)
    Fx.streak(mx, my, angle, len*0.55, 18, 1, 1, 1, 0.36)
    Fx.streak(mx, my, angle, len*0.62, 9,  1, 1, 1, 0.40)
    Fx.streak(mx, my, angle, len*0.70, 4,  1, 1, 1, 0.46)
    -- inner halo for thickness
    Fx.streak(mx, my, angle, len*0.50, 14, 1, 1, 1, 0.28)
    -- piercing tip burst at the end of the thrust
    local tipx = x + math.cos(angle)*len
    local tipy = y + math.sin(angle)*len
    for i = 1, 18 do
        local a  = angle + (math.random()-0.5)*0.7
        local sp = 200+math.random()*340
        Fx.particle(tipx, tipy, math.cos(a)*sp, math.sin(a)*sp,
            0.15+math.random()*0.10, 3+math.random()*4, 1, 1, 1, 1.0)
    end
    -- bright sparks at tip
    for i = 1, 8 do
        local a = angle + (math.random()-0.5)*0.9
        local sp = 90+math.random()*180
        Fx.particle(tipx, tipy, math.cos(a)*sp, math.sin(a)*sp,
            0.16, 4+math.random()*3, 1, 1, 1, 1.0)
    end
    -- side flicker particles along the shaft
    local perp = angle + math.pi/2
    for i = 1, 10 do
        local t  = math.random()*len
        local sx = x + math.cos(angle)*t
        local sy = y + math.sin(angle)*t
        local pa = perp + (math.random() < 0.5 and math.pi or 0)
        local sp = 60+math.random()*120
        Fx.particle(sx, sy, math.cos(pa)*sp, math.sin(pa)*sp,
            0.12, 2.5+math.random()*3, 1, 1, 1, 0.85)
    end
    Fx.flash(1, 1, 1, 0.34, 0.09)
    Fx.shake(10, 0.14)
end

-- ── LMB: normal slash — small semicircle crescent (like a mini W) ──
function Fx.normalSlash(x, y, angle)
    local r    = 72
    local span = math.pi * 0.95
    local a1   = angle - span/2
    local a2   = angle + span/2
    -- 3 stacked blade layers — semicircle hook shape, pure white
    Fx.bladeArc(x, y, r,     38, a1,       a2,       1, 1, 1, 0.32)
    Fx.bladeArc(x, y, r+18,  18, a1-0.08,  a2+0.08,  1, 1, 1, 0.26)
    Fx.bladeArc(x, y, r-15,  16, a1+0.08,  a2-0.08,  1, 1, 1, 0.22)
    -- tangential sparks along the arc edge
    for i = 1, 22 do
        local a    = a1 + (a2-a1)*math.random()
        local tang = a + math.pi/2
        local sp   = 130+math.random()*240
        Fx.particle(x+math.cos(a)*r, y+math.sin(a)*r,
            math.cos(tang)*sp, math.sin(tang)*sp,
            0.12+math.random()*0.10, 2.5+math.random()*4, 1, 1, 1, 1.0)
    end
    -- bright impact embers
    for i = 1, 10 do
        local a = angle + (math.random()-0.5)*math.pi
        Fx.particle(x, y, math.cos(a)*70, math.sin(a)*70,
            0.13, 3.5+math.random()*3, 1, 1, 1, 1.0)
    end
    Fx.flash(1, 1, 1, 0.36, 0.08)
    Fx.shake(6, 0.09)
end

-- ── Q: giant lunge strike ────────────────────────────────────────
function Fx.qStrike(x, y, angle)
    Fx.streak(x, y, angle,              228, 26, 1, 1, 1, 0.32)
    Fx.streak(x, y, angle+math.pi,      138, 17, 1, 0.90, 0.85, 0.28)
    Fx.streak(x, y, angle+math.pi/2,    104, 12, 1, 1, 1, 0.24)
    Fx.streak(x, y, angle-math.pi/2,    104, 12, 1, 1, 1, 0.24)
    for i = 0, 7 do
        local a  = angle + i*math.pi/4 + (math.random()-0.5)*0.18
        local hl = 64+math.random()*80
        Fx.streak(x, y, a, hl, 7+math.random()*5, 1, 1, 1, 0.22)
    end
    for i = 1, 60 do
        local a  = math.random()*math.pi*2
        local sp = 90+math.random()*580
        Fx.particle(x, y, math.cos(a)*sp, math.sin(a)*sp,
            0.15+math.random()*0.22, 3+math.random()*7, 1, 1, 1, 1.0)
    end
    for i = 1, 24 do
        local a  = math.random()*math.pi*2
        local sp = 50+math.random()*240
        Fx.particle(x, y, math.cos(a)*sp, math.sin(a)*sp,
            0.16+math.random()*0.14, 4+math.random()*8,
            1, 0.50+math.random()*0.40, 0.05, 1.0)
    end
    for i = 1, 22 do
        local a  = (i-1)/22*math.pi*2
        local rr = 55+math.random()*20
        Fx.particle(x+math.cos(a)*rr, y+math.sin(a)*rr,
            math.cos(a)*420, math.sin(a)*420,
            0.20, 4.5, 1, 1, 1, 1.0)
    end
    for i = 1, 16 do
        local a  = (i-1)/16*math.pi*2
        Fx.particle(x+math.cos(a)*100, y+math.sin(a)*100,
            math.cos(a)*310, math.sin(a)*310,
            0.17, 3.5, 1, 1, 1, 1.0)
    end
    Fx.flash(1, 1, 1, 0.80, 0.20)
    Fx.shake(26, 0.32)
end

-- ── W hit 1: 횡베기 — stacked crescent blades (image style) ─────
function Fx.wSlash1(x, y, angle)
    local r    = 92
    local span = math.pi * 1.05
    local a1   = angle - span/2
    local a2   = angle + span/2
    -- stacked blade layers at slightly different radii / offsets — all white
    Fx.bladeArc(x, y, r,     54, a1,       a2,       1, 1, 1, 0.40)
    Fx.bladeArc(x, y, r+26,  26, a1-0.10,  a2+0.10,  1, 1, 1, 0.34)
    Fx.bladeArc(x, y, r-22,  22, a1+0.10,  a2-0.10,  1, 1, 1, 0.30)
    Fx.bladeArc(x, y, r+50,  14, a1-0.18,  a2+0.18,  1, 1, 1, 0.26)
    -- soft motion-blur trail
    Fx.streak(x, y, angle, 50, 9, 1, 1, 1, 0.24)
    -- tangential sparks along the swing edge
    for i = 1, 38 do
        local a    = a1 + (a2-a1)*math.random()
        local tang = a + math.pi/2
        local sp   = 160+math.random()*300
        Fx.particle(x+math.cos(a)*r, y+math.sin(a)*r,
            math.cos(tang)*sp, math.sin(tang)*sp,
            0.13+math.random()*0.11, 2.5+math.random()*4.5, 1, 1, 1, 1.0)
    end
    -- bright impact embers
    for i = 1, 14 do
        local a = angle + (math.random()-0.5)*math.pi
        Fx.particle(x, y, math.cos(a)*85, math.sin(a)*85,
            0.14, 4+math.random()*4, 1, 1, 1, 1.0)
    end
    Fx.flash(1, 1, 1, 0.50, 0.12)
    Fx.shake(12, 0.16)
end

-- ── 강타 크기의 directional 횡베기 ──
-- normalSlashSide와 같은 방향성(좌/우 휘두름)을 유지하되 wSlash2 크기.
-- forward motion blur는 의도적으로 빼서 돌진 공격처럼 보이지 않게 한다.
-- dir = +1 → 오른쪽으로 휘두름, dir = -1 → 왼쪽으로 휘두름.
function Fx.bigSlashSide(x, y, angle, dir)
    local r    = 142
    local span = math.pi * 1.05
    local a1   = angle - span/2
    local a2   = angle + span/2
    -- 4 stacked blade layers — large crescent hook, all bright white
    Fx.bladeArc(x, y, r,     72, a1,       a2,       1, 1, 1, 0.46)
    Fx.bladeArc(x, y, r+34,  32, a1-0.10,  a2+0.10,  1, 1, 1, 0.40)
    Fx.bladeArc(x, y, r-28,  28, a1+0.10,  a2-0.10,  1, 1, 1, 0.36)
    Fx.bladeArc(x, y, r+62,  16, a1-0.18,  a2+0.18,  1, 1, 1, 0.30)
    -- tangential sparks along the arc edge — biased in the swing direction
    for i = 1, 32 do
        local a    = a1 + (a2-a1)*math.random()
        local tang = a + math.pi/2 * dir
        local sp   = 200+math.random()*360
        Fx.particle(x+math.cos(a)*r, y+math.sin(a)*r,
            math.cos(tang)*sp, math.sin(tang)*sp,
            0.15+math.random()*0.12, 3+math.random()*5, 1, 1, 1, 1.0)
    end
    -- bright impact embers spread across the arc face
    for i = 1, 14 do
        local a = angle + (math.random()-0.5)*math.pi
        Fx.particle(x, y, math.cos(a)*200, math.sin(a)*200,
            0.16, 5+math.random()*5, 1, 1, 1, 1.0)
    end
    -- motion-blur streak follows the tangent, NOT forward (so it reads as
    -- a side swing rather than a charge/dash attack).
    local sa = angle + math.pi/2 * dir
    Fx.streak(x + math.cos(sa)*40, y + math.sin(sa)*40,
              sa, 90, 14, 1, 1, 1, 0.34)
    Fx.streak(x + math.cos(sa)*22, y + math.sin(sa)*22,
              sa, 60, 7, 1, 1, 1, 0.30)
    Fx.flash(1, 1, 1, 0.55, 0.14)
    Fx.shake(14, 0.18)
end

-- ── W hit 2: 크게베기 — giant stacked crescents ────────────────
function Fx.wSlash2(x, y, angle)
    local r    = 142
    local span = math.pi * 1.20
    local a1   = angle - span/2
    local a2   = angle + span/2
    -- 5 stacked blade layers — primary, two satellites, two outer slivers
    Fx.bladeArc(x, y, r,     78, a1,       a2,       1, 1, 1, 0.48)
    Fx.bladeArc(x, y, r+38,  40, a1-0.10,  a2+0.10,  1, 1, 1, 0.42)
    Fx.bladeArc(x, y, r-32,  34, a1+0.10,  a2-0.10,  1, 1, 1, 0.38)
    Fx.bladeArc(x, y, r+70,  22, a1-0.20,  a2+0.20,  1, 1, 1, 0.32)
    Fx.bladeArc(x, y, r+96,  12, a1-0.28,  a2+0.28,  1, 1, 1, 0.28)
    -- forward motion blur
    Fx.streak(x, y, angle,  90, 14, 1, 1, 1, 0.32)
    Fx.streak(x, y, angle, 150,  7, 1, 1, 1, 0.26)
    for i = 1, 36 do
        local a    = a1 + (a2-a1)*math.random()
        local tang = a + math.pi/2
        local sp   = 190+math.random()*400
        Fx.particle(x+math.cos(a)*r, y+math.sin(a)*r,
            math.cos(tang)*sp, math.sin(tang)*sp,
            0.15+math.random()*0.14, 3+math.random()*5.5, 1, 1, 1, 1.0)
    end
    for i = 1, 16 do
        local a = angle+(math.random()-0.5)*1.5
        Fx.particle(x, y, math.cos(a)*300, math.sin(a)*300,
            0.18, 6+math.random()*7, 1, 1, 1, 1.0)
    end
    Fx.flash(1, 1, 1, 0.78, 0.20)
    Fx.shake(20, 0.26)
end

-- ── W hit 3: one diagonal stroke of an X centered at (cx,cy) ────
-- Called twice with off=±π/4 so the two strokes form an X at the target.
-- No crescents — clean straight blade slashes.
function Fx.wSlash3Stroke(cx, cy, facing, off)
    local halfLen = 150               -- half-length of each stroke
    local strokeAngle = facing + off  -- ±π/4 → the two diagonals of the X

    -- layered ellipse streaks: outer halo → mid body → bright core line (all white)
    Fx.streak(cx, cy, strokeAngle, halfLen,    32, 1, 1, 1, 0.36)
    Fx.streak(cx, cy, strokeAngle, halfLen+10, 18, 1, 1, 1, 0.42)
    Fx.streak(cx, cy, strokeAngle, halfLen+22, 6,  1, 1, 1, 0.46)
    -- soft inner halo for thickness
    Fx.streak(cx, cy, strokeAngle, halfLen-20, 14, 1, 1, 1, 0.30)

    -- splatter sparks along the stroke
    local cosA = math.cos(strokeAngle); local sinA = math.sin(strokeAngle)
    local perpA = strokeAngle + math.pi/2
    for i = 1, 26 do
        local t  = (math.random()*2-1) * halfLen
        local sx = cx + cosA * t
        local sy = cy + sinA * t
        local pa = perpA + (math.random()-0.5)*0.8
        local sp = 140 + math.random()*240
        Fx.particle(sx, sy, math.cos(pa)*sp, math.sin(pa)*sp,
            0.13+math.random()*0.10, 3+math.random()*4, 1, 1, 1, 1.0)
    end
    -- bright embers near the stroke center
    for i = 1, 10 do
        local t  = (math.random()*2-1) * halfLen * 0.7
        local sx = cx + cosA * t
        local sy = cy + sinA * t
        local pa = math.random()*math.pi*2
        Fx.particle(sx, sy, math.cos(pa)*180, math.sin(pa)*180,
            0.16, 4+math.random()*4, 1, 1, 1, 1.0)
    end
    Fx.flash(1, 1, 1, 0.52, 0.12)
    Fx.shake(15, 0.16)
end

-- ── E: full 360° spin — spiral blades + red flame core (image2) ──
function Fx.swordSwing(x, y)
    -- Spiral of curved crescent blades wrapping around the player
    local nblades = 4
    for i = 1, nblades do
        local base = (i-1) / nblades * math.pi * 2
        local span = math.pi * 1.30 + math.random() * 0.30
        local r    = 180 + (i-1) * 10
        local th   = 42 - i * 4
        Fx.bladeArc(x, y, r, th, base, base + span, 1, 1, 1, 0.32)
    end
    -- Inner red/orange flame core — overlapping curved blades
    Fx.bladeArc(x, y, 100, 60, 0,             math.pi*1.30, 1, 0.48, 0.10, 0.32)
    Fx.bladeArc(x, y, 112, 44, math.pi*0.85,  math.pi*2.10, 1, 0.62, 0.15, 0.30)
    Fx.bladeArc(x, y,  86, 38, math.pi*1.55,  math.pi*2.80, 1, 0.85, 0.30, 0.28)
    -- Outer faint white ring (full circle) for glow halo
    Fx.swingArc(x, y, 230, 0, math.pi*2, 8, 1, 1, 1, 0.20)

    -- Outer ring particles flying outward
    for i = 1, 50 do
        local a  = math.random()*math.pi*2
        local r  = 158 + math.random()*68
        local sp = 240 + math.random()*460
        Fx.particle(
            x + math.cos(a)*r, y + math.sin(a)*r,
            math.cos(a)*sp, math.sin(a)*sp,
            0.15+math.random()*0.16, 3+math.random()*6, 1, 1, 1, 1.0)
    end
    -- Inner orange core burst
    for i = 1, 26 do
        local a  = math.random()*math.pi*2
        local sp = 80 + math.random()*260
        Fx.particle(x, y, math.cos(a)*sp, math.sin(a)*sp,
            0.16, 5+math.random()*7, 1, 0.45+math.random()*0.40, 0.05, 1.0)
    end
    -- Fixed ring sparks at blade edge
    for i = 1, 18 do
        local a = (i-1)/18*math.pi*2
        Fx.particle(
            x+math.cos(a)*194, y+math.sin(a)*194,
            math.cos(a)*390, math.sin(a)*390,
            0.18, 4.5, 1, 1, 1, 1.0)
    end

    Fx.flash(1, 0.92, 0.78, 0.72, 0.18)
    Fx.shake(24, 0.32)
end

-- ── R: crescent projectile impact ────────────────────────────────
function Fx.rImpact(x, y, angle)
    local span = math.pi * 0.85
    local a1   = angle - span/2
    local a2   = angle + span/2
    -- Big tapered crescents bursting outward (same facing as projectile)
    Fx.bladeArc(x, y, 96,  72, a1,        a2,        1, 1, 1, 0.32)
    Fx.bladeArc(x, y, 130, 38, a1-0.10,   a2+0.10,   1, 1, 1, 0.28)
    Fx.bladeArc(x, y,  72, 36, a1+0.10,   a2-0.10,   0.62, 0.85, 1, 0.26)
    Fx.bladeArc(x, y, 162, 20, a1-0.18,   a2+0.18,   0.80, 0.92, 1, 0.22)
    -- Lightning spark burst at impact point
    for i = 1, 8 do
        local a  = math.random()*math.pi*2
        local sp = 80+math.random()*220
        Fx.particle(x, y, math.cos(a)*sp, math.sin(a)*sp,
            0.14, 4+math.random()*4, 0.65, 0.85, 1, 1.0)
    end
    -- White explosion particles
    for i = 1, 36 do
        local a  = math.random()*math.pi*2
        local sp = 110+math.random()*460
        Fx.particle(x, y, math.cos(a)*sp, math.sin(a)*sp,
            0.15+math.random()*0.16, 3+math.random()*6, 1, 1, 1, 1.0)
    end
    Fx.flash(0.78, 0.90, 1, 0.60, 0.17)
    Fx.shake(20, 0.26)
end

-- dash burst — white dirt dust kicking backward from the dash direction
function Fx.dashBurst(x, y, angle)
    local back = angle + math.pi
    -- thick chunky puffs erupting backward
    for i = 1, 16 do
        local a  = back + (math.random()-0.5)*1.5
        local sp = 110 + math.random()*260
        local sh = 0.88 + math.random()*0.10
        Fx.particle(
            x + math.cos(back)*6 + (math.random()-0.5)*8,
            y + math.sin(back)*6 + (math.random()-0.5)*6,
            math.cos(a)*sp, math.sin(a)*sp - (50+math.random()*90),
            0.32+math.random()*0.22, 6+math.random()*5,
            sh, sh, sh*0.95, 0.95)
    end
    -- low ground-level fine dust drifting outward
    for i = 1, 12 do
        local a  = back + (math.random()-0.5)*2.4
        local sp = 50 + math.random()*150
        Fx.particle(
            x + (math.random()-0.5)*18, y + (math.random()-0.5)*8 + 6,
            math.cos(a)*sp, math.sin(a)*sp - (8+math.random()*32),
            0.42+math.random()*0.22, 5+math.random()*4,
            0.95, 0.95, 0.90, 0.85)
    end
    -- a few bright white sparks for the "뽝!" pop
    for i = 1, 6 do
        local a  = back + (math.random()-0.5)*1.0
        local sp = 220 + math.random()*240
        Fx.particle(x, y, math.cos(a)*sp, math.sin(a)*sp,
            0.14, 3+math.random()*2, 1, 1, 1, 1.0)
    end
    Fx.flash(1, 1, 1, 0.18, 0.08)
    Fx.shake(5, 0.09)
end

-- running dust — small puffs kicking up from feet behind movement direction
function Fx.runDust(x, y, vx, vy)
    local sp = math.sqrt((vx or 0)*(vx or 0) + (vy or 0)*(vy or 0))
    if sp < 1 then return end
    local angle = math.atan2(vy, vx) + math.pi  -- opposite of motion
    for i = 1, 2 do
        local a = angle + (math.random()-0.5)*0.9
        local s = 30 + math.random()*70
        local sh = 0.90 + math.random()*0.08
        Fx.particle(
            x + (math.random()-0.5)*8,
            y + 4 + (math.random()-0.5)*4,
            math.cos(a)*s, math.sin(a)*s - (35+math.random()*45),
            0.28+math.random()*0.16, 4+math.random()*3,
            sh, sh, sh*0.95, 0.80)
    end
end

-- enemy death
function Fx.deathBurst(x, y)
    for i = 1, 46 do
        local a  = math.random()*math.pi*2
        local sp = 95+math.random()*500
        Fx.particle(x, y, math.cos(a)*sp, math.sin(a)*sp,
            0.38+math.random()*0.38, 5+math.random()*8,
            0.8+math.random()*0.2, math.random()*0.55, math.random()*0.25, 1.0)
    end
    for i = 1, 22 do
        local a = math.random()*math.pi*2
        Fx.particle(x, y, math.cos(a)*320, math.sin(a)*320,
            0.26, 4, 1, 1, 1, 1.0)
    end
    Fx.streak(x, y, math.random()*math.pi*2, 90, 9, 1, 0.7, 0.1, 0.26)
    Fx.streak(x, y, math.random()*math.pi*2, 75, 6, 1, 1,   1,   0.24)
    Fx.flash(1, 0.45, 0.08, 0.64, 0.22)
    Fx.shake(18, 0.30)
end

-- ── Update ───────────────────────────────────────────────────────

-- Generic decay-only sweep (swap-pop). For tables whose entries only need
-- their life ticked down — _streaks, _arcs, _blades, _lightning.
local function _sweepDecay(tbl, dt)
    local n = #tbl
    local i = 1
    while i <= n do
        local e = tbl[i]
        e.life = e.life - dt
        if e.life <= 0 then
            tbl[i] = tbl[n]; tbl[n] = nil; n = n - 1
        else
            i = i + 1
        end
    end
end

local function _sweepParts(dt)
    local damp = 1 - dt * 4.2
    local n = #_parts
    local i = 1
    while i <= n do
        local p = _parts[i]
        p.life = p.life - dt
        if p.life <= 0 then
            _partsFree[#_partsFree+1] = p
            _parts[i] = _parts[n]; _parts[n] = nil; n = n - 1
        else
            p.x = p.x + p.vx*dt; p.y = p.y + p.vy*dt
            p.vx = p.vx * damp;  p.vy = p.vy * damp
            i = i + 1
        end
    end
end

local function _sweepImages(dt)
    local fade = 1 - dt * 8
    local n = #_images
    local i = 1
    while i <= n do
        local m = _images[i]
        m.life = m.life - dt
        if m.life <= 0 then
            _images[i] = _images[n]; _images[n] = nil; n = n - 1
        else
            m.a = m.a * fade
            i = i + 1
        end
    end
end

local function _sweepTexts(dt)
    local damp = 1 - dt * 4
    local n = #_texts
    local i = 1
    while i <= n do
        local f = _texts[i]
        f.life = f.life - dt
        if f.life <= 0 then
            _texts[i] = _texts[n]; _texts[n] = nil; n = n - 1
        else
            f.y  = f.y + f.vy * dt
            f.vy = f.vy * damp
            f.a  = f.life / f.maxLife
            i = i + 1
        end
    end
end

function Fx.update(dt)
    if _shake.dur > 0 then
        _shake.dur = _shake.dur - dt
        _shake.x   = (random()*2-1) * _shake.intensity
        _shake.y   = (random()*2-1) * _shake.intensity
        _shake.intensity = _shake.intensity * max(0, 1 - dt*9)
        if _shake.dur <= 0 then _shake.x=0; _shake.y=0; _shake.intensity=0 end
    end

    if _flash.dur > 0 then
        _flash.dur = _flash.dur - dt
        _flash.a   = _flash.maxA * max(0, _flash.dur / _flash.maxDur)
        if _flash.dur <= 0 then _flash.a = 0 end
    end

    _sweepParts(dt)
    _sweepImages(dt)
    _sweepTexts(dt)
    _sweepDecay(_streaks, dt)
    _sweepDecay(_arcs, dt)
    _sweepDecay(_blades, dt)
    _sweepDecay(_lightning, dt)
end

-- ── Draw ─────────────────────────────────────────────────────────

function Fx.getShake() return _shake.x, _shake.y end

function Fx.drawWorld()
    for _, img in ipairs(_images) do
        lg.setColor(img.r, img.g, img.b, img.a)
        lg.circle("fill", img.x, img.y, img.size, 14)
        lg.setColor(1, 1, 1, img.a*0.40)
        lg.setLineWidth(1.8)
        lg.circle("line", img.x, img.y, img.size, 14)
        lg.setLineWidth(1)
    end

    -- lightning bolts: single polyline draw per pass (was per-segment)
    for _, lt in ipairs(_lightning) do
        if lt.maxX>=_cullX1 and lt.minX<=_cullX2 and lt.maxY>=_cullY1 and lt.minY<=_cullY2 then
            local t = lt.life / lt.maxLife
            local br = lt.branch
            local pts = lt.pts
            -- outermost faint halo (storm-glow)
            love.graphics.setColor(0.55, 0.18, 1, t * (br and 0.35 or 0.55))
            love.graphics.setLineWidth(br and (7*t+2) or (20*t+8))
            love.graphics.line(pts)
            -- mid purple body
            love.graphics.setColor(0.78, 0.30, 1, t * (br and 0.70 or 0.95))
            love.graphics.setLineWidth(br and (4*t+1.5) or (12*t+5))
            love.graphics.line(pts)
            -- bright pink-white core
            love.graphics.setColor(1, 0.85, 1, t * (br and 0.80 or 1.0))
            love.graphics.setLineWidth(math.max(1, br and (2*t+0.5) or (6*t+2)))
            love.graphics.line(pts)
        end
    end
    love.graphics.setLineWidth(1)

    -- arc swing trails (24 segments instead of 48 — visually identical at game scale)
    for _, arc in ipairs(_arcs) do
        local t = arc.life / arc.maxLife
        lg.setColor(arc.r, arc.g, arc.b, t)
        lg.setLineWidth(arc.lw * (0.65 + t * 0.35))
        lg.arc("line", "open", arc.x, arc.y, arc.radius, arc.a1, arc.a2, 24)
        lg.setColor(1, 1, 1, t * 0.90)
        lg.setLineWidth(max(1.5, arc.lw * 0.38 * t))
        lg.arc("line", "open", arc.x, arc.y, arc.radius * 0.88, arc.a1, arc.a2, 24)
        lg.setLineWidth(1)
    end

    -- tapered crescent blades (lens silhouette with sharp ends).
    -- Outer (colored) and inner (white) passes share trig: compute angles and
    -- cos/sin once per segment, then emit two polygons.
    for _, b in ipairs(_blades) do
        local rmax = b.radius + b.thickness * 0.6
        if not (b.x+rmax<_cullX1 or b.x-rmax>_cullX2 or b.y+rmax<_cullY1 or b.y-rmax>_cullY2) then
            local t = b.life / b.maxLife
            local span = abs(b.a2 - b.a1)
            local segs = max(6, min(12, ceil(span * 7)))
            local cx, cy = b.x, b.y
            local thOuter = b.thickness * (0.85 + t * 0.18) * 0.5
            local thCore  = b.thickness * 0.42 * 0.5
            local r0 = b.radius
            local da = (b.a2 - b.a1) / segs
            local invSegs = 1 / segs
            local outerA = t * 0.85
            local coreA  = t * 0.98
            local outerR, outerG, outerB = b.r, b.g, b.b

            -- prev-segment endpoint seed (i=0 → tp=sin(0)=0, so r=radius)
            local cap, sap = cos(b.a1), sin(b.a1)
            local roP, riP = r0, r0
            local rcoP_o, rcoP_i = r0, r0
            for i = 1, segs do
                local f2  = i * invSegs
                local aa2 = b.a1 + da * i
                local ca2 = cos(aa2); local sa2 = sin(aa2)
                local tp2 = sin(f2 * pi)
                -- outer ring
                local ro2 = r0 + thOuter * tp2
                local ri2 = r0 - thOuter * tp2
                lg.setColor(outerR, outerG, outerB, outerA)
                lg.polygon("fill",
                    cx+cap*roP, cy+sap*roP,
                    cx+ca2*ro2, cy+sa2*ro2,
                    cx+ca2*ri2, cy+sa2*ri2,
                    cx+cap*riP, cy+sap*riP)
                -- inner core ring (same trig)
                local rco2 = r0 + thCore * tp2
                local rci2 = r0 - thCore * tp2
                lg.setColor(1, 1, 1, coreA)
                lg.polygon("fill",
                    cx+cap*rcoP_o, cy+sap*rcoP_o,
                    cx+ca2*rco2,   cy+sa2*rco2,
                    cx+ca2*rci2,   cy+sa2*rci2,
                    cx+cap*rcoP_i, cy+sap*rcoP_i)
                -- shift "previous" trackers forward
                cap, sap = ca2, sa2
                roP, riP = ro2, ri2
                rcoP_o, rcoP_i = rco2, rci2
            end
        end
    end

    for _, s in ipairs(_streaks) do
        local rmax = s.hl + s.hw + 4
        if not (s.x+rmax<_cullX1 or s.x-rmax>_cullX2 or s.y+rmax<_cullY1 or s.y-rmax>_cullY2) then
            local t  = s.life/s.maxLife
            local hl = s.hl*(1+(1-t)*0.28)
            local hw = max(0.6, s.hw*t)
            lg.push()
            lg.translate(s.x, s.y)
            lg.rotate(s.angle)
            lg.setColor(s.r, s.g, s.b, t)
            lg.ellipse("fill", 0, 0, hl, hw, 10)
            lg.setColor(1, 1, 1, t*0.85)
            lg.ellipse("fill", 0, 0, hl*0.55, max(0.5, hw*0.48), 8)
            lg.pop()
        end
    end

    -- Particles: use a low circle-segment count (8) since particles are small.
    -- Default LOVE segments scale with radius, costing many vertices for tiny dots.
    for _, p in ipairs(_parts) do
        local t = p.life/p.maxLife
        if t > 0.08
           and p.x>=_cullX1 and p.x<=_cullX2
           and p.y>=_cullY1 and p.y<=_cullY2 then
            local sz = max(0.6, p.size*t)
            lg.setColor(p.r, p.g, p.b, p.a*t)
            lg.circle("fill", p.x, p.y, sz, 8)
        end
    end
end

function Fx.drawFlash(W, H)
    if _flash.a > 0.005 then
        love.graphics.setColor(_flash.r, _flash.g, _flash.b, _flash.a)
        love.graphics.rectangle("fill", 0, 0, W, H)
    end
end

function Fx.drawTexts(font)
    if font then love.graphics.setFont(font) end
    for _, ft in ipairs(_texts) do
        love.graphics.setColor(0, 0, 0, ft.a*0.55)
        love.graphics.print(ft.text, ft.x+2, ft.y+2)
        love.graphics.setColor(ft.r, ft.g, ft.b, ft.a)
        love.graphics.print(ft.text, ft.x, ft.y)
    end
end

function Fx.reset()
    _parts={}; _images={}; _texts={}; _streaks={}; _arcs={}; _blades={}; _lightning={}
    _shake.dur=0; _shake.x=0; _shake.y=0; _shake.intensity=0
    _flash.a=0; _flash.dur=0
end

return Fx
