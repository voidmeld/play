--!strict

local BankHub = require("../bank")
local Pen = require("./panel-pen")
local Types = require("./panel-types")

local View = {}

local function moves(pen: Pen.Pen, bank: BankHub.View, item: BankHub.ItemRow)
	local t, itemId, bankerId, requestId = pen.t, item.itemId, bank.bankerId, bank.requestId
	local function move(kind: "deposit" | "withdraw", held: number, verb: string, place: string)
		for _, quantity in { 1, 5 } do
			if held < quantity then
				continue
			end
			local what = ("%s · %d %s"):format(verb, quantity, item.label)
			local whom = t("PersonalBankMoveTo", "To · your %s with %s", place, bank.bankerLabel)
			pen.propose(
				"PersonalBank_" .. kind .. "_" .. itemId .. "_" .. quantity,
				t("PersonalBankMove", "%s %d %s → %s", verb, quantity, item.label, place),
				t("PersonalBankMoveTitle", "%s these items", verb),
				Pen.summary(what, whom),
				verb,
				{
					kind = "personal_bank_transfer",
					transfer = {
						kind = kind,
						itemId = itemId,
						count = quantity,
						bankerId = bankerId,
						requestId = requestId,
					},
				}
			)
		end
	end
	move("deposit", item.carried, t("BankStore", "Store"), t("BankBank", "bank"))
	move("withdraw", item.stored, t("BankTake", "Take"), t("BankBags", "bags"))
end

local function vault(pen: Pen.Pen, bank: BankHub.View)
	local t, note, category, chosen = pen.t, pen.note, pen.state.bankCategory, pen.state.selectedBank
	local categories: { Types.RowAction } = {}
	for _, name in { "all", "materials", "items" } do
		table.insert(categories, {
			key = "PersonalBankCategory_" .. name,
			text = t("bank." .. name, string.upper(string.sub(name, 1, 1)) .. string.sub(name, 2)),
			selected = category == name,
			activated = function()
				pen.host.bankCategory(name)
			end,
		})
	end
	pen.navigation("PersonalBankCategories", categories)
	local bags: { Types.Slot }, stored: { Types.Slot } = {}, {}
	local selected: BankHub.ItemRow? = nil
	local shown = false
	for _, item in bank.items do
		if category ~= "all" and category ~= item.category then
			continue
		end
		shown = true
		if item.itemId == chosen then
			selected = item
		end
		if item.carried > 0 then
			Pen.stack(bags, "PersonalBankBag_", item, item.carried, chosen, pen.host.selectBank)
		end
		if item.stored > 0 then
			Pen.stack(stored, "PersonalBankStored_", item, item.stored, chosen, pen.host.selectBank)
		end
	end
	if #bags > 0 then
		pen.label("PersonalBankBagsHeading", t("BagsHeading", "Your bags"))
		pen.slots("PersonalBankBags", bags)
	end
	if #stored > 0 then
		note("PersonalBankStoredHeading", "Stored with %s", bank.bankerLabel)
		pen.slots("PersonalBankStored", stored)
	end
	if selected ~= nil then
		local label, carried, held = selected.label, selected.carried, selected.stored
		pen.noteFor("PersonalBankItem", selected.itemId, "%s · bags %d · bank %d", label, carried, held)
		if bank.available then
			moves(pen, bank, selected)
		end
	elseif shown then
		note("PersonalBankSelection", "Choose a stack to store or take items.")
	else
		note("PersonalBankEmpty", "No items in this category.")
	end
end

