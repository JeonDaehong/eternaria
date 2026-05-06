-- Procedural SFX. We synthesize PCM into SoundData so the game ships with
-- zero audio assets but still has impact. Every helper returns a Source
-- (cached) that callers can :stop():play() to retrigger cleanly.
local Sfx = {}

local SAMPLE_RATE = 44100
local pi   = math.pi
local sin  = math.sin
local cos  = math.cos
local exp  = math.exp
local rand = math.random
local floor= math.floor
local max  = math.max
local min  = math.min

local _enabled = true
local _master  = 0.55

-- A small pool of clones per slot so rapid re-triggers don't cut each other.
local _slots   = {}   -- name -> {sources={}, idx=1, n=N}
local _proto   = {}   -- name -> SoundData (used to clone)

local function makeData(seconds)
    local n = floor(SAMPLE_RATE * seconds)
    return love.sound.newSoundData(n, SAMPLE_RATE, 16, 1)
end

-- Soft clip. Avoids the harsh digital crack a raw clamp produces.
local function clip(v)
    if v >  0.96 then return  0.96 - (1.0 / (v + 1.0)) * 0.10 end
    if v < -0.96 then return -0.96 + (1.0 / (-v + 1.0)) * 0.10 end
    return v
end

local function register(name, data, n)
    _proto[name] = data
    local sources = {}
    for i = 1, (n or 4) do
        sources[i] = love.audio.newSource(data, "static")
    end
    _slots[name] = {sources=sources, idx=1}
end

-- ── Generators ───────────────────────────────────────────────────────

-- Short sword swoosh — band-pass-ish noise sweep down.
local function genSwing()
    local d = makeData(0.16)
    local n = d:getSampleCount()
    local lp = 0
    for i = 0, n-1 do
        local t = i / SAMPLE_RATE
        local env = exp(-t * 18)
        local cutoff = 0.45 - t*1.6
        if cutoff < 0.05 then cutoff = 0.05 end
        local raw = (rand()*2 - 1) * 0.9
        lp = lp + (raw - lp) * cutoff
        local s = clip(lp * env)
        d:setSample(i, s)
    end
    return d
end

-- Sword hit / metal clang — short resonant pluck + crack.
local function genHit()
    local d = makeData(0.20)
    local n = d:getSampleCount()
    for i = 0, n-1 do
        local t = i / SAMPLE_RATE
        local env  = exp(-t * 24)
        local pop  = exp(-t * 220) * (rand()*2 - 1)
        local body = sin(2*pi*240*t) * 0.55
                   + sin(2*pi*490*t) * 0.32
                   + sin(2*pi*820*t) * 0.18
        local s = clip( (pop*1.4 + body*env) * env )
        d:setSample(i, s)
    end
    return d
end

-- Critical hit — bright chime stab.
local function genCrit()
    local d = makeData(0.30)
    local n = d:getSampleCount()
    for i = 0, n-1 do
        local t = i / SAMPLE_RATE
        local env = exp(-t * 9)
        local f1, f2, f3 = 880, 1320, 1760
        local s = sin(2*pi*f1*t)*0.45
                + sin(2*pi*f2*t)*0.30
                + sin(2*pi*f3*t)*0.22
        s = clip(s * env)
        d:setSample(i, s)
    end
    return d
end

-- Parry — bright shimmery ring. Two bell partials with fast decay.
local function genParry()
    local d = makeData(0.45)
    local n = d:getSampleCount()
    for i = 0, n-1 do
        local t = i / SAMPLE_RATE
        local env = exp(-t * 6)
        local s = sin(2*pi*1180*t)*0.55
                + sin(2*pi*1760*t)*0.42
                + sin(2*pi*2380*t)*0.24
        s = s + (rand()*2-1) * exp(-t*60) * 0.4
        d:setSample(i, clip(s * env))
    end
    return d
end

-- Player gets hit — low thud + quick noise crash.
local function genPlayerHurt()
    local d = makeData(0.30)
    local n = d:getSampleCount()
    for i = 0, n-1 do
        local t = i / SAMPLE_RATE
        local env = exp(-t * 9)
        local thud  = sin(2*pi*(120 - t*120)*t) * 0.7
        local noise = (rand()*2-1) * exp(-t*22) * 0.5
        d:setSample(i, clip((thud + noise) * env))
    end
    return d
end

-- Footfall / land — short low thump.
local function genLand()
    local d = makeData(0.12)
    local n = d:getSampleCount()
    for i = 0, n-1 do
        local t = i / SAMPLE_RATE
        local env = exp(-t * 28)
        local s = sin(2*pi*(160 - t*220)*t)*0.7 + (rand()*2-1)*exp(-t*40)*0.25
        d:setSample(i, clip(s * env))
    end
    return d
end

-- Jump — quick rising chirp.
local function genJump()
    local d = makeData(0.14)
    local n = d:getSampleCount()
    for i = 0, n-1 do
        local t = i / SAMPLE_RATE
        local f = 360 + t*1800
        local env = exp(-t * 14)
        d:setSample(i, clip(sin(2*pi*f*t) * 0.45 * env))
    end
    return d
end

