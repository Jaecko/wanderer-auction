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

local function Item(id)
	local items = Book().items
	local item = items[id]
	if not item then
		item = { posted = 0, deposit = 0, sold = 0, earned = 0, back = 0, times = 0, lost = 0, since = 0, sinceTimes = 0 }
		items[id] = item
	end
	return item
end

-- What is known of an item, or nil.
function ns.History(id)
	local item = Book().items[tonumber(id) or -1]
	if item and item.lastBack and time() - item.lastBack > FORGET then item.since, item.sinceTimes, item.lastBack = 0, 0, nil end
	return item
end

function ns.Posted(id, name, quantity, deposit)
	id, quantity = tonumber(id), tonumber(quantity) or 1
	if not id then return end
	local item = Item(id)
	item.posted = item.posted + quantity
	item.deposit = item.deposit + (tonumber(deposit) or 0)
	if type(name) == "string" and name ~= "" then Book().names[name] = id end
end

function ns.Sold(id, quantity, earned)
	local item = Item(id)
	item.sold = item.sold + quantity
	item.earned = item.earned + earned
	item.since, item.sinceTimes, item.lastBack = 0, 0, nil
end

-- Came back unsold: its share of the deposits paid for it, lost. The copper lost.
function ns.CameBack(id, quantity)
	local item = Item(id)
	local lost = item.posted > 0 and math.floor(item.deposit / item.posted * quantity + 0.5) or 0
	item.back = item.back + quantity
	item.times = item.times + 1
	item.lost = item.lost + lost
	item.since = item.since + lost
	item.sinceTimes = item.sinceTimes + 1
	item.lastBack = time()
	return lost
end

-- Sold at a merchant: that story is over.
function ns.GaveUp(id)
	local item = Book().items[id]
	if item then item.since, item.sinceTimes, item.lastBack = 0, 0, nil end
end

-- The advice ------------------------------------------------------------------------------------------------------

-- Putting quantity of an item up at price (each), with this deposit, against selling it all to a merchant.
-- "merchant": even sold now, less than a merchant once the deposits already lost are counted. "risk": left, how
-- many more times it may come back before the merchant wins. Nil: nothing worth saying.
function ns.Verdict(id, vendor, price, quantity, deposit)
	vendor, price, quantity, deposit = tonumber(vendor) or 0, tonumber(price) or 0, tonumber(quantity) or 1, tonumber(deposit) or 0
	local item = ns.History(id)
	local past, times = item and item.since or 0, item and item.sinceTimes or 0
	if vendor <= 0 or price <= 0 then return nil, past, times end
	local margin = ns.Net(price * quantity) - vendor * quantity - past
	if margin <= 0 then return "merchant", past, times end
	local left = deposit > 0 and math.floor((margin - 1) / deposit) or nil
	if times > 0 or (left and left <= 3) then return "risk", past, times, left end
	return nil, past, times
end

-- The advice in words, and its tone; nil when there is nothing to say.
function ns.VerdictText(id, vendor, price, quantity, deposit)
	local verdict, past, times, left = ns.Verdict(id, vendor, price, quantity, deposit)
	if verdict == "merchant" then
		local total = U.Coins((tonumber(vendor) or 0) * (tonumber(quantity) or 1))
		if past > 0 then return L.LEDGER_MERCHANT_LOST:format(times, U.Coins(past), total), "bad" end
		return L.LEDGER_MERCHANT:format(total), "bad"
	end
	if times > 0 then
		local said = past > 0 and L.LEDGER_BACK:format(times, U.Coins(past)) or L.LEDGER_BACK_ONLY:format(times)
		if left == 0 then said = said .. " " .. L.LEDGER_LAST
		elseif left then said = said .. " " .. L.LEDGER_LEFT:format(left) end
		return said, left == 0 and "warn" or "gold"
	end
	if verdict == "risk" then
		return left == 0 and L.LEDGER_LAST or L.LEDGER_LEFT:format(left), "warn"
	end
	return nil
end

-- /wauction bilan: what was sold, what came back, what the deposits cost.
function ns.LedgerReport()
	local rows, earned, lost = {}, 0, 0
	for id, item in pairs(Book().items) do
		earned, lost = earned + item.earned, lost + item.lost
		if item.times > 0 then rows[#rows + 1] = { id = id, item = item } end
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
			id = tonumber(Clean(id))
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
					backs[id] = (backs[id] or 0) + quantity
				end
			end
			matched[key .. "#" .. found] = true
		end
	end
	-- Came back, and a merchant now does better: said once, as it arrives.
	for id, quantity in pairs(backs) do
		local price = ns.Price(id)
		local _, link = U.ItemInfo(id)
		local vendor = link and ns.Vendor(link) or 0
		local item = ns.History(id)
		if price and item.since > 0 and ns.Verdict(id, vendor, price, quantity, 0) == "merchant" then
			W.Print(L.LEDGER_SAY:format(link, item.sinceTimes, U.Coins(item.since)))
		end
	end
end

-- Listening ---------------------------------------------------------------------------------------------------------

local pending -- the sale just asked of the game, written once it says the auction is made

local function Asked(location, duration, quantity, commodity)
	if not (location and ns.On()) then return end
	local id = tonumber(Clean(Safe(C_Item and C_Item.GetItemID, location)))
	if not id then return end
	local AH = C_AuctionHouse
	local deposit
	if commodity then deposit = Safe(AH.CalculateCommodityDeposit, id, duration, quantity)
	else deposit = Safe(AH.CalculateItemDeposit, location, duration, quantity) end
	pending = { id = id, name = Clean(Safe(C_Item and C_Item.GetItemName, location)), quantity = quantity,
		deposit = tonumber(Clean(deposit)) or 0, at = GetTime() }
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
			local id = type(info) == "table" and tonumber(Clean(info.itemID))
			if id then ns.GaveUp(id) end
		end)
	end
	local events = CreateFrame("Frame")
	pcall(events.RegisterEvent, events, "AUCTION_HOUSE_AUCTION_CREATED")
	pcall(events.RegisterEvent, events, "MAIL_INBOX_UPDATE")
	events:SetScript("OnEvent", function(_, event)
		if event == "MAIL_INBOX_UPDATE" then return ns.ReadSalesMail() end
		if pending and GetTime() - pending.at < 20 then ns.Posted(pending.id, pending.name, pending.quantity, pending.deposit) end
		pending = nil
	end)
end)
