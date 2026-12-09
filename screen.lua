local _dir = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"
local function lrequire(name)
    local key = _dir .. name
    if not package.loaded[key] then
        package.loaded[key] = assert(loadfile(_dir .. name .. ".lua"))()
    end
    return package.loaded[key]
end

local Blitbuffer      = require("ffi/blitbuffer")
local Device          = require("device")
local FrameContainer  = require("ui/widget/container/framecontainer")
local Geom            = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local Size            = require("ui/size")
local UIManager       = require("ui/uimanager")
local VerticalGroup   = require("ui/widget/verticalgroup")
local VerticalSpan    = require("ui/widget/verticalspan")
local _               = require("i18n")
local T               = require("ffi/util").template

local DailySeed         = require("daily_seed")
local PuzzleStats       = require("puzzle_stats")
local ScreenBase        = require("screen_base")
local MenuHelper        = require("menu_helper")
local KeyboardWidget    = lrequire("common/keyboard_widget")
local WordleBoard       = lrequire("board")
local WordleBoardWidget = lrequire("board_widget")

local Font            = require("ui/font")
local TextBoxWidget   = require("ui/widget/textboxwidget")
local TextWidget      = require("ui/widget/textwidget")
local Party           = require("party")
local WordleParty     = lrequire("party_game")

local DeviceScreen = Device.screen

-- Party seats are teams here, 2 to 4.
local TEAMS = { teams = true, max = 4 }

-- ---------------------------------------------------------------------------
-- WordleScreen
-- ---------------------------------------------------------------------------

local GAME_RULES_EN = _([[
Wordle — Rules

Guess the secret 5-letter word in 6 attempts.

After each guess:
• Green tile — the letter is in the correct position.
• Yellow tile — the letter is in the word but in the wrong position.
• Grey tile — the letter is not in the word.

Use the on-screen keyboard to enter letters. Press ↵ to submit a guess, ⌫ to delete.
The keyboard shows the status of each letter used so far.

Daily Challenge: the same word for everyone today (in the game's language).
]])

local GAME_RULES_FR = [[
Wordle — Règles

Devinez le mot secret de 5 lettres en 6 tentatives.

Après chaque proposition :
• Case verte — la lettre est à la bonne position.
• Case jaune — la lettre est dans le mot mais à la mauvaise position.
• Case grise — la lettre n'est pas dans le mot.

Utilisez le clavier à l'écran pour entrer des lettres. Appuyez sur ↵ pour valider, sur ⌫ pour effacer.
Le clavier affiche l'état de chaque lettre utilisée.

Défi du jour : le même mot pour tout le monde aujourd'hui (dans la langue du jeu).
]]

local PARTY_RULES_EN = _([[
Wordle · multiplayer — Rules

For 2 to 4 teams around one reader laid in the middle of the table. Everyone sees the same grid; one player of the team to play types on the on-screen keyboard.

Setup (game menu)
• Teams: 2, 3 or 4. Team names: tap a team to rename it (names are remembered).
• Rounds: 3, 5, 7 or 10 words per match.
• First letter shown (on by default): every row starts with the word's first letter, locked in place.
• Language: the word list (EN or FR).

A round
• The team written in big type plays one row: a 5-letter word, then ↵. The tiles show the hints as in solo: green = right letter, right place; yellow = in the word, elsewhere; grey = not in the word.
• Then the next team plays the next row, on the same grid, and so on.
• A word that is not in the word list is refused: the row is cleared and the turn passes to the next team (no row is used up). A word too short is just refused, the same team retries.
• Each round, another team starts.

Scoring
• The team that finds the word scores the rows left, counting its own: 6 points on row 1, 5 on row 2, 4 on row 3, 3 on row 4, 2 on row 5, 1 on row 6.
• If all 6 rows are used without finding it, the word is revealed and nobody scores.
• The scores stay on screen under the team to play; "Scores" in the menu shows the ranking.

End of the match
After the last round the final scoreboard shows the winner: the team with the most points. Teams with the same total share their place; if several teams are first, it's a tie. "New game" starts a new match.
]])

local PARTY_RULES_FR = [[
Wordle · à plusieurs — Règles

Pour 2 à 4 équipes autour d'une liseuse posée au milieu de la table. Tout le monde voit la même grille ; un joueur de l'équipe qui joue tape sur le clavier à l'écran.

Réglages (menu du jeu)
• Équipes : 2, 3 ou 4. Noms des équipes : touchez une équipe pour la renommer (les noms sont mémorisés).
• Manches : 3, 5, 7 ou 10 mots par partie.
• Première lettre donnée (activé par défaut) : chaque ligne commence par la première lettre du mot, bloquée.
• Langue : la liste de mots (EN ou FR).

Une manche
• L'équipe écrite en gros joue une ligne : un mot de 5 lettres, puis ↵. Les cases donnent les indices comme en solo : vert = bonne lettre, bien placée ; jaune = dans le mot, ailleurs ; gris = absente du mot.
• Puis l'équipe suivante joue la ligne suivante, sur la même grille, et ainsi de suite.
• Un mot absent de la liste est refusé : la ligne est effacée et la main passe à l'équipe suivante (aucune ligne n'est perdue). Un mot trop court est simplement refusé, la même équipe recommence.
• À chaque manche, une autre équipe commence.

Points
• L'équipe qui trouve le mot marque les lignes restantes, la sienne comprise : 6 points à la ligne 1, 5 à la ligne 2, 4 à la ligne 3, 3 à la ligne 4, 2 à la ligne 5, 1 à la ligne 6.
• Si les 6 lignes sont jouées sans trouver, le mot est révélé et personne ne marque.
• Les scores restent affichés sous l'équipe qui joue ; « Scores » dans le menu donne le classement.

Fin de partie
Après la dernière manche, le tableau final affiche la gagnante : l'équipe qui a le plus de points. Des équipes à égalité partagent leur place ; si plusieurs sont premières, c'est une égalité. « Nouvelle partie » relance une partie.
]]