function View.personal(pen: Pen.Pen)
	local t, open, bank = pen.t, pen.state.bankOpen, pen.projection.personalBank
	if type(bank) ~= "table" then
		return
	end
	pen.note("PersonalBankHeading", "%s · %d/%d slots", bank.bankerLabel, bank.slotsUsed, bank.slotCap)
	if bank.available ~= true then
		pen.note("PersonalBankReach", "Visit the bank keeper, then refresh.")
	end
	local reply = bank.reply
	if type(reply) == "table" then
		if reply.ok then
			local verb = if reply.kind == "deposit" then t("BankStored", "Stored") else t("BankWithdrew", "Withdrew")
			pen.note("PersonalBankResult", "%s %d %s.", verb, reply.count, reply.label or t("BankItems", "items"))
		else
			local unexplained = "The bank could not explain why this transfer was refused. Refresh and try again."
			pen.label("PersonalBankResult", pen.refusal(reply.reason, "PersonalBankUnexplained", unexplained))
		end
	end
	local function refresh()
		pen.host.send({ kind = "refresh" })
	end
	pen.navigation("PersonalBankTools", {
		{
			key = "PersonalBankBrowse",
			text = if open then t("BankClose", "Close bank") else t("BankOpen", "Open bank"),
			selected = false,
			activated = function()
				pen.host.toggleBank()
				refresh()
			end,
		},
		{ key = "PersonalBankRefresh", text = t("BankRefresh", "Refresh"), selected = false, activated = refresh },
	})
	if not open then
		return
	end
	local pending = bank.pending
	if type(pending) == "table" then
		pen.note("PersonalBankPending", "Save unconfirmed. Confirm the same transfer before moving other items.")
		local retry: Types.Intent = { kind = "personal_bank_transfer", transfer = pending }
		pen.act("PersonalBankRetry", "Confirm pending transfer", retry)
	else
		vault(pen, bank)
	end
end

function View.guild(pen: Pen.Pen)
	local t, bank = pen.t, pen.projection.guildBank
	if type(bank) ~= "table" or not bank.available then
		return
	end
	local steward = bank.role == "steward"
	pen.label(
		"GuildBankHeading",
		if steward
			then t("GuildBankSteward", "Guild bank · as steward you take without limit")
			else t("GuildBankHeading", "Guild bank · members take up to %d a day", bank.dailyLimit)
	)
	local limit = if steward then nil else t("GuildBankLimit", "Members take up to %d a day.", bank.dailyLimit)
	local labels: { [string]: string } = {}
	for _, material in bank.materials do
		local id, itemName = material.materialId, material.label
		labels[id] = itemName
		local held = t("GuildBankRow", "%s · bank %d · you hold %d", itemName, material.stock, material.held)
		pen.label("GuildBank_" .. id, held)
		if material.held >= 1 then
			local title = t("GuildBankDepositTitle", "Deposit to the guild bank")
			local what, whom =
				t("GuildBankDepositing", "Depositing · 1 %s", itemName), t("GuildBankTo", "To · the guild bank")
			local value, confirm =
				t("GuildBankDeposit", "Deposit 1 %s", itemName), t("GuildBankDepositConfirm", "Deposit")
			local intent: Types.Intent = { kind = "guild_bank_deposit", materialId = id, count = 1 }
			pen.propose("GuildBankDeposit_" .. id, value, title, Pen.summary(what, whom), confirm, intent)
		end
		if material.stock >= 1 then
			local title = t("GuildBankWithdrawTitle", "Take from the guild bank")
			local what, whom =
				t("GuildBankTaking", "Taking · 1 %s", itemName), t("GuildBankFrom", "From · the guild bank")
			local value, confirm = t("GuildBankWithdraw", "Take 1 %s", itemName), t("GuildBankWithdrawConfirm", "Take")
			local intent: Types.Intent = { kind = "guild_bank_withdraw", materialId = id, count = 1 }
			pen.propose("GuildBankWithdraw_" .. id, value, title, Pen.summary(what, whom, nil, limit), confirm, intent)
		end
	end
	for index, entry in bank.log do
		local material = labels[entry.materialId]
		if material then
			local verb = if entry.kind == "deposit"
				then t("GuildBankDeposited", "deposited")
				else t("GuildBankTook", "took")
			pen.noteFor("GuildBankLog", index, "A member %s %d %s", verb, entry.count, material)
		end
	end
end

return table.freeze(View)
