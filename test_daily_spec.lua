-- Daily Challenge (audit 2026-12-08, idea 2): the daily word depends on the
-- day and the language only; today's challenge already played is resumed,
-- not dealt again; a daily word found is reported as that day's Daily
-- Challenge (records, Dashboard).
-- The real screen.lua runs on top of permissive stubs for KOReader's UI.
local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

local Stub
Stub = setmetatable({}, {
    __index = function() return Stub end,
    __call = function(_, a, b)
        local o = (a ~= Stub and type(a) == "table" and a) or (type(b) == "table" and b) or nil
        if o and getmetatable(o) == nil then return setmetatable(o, { __index = Stub }) end
        return o or Stub
    end,
    __add = function() return 0 end, __sub = function() return 0 end,
    __mul = function() return 0 end, __div = function() return 0 end,
    __idiv = function() return 0 end, __unm = function() return 0 end,
    __lt = function() return false end, __le = function() return true end,
    __concat = function() return "" end, __len = function() return 0 end,
})

local saved = {}
local stats_rows = {}

local function setup_env()
    saved.path = package.path
    saved.loaded = {}
    for k, v in pairs(package.loaded) do saved.loaded[k] = v end
    saved.preload = {}
    for k, v in pairs(package.preload) do saved.preload[k] = v end
    package.path = DIR .. "?.lua;" .. DIR .. "common/?.lua;" .. package.path
    for _i, m in ipairs({ "daily_seed", "puzzle_stats" }) do package.loaded[m] = nil end
    local i18n = setmetatable({ lang = function() return "en" end, extend = function() end },
        { __call = function(_, s) return s end })
    package.preload["i18n"] = function() return i18n end
    package.preload["ffi/util"] = function()
        return { template = function(s, ...)
            local args = { ... }
            return (tostring(s):gsub("%%(%d)", function(n) return tostring(args[tonumber(n)]) end))
        end }
    end
    package.preload["screen_base"] = function()
        local methods = {}
        local src = assert(io.open(DIR .. "common/screen_base.lua")):read("a")
        for m in src:gmatch("function ScreenBase:([%w_]+)") do methods[m] = true end
        local SB = {}
        SB.extend = function(self, o) o = o or {}; o.__index = o; return setmetatable(o, { __index = self }) end
        return setmetatable(SB, { __index = function(_, k) if methods[k] then return Stub end end })
    end
    package.loaded["stats_exporter"] = {
        get = function(_, id) return stats_rows[id] end,
        record = function(_, id, data)
            local row = stats_rows[id] or {}
            for k, v in pairs(data) do row[k] = v end
            stats_rows[id] = row
        end,
    }
    local searchers = package.searchers or package.loaders
    saved.searcher = function(name)
        if name:match("^ui/") or name:match("^ffi/") or name == "device" or name == "datastorage"
                or name == "luasettings" or name == "games_menu" or name == "settings_dialog" then
            return function() return Stub end, name
        end
        return nil
    end
    table.insert(searchers, 2, saved.searcher)
end

local function koreader(lang)
    _G.G_reader_settings = { readSetting = function(_, k) if k == "language" then return lang end end }
end

local function teardown_env()
    local searchers = package.searchers or package.loaders
    for i = #searchers, 1, -1 do
        if searchers[i] == saved.searcher then table.remove(searchers, i) end
    end
    for k in pairs(package.loaded) do package.loaded[k] = saved.loaded[k] end
    for k, v in pairs(saved.loaded) do package.loaded[k] = v end
    for k in pairs(package.preload) do package.preload[k] = saved.preload[k] end
    package.path = saved.path
    _G.G_reader_settings = nil
end

local function newPlugin(store)
    store = store or {}
    local PluginBase = require("plugin_base")
    local p = setmetatable({ name = "wordle" }, { __index = PluginBase })
    p.settings = {
        readSetting = function(_, k) return store[k] end,
        saveSetting = function(_, k, v) store[k] = v end,
        delSetting  = function(_, k) store[k] = nil end,
        flush = function() end,
    }
    p.settings_file = "/tmp/wordle_daily_spec.lua"
    -- PluginBase sits on stubbed KOReader classes: name the id outright.
    p.getPluginId = function() return "wordle" end
    return p, store
end

local function newScreen(plugin)
    local Screen = dofile(DIR .. "screen.lua")
    local s = setmetatable({ plugin = plugin }, { __index = Screen })
    s.buildLayout = function() end
    s.board_widget = Stub
    s:init()
    return s
end

-- The day DailySeed reports, for the next draws.
local function setDay(day)
    require("daily_seed").today = function() return day end
end


local function setDay(day)
    require("daily_seed").today = function() return day end
end

local function type_word(s, word)
    for ch in word:gmatch(".") do s:onVirtualKey(ch) end
    s:onVirtualKey("↵")
end

describe("Wordle Daily Challenge", function()
    local Board
    setup(function()
        setup_env()
        Board = dofile(DIR .. "board.lua")
    end)
    teardown(teardown_env)

    it("draws the same word all day, per language", function()
        setDay(2026343)
        local a = Board:new{ lang = "en" }
        a:newDailyGame()
        math.randomseed(4321)
        local b = Board:new{ lang = "en" }
        b:newDailyGame()
        assert.are.equal(a.secret, b.secret)
        assert.are.equal(2026343, a.daily)
        assert.are.equal(0, #a.guesses)
        local fr = Board:new{ lang = "fr" }
        fr:newDailyGame()
        assert.are.equal(5, #fr.secret)
    end)

    it("changes from one day to the next", function()
        local words, n = {}, 0
        for day = 2026343, 2026349 do
            setDay(day)
            local b = Board:new{ lang = "en" }
            b:newDailyGame()
            if not words[b.secret] then n = n + 1 end
            words[b.secret] = true
        end
        assert.is_true(n >= 6, "a week of daily words should hardly repeat")
    end)

    it("today's challenge resumes where it was after another game", function()
        koreader("en")
        setDay(2026343)
        local s = newScreen((newPlugin()))
        s:onDailyGame()
        local secret = s.board.secret
        local first = secret == "CRANE" and "SLATE" or "CRANE"
        type_word(s, first)
        assert.are.equal(1, #s.board.guesses)
        s:onNewGame()
        assert.is_nil(s.board.daily)
        s:onDailyGame()
        assert.are.equal(secret, s.board.secret)
        assert.are.equal(1, #s.board.guesses)
        koreader("fr")
        s:onDailyGame()
        assert.are.equal("fr", s.board.lang)
        assert.are.equal(0, #s.board.guesses)
    end)

    it("a daily word found is that day's Daily Challenge for the Dashboard", function()
        koreader("en")
        setDay(2026343)
        local PuzzleStats = require("puzzle_stats")
        local s = newScreen((newPlugin()))
        s:onDailyGame()
        PuzzleStats.observe(s)
        type_word(s, s.board.secret)
        assert.is_true(s.board.won)
        local rec = s:solveRecord()
        assert.are.equal(PuzzleStats.dayOfSeed(2026343), rec.daily)
        stats_rows = {}
        PuzzleStats.observe(s)
        assert.are.equal(PuzzleStats.dayOfSeed(2026343), stats_rows.wordle.daily_day)
    end)

    it("a regular word found is no Daily Challenge; a lost one is no solve", function()
        koreader("en")
        local s = newScreen((newPlugin()))
        s:onNewGame()
        assert.is_nil(s:solveRecord())
        type_word(s, s.board.secret)
        assert.is_false(s:solveRecord().daily)
    end)
end)
