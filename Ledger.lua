local _, ns = ...
local L = ns.L

-- The sales book: what each item put up for sale ended as. Posted (the deposit paid), sold (the mail's account),
-- came back unsold (expired or canceled: that deposit is lost). From it: whether a merchant would have done
-- better. For the whole account, as the prices are: the market is the same for every character.

local W = Wanderer
local U = W and W.Util
local Clean, Safe = U and U.Clean, U and U.Safe

local DAY = 86400
local SAME = 120 -- seconds: the same mail read again (its end told in days, a little off each time)
local FORGET = 14 * DAY -- losses older than this no longer weigh on today's choice

local function Book()
	local db = ns.DB()
	db.ledger = type(db.ledger) == "table" and db.ledger or {}
	local book = db.ledger
	book.items = type(book.items) == "table" and book.items or {}
	book.names = type(book.names) == "table" and book.names or {}
	book.seen = type(book.seen) == "table" and book.seen or {}
	return book
end

-- An item's own key: its id, and its suffix when it has one ("of Stamina" and "of Spirit" are two items).
local function Key(link)
	if type(link) == "number" then return link end
	if type(link) ~= "string" then return nil end
	-- (a key already made: the mail's item found by its name in the book)
	if link:match("^%d+:%-?%d+$") then return link end
	local id, suffix = link:match("item:(%d+):[^:|]*:[^:|]*:[^:|]*:[^:|]*:[^:|]*:(%-?%d+)")
	if id and suffix ~= "0" then return id .. ":" .. suffix end
	return tonumber(id or link:match("item:(%d+)"))
end
ns.ItemKey = Key

-- Each copy followed by itself, in batches of copies with the same story: out (listed now: n, dep paid each,
-- lost each, times back), pool (back in your hands: n, lost each, times). Identical copies are interchangeable.
local function Item(key, make)
	local items = Book().items
	local item = items[key]
	-- (a suffixed item first written under its bare id: taken over)
	if not item and type(key) == "string" then
		local bare = tonumber(key:match("^%d+"))
		item = items[bare]
		if item then items[bare], items[key] = nil, item end
	end
	if not item then
		if not make then return nil end
		item = { sold = 0, earned = 0, back = 0, times = 0, lost = 0, out = {}, pool = {} }
		items[key] = item
	end
	-- (written before the copies were followed one by one: posted and back counted every listing ever made, sold
	-- ones too; still listed, those neither sold nor back, the ones back first; back in hand, the rest of those back
	-- since the last sale)
	if not item.pool then
		item.out, item.pool = {}, {}
		local posted, back = item.posted or 0, item.back or 0
		local each = posted > 0 and (item.deposit or 0) / posted or 0
		local listed = math.max(0, posted - (item.sold or 0) - back)
		local again = math.min(back, listed)
		if again > 0 then item.out[#item.out + 1] = { n = again, dep = each, lost = each, times = 1, at = time() } end
		if listed > again then item.out[#item.out + 1] = { n = listed - again, dep = each, lost = 0, times = 0, at = time() } end
		if back > again and item.lastBack then
			item.pool[1] = { n = back - again, lost = each, times = 1, at = item.lastBack }
		end
		item.posted, item.deposit, item.since, item.sinceTimes, item.lastBack = nil, nil, nil, nil, nil
	end
	for i = #item.pool, 1, -1 do
		if time() - (item.pool[i].at or 0) > FORGET then table.remove(item.pool, i) end
	end
	return item
end

function ns.History(link)
	local key = Key(link)
	return key and Item(key) or nil
end

-- Up to count copies taken from batches, in their order: the batches taken, and how many were missing.
local function Take(list, count)
	local taken = {}
	while count > 0 and list[1] do
		local batch = list[1]
		local n = math.min(batch.n, count)
		taken[#taken + 1] = { n = n, dep = batch.dep, lost = batch.lost, times = batch.times }
		batch.n, count = batch.n - n, count - n
		if batch.n <= 0 then table.remove(list, 1) end
	end
	return taken, count
end

-- have: how many copies you carried as you posted.
function ns.Posted(link, name, quantity, deposit, have)
	local key = Key(link)
	quantity = tonumber(quantity) or 1
	if not key or quantity <= 0 then return end
	local item = Item(key, true)
	local each = (tonumber(deposit) or 0) / quantity
	-- (the copy that cost least goes up again first: the others are the merchant's)
	table.sort(item.pool, function(a, b) return a.lost < b.lost end)
	-- (a copy never listed among them goes first: those back are for the advice to settle)
	local pooled = 0
	for _, batch in ipairs(item.pool) do pooled = pooled + batch.n end
	local fresh = math.max(0, math.min(quantity, (tonumber(have) or 0) - pooled))
	local taken, new = Take(item.pool, quantity - fresh)
	new = new + fresh
	if new > 0 then taken[#taken + 1] = { n = new, lost = 0, times = 0 } end
	for _, batch in ipairs(taken) do
		-- (back before the book was kept, its deposit unknown: taken as today's)
		local lost = batch.lost == 0 and batch.times * each or batch.lost
		item.out[#item.out + 1] = { n = batch.n, dep = each, lost = lost, times = batch.times, at = time() }
	end
	if type(name) == "string" and name ~= "" then Book().names[name] = key end
end

function ns.Sold(link, quantity, earned)
	local key = Key(link) or link
	local item = Item(key, true)
	item.sold = item.sold + quantity
	item.earned = item.earned + earned
	Take(item.out, quantity)
end

-- Came back unsold: each copy carries its own deposit, lost. The copper lost this time.
function ns.CameBack(link, quantity)
	local key = Key(link)
	if not key then return 0 end
	local item = Item(key, true)
	local taken, unknown = Take(item.out, quantity)
	if unknown > 0 then taken[#taken + 1] = { n = unknown, dep = 0, lost = 0, times = 0 } end
	local now = 0
	for _, batch in ipairs(taken) do
		local dep = batch.dep or 0
		now = now + dep * batch.n
		item.pool[#item.pool + 1] = { n = batch.n, lost = batch.lost + dep, times = batch.times + 1, at = time() }
		if dep > 0 then item.lastDeposit = dep end
	end
	now = math.floor(now + 0.5)
	item.back = item.back + quantity
	item.times = item.times + 1
	item.lost = item.lost + now
	return now
end

-- Sold at a merchant: the copies that had cost most are the ones gone.
function ns.GaveUp(link, quantity)
	local item = ns.History(link)
	if not item then return end
	table.sort(item.pool, function(a, b) return a.lost > b.lost end)
	Take(item.pool, quantity or 1)
end

-- The advice ------------------------------------------------------------------------------------------------------

-- One copy put up at price, with this deposit, having already lost that much: against the merchant. Its margin
-- (0 or less: the merchant), and how many more times it may come back before the merchant wins.
function ns.Verdict(vendor, price, lost, deposit)
	local margin = math.floor(ns.Net(price) - vendor - lost)
	if margin <= 0 then return margin end
	return margin, deposit > 0 and math.floor((margin - 1) / deposit) or nil
end

-- The copies you have, by story, the most costly first: { n, lost, times }; never back: times 0.
function ns.Copies(link, have)
	local item = ns.History(link)
	local list, left = {}, have or math.huge
	if item then
		table.sort(item.pool, function(a, b) return a.lost > b.lost end)
		for _, batch in ipairs(item.pool) do
			if left <= 0 then break end
			local n = math.min(batch.n, left)
			local last = list[#list]
			if last and last.lost == batch.lost and last.times == batch.times then last.n = last.n + n
			else list[#list + 1] = { n = n, lost = batch.lost, times = batch.times } end
			left = left - n
		end
	end
	if have and left > 0 then list[#list + 1] = { n = left, lost = 0, times = 0 } end
	return list
end

local SHOWN = 3
local function CopyLine(copy, vendor, price, deposit)
	local lost = copy.lost > 0 and copy.lost or copy.times * deposit
	local story = copy.times > 0 and L.LEDGER_COPY:format(copy.n, copy.times, U.Coins(math.floor(lost + 0.5))) or L.LEDGER_FRESH:format(copy.n)
	local margin = ns.Verdict(vendor, price, lost, deposit)
	return L.LEDGER_LINE:format(story, margin > 0 and L.LEDGER_TO_AH:format(U.Coins(margin)) or L.LEDGER_TO_MERCHANT), margin
end

-- The advice for the copies you hold, in words, and its tone. deposit: for one.
function ns.VerdictText(link, vendor, price, have, deposit)
	vendor, price, deposit = tonumber(vendor) or 0, tonumber(price) or 0, tonumber(deposit) or 0
	if price <= 0 then return nil end
	if vendor <= 0 then return L.LEDGER_NO_VENDOR, "gold" end
	local copies = ns.Copies(link, have)
	-- Never back: one plain sentence.
	if not (copies[1] and copies[1].times > 0) then
		local margin, left = ns.Verdict(vendor, price, 0, deposit)
		if margin <= 0 then return L.LEDGER_MERCHANT:format(U.Coins(vendor)), "bad" end
		local said = L.LEDGER_AH:format(U.Coins(margin))
		if left == 0 then return said .. " " .. L.LEDGER_LAST, "warn" end
		if left then said = said .. " " .. L.LEDGER_LEFT:format(left) end
		return said, "good"
	end
	local lines, up, down = {}, false, false
	for index = 1, math.min(#copies, SHOWN) do
		local line, margin = CopyLine(copies[index], vendor, price, deposit)
		lines[index] = line
		if margin > 0 then up = true else down = true end
	end
	return table.concat(lines, "\n"), down and (up and "warn" or "bad") or "good"
end

-- Over an item that came back, wherever it is (bags, mail, merchant): one line per story.
function ns.TooltipCopies(link)
	local copies = ns.Copies(link)
	if not copies[1] then return nil end
	local id = type(link) == "number" and link or U.ItemID(link)
	local price, vendor = ns.Price(id), ns.Vendor(link)
	local deposit = ns.History(link).lastDeposit or 0
	local lines = {}
	for index = 1, math.min(#copies, SHOWN) do
		local copy = copies[index]
		if price and vendor > 0 then
			lines[index] = CopyLine(copy, vendor, price, deposit)
		else
			lines[index] = L.LEDGER_COPY:format(copy.n, copy.times, U.Coins(math.floor(copy.lost + 0.5)))
		end
	end
	return lines
end

-- /wauction bilan: what was sold, what came back, what the deposits cost.
function ns.LedgerReport()
	local rows, earned, lost = {}, 0, 0
	for key, item in pairs(Book().items) do
		earned, lost = earned + (item.earned or 0), lost + (item.lost or 0)
		if (item.times or 0) > 0 then rows[#rows + 1] = { id = tonumber(tostring(key):match("^%d+")), item = item } end
	end
	table.sort(rows, function(a, b) return a.item.lost > b.item.lost end)
	W.Print(L.LEDGER_TOTAL:format(U.Coins(earned), U.Coins(lost)))
	for index = 1, math.min(#rows, 10) do
		local row = rows[index]
		W.Print(L.LEDGER_ROW:format((ns.ItemLabel(row.id)), row.item.times, U.Coins(row.item.lost), row.item.sold))
	end
end

-- The mail --------------------------------------------------------------------------------------------------------

local function Pattern(name)
	return U.FormatPattern and U.FormatPattern(_G[name])
end

-- A letter of the auction house about a sale of yours: kind ("sold", "back"), item id, how many, copper.
local function ReadMail(index)
	local invoice, name, _, bid, _, deposit, cut, _, _, _, count = Safe(rawget(_G, "GetInboxInvoiceInfo"), index)
	invoice = Clean(invoice)
	if invoice == "seller" then
		name = Clean(name)
		local id = name and Book().names[name]
		if not id then return nil end
		local earned = (tonumber(Clean(bid)) or 0) + (tonumber(Clean(deposit)) or 0) - (tonumber(Clean(cut)) or 0)
		return "sold", id, math.max(1, tonumber(Clean(count)) or 1), earned
	end
	if invoice then return nil end
	local _, _, _, subject = Safe(GetInboxHeaderInfo, index)
	subject = Clean(subject)
	if type(subject) ~= "string" then return nil end
	for _, global in ipairs({ "AUCTION_EXPIRED_MAIL_SUBJECT", "AUCTION_REMOVED_MAIL_SUBJECT" }) do
		local pattern = Pattern(global)
		if pattern and subject:match(pattern) then
			local _, id, _, quantity = Safe(rawget(_G, "GetInboxItem"), index, 1)
			id = Key(Clean(Safe(rawget(_G, "GetInboxItemLink"), index, 1))) or tonumber(Clean(id))
			if not id then return nil end
			return "back", id, math.max(1, tonumber(Clean(quantity)) or 1), 0
		end
	end
end

-- The inbox read: each letter counted once, however often it is shown. Twins (the same item, count and end)
-- counted as many times as there are of them.
function ns.ReadSalesMail()
	if not ns.On() then return end
	local book, now = Book(), time()
	for key, list in pairs(book.seen) do
		for i = #list, 1, -1 do
			if now - list[i] > DAY then table.remove(list, i) end
		end
		if not list[1] then book.seen[key] = nil end
	end
	local matched = {}
	local backs = {}
	for index = 1, tonumber(Clean(Safe(rawget(_G, "GetInboxNumItems")))) or 0 do
		local kind, id, quantity, earned = ReadMail(index)
		local _, _, _, _, _, _, daysLeft = Safe(GetInboxHeaderInfo, index)
		daysLeft = tonumber(Clean(daysLeft))
		if kind and daysLeft then
			local ends = math.floor(now + daysLeft * DAY)
			local key = table.concat({ kind, id, quantity, earned }, ":")
			local list = book.seen[key] or {}
			book.seen[key] = list
			local found
			for i, at in ipairs(list) do
				if not matched[key .. "#" .. i] and math.abs(at - ends) <= SAME then
					found = i
					break
				end
			end
			if not found then
				list[#list + 1] = ends
				found = #list
				if kind == "sold" then
					ns.Sold(id, quantity, earned)
				else
					ns.CameBack(id, quantity)
					local link = Clean(Safe(rawget(_G, "GetInboxItemLink"), index, 1))
					if link then backs[link] = true end
				end
			end
			matched[key .. "#" .. found] = true
		end
	end
	-- Came back: what to do with it, said once as it arrives.
	for link in pairs(backs) do
		local lines = ns.TooltipCopies(link)
		for _, line in ipairs(lines or {}) do W.Print(L.LEDGER_LINE:format(link, line)) end
	end
end

-- Listening ---------------------------------------------------------------------------------------------------------

local pending -- the sale just asked of the game, written once it says the auction is made

local function Asked(location, duration, quantity, commodity)
	if not (location and ns.On()) then return end
	local id = tonumber(Clean(Safe(C_Item and C_Item.GetItemID, location)))
	if not id then return end
	local link = Clean(Safe(C_Item and C_Item.GetItemLink, location))
	local AH = C_AuctionHouse
	local deposit
	if commodity then deposit = Safe(AH.CalculateCommodityDeposit, id, duration, quantity)
	else deposit = Safe(AH.CalculateItemDeposit, location, duration, quantity) end
	pending = { id = Key(link) or id, name = Clean(Safe(C_Item and C_Item.GetItemName, location)), quantity = quantity,
		deposit = tonumber(Clean(deposit)) or 0, have = tonumber(Clean(Safe(C_Item and C_Item.GetItemCount, id))), at = GetTime() }
end

ns.AtStart(function()
	-- Seen however the sale is made: Wanderer's window, the game's, another addon's.
	if hooksecurefunc and type(C_AuctionHouse) == "table" then
		for name, commodity in pairs({ PostItem = false, ConfirmPostItem = false, PostCommodity = true, ConfirmPostCommodity = true }) do
			if C_AuctionHouse[name] then
				hooksecurefunc(C_AuctionHouse, name, function(location, duration, quantity) Asked(location, duration, quantity, commodity) end)
			end
		end
	end
	if hooksecurefunc and C_Container and C_Container.UseContainerItem then
		hooksecurefunc(C_Container, "UseContainerItem", function(bag, slot)
			local merchant = rawget(_G, "MerchantFrame")
			if not (merchant and merchant:IsShown()) then return end
			local info = Safe(C_Container.GetContainerItemInfo, bag, slot)
			if type(info) ~= "table" then return end
			local link = Clean(info.hyperlink) or tonumber(Clean(info.itemID))
			if link then ns.GaveUp(link, tonumber(Clean(info.stackCount))) end
		end)
	end
	local events = CreateFrame("Frame")
	pcall(events.RegisterEvent, events, "AUCTION_HOUSE_AUCTION_CREATED")
	pcall(events.RegisterEvent, events, "MAIL_INBOX_UPDATE")
	events:SetScript("OnEvent", function(_, event)
		if event == "MAIL_INBOX_UPDATE" then return ns.ReadSalesMail() end
		if pending and GetTime() - pending.at < 20 then ns.Posted(pending.id, pending.name, pending.quantity, pending.deposit, pending.have) end
		pending = nil
	end)
end)