local RULES = {
    solo  = { GAME_RULES_EN, GAME_RULES_FR },
    party = { PARTY_RULES_EN, PARTY_RULES_FR },
}

-- A wider landscape side panel than the fleet default: the keyboard is the
-- whole control, and its ten keys a row need the width (common/screen_base).
local WordleScreen = ScreenBase:extend{
    landscape_controls_ratio = 0.45,
}

function WordleScreen:init()
    -- Party matches are saved under their own key: the solo game in
    -- progress (and its wins/streak) is left as it was.
    self.party = self.plugin.launch_mode == "party"
    if self.party then
        self.match = WordleParty.load(self.plugin:loadState("party_state"), self.plugin)
                     or self:_newMatch()
        self.board = self.match.board
    else
        -- A saved game is restored; otherwise a fresh word is drawn.
        self.board  = WordleBoard:new{ lang = self.plugin:getLang({ "fr", "en" }),
                                       plugin = self.plugin, data = self.plugin:loadState() }
    end
    ScreenBase.init(self)
end

function WordleScreen:isRoundOver()
    return self.board.won or self.board.lost
end

function WordleScreen:getRoundOverButtons()
    if self.party and not self.match:isMatchOver() then
        return { { text = _("Next round"), callback = function() self:onNextRound() end } }
    end
    return ScreenBase.getRoundOverButtons(self)
end

function WordleScreen:serializeState()
    return self.board:serialize()
end

-- A Daily Challenge is also kept apart ("daily_state"), so that starting
-- another game and coming back to today's challenge resumes it instead of
-- dealing it again.
function WordleScreen:_save()
    if self.party then
        self.plugin:saveState(self.match:serialize(), "party_state")
    else
        local data = self.board:serialize()
        self.plugin:saveState(data)
        if self.board.daily then self.plugin:saveSetting("daily_state", data) end
    end
end

