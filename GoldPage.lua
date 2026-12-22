local _, ns = ...
local L = ns.L

-- The window of where the money is today (Gold.lua): four tiles, what you can sell, make, buy at a merchant to sell again, and what
-- your runs bring in an hour; the one chosen shows its things to do under them, the best first, each with its gain, where it comes
-- from, how likely it sells and what it risks, and the button that does it.

local W = Wanderer
local U = W and W.Util
local Skin = W and W.Skin
local Gold = ns.Gold

local WIDTH, HEIGHT, LEAST_W, LEAST_H = 820, 640, 680, 460
local GAP, PAD, TILE_LEAST = 10, 14, 74
local HOUR = 3600

local TITLES = { sell = L.GOLD_SELL, craft = L.GOLD_CRAFT, goods = L.GOLD_GOODS, runs = L.GOLD_RUNS }
local ABOUT = { sell = L.GOLD_SELL_DESC, craft = L.GOLD_CRAFT_DESC, goods = L.GOLD_GOODS_DESC, runs = L.GOLD_RUNS_DESC }
local NONE = { sell = L.GOLD_SELL_NONE, craft = L.GOLD_CRAFT_NONE, goods = L.GOLD_GOODS_NONE, runs = L.GOLD_RUNS_NONE }
local COUNTS = { sell = { L.GOLD_SELL_ONE, L.GOLD_SELL_MANY }, craft = { L.GOLD_CRAFT_ONE, L.GOLD_CRAFT_MANY }, goods = { L.GOLD_GOODS_ONE, L.GOLD_GOODS_MANY } }
local FROM = { craft = "Wanderer Professions", runs = "Wanderer Adventures" } -- (whose it is)
local RUN_ICON = "Interface\\Icons\\INV_Misc_Coin_01"

local window, sub, panel, area, loading
local tiles = {}
local inner = 400

-- This character's: the tile chosen (kept), else the first one with something.
local function Chosen()
	local kept, found = ns.Mine().gold, Gold.Found()
	if TITLES[kept or ""] then return kept end
	for _, kind in ipairs(Gold.KINDS) do if found and found[kind] and found[kind][1] then return kind end end
	return "sell"
end

-- Words -----------------------------------------------------------------------------------------------------------------------

local Draw
local redraw = U and U.Debounce(0.2, function() Draw() end)

