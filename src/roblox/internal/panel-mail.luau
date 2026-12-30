--!strict

local MailHub = require("../mail")
local Pen = require("./panel-pen")
local Types = require("./panel-types")

local MAIL_COIN_LIMIT = 1000000000

local function amount(text: string, current: number, minimum: number, maximum: number): number
	local value = tonumber(text)
	if value == nil or value ~= value or math.abs(value) == math.huge then
		return current
	end
	return math.clamp(math.floor(value), minimum, maximum)
end

local function mailed(command: Types.MailCommand): Types.MailIntent
	return { kind = "attachment_mail", command = command }
end

local function correspondent(pen: Pen.Pen, envelope: MailHub.HubRow): string
	return if envelope.incoming
		then pen.t("MailFrom", "From %s", envelope.senderName)
		else pen.t("MailTo", "To %s", envelope.recipientName)
end

local function letter(pen: Pen.Pen, envelope: MailHub.HubRow)
	local t, actFor, id = pen.t, pen.actFor, envelope.id
	pen.button("MailBack", t("MailBack", "Back to inbox and sent mail"), function()
		pen.host.selectMail("")
	end)
	pen.label("MailSender", correspondent(pen, envelope))
	pen.label("MailSubject", envelope.subject)
	pen.note("MailValue", "%s · %d days until return", pen.content.coin(envelope.coin), envelope.daysLeft)
	local attachments: { Types.Slot } = {}
	for _, item in envelope.items do
		table.insert(attachments, Pen.slot(item.itemId, item, item.count))
	end
	if #attachments > 0 then
		pen.slots("MailAttachments", attachments)
	end
	if envelope.canClaim then
		actFor("MailClaim", id, mailed({ kind = "claim", id = id }), "Take attachments")
	end
	if envelope.canReclaim then
		local reclaim = if envelope.stored
			then t("MailCollect", "Collect stored mail")
			else t("MailReclaim", "Take back expired mail")
		pen.push("MailReclaim_" .. id, reclaim, mailed({ kind = "return", id = id }))
	end
	if envelope.incoming and envelope.phase == "in_transit" then
		actFor("MailReturn", id, mailed({ kind = "return", id = id }), "Return to sender")
	end
	actFor("MailRetry", id, mailed({ kind = "retry", id = id }), "Retry this envelope")
end

local function inbox(pen: Pen.Pen, mail: MailHub.HubView)
	local opened: MailHub.HubRow? = nil
	for _, envelope in mail.rows do
		if envelope.id == pen.state.selectedMail then
			opened = envelope
		end
	end
	if opened ~= nil then
		letter(pen, opened)
		return
	end
	if #mail.rows == 0 then
		pen.note("MailEmpty", "No mail. Items and coin sent to this character will appear here.")
	end
	for _, envelope in mail.rows do
		pen.append({
			key = "MailEnvelope_" .. envelope.id,
			kind = "letter",
			text = correspondent(pen, envelope),
			detail = envelope.subject .. " · " .. pen.content.coin(envelope.coin),
			aside = tostring(envelope.daysLeft) .. "d",
			itemId = if #envelope.items > 0 then envelope.items[1].itemId else nil,
			activated = function()
				pen.host.selectMail(envelope.id)
			end,
		})
	end
end