-- Records (game-common's puzzle_stats.lua): words found, and the streak of
-- days with one; a Daily Challenge found is reported to the Dashboard.
-- Solo only (ScreenBase leaves a multiplayer match out). No hint here.
function WordleScreen:solveRecord()
    local b = self.board
    if self.party or not b.won then return nil end
    return { daily = b.daily and PuzzleStats.dayOfSeed(b.daily) or false }
end

-- Today's word in the game's language (WordleBoard:newDailyGame). Today's
-- challenge already played -- on screen, or put aside by a game started
-- since -- is resumed where it was, never dealt again. Solo only.
function WordleScreen:onDailyGame()
    if self.party then return end
    local lang  = self.plugin:getLang({ "fr", "en" })
    local today = DailySeed.today()
    local board = self.board
    if not (board.daily == today and board.lang == lang) then
        self:newPuzzle()  -- records: another puzzle than the one on screen
        -- The running score is today's, not the one saved with the challenge.
        local wins, losses, streak = board.wins, board.losses, board.streak
        local saved = self.plugin:getSetting("daily_state")
        if not (type(saved) == "table" and tonumber(saved.daily) == today
                and saved.lang == lang and board:load(saved)) then
            board.lang = lang
            board:newDailyGame()
        end
        board.wins, board.losses, board.streak = wins, losses, streak
        self:_save()
    end
    self:_redraw()
end

-- ScreenBase's version saves serializeState() as the solo game; a party
-- match goes to its own key instead.
function WordleScreen:closeScreen()
    self:_save()
    self.plugin:onScreenClosed()
    UIManager:close(self)
    UIManager:setDirty(nil, "full")
end

-- ---------------------------------------------------------------------------
-- Party mode (teams)
-- ---------------------------------------------------------------------------

function WordleScreen:_teamCount()
    return Party.loadCount(self.plugin, TEAMS)
end

function WordleScreen:_newMatch()
    return WordleParty.new{
        names        = Party.loadPlayers(self.plugin, self:_teamCount(), TEAMS),
        rounds       = self.plugin:getSetting("party_rounds", WordleParty.DEFAULT_ROUNDS),
        lang         = self.plugin:getLang({ "fr", "en" }),
        first_letter = self.plugin:getSetting("party_first_letter", true),
        plugin       = self.plugin,
    }
end

function WordleScreen:_redraw()
    self:buildLayout()
    UIManager:setDirty(self, function() return "ui", self.dimen end)
end

function WordleScreen:onNextRound()
    self.match:startRound()
    self.board = self.match.board
    self:_save()
    self:_redraw()
end

function WordleScreen:openTeamCountMenu()
    Party.pickCount(self.plugin, function() self:onNewGame() end, self, TEAMS)
end

-- Renaming keeps the match going.
function WordleScreen:openTeamNames()
    local names = self.match.scores.names
    Party.editPlayers(self.plugin, names, function()
        self:_save()
        self:_redraw()
    end, self, TEAMS)
end

function WordleScreen:openRoundsMenu()
    local items = {}
    for _i, n in ipairs(WordleParty.ROUND_CHOICES) do
        items[#items + 1] = { id = n, text = tostring(n) }
    end
    MenuHelper.openPickerMenu{
        title      = _("Rounds"),
        items      = items,
        current_id = self.match.rounds,
        parent     = self,
        on_select  = function(n)
            self.plugin:saveSetting("party_rounds", n)
            self:onNewGame()
        end,
    }
end

function WordleScreen:toggleFirstLetter()
    self.plugin:saveSetting("party_first_letter",
        not self.plugin:getSetting("party_first_letter", true))
    self:onNewGame()
end

function WordleScreen:openModeMenu()
    MenuHelper.openPickerMenu{
        title      = _("Mode"),
        items      = { { id = "solo",  text = _("Solo") },
                       { id = "party", text = _("Multiplayer") } },
        current_id = self.party and "party" or "solo",
        parent     = self,
        on_select  = function(mode) self:setMode(mode) end,
    }
end

-- Switches between solo and party, then starts a new game in that mode.
function WordleScreen:setMode(mode)
    if (mode == "party") == self.party then return end
    self:_save()
    self.plugin.launch_mode = mode
    self.party = mode == "party"
    if self.party then
        self.match = self:_newMatch()
        self.board = self.match.board
    else
        self.match = nil
        self.board = WordleBoard:new{ lang = self.plugin:getLang({ "fr", "en" }),
                                      plugin = self.plugin, data = self.plugin:loadState() }
        if self.board.loaded then self.board:newGame() end
        self:newPuzzle()  -- records: a new solo game, not through onNewGame
    end
    self:_save()
    self:_redraw()
end

function WordleScreen:_modeLabel()
    return T(_("Mode: %1"), self.party and _("Multiplayer") or _("Solo"))
end

-- The big line over the keyboard: whose turn it is, then who scored.
function WordleScreen:_bannerText()
    local m = self.match
    if m:isMatchOver() then
        local leaders = Party.leaders(m.scores)
        if #leaders == 1 then return T(_("%1 wins!"), m:teamName(leaders[1])) end
        return _("It's a tie!")
    end
    local last = m.last
    if last and last.result == "win" then
        return T(_("%1 scores %2!"), m:teamName(last.team), last.points)
    elseif self.board.lost then
        return self.board.secret
    end
    return m:teamName()
end

-- Big bold line, shrunk until it fits the controls' width (the landscape
-- side panel is narrow).
function WordleScreen:_buildBanner(text, width)
    local w
    for _i, size in ipairs({ 30, 26, 22, 18 }) do
        if w then w:free() end
        w = TextWidget:new{ text = text, face = Font:getFace("tfont", size), bold = true }
        if w:getSize().w <= width then return w end
    end
    w:free()
    return TextWidget:new{ text = text, face = Font:getFace("tfont", 18), bold = true,
        max_width = width }
end

function WordleScreen:_partyMenu()
    local fl = self.plugin:getSetting("party_first_letter", true)
    return {
        { text = _("New game"), callback = function() self:onNewGame() end },
        { text = T(_("Teams: %1"), self.match:teamCount()),
          callback = function() self:openTeamCountMenu() end },
        { text = _("Team names"), callback = function() self:openTeamNames() end },
        { text = T(_("Rounds: %1"), self.match.rounds),
          callback = function() self:openRoundsMenu() end },
        { text = T(_("First letter shown: %1"), fl and _("On") or _("Off")),
          callback = function() self:toggleFirstLetter() end },
        { text = self:_langLabel(), callback = function() self:openLangMenu() end },
        { text = self:_modeLabel(), callback = function() self:openModeMenu() end },
        { text = _("Scores"), callback = function() Party.showScoreboard(self.match.scores) end },
        self:makeModeRulesButtonConfig(RULES),
    }
end

-- Same dark-to-light order as the tiles, one step lighter: a key's label is
-- always black, and black on the tiles' GRAY_4 is unreadable.
function WordleScreen:_keyColor(k)
    local ks = self.board.key_state[k]
    if ks == WordleBoard.STATE_CORRECT then return Blitbuffer.COLOR_GRAY_7 end
    if ks == WordleBoard.STATE_PRESENT then return Blitbuffer.COLOR_GRAY_B end
    if ks == WordleBoard.STATE_ABSENT  then return Blitbuffer.COLOR_GRAY_E end
    return nil
end

function WordleScreen:buildLayout()
    local is_landscape = self:isLandscape()

    -- Top bar
    local title_bar = self:buildTitleBar(_("Wordle"), function()
        if self.party then return self:_partyMenu() end
        return {
            { text = _("New game"),     callback = function() self:onNewGame() end },
            self:makeDailyButtonConfig(),
            { text = self:_langLabel(), callback = function() self:openLangMenu() end },
            { text = self:_modeLabel(), callback = function() self:openModeMenu() end },
            self:makeModeRulesButtonConfig(RULES),
        }
    end)

    local controls_w = self:getControlsWidth()
    self.status_text:setMaxWidth(controls_w)
    self.keyboard_widget = KeyboardWidget.build{
        width      = controls_w,
        key_height = DeviceScreen:scaleBySize(52),
        backspace  = true,
        enter      = true,
        onKey      = function(k) self:onVirtualKey(k) end,
        keyColor   = function(k) return self:_keyColor(k) end,
    }
    local controls = VerticalGroup:new{
        align = "center",
        self.status_text,
        VerticalSpan:new{ width = Size.span.vertical_large },
        self.keyboard_widget,
    }
    if self.party then
        -- Readable from across the table: whose turn it is, then the scores.
        table.insert(controls, 1, self:_buildBanner(self:_bannerText(), controls_w))
        table.insert(controls, 2, TextBoxWidget:new{
            text      = Party.statusText(self.match.scores),
            face      = Font:getFace("cfont", 20),
            width     = controls_w,
            alignment = "center",
        })
        table.insert(controls, 3, VerticalSpan:new{ width = Size.span.vertical_default })
    end

    -- No bottom actions while playing (the keyboard is the control); once
    -- the round is over, "New game" appears under it.
    self.action_bar = nil
    if self:isRoundOver() then
        table.insert(controls, VerticalSpan:new{ width = Size.span.vertical_default })
        table.insert(controls, self:buildActionBar({}))
    end

    -- Board widget: the grid draws its own thick border, so the frame only
    -- pads it.
    local frame_pad   = Size.padding.default
    local frame_extra = 2 * frame_pad
    local budget_w, budget_h = self:getBoardBudget(title_bar, controls)
    self.board_widget = WordleBoardWidget:new{
        board      = self.board,
        max_width  = math.max(budget_w - frame_extra, 60),
        max_height = math.max(budget_h - frame_extra, 60),
    }

    local board_frame = FrameContainer:new{
        padding    = frame_pad,
        margin     = 0,
        bordersize = 0,
        self.board_widget,
    }

    if is_landscape then
        local content = HorizontalGroup:new{
            align = "center",
            board_frame,
            HorizontalSpan:new{ width = self:getGutter() },
            controls,
        }
        self:buildLandscapeLayout(title_bar, content)
    else
        self:buildPortraitLayout(title_bar, board_frame,
            VerticalGroup:new{ align = "center", controls, VerticalSpan:new{ width = self:getGutter() } })
    end
    self:updateStatus()
end

function WordleScreen:onVirtualKey(key)
    if key == "↵" and self.party then
        local result = self.match:submit()
        if result == "short" then
            self:updateStatus(_("Word too short!"))
            return
        elseif result == "done" then
            return
        end
        self:_save()
        self:_redraw()
        if result == "invalid" then
            self:updateStatus(_("Not in word list! Turn passes."))
        end
        if self.match:isMatchOver() then
            Party.showScoreboard(self.match.scores, { final = true })
        end
    elseif key == "↵" then
        local result = self.board:submit()
        if result == "short" then
            self:updateStatus(_("Word too short!"))
            return
        elseif result == "invalid" then
            self:updateStatus(_("Not in word list!"))
            return
        end
        self:_save()
        -- Mid-game only the submitted row, its keys and the try count
        -- change. The end of the game adds "New game" under the keyboard:
        -- that needs a rebuild, as does a keyboard that cannot recolor a key.
        if not self:isRoundOver() and self:_showGuess(#self.board.guesses) then return end
        self:buildLayout()
        UIManager:setDirty(self, function() return "ui", self.dimen end)
    elseif key == "⌫" then
        self.board:deleteLetter()
        self.board_widget:refresh()
        self:updateStatus()
    else
        self.board:typeLetter(key)
        self.board_widget:refresh()
        self:updateStatus()
    end
end

function WordleScreen:onNewGame()
    if self.party then
        self.match = self:_newMatch()
        self.board = self.match.board
        self:_save()
        self:_redraw()
        return
    end
    self.board:newGame()
    self:_save()
    self:buildLayout()
    UIManager:setDirty(self, function() return "ui", self.dimen end)
end

function WordleScreen:openLangMenu()
    local items = {
        { id = "en", text = _("English") },
        { id = "fr", text = _("Français") },
    }
    MenuHelper.openPickerMenu{
        title      = _("Language"),
        items      = items,
        current_id = self.plugin:getLang({ "fr", "en" }),
        parent     = self,
        on_select  = function(lang)
            self.board.lang = lang
            self.plugin:setLang(lang)
            if self.lang_btn then
                self.lang_btn:setText(self:_langLabel(), self.lang_btn.width)
            end
            self:onNewGame()
        end,
    }
end

-- After a guess mid-game: recolors the guess's keys in place
-- (KeyboardWidget:setKeyColor, game-common 1.23.0), repaints the board and
-- refreshes the guessed row only, and repaints the status line in place.
-- Rebuilding the layout for this built 26+ keyboard Buttons on every Enter.
-- Returns false, having changed nothing, when it cannot (an older
-- game-common, a board not painted yet): the caller then rebuilds.
function WordleScreen:_showGuess(row)
    local kb = self.keyboard_widget
    local bw = self.board_widget
    local r  = bw and bw.paint_rect
    local guess = self.board.guesses[row]
    if not (kb and kb.setKeyColor and r and guess and UIManager.widgetRepaint) then
        return false
    end
    for _i, letter in ipairs(guess.letters) do
        kb:setKeyColor(letter, self:_keyColor(letter))
    end
    UIManager:widgetRepaint(bw, r.x, r.y)
    local cell = bw.cell or 0
    local row_rect = Geom:new{ x = r.x, y = r.y + (row - 1) * cell, w = r.w, h = cell }
    if cell <= 0 then row_rect = Geom:new{ x = r.x, y = r.y, w = r.w, h = r.h } end
    UIManager:setDirty(nil, function() return "ui", row_rect end)
    self:_repaintStatus(self:_statusText())
    return true
end

-- VerticalGroup caches each child's offset: once the status text changed
-- width, a later full repaint must measure again (as ScreenBase.updateStatus
-- does).
local function resetLayoutTree(widget, depth)
    if type(widget) ~= "table" or depth > 6 then return end
    if widget.resetLayout then widget:resetLayout() end
    for i = 1, #widget do resetLayoutTree(widget[i], depth + 1) end
end

-- Repaints the status line alone, centred where the old one was, and
-- refreshes the old and new rectangles. A line whose height changes (it
-- wraps in landscape) moves what is below it: that goes through the full
-- repaint of ScreenBase.updateStatus.
function WordleScreen:_repaintStatus(text)
    local st = self.status_text
    local d  = st and st.dimen
    if not (d and d.x and d.w and d.w > 0) then return self:updateStatus(text) end
    local old = Geom:new{ x = d.x, y = d.y, w = d.w, h = d.h }
    st:setText(text)
    local size = st:getSize()
    if size.h ~= old.h then return ScreenBase.updateStatus(self, text) end
    if self.layout then resetLayoutTree(self.layout, 0) end
    local x = old.x + math.floor((old.w - size.w) / 2)
    local bb = DeviceScreen.bb
    if bb and bb.paintRect then
        bb:paintRect(old.x, old.y, old.w, old.h, Blitbuffer.COLOR_WHITE)
    end
    UIManager:widgetRepaint(st, x, old.y)
    local rect = old:combine(Geom:new{ x = x, y = old.y, w = size.w, h = size.h })
    UIManager:setDirty(nil, function() return "ui", rect end)
end

function WordleScreen:updateStatus(msg)
    ScreenBase.updateStatus(self, msg or self:_statusText())
end

function WordleScreen:_statusText()
    local status
    -- The running score only shows between games: mid-game the line
    -- has to fit the narrow landscape side panel.
    local score = self:joinStatus(
        T(_("Wins: %1"),   self.board.wins),
        T(_("Losses: %1"), self.board.losses))
    local round = self.party
        and T(_("Round %1/%2"), self.match:round(), self.match.rounds)
    if self.party and self.board.won then
        status = self:joinStatus(T(_("The word was %1."), self.board.secret), round)
    elseif self.party and self.board.lost then
        status = self:joinStatus(T(_("The word was %1."), self.board.secret), _("Nobody scores"))
    elseif self.party then
        status = self:joinStatus(round,
            T(_("Try %1/%2"), self.board.row, self.board.max_tries))
    elseif self.board.won then
        status = self:joinStatus(
            T(_("Solved in %1!"), #self.board.guesses),
            T(_("Streak: %1"), self.board.streak))
    elseif self.board.lost then
        status = self:joinStatus(T(_("The word was %1."), self.board.secret), score)
    else
        status = T(_("Try %1/%2"), self.board.row, self.board.max_tries)
        if self.board.daily then status = self:joinStatus(_("Daily Challenge"), status) end
    end
    return status
end

function WordleScreen:_langLabel()
    local lang = self.plugin:getLang({ "fr", "en" })
    return T(_("Language: %1"), lang == "fr" and "FR" or "EN")
end

-- The word lists are only needed while a game is open: drop them when the
-- screen closes (the next game reads its language's lists again).
function WordleScreen:onCloseWidget()
    WordleBoard.release()
end

return WordleScreen
