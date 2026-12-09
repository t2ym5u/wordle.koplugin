-- Enter used to rebuild the whole layout (26+ keyboard Buttons, each
-- measuring its label) just to shade up to five keys. Mid-game it now
-- recolors the guess's keys in place (KeyboardWidget:setKeyColor, game-common
-- 1.23.0), repaints the board but refreshes only the guessed row, and
-- repaints the status line alone. The end of the game, which adds
-- "New game" under the keyboard, and an older keyboard still rebuild.
local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

describe("Enter in solo", function()
    local saved = {}
    local events

    local function stub()
        return setmetatable({}, {
            __index = function(t, k) local s = stub(); rawset(t, k, s); return s end,
            __call  = function(_, a, b) if b ~= nil then return b end return a end,
        })
    end
    local function stubSearcher(name) return function() return stub() end, name end

    local Screen, Board

    -- Just what the screen uses of ui/geometry.
    local Geom = {}
    Geom.__index = Geom
    function Geom:new(o) return setmetatable(o or {}, Geom) end
    function Geom:combine(r)
        local x, y = math.min(self.x, r.x), math.min(self.y, r.y)
        return Geom:new{ x = x, y = y,
            w = math.max(self.x + self.w, r.x + r.w) - x,
            h = math.max(self.y + self.h, r.y + r.h) - y }
    end

    setup(function()
        saved.path = package.path
        package.path = DIR .. "?.lua;" .. DIR .. "common/?.lua;" .. package.path
        saved.loaded = {}
        for k, v in pairs(package.loaded) do saved.loaded[k] = v end
        for k in pairs(saved.loaded) do
            if type(k) == "string" and k:sub(1, #DIR) == DIR then package.loaded[k] = nil end
        end
        for _, name in ipairs({ "menu_helper", "i18n", "party" }) do
            package.loaded[name] = stub()
        end
        package.loaded["ffi/util"] = { template = function(s, ...)
            local args = { ... }
            return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
        end }
        package.loaded["screen_base"] = {
            extend = function(base, o) return setmetatable(o, { __index = base }) end,
            updateStatus = function(_, msg) events[#events + 1] = { "full_status", msg } end,
            joinStatus = function(_, ...) return table.concat({ ... }, " · ") end,
        }
        package.loaded["ui/geometry"] = Geom
        package.loaded["ffi/blitbuffer"] = {
            COLOR_WHITE = "white", COLOR_GRAY_7 = "g7", COLOR_GRAY_B = "gB", COLOR_GRAY_E = "gE",
        }
        package.loaded["device"] = { screen = { bb = {
            paintRect = function(_, x, y, w, h, c) events[#events + 1] = { "clear", x, y, w, h, c } end,
        } } }
        package.loaded["ui/uimanager"] = setmetatable({
            widgetRepaint = function(_, w, x, y) events[#events + 1] = { "repaint", w, x, y } end,
            setDirty = function(_, w, f)
                local mode, rect
                if type(f) == "function" then mode, rect = f() end
                events[#events + 1] = { "dirty", w, mode, rect }
            end,
        }, { __index = function() return function() end end })
        local searchers = package.searchers or package.loaders
        searchers[#searchers + 1] = stubSearcher
        Screen = dofile(DIR .. "screen.lua")
        Board = require("board")
    end)

    teardown(function()
        local searchers = package.searchers or package.loaders
        for i = #searchers, 1, -1 do
            if searchers[i] == stubSearcher then table.remove(searchers, i) end
        end
        for k in pairs(package.loaded) do
            if saved.loaded[k] == nil then package.loaded[k] = nil end
        end
        for k, v in pairs(saved.loaded) do package.loaded[k] = v end
        package.path = saved.path
    end)

    before_each(function() events = {} end)

    -- A board on a fixed secret: every 5-letter word is valid.
    local function fakeBoard(secret)
        local b = { secret = secret, guesses = {}, key_state = {}, row = 1, max_tries = 6,
                    current = {}, won = false, lost = false, wins = 0, losses = 0, streak = 0 }
        function b:serialize() return {} end
        function b:typeWord(w) self.current = {}; for ch in w:gmatch(".") do self.current[#self.current + 1] = ch end end
        function b:submit()
            local letters, states = self.current, {}
            for i, ch in ipairs(letters) do
                if self.secret:sub(i, i) == ch then states[i] = Board.STATE_CORRECT
                elseif self.secret:find(ch, 1, true) then states[i] = Board.STATE_PRESENT
                else states[i] = Board.STATE_ABSENT end
                self.key_state[ch] = states[i]
            end
            self.guesses[#self.guesses + 1] = { letters = letters, states = states }
            self.current, self.row = {}, self.row + 1
            if table.concat(letters) == self.secret then self.won = true; return "win" end
            if self.row > self.max_tries then self.lost = true; return "lose" end
            return "ok"
        end
        return b
    end

    local function newScreen(board)
        local bw = { paint_rect = { x = 20, y = 40, w = 500, h = 600 }, cell = 100 }
        local status = { text = "", w = 80, dimen = { x = 300, y = 700, w = 80, h = 30 } }
        function status:setText(t) self.text = t end
        function status:getSize() return { w = self.w, h = 30 } end
        local scr = setmetatable({
            board  = board,
            party  = false,
            plugin = { saveState = function() end },
            board_widget = bw,
            status_text  = status,
            keyboard_widget = {
                setKeyColor = function(_, k, color) events[#events + 1] = { "key", k, color } end,
            },
        }, { __index = Screen })
        scr.buildLayout = function() events[#events + 1] = { "build" } end
        return scr, bw, status
    end

    local function find(kind)
        local out = {}
        for _, e in ipairs(events) do if e[1] == kind then out[#out + 1] = e end end
        return out
    end

    it("mid-game recolors the guess's keys in place, no rebuild", function()
        local scr = newScreen(fakeBoard("CRANE"))
        scr.board:typeWord("CLOTH")
        scr:onVirtualKey("↵")
        assert.are.equal(0, #find("build"))
        local keys = find("key")
        assert.are.equal(5, #keys)
        assert.are.same({ "key", "C", "g7" }, keys[1])
        assert.are.same({ "key", "L", "gE" }, keys[2])
        scr.board:typeWord("NACRE")
        events = {}
        scr:onVirtualKey("↵")
        assert.are.same({ "key", "N", "gB" }, find("key")[1])
    end)

    it("refreshes only the guessed row of the board", function()
        local scr, bw = newScreen(fakeBoard("CRANE"))
        scr.board:typeWord("CLOTH")
        scr:onVirtualKey("↵")
        scr.board:typeWord("SLATE")
        events = {}
        scr:onVirtualKey("↵")
        local repaint = find("repaint")[1]
        assert.are.same({ "repaint", bw, 20, 40 }, repaint)
        local rect = find("dirty")[1][4]
        assert.are.same({ 20, 140, 500, 100 }, { rect.x, rect.y, rect.w, rect.h })
        -- Nothing repaints the whole screen.
        for _, e in ipairs(find("dirty")) do assert.is_nil(e[2]) end
        assert.are.equal(0, #find("full_status"))
    end)

    it("repaints the status line alone, centred where it was", function()
        local scr, _, status = newScreen(fakeBoard("CRANE"))
        status.w = 60
        scr.board:typeWord("CLOTH")
        scr:onVirtualKey("↵")
        assert.are.equal("Try 2/6", status.text)
        local clear = find("clear")[1]
        assert.are.same({ "clear", 300, 700, 80, 30, "white" }, clear)
        local repaints = find("repaint")
        assert.are.same({ "repaint", status, 310, 700 }, repaints[#repaints])
        local dirty = find("dirty")
        local rect = dirty[#dirty][4]
        assert.are.same({ 300, 700, 80, 30 }, { rect.x, rect.y, rect.w, rect.h })
    end)

    it("the end of the game rebuilds (New game appears)", function()
        local scr = newScreen(fakeBoard("CRANE"))
        scr.board:typeWord("CRANE")
        scr:onVirtualKey("↵")
        assert.are.equal(1, #find("build"))
        assert.are.equal(0, #find("key"))
    end)

    it("rebuilds when the keyboard can't recolor a key (older game-common)", function()
        local scr = newScreen(fakeBoard("CRANE"))
        scr.keyboard_widget = {}
        scr.board:typeWord("CLOTH")
        scr:onVirtualKey("↵")
        assert.are.equal(1, #find("build"))
    end)

    it("rebuilds when the board has not been painted yet", function()
        local scr, bw = newScreen(fakeBoard("CRANE"))
        bw.paint_rect = nil
        scr.board:typeWord("CLOTH")
        scr:onVirtualKey("↵")
        assert.are.equal(1, #find("build"))
        assert.are.equal(0, #find("key"))
    end)

    it("a plain key's color is nil, never a color compared with nil", function()
        local scr = newScreen(fakeBoard("CRANE"))
        assert.is_nil(scr:_keyColor("Q"))
    end)
end)