local function compose(pen: Pen.Pen, mail: MailHub.HubView)
	local t, coinText, draft, edit = pen.t, pen.content.coin, pen.state.mailDraft, pen.host.mailDraft
	local function field(key: string, value: string, default: string, changed: (string) -> ())
		pen.append({
			key = key,
			kind = "input",
			text = value,
			placeholder = t(key, default),
			focused = pen.host.mailFocus,
			changed = changed,
		})
	end
	field("MailRecipientName", draft.userText or "", "Recipient character name", function(value: string)
		edit("userText", string.sub(value, 1, 20))
		edit("characterId", nil)
	end)
	pen.act("MailLookup", "Find character", mailed({ kind = "lookup", characterName = draft.userText or "" }))
	local selected: MailHub.HubRecipient? = nil
	for _, recipient in mail.recipients do
		local mark = ""
		if recipient.characterId == draft.characterId then
			selected, mark = recipient, t("MailSelected", " · selected")
		end
		pen.button("MailRecipient_" .. recipient.characterId, recipient.displayName .. mark, function()
			edit("characterId", recipient.characterId)
		end)
	end
	local item: MailHub.HubItem? = nil
	local inventory: { Types.Slot } = {}
	local function choose(itemId: string)
		edit("itemId", itemId)
	end
	for _, held in mail.items do
		if held.itemId == draft.itemId then
			item = held
		end
		Pen.stack(inventory, "", held, held.count, draft.itemId, choose)
	end
	pen.note("MailAttachmentHeading", "Choose an attachment")
	if #inventory > 0 then
		pen.slots("MailBagSlots", inventory)
	else
		pen.note("MailNoAttachments", "Your bags contain no tradeable attachments.")
	end
	pen.button("MailNoItem", t("MailNoItem", "Remove item attachment"), function()
		edit("itemId", false)
	end)
	local countCap = if item ~= nil then item.count else 1
	local count = math.clamp(draft.count, 1, countCap)
	if item ~= nil then
		field("MailCountInput", tostring(count), "Item quantity", function(value: string)
			edit("count", amount(value, count, 1, countCap))
		end)
	end
	local coinCap = math.min(mail.coin, MAIL_COIN_LIMIT)
	local coin = math.clamp(draft.coin, 0, coinCap)
	pen.note("MailCoinAmount", "Coin to enclose")
	field("MailCoinInput", tostring(coin), "Coin amount", function(value: string)
		edit("coin", amount(value, coin, 0, coinCap))
	end)
	if selected == nil or (item == nil and coin <= 0) then
		return
	end
	local attached: { string } = {}
	local goods: Types.TradeOffer = { coin = coin, items = {} }
	if item ~= nil then
		table.insert(attached, ("%d %s"):format(count, item.label))
		table.insert(goods.items, { itemId = item.itemId, count = count })
	end
	if coin > 0 then
		table.insert(attached, coinText(coin))
	end
	local what = t("MailSending", "Sending · %s", table.concat(attached, t("and", " and ")))
	local whom, title = t("To", "To · %s", selected.displayName), t("MailSendTitle", "Send this mail")
	local fee = t("MailSendNote", "It leaves your bags now and returns to you if it is not claimed in time.")
	local value, confirm = t("MailSend", "Review mail to %s", selected.displayName), t("MailSendConfirm", "Send mail")
	local intent = mailed({
		kind = "send",
		requestId = mail.requestId,
		recipientId = selected.userId,
		recipientCharacterId = selected.characterId,
		attachments = goods,
	})
	pen.propose("MailSend", value, title, Pen.summary(what, whom, nil, fee), confirm, intent)
end

local function mailbox(pen: Pen.Pen)
	local mail = pen.projection.mail
	if type(mail) ~= "table" then
		return
	end
	local t, open = pen.t, pen.state.mailOpen
	pen.note(
		"MailCapacity",
		"Mailbox · %d/%d envelopes · %s",
		mail.used,
		mail.maxEntries,
		pen.content.coin(mail.coin)
	)
	pen.button("MailBrowse", if open then t("MailInbox", "Inbox") else t("MailCompose", "Write a letter"), function()
		pen.host.toggleMail()
		pen.host.send(mailed({ kind = "refresh" }))
	end)
	pen.act("MailRefresh", "Refresh mail", mailed({ kind = "refresh" }))
	local reply = mail.reply
	if type(reply) == "table" and reply.action ~= "refresh" then
		local lookup = reply.action == "lookup"
		pen.label(
			if lookup then "MailLookupRefusal" else "MailReply",
			if reply.pending
				then t("MailPending", "Mail is still being recorded. Refresh or retry the same envelope.")
				elseif not reply.ok then pen.refusal(reply.reason)
				elseif lookup then t("MailFound", "Character found.")
				else t("MailRecorded", "Mail action recorded.")
		)
	end
	if not mail.available then
		pen.note("MailUnavailable", "Mailbox unavailable. Refresh to check its status.")
	elseif open then
		compose(pen, mail)
	else
		inbox(pen, mail)
	end
end

return table.freeze({ mailbox = mailbox, amount = amount })