-- Pickup — happy ascending arpeggio, very short.
local function genPickup()
    local d = makeData(0.32)
    local n = d:getSampleCount()
    for i = 0, n-1 do
        local t = i / SAMPLE_RATE
        local step = floor(t * 18)
        local f = 660 + step*120
        local env = exp(-t * 6)
        d:setSample(i, clip(sin(2*pi*f*t) * 0.40 * env))
    end
    return d
end

-- Portal hum — warm whoosh up.
local function genPortal()
    local d = makeData(0.55)
    local n = d:getSampleCount()
    local lp = 0
    for i = 0, n-1 do
        local t = i / SAMPLE_RATE
        local f = 220 + t*240
        local body = sin(2*pi*f*t)*0.35 + sin(2*pi*f*1.5*t)*0.20
        local raw  = (rand()*2-1) * 0.55
        lp = lp + (raw - lp) * 0.25
        local env = (1 - exp(-t*8)) * exp(-t*1.6)
        d:setSample(i, clip((body + lp*0.45) * env))
    end
    return d
end

-- UI click — tiny bright tap.
local function genUiClick()
    local d = makeData(0.06)
    local n = d:getSampleCount()
    for i = 0, n-1 do
        local t = i / SAMPLE_RATE
        local env = exp(-t * 80)
        d:setSample(i, clip(sin(2*pi*1900*t) * 0.35 * env))
    end
    return d
end

-- Boss telepathy — rising creepy whisper-tone (low + dissonant overtones).
local function genTelepath()
    local d = makeData(0.85)
    local n = d:getSampleCount()
    local lp = 0
    for i = 0, n-1 do
        local t = i / SAMPLE_RATE
        local f1 = 96 + t*30
        local f2 = 142 + sin(t*4)*8
        local body = sin(2*pi*f1*t)*0.55 + sin(2*pi*f2*t)*0.40
        local hiss = (rand()*2-1) * 0.50
        lp = lp + (hiss - lp) * 0.05
        local env = (1 - exp(-t*4)) * exp(-t*0.8)
        d:setSample(i, clip((body + lp*0.55) * env * 0.85))
    end
    return d
end

-- Boss roar — loud growl burst.
local function genRoar()
    local d = makeData(0.90)
    local n = d:getSampleCount()
    local lp = 0
    for i = 0, n-1 do
        local t = i / SAMPLE_RATE
        local f = 70 + sin(t*22)*22
        local body = sin(2*pi*f*t)*0.7 + sin(2*pi*f*1.5*t)*0.35
        local raw = (rand()*2-1) * 0.7
        lp = lp + (raw - lp) * 0.18
        local env = (1 - exp(-t*16)) * exp(-t*1.4)
        d:setSample(i, clip((body + lp*0.55) * env))
    end
    return d
end

-- Explosion — fat noise crash.
local function genBoom()
    local d = makeData(0.55)
    local n = d:getSampleCount()
    local lp = 0
    for i = 0, n-1 do
        local t = i / SAMPLE_RATE
        local raw = (rand()*2-1)
        lp = lp + (raw - lp) * 0.22
        local body = sin(2*pi*(60 + t*40)*t) * 0.7
        local env = exp(-t * 4.5)
        d:setSample(i, clip((lp*0.85 + body*0.65) * env))
    end
    return d
end

-- Enemy death — short downward swoop + noise puff.
local function genEnemyDie()
    local d = makeData(0.30)
    local n = d:getSampleCount()
    for i = 0, n-1 do
        local t = i / SAMPLE_RATE
        local f = 700 - t*900
        if f < 90 then f = 90 end
        local body = sin(2*pi*f*t)*0.45
        local hiss = (rand()*2-1) * exp(-t*16) * 0.4
        local env = exp(-t*7)
        d:setSample(i, clip((body + hiss) * env))
    end
    return d
end

-- ── Public ───────────────────────────────────────────────────────────

function Sfx.load()
    if not love.sound or not love.audio then return end
    register("swing",      genSwing(),      6)
    register("hit",        genHit(),        6)
    register("crit",       genCrit(),       3)
    register("parry",      genParry(),      3)
    register("hurt",       genPlayerHurt(), 3)
    register("land",       genLand(),       4)
    register("jump",       genJump(),       3)
    register("pickup",     genPickup(),     3)
    register("portal",     genPortal(),     2)
    register("ui",         genUiClick(),    4)
    register("telepath",   genTelepath(),   2)
    register("roar",       genRoar(),       2)
    register("boom",       genBoom(),       4)
    register("enemyDie",   genEnemyDie(),   4)
end

function Sfx.play(name, opts)
    if not _enabled then return end
    local slot = _slots[name]
    if not slot then return end
    opts = opts or {}
    local s = slot.sources[slot.idx]
    slot.idx = slot.idx + 1
    if slot.idx > #slot.sources then slot.idx = 1 end
    if not s then return end
    s:stop()
    local v = (opts.volume or 1.0) * _master
    s:setVolume(max(0, min(1.5, v)))
    if opts.pitch then s:setPitch(max(0.25, min(4.0, opts.pitch))) end
    s:play()
end

function Sfx.setMaster(v) _master = max(0, min(1.5, v)) end
function Sfx.toggle()      _enabled = not _enabled end
function Sfx.enabled()     return _enabled end

return Sfx
