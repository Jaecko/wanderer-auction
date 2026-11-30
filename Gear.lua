local _, ns = ...
local L = ns.L

-- Gear: what the auction house sells that is better than what you wear, for what you play. One look at the whole
-- auction house (the game allows it once every quarter of an hour, for the whole game), then each piece you can
-- wear weighed by Wanderer's own judgment, the one of its tooltips and of the bags' arrows: your choice of play
-- (a branch of your talents, a feral druid's bear or cat, a Pawn scale), the weights of that choice. Shown by
-- place (head, neck...), the best first: how much better, its price, what it costs in the end (a merchant gives
-- something back for it one day). In each place two marks: the best gain, and the best value (the most gain for
-- the gold). What you play is chosen at the top; another choice weighs it all again at once, without looking again.
-- A purchase looks at the item's auctions first: the price checked, asked, then bought (the game wants your click).

local W = Wanderer
local U = W and W.Util
local Skin = W and W.Skin
local Safe, Clean = U and U.Safe, U and U.Clean
local AH = ns.AH

local LIST_WIDTH = 600
local SCAN_EVERY = 15 * 60 -- seconds between two looks at the whole auction house (the game's rule)
local BATCH = 400 -- auctions read at a time
local LOAD_WAIT = 4 -- seconds the items the game did not know yet are waited for
local SHOWN_EACH = 3 -- pieces shown in a place before "more"
local ARMOR_CLASS, WEAPON_CLASS = 4, 2

-- The places, in the order of the character sheet.
local ORDER = { "INVTYPE_HEAD", "INVTYPE_NECK", "INVTYPE_SHOULDER", "INVTYPE_CLOAK", "INVTYPE_CHEST", "INVTYPE_WRIST",
	"INVTYPE_HAND", "INVTYPE_WAIST", "INVTYPE_LEGS", "INVTYPE_FEET", "INVTYPE_FINGER", "INVTYPE_TRINKET",
	"INVTYPE_2HWEAPON", "INVTYPE_WEAPON", "INVTYPE_WEAPONMAINHAND", "INVTYPE_WEAPONOFFHAND", "INVTYPE_SHIELD",
	"INVTYPE_HOLDABLE", "INVTYPE_RANGED", "INVTYPE_THROWN", "INVTYPE_RELIC" }
local PLACE = { INVTYPE_ROBE = "INVTYPE_CHEST", INVTYPE_RANGEDRIGHT = "INVTYPE_RANGED" }
local RANK = {}
for index, place in ipairs(ORDER) do RANK[place] = index end

-- Kept for this character: the filters.
local function Prefs()
	local mine = ns.Mine()
	mine.gear = type(mine.gear) == "table" and mine.gear or { afford = true, later = false }
	return mine.gear
end

-- When the whole auction house was last looked at (for the whole account: the game counts it so).
local function LastScan() return tonumber(ns.DB().gearScanAt) or 0 end
local function NextScanIn() return math.max(0, LastScan() + SCAN_EVERY - time()) end
ns.GearNextScanIn = NextScanIn

-- The look ------------------------------------------------------------------------------------------------------

local scan = { state = nil, read = 0, total = 0, pending = {}, byLink = {}, at = nil }
local Judge, Draw -- (below)

local function Me()
	local name = Clean(Safe(UnitName, "player"))
	return name
end

-- A piece of gear, by the game's quick answer: its place, or nil (not gear, not worn).
local function GearPlace(item)
	local _, _, _, equip, _, class = U.ItemInstant(item)
	equip, class = Clean(equip), Clean(class)
	if not (equip and U.EQUIP_SLOTS[equip]) then return nil end
	if class ~= ARMOR_CLASS and class ~= WEAPON_CLASS then return nil end
	return PLACE[equip] or equip
end

-- One auction read: kept when it is gear sold at once, by itself, not yours (the cheapest of each piece).
local function Take(index)
	local _, _, count, _, _, _, _, _, _, buyout, _, _, _, owner, _, _, itemID, hasAll = Safe(AH.GetReplicateItemInfo, index)
	count, buyout, itemID, owner = Clean(count), Clean(buyout), Clean(itemID), Clean(owner)
	if not (itemID and buyout and buyout > 0 and count == 1) then return end
	if not GearPlace(itemID) then return end
	if owner and owner == Me() then return end
	if not Clean(hasAll) then
		scan.pending[#scan.pending + 1] = index
		U.LoadItem(itemID)
		return
	end
	local link = Clean(Safe(AH.GetReplicateItemLink, index))
	if type(link) ~= "string" then return end
	local known = scan.byLink[link]
	if known then
		known.offers = known.offers + 1
		if buyout < known.buyout then known.buyout = buyout end
	else
		scan.byLink[link] = { link = link, id = itemID, buyout = buyout, offers = 1 }
	end
end
ns.GearTake = Take -- (tests)

local function Finish()
	-- (the items the game did not know yet: read again once loaded, the others left out)
	local late = scan.pending
	scan.pending = {}
	for _, index in ipairs(late) do
		local itemID = select(17, Safe(AH.GetReplicateItemInfo, index))
		if Clean(select(18, Safe(AH.GetReplicateItemInfo, index))) and Clean(itemID) then Take(index) end
	end
	scan.state, scan.at = "done", time()
	Judge()
end

local function ReadFrom(start)
	if scan.state ~= "reading" then return end
	local last = math.min(start + BATCH, scan.total) - 1
	for index = start, last do Take(index) end
	scan.read = last + 1
	if Draw then Draw() end
	if scan.read >= scan.total then
		if scan.pending[1] then
			scan.state = "loading"
			C_Timer.After(LOAD_WAIT, function() if scan.state == "loading" then Finish() end end)
		else
			Finish()
		end
		return
	end
	C_Timer.After(0.01, function() ReadFrom(scan.read) end)
end

local function Answered()
	if scan.state ~= "asking" then return end
	scan.total = Clean(Safe(AH.GetNumReplicateItems)) or 0
	scan.state, scan.read, scan.byLink, scan.pending = "reading", 0, {}, {}
	ReadFrom(0)
end

-- The look asked (a click): once every quarter of an hour, said when it is too soon.
local function Scan()
	if scan.state == "asking" or scan.state == "reading" or scan.state == "loading" then return end
	if not (ns.AtAuction() and AH.ReplicateItems) then return end
	local wait = NextScanIn()
	if wait > 0 then return W.Print(L.GEAR_TOO_SOON:format(math.ceil(wait / 60))) end
	ns.DB().gearScanAt = time()
	scan.state = "asking"
	Safe(AH.ReplicateItems)
	-- (no answer: let go, the button back)
	C_Timer.After(60, function()
		if scan.state == "asking" then
			scan.state = nil
			W.Print(L.GEAR_NO_ANSWER)
			if Draw then Draw() end
		end
	end)
	if Draw then Draw() end
end
ns.GearScan = Scan -- (tests)

ns.Listen("REPLICATE_ITEM_LIST_UPDATE", Answered)
ns.Listen("ITEM_DATA_LOAD_RESULT", function()
	-- (all the late ones known now: no need to wait longer)
	if scan.state ~= "loading" then return end
	for _, index in ipairs(scan.pending) do
		if not Clean(select(18, Safe(AH.GetReplicateItemInfo, index))) then return end
	end
	Finish()
end)

-- Weighed --------------------------------------------------------------------------------------------------------

local rows, judged, chosenLink = {}, {}, nil
local expanded = {} -- places opened beyond their first pieces

local function Wearing(place)
	local slots = U.EQUIP_SLOTS[place]
	local slot = slots and slots[1]
	return slot and Clean(Safe(GetInventoryItemLink, "player", slot)) or nil
end

-- Each piece better than what you wear for what you play: { link, id, place, gain, buyout, net, level, offers }.
function Judge()
	judged = {}
	for _, piece in pairs(scan.byLink) do
		local gain = W.UpgradeGain and W.UpgradeGain(piece.link)
		if gain and gain > 0 then
			local info = { Safe(C_Item and C_Item.GetItemInfo or GetItemInfo, piece.link) }
			local level, sell = Clean(info[5]), Clean(info[11]) or 0
			judged[#judged + 1] = { link = piece.link, id = piece.id, place = GearPlace(piece.link) or GearPlace(piece.id), gain = gain,
				buyout = piece.buyout, net = math.max(0, piece.buyout - sell), level = level or 1, offers = piece.offers,
				name = Clean(info[1]) or "?", quality = Clean(info[3]) or 1, icon = Clean(info[10]) }
		end
	end
	if Draw then Draw() end
end
ns.GearJudge = function() Judge() return judged end -- (tests)

-- The rows shown: each place's title, its pieces (the filters applied), the marks, "more".
local function Rows()
	local prefs = Prefs()
	local money = Clean(Safe(GetMoney)) or 0
	local level = Clean(Safe(UnitLevel, "player")) or 60
	local byPlace = {}
	for _, piece in ipairs(judged) do
		local later = piece.level > level
		if (not prefs.afford or piece.buyout <= money) and (prefs.later or not later) then
			piece.later = later
			byPlace[piece.place] = byPlace[piece.place] or {}
			table.insert(byPlace[piece.place], piece)
		end
	end
	local places = {}
	for place in pairs(byPlace) do places[#places + 1] = place end
	table.sort(places, function(a, b) return (RANK[a] or 99) < (RANK[b] or 99) end)
	local list = {}
	for _, place in ipairs(places) do
		local pieces = byPlace[place]
		-- (what you can wear now first, then by gain)
		table.sort(pieces, function(a, b)
			if a.later ~= b.later then return not a.later end
			if a.gain ~= b.gain then return a.gain > b.gain end
			return a.buyout < b.buyout
		end)
		local bestGain, bestValue
		for _, piece in ipairs(pieces) do
			piece.bestGain, piece.bestValue = nil, nil
			if not piece.later then
				if not bestGain then bestGain = piece end
				if not bestValue or piece.gain / math.max(piece.net, 1) > bestValue.gain / math.max(bestValue.net, 1) then bestValue = piece end
			end
		end
		if bestGain then bestGain.bestGain = true end
		if bestValue then bestValue.bestValue = true end
		list[#list + 1] = { header = true, name = _G[place] or place }
		local shown = expanded[place] and #pieces or math.min(SHOWN_EACH, #pieces)
		-- (the best value always shown, even past the first pieces)
		for index, piece in ipairs(pieces) do
			if index <= shown or piece.bestValue then list[#list + 1] = piece end
		end
		local hidden = 0
		for index, piece in ipairs(pieces) do if index > shown and not piece.bestValue then hidden = hidden + 1 end end
		if hidden > 0 then list[#list + 1] = { more = place, count = hidden, name = L.GEAR_MORE:format(hidden) } end
	end
	return list
end
ns.GearRows = Rows -- (tests)

-- Buying --------------------------------------------------------------------------------------------------------

local buying -- { piece, key }: its auctions looked at, then asked
local bidding -- the piece bought, waiting for the game's word

-- The same piece (its id and its suffix, "of the Bear"): two links of it may differ elsewhere.
local function Same(a, b)
	local function Parts(link)
		local text = type(link) == "string" and link:match("item:([%-%d:]+)")
		if not text then return nil end
		local parts = {}
		for value in (text .. ":"):gmatch("([^:]*):") do parts[#parts + 1] = value end
		return parts[1], parts[7] or ""
	end
	local idA, suffixA = Parts(a)
	local idB, suffixB = Parts(b)
	return idA ~= nil and idA == idB and (suffixA == suffixB or (suffixA == "" and suffixB == "0") or (suffixA == "0" and suffixB == ""))
end
ns.GearSame = Same -- (tests)

local function Buy(piece)
	if not piece or buying or bidding or not ns.AtAuction() then return end
	if piece.buyout > (Clean(Safe(GetMoney)) or 0) then return W.Print(L.DEAL_NO_MONEY:format(U.Coins(piece.buyout))) end
	local key = Safe(AH.MakeItemKey, piece.id)
	if not key then return end
	buying = { piece = piece, key = key, at = GetTime() }
	local order = Enum.AuctionHouseSortOrder
	Safe(AH.SendSearchQuery, key, { { sortOrder = order.Price, reverseSort = false } }, true)
	if Draw then Draw() end
	-- (no answer: let go)
	C_Timer.After(8, function() if buying and buying.piece == piece then buying = nil; W.Print(L.GEAR_NO_ANSWER); if Draw then Draw() end end end)
end
ns.GearBuy = Buy -- (tests)

local function Forget(piece)
	for index, each in ipairs(judged) do
		if each == piece then table.remove(judged, index) break end
	end
	scan.byLink[piece.link] = nil
	if chosenLink == piece.link then chosenLink = nil end
end

ns.Listen("ITEM_SEARCH_RESULTS_UPDATED", function(key)
	if not (buying and type(key) == "table" and Clean(key.itemID) == buying.piece.id) then return end
	local piece = buying.piece
	buying = nil
	-- Its cheapest auction now, sold at once, not yours.
	local best
	for index = 1, Clean(Safe(AH.GetNumItemSearchResults, key)) or 0 do
		local result = Safe(AH.GetItemSearchResultInfo, key, index)
		if type(result) == "table" then
			local buyout, quantity = Clean(result.buyoutAmount), Clean(result.quantity) or 1
			if buyout and buyout > 0 and quantity == 1 and not Clean(result.containsOwnerItem)
				and Same(Clean(result.itemLink), piece.link) and (not best or buyout < best.buyout) then
				best = { id = Clean(result.auctionID), buyout = buyout }
			end
		end
	end
	if not (best and best.id) then
		W.Print(L.GEAR_GONE:format(piece.link))
		Forget(piece)
		if Draw then Draw() end
		return
	end
	local words = L.GEAR_CONFIRM:format(piece.link, U.Coins(best.buyout), ns.GearPercent(piece.gain))
	if best.buyout > piece.buyout then words = L.GEAR_PRICE_MOVED:format(U.Coins(piece.buyout), U.Coins(best.buyout)) .. "\n" .. words end
	if best.buyout > (Clean(Safe(GetMoney)) or 0) then return W.Print(L.DEAL_NO_MONEY:format(U.Coins(best.buyout))) end
	Skin.Ask(words, function()
		bidding = piece
		Safe(AH.PlaceBid, best.id, best.buyout)
		C_Timer.After(10, function() if bidding == piece then bidding = nil end end)
	end)
	if Draw then Draw() end
end)

ns.Listen("ITEM_PURCHASED", function()
	if not bidding then return end
	local piece = bidding
	bidding = nil
	W.Print(L.GEAR_BOUGHT:format(piece.link))
	Skin.Play("confirm")
	Forget(piece)
	if Draw then Draw() end
end)

-- A gain as said: "+3.2 %" (one decimal under 10), "new" for a place left empty.
function ns.GearPercent(gain)
	if gain >= 100 then return L.GEAR_NEW end
	local text = gain >= 10 and ("%d"):format(math.floor(gain + 0.5)) or ("%.1f"):format(gain):gsub("%.0$", "")
	return "+" .. text .. " %"
end

-- The page -------------------------------------------------------------------------------------------------------

local list, detail = nil, {}

local function Visible() return list ~= nil and list:IsVisible() end

local function Status()
	if scan.state == "asking" then return L.GEAR_ASKING end
	if scan.state == "reading" then return L.GEAR_READING:format(math.floor(scan.read / math.max(scan.total, 1) * 100)) end
	if scan.state == "loading" then return L.GEAR_LOADING end
	if scan.at then
		local ago = math.floor((time() - scan.at) / 60)
		return L.GEAR_SCANNED:format(ago, #judged)
	end
	local wait = NextScanIn()
	if wait > 0 then return L.GEAR_WAIT:format(math.ceil(wait / 60)) end
	return L.GEAR_READY
end

local function Chosen()
	for _, piece in ipairs(judged) do if piece.link == chosenLink then return piece end end
end

local function DrawDetail()
	if not detail.frame then return end
	local piece = Chosen()
	detail.frame:SetShown(piece ~= nil)
	detail.pick:SetShown(piece == nil)
	if not piece then return end
	detail.icon:Set(piece.icon, piece.quality)
	detail.name:SetText(piece.name)
	Skin.Quality(detail.name, piece.quality)
	detail.place:SetText(_G[piece.place] or "")
	local worn = Wearing(piece.place)
	detail.gain.value:SetText(Skin.Colorize(ns.GearPercent(piece.gain), "good"))
	detail.worn.value:SetText(worn and (U.ItemInfo(worn) or worn) or L.GEAR_NOTHING_WORN)
	detail.price.value:SetText(U.Coins(piece.buyout))
	detail.back.value:SetText(U.Coins(piece.buyout - piece.net))
	detail.net.value:SetText(U.Coins(piece.net))
	detail.level.value:SetText(piece.later and Skin.Colorize(tostring(piece.level), "bad") or tostring(piece.level))
	local marks = {}
	if piece.bestGain then marks[#marks + 1] = L.GEAR_BEST_GAIN end
	if piece.bestValue then marks[#marks + 1] = L.GEAR_BEST_VALUE end
	detail.marks:SetText(table.concat(marks, U.SEPARATOR or "  ·  "))
	detail.buy:SetEnabled(not piece.later and not buying and not bidding and ns.AtAuction())
end

function Draw()
	if not Visible() then return end
	rows = Rows()
	local offset = list:Clamp(#rows)
	for index, row in ipairs(list.rows) do
		local entry = rows[index + offset]
		local values, chip, tone
		if entry and not entry.header and not entry.more then
			values = { gain = Skin.Colorize(ns.GearPercent(entry.gain), entry.later and "muted" or "good"), price = U.Coins(entry.buyout),
				net = U.Coins(entry.net) }
			if entry.later then chip, tone = L.GEAR_LATER:format(entry.level), "grey"
			elseif entry.bestGain and entry.bestValue then chip, tone = L.GEAR_BEST_BOTH, "gold"
			elseif entry.bestGain then chip, tone = L.GEAR_BEST_GAIN, "green"
			elseif entry.bestValue then chip, tone = L.GEAR_BEST_VALUE, "gold" end
		elseif entry and entry.more then
			values = {}
			entry.color = Skin.COLORS.muted
		end
		row:Fill(entry, entry ~= nil and entry.link ~= nil and entry.link == chosenLink, values, chip, tone)
	end
	local empty = #rows == 0
	list.empty:SetShown(empty)
	if empty then
		list.empty:SetText(scan.at and L.GEAR_NONE or (W.UpgradeGain and L.GEAR_EMPTY or L.GEAR_NEEDS_WANDERER))
	end
	detail.status:SetText(Status())
	local busy = scan.state == "asking" or scan.state == "reading" or scan.state == "loading"
	detail.scan:SetEnabled(not busy and NextScanIn() == 0 and ns.AtAuction())
	if detail.spec then detail.spec:Refresh() end
	DrawDetail()
end
ns.GearDraw = function() if Draw then Draw() end end

local function Click(entry)
	if not entry then return end
	if entry.more then
		expanded[entry.more] = true
		return Draw()
	end
	if entry.header then return end
	chosenLink = entry.link
	Draw()
end

local function Build(page)
	-- At the top: what you play (Wanderer's own choice, the same as its tooltips and bag arrows), the filters,
	-- the look and where it stands.
	local forCaps = Skin.Caps(page, L.GEAR_FOR)
	forCaps:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -14)
	detail.spec = Skin.Dropdown(page, function()
		local choices = {}
		for _, choice in ipairs(W.PlayChoices and W.PlayChoices() or {}) do choices[#choices + 1] = { id = choice.id, label = choice.label } end
		return choices
	end, function() return W.PlayChoice and W.PlayChoice() or nil end, function(id)
		if W.PlayChoice then W.PlayChoice(id) end
		-- (Wanderer weighs again a moment later: the list follows)
		C_Timer.After(0.4, Judge)
	end, L.GEAR_FOR_TALENTS, 200, 260, L.GEAR_FOR_DESC)
	detail.spec:SetPoint("LEFT", forCaps, "RIGHT", 10, 0)
	local afford = Skin.Check(page, L.GEAR_AFFORD, function() return Prefs().afford end, function(on)
		Prefs().afford = on
		Draw()
	end, L.GEAR_AFFORD_DESC)
	afford:SetPoint("LEFT", detail.spec, "RIGHT", 18, 0)
	local later = Skin.Check(page, L.GEAR_LATER_TOO, function() return Prefs().later end, function(on)
		Prefs().later = on
		Draw()
	end, L.GEAR_LATER_DESC)
	later:SetPoint("LEFT", afford, "RIGHT", 18, 0)
	detail.scan = Skin.Button(page, L.GEAR_SCAN, Scan, "main", 140)
	detail.scan:SetHeight(32)
	detail.scan:SetPoint("TOPRIGHT")
	Skin.Tooltip(detail.scan, L.GEAR_SCAN_DESC, "ANCHOR_BOTTOM")
	detail.status = Skin.Text(page, "GameTooltipTextSmall", "muted")
	detail.status:SetPoint("TOPRIGHT", detail.scan, "BOTTOMRIGHT", 0, -4)
	list = Skin.Table(page, {
		nameTitle = L.COL_ITEM, width = LIST_WIDTH, rows = 14, onClick = Click, onDraw = Draw,
		columns = {
			{ key = "gain", title = L.GEAR_COL_GAIN, width = 70 },
			{ key = "price", title = L.COL_PRICE, width = 100 },
			{ key = "net", title = L.GEAR_COL_NET, width = 100 },
		},
	})
	list:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -64)
	-- On the right: the piece chosen.
	local frame = Skin.Panel(page)
	frame:SetPoint("TOPLEFT", list, "TOPRIGHT", ns.GAP, 0)
	frame:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", 0, 0)
	detail.pick = Skin.Text(page, "GameTooltipText", "muted")
	detail.pick:SetPoint("CENTER", frame, "CENTER")
	detail.pick:SetWidth(300)
	detail.pick:SetText(L.GEAR_PICK)
	local inner = CreateFrame("Frame", nil, frame)
	inner:SetPoint("TOPLEFT", 14, -14)
	inner:SetPoint("BOTTOMRIGHT", -14, 14)
	detail.frame = inner
	detail.icon = Skin.Icon(inner, 40)
	detail.icon:SetPoint("TOPLEFT")
	detail.icon:EnableMouse(true)
	detail.icon:SetScript("OnEnter", function(self)
		local piece = Chosen()
		if not piece then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetHyperlink(piece.link)
		GameTooltip:Show()
	end)
	detail.icon:SetScript("OnLeave", function() GameTooltip:Hide() end)
	detail.name = W.Skin.CreateText(inner, "GameFontNormalLarge")
	detail.name:SetPoint("TOPLEFT", detail.icon, "TOPRIGHT", 10, -2)
	detail.name:SetPoint("RIGHT", inner, "RIGHT", 0, 0)
	detail.name:SetJustifyH("LEFT")
	detail.place = Skin.Text(inner, "GameTooltipTextSmall", "muted")
	detail.place:SetPoint("TOPLEFT", detail.name, "BOTTOMLEFT", 0, -4)
	detail.marks = Skin.Text(inner, "GameTooltipTextSmall", "gold")
	detail.marks:SetPoint("TOPLEFT", detail.icon, "BOTTOMLEFT", 0, -10)
	local function Line(anchor, label, big)
		local line = Skin.SummaryLine(inner, anchor, label, big)
		line:ClearAllPoints()
		line:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -8)
		line:SetPoint("RIGHT", inner, "RIGHT", 0, 0)
		return line
	end
	detail.gain = Line(detail.marks, L.GEAR_GAIN_LINE, true)
	detail.worn = Line(detail.gain, L.GEAR_WORN)
	detail.level = Line(detail.worn, L.GEAR_LEVEL)
	detail.price = Line(detail.level, L.GEAR_PRICE)
	detail.back = Line(detail.price, L.GEAR_BACK)
	detail.net = Line(detail.back, L.GEAR_NET_LINE)
	local why = Skin.Text(inner, "GameTooltipTextSmall", "muted")
	why:SetPoint("TOPLEFT", detail.net, "BOTTOMLEFT", 0, -14)
	why:SetPoint("RIGHT", inner, "RIGHT", 0, 0)
	why:SetJustifyH("LEFT")
	why:SetText(L.GEAR_HOW)
	detail.buy = Skin.Button(inner, L.BUY, function() Buy(Chosen()) end, "main", 150)
	detail.buy:SetHeight(36)
	detail.buy:SetPoint("BOTTOMRIGHT")
	function page:Fit(height) list:Fit(height - 64) end
	DrawDetail()
end

local function Shown()
	list.offset = 0
	if scan.at then Judge() else Draw() end
end

local function Closed()
	buying, bidding = nil, nil
	-- (a look under way when the auction house closes: let go; what was read stays for the next visit)
	if scan.state == "asking" or scan.state == "reading" or scan.state == "loading" then scan.state = nil end
end

-- (the pieces worth it now beside the tab)
local function Badge()
	local count = 0
	for _, piece in ipairs(judged) do if not piece.later and piece.bestGain then count = count + 1 end end
	return count > 0 and count or nil
end

ns.AddPage("gear", L.GEAR, Build, Shown, Closed, Badge, "green")
ns.PageHelp("gear", L.HELP_GEAR, L.HELP_GEAR)

-- Other gear worn, your level: weighed again.
ns.AtStart(function()
	local events = CreateFrame("Frame")
	pcall(events.RegisterEvent, events, "PLAYER_EQUIPMENT_CHANGED")
	pcall(events.RegisterEvent, events, "PLAYER_LEVEL_UP")
	events:SetScript("OnEvent", function() if scan.at then C_Timer.After(0.5, Judge) end end)
end)

-- (tests: the look's state)
function ns.GearState() return scan end
function ns.GearChoose(link) chosenLink = link; Draw() end