-- What is known of its sale: the hour, how many sell, how likely, what an unsold one costs.
local function Sales(offer)
	local said = {}
	if offer.sold then said[#said + 1] = L.TOOLTIP_SOLD:format(U.Thousands(offer.sold)) .. "." end
	said[#said + 1] = offer.chance and L.MARKET_CHANCE:format(offer.chance) or not offer.sold and L.GOLD_UNSURE or nil
	return said
end

local function Price(offer)
	local words = U.Coins(offer.value)
	return offer.age > HOUR and L.NEXT_PRICE:format(words, ns.Age(offer.age)) or words
end

local WORDS = {
	sell = function(offer)
		local plan, where, said = offer.plan, {}, Sales(offer)
		if offer.bags > 0 then where[1] = L.GOLD_IN_BAGS:format(offer.bags) end
		if offer.bank > 0 then where[#where + 1] = L.GOLD_IN_BANK:format(offer.bank) end
		where[#where + 1] = L.PLAN_EACH:format(U.Coins(plan.each))
		if offer.odd then table.insert(said, 1, L.GOLD_ODD:format(U.Coins(offer.odd)))
		elseif plan.when == "now" then table.insert(said, 1, L.GOLD_NOW:format(plan.untilHour))
		elseif plan.when == "wait" then table.insert(said, 1, L.GOLD_WAIT:format(plan.hour, plan.better)) end
		return table.concat(where, U.SEPARATOR), said
	end,
	craft = function(offer)
		local said = Sales(offer)
		if offer.craft.can > 0 then said[#said + 1] = L.GOLD_CAN:format(offer.craft.can) end
		return offer.craft.trade .. U.SEPARATOR .. L.CRAFT_WORTH:format(U.Coins(offer.cost), U.Coins(ns.Net(offer.value) * offer.craft.made)), said
	end,
	goods = function(offer)
		local said, seller = Sales(offer), offer.seller
		if offer.few then said[#said + 1] = L.GOLD_FEW end
		-- (a merchant takes it back for less)
		local loss = offer.cost - ns.Vendor(offer.id)
		if loss > 0 then said[#said + 1] = L.GOLD_LOSS:format(U.Coins(loss)) end
		return L.GOLD_SELLER:format(U.MapName(seller[1], seller[2], seller[3]) or "?", U.Coins(offer.cost), Price(offer)), said
	end,
}

local function Words(offer)
	if offer.run then
		local run = offer.run
		return { icon = RUN_ICON, name = run.name, gain = L.GOLD_HOUR:format(U.Coins(run.perHour)), role = "gold",
			from = U.Plural(run.runs, L.GOLD_RUN_ONE, L.GOLD_RUN_MANY) .. U.SEPARATOR .. L.GOLD_RUN_MEAN:format(run.mean),
			note = run.last and L.GOLD_RUN_LAST:format(U.AgoWords(time() - run.last)) or "" }
	end
	local name, link, quality = U.ItemInfo(offer.link or offer.id)
	local from, said = WORDS[offer.kind](offer)
	local gain = "+ " .. U.Coins(offer.gain)
	return { icon = U.ItemIcon(offer.id), quality = quality, name = name or (U.ItemLabel(offer.id, redraw)), link = offer.link or link or "item:" .. offer.id,
		gain = offer.kind == "goods" and L.PLAN_EACH:format(gain) or gain, from = from, note = table.concat(said, " ") }
end

local function Actions(offer)
	if offer.run then return { { text = L.GOLD_BOOK, tip = L.GOLD_BOOK_DESC, run = offer.run.open } } end
	local list, plan, seller = {}, offer.plan, offer.seller
	local link = offer.link or select(2, U.ItemInfo(offer.id)) or offer.id
	if offer.craft then list[1] = { text = L.GOLD_RECIPE, tip = L.GOLD_RECIPE_DESC, run = offer.craft.open } end
	-- (what it takes and your bags lack)
	if offer.craft and offer.craft.can == 0 then
		list[2] = { text = L.NEXT_LIST, tip = L.NEXT_LIST_DESC, run = function() W.Print(L.CRAFT_SHOP_DONE:format(offer.craft.shop())) end }
	end
	if seller then
		list[1] = { text = L.GOLD_GO, tip = L.GOLD_GO_DESC, run = function()
			if not U.Go(seller[1], seller[2], seller[3], (U.ItemInfo(offer.id))) then W.Print(L.GOLD_NO_WAY) end
		end }
	end
	if plan and offer.bags > 0 and ns.AtAuction() then list[1] = { text = L.PLAN_PREPARE, tip = L.PLAN_PREPARE_DESC, run = function() ns.PrepareSale(link) end } end
	if plan and plan.when == "wait" then list[#list + 1] = { text = L.PLAN_REMIND:format(plan.hour), run = function() ns.RemindSale(link, plan.hour) end } end
	list[#list + 1] = { text = L.GOLD_SHEET, tip = L.GOLD_SHEET_DESC, run = function() ns.ShowItemSheet(link) end }
	return list
end

-- Drawn -----------------------------------------------------------------------------------------------------------------------

local function DrawTiles(found, chosen)
	for _, kind in ipairs(Gold.KINDS) do
		local list, tile = found and found[kind], tiles[kind]
		local best, value, line, role = list and list[1], "-", "", "muted"
		if found and not list then line = L.GOLD_WITH:format(FROM[kind] or L.ADDON)
		elseif best then
			local copper = best.gain
			-- (what is yours: all of it; the others: the best one)
			if kind == "sell" then for index = 2, #list do copper = copper + list[index].gain end end
			value, role = (kind == "runs" and "" or "+ ") .. U.Coins(copper), kind == "runs" and "gold" or "good"
			line = kind == "runs" and L.GOLD_RUNS_LINE:format(best.run.name) or U.Plural(#list, COUNTS[kind][1], COUNTS[kind][2])
		elseif found then line = L.GOLD_NOTHING end
		tile:Set(TITLES[kind], value, line, role)
		tile:SetChosen(kind == chosen)
	end
end

local function Place()
	local width, height, margin = window.laidW, window.laidH, Skin.Margin() + 6
	local room, y = width - 2 * margin, Skin.GameWindows() and 34 or math.max(60, window.bodyTop or 0)
	sub:ClearAllPoints()
	sub:SetPoint("TOPLEFT", window, "TOPLEFT", margin, -y)
	sub:SetWidth(room)
	if (sub:GetText() or "") ~= "" then y = y + math.ceil(U.Measure(sub, "GetStringHeight", 14)) + 10 end
	local each, row = math.floor((room - 3 * GAP) / 4), {}
	for index, kind in ipairs(Gold.KINDS) do row[index] = tiles[kind] end
	local tall = Skin.StatRow(row, each, TILE_LEAST)
	for index, tile in ipairs(row) do
		tile:ClearAllPoints()
		tile:SetPoint("TOPLEFT", window, "TOPLEFT", margin + (index - 1) * (each + GAP), -y)
	end
	y = y + tall + GAP + 2
	panel:ClearAllPoints()
	panel:SetPoint("TOPLEFT", window, "TOPLEFT", margin, -y)
	panel:SetSize(room, height - margin - y)
	inner = room - 2 * PAD
	panel.about:SetWidth(inner)
	local under = math.ceil(12 + U.Measure(panel.title, "GetStringHeight", 16) + 5 + U.Measure(panel.about, "GetStringHeight", 12) + 10)
	panel.rule:ClearAllPoints()
	panel.rule:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -under)
	panel.rule:SetPoint("RIGHT", panel, "RIGHT", -PAD, 0)
	area:ClearAllPoints()
	area:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -(under + 10))
	area:SetSize(inner, math.max(40, height - margin - y - under - 20))
	panel.none:SetWidth(math.max(80, inner - 60))
	loading:SetWidth(math.max(80, inner - 60))
end

local drawing
function Draw()
	if drawing or not (window and window:IsShown() and window.laidW) then return end
	drawing = true
	local found, chosen = Gold.Found(), Chosen()
	local list = found and found[chosen]
	-- (no price at all: said in the place of the cards, here only over the runs)
	local lost = found and not Gold.HasPrices()
	sub:SetText(not found and L.GOLD_LOADING or found.age and L.GOLD_PRICES:format(ns.Age(found.age)) or not lost and L.GOLD_NOTHING_TODAY
		or chosen == "runs" and L.GOLD_NO_PRICES or "")
	DrawTiles(found, chosen)
	panel.title:SetText(TITLES[chosen])
	panel.about:SetText(ABOUT[chosen])
	if found then loading:Stop() else loading:Start(L.GOLD_LOADING) end
	local none = found and not (list and list[1])
	panel.none:SetShown(none and true or false)
	if none then panel.none:SetText(not list and L.GOLD_WITH:format(FROM[chosen] or L.ADDON) or chosen ~= "runs" and lost and L.GOLD_NO_PRICES or NONE[chosen]) end
	for _, offer in ipairs(list or {}) do offer.kind, offer.actions = chosen, Actions end
	Place()
	area:Deal(list or {}, inner)
	drawing = false
end

-- Built -----------------------------------------------------------------------------------------------------------------------

local function Build(self)
	window = self
	sub = Skin.Text(self, "GameTooltipText", "soft")
	sub:SetJustifyH("LEFT")
	sub:SetWordWrap(true)
	for _, kind in ipairs(Gold.KINDS) do
		tiles[kind] = Skin.StatBox(self, function()
			ns.Mine().gold = kind
			area:Reset()
			Draw()
		end)
	end
	panel = Skin.Panel(self)
	panel.title = Skin.Text(panel, "GameTooltipHeaderText", "gold")
	panel.title:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -12)
	panel.about = Skin.Text(panel, "GameTooltipTextSmall", "muted")
	panel.about:SetPoint("TOPLEFT", panel.title, "BOTTOMLEFT", 0, -5)
	panel.about:SetJustifyH("LEFT")
	panel.about:SetWordWrap(true)
	panel.rule = Skin.Rule(panel, false, 0.14)
	area = Skin.Offers(panel, { words = Words, more = L.GOLD_MORE, onDraw = function() Draw() end })
	panel.none = Skin.Text(area, "GameTooltipText", "muted")
	panel.none:SetPoint("TOP", area, "TOP", 0, -30)
	panel.none:SetJustifyH("CENTER")
	panel.none:SetWordWrap(true)
	loading = Skin.Loading(area)
	loading:SetPoint("TOP", area, "TOP", 0, -36)
end

function ns.OpenGold()
	if not ns.On() then return ns.SayOff() end
	if not window then
		Skin.Window({ name = "WandererAuctionGold", title = L.GOLD_TITLE, settings = "ext:auction", help = L.GOLD_HELP, helpPad = L.GOLD_HELP_PAD,
			point = { "CENTER", UIParent, "CENTER", 0, 20 }, save = "auctionGoldPos", key = "auctionGold", width = WIDTH, height = HEIGHT,
			minWidth = LEAST_W, minHeight = LEAST_H, maxWidth = 1300, maxHeight = 1100, Build = Build,
			Layout = function(self, width, height)
				self.laidW, self.laidH = width, height
				Draw()
			end, Refresh = function() Draw() end })
		window:HookScript("OnShow", function() Gold.Watch(true) Draw() end)
		window:HookScript("OnHide", function() Gold.Watch(false) end)
		Gold.OnChanged(function() Draw() end)
	end
	window:Open()
end
function ns.ToggleGold() if window and window:IsShown() then window:Hide() else ns.OpenGold() end end
function ns.CloseGold() if window then window:Hide() end end

BINDING_NAME_WANDERERAUCTION_GOLD = L.GOLD_TITLE
function WandererAuction_ToggleGold() if ns.started then ns.ToggleGold() end end

-- (tests)
ns.GoldWindow = function() return window, { tiles = tiles, sub = sub, panel = panel, area = area, loading = loading } end
ns.GoldDraw = function() Draw() end
