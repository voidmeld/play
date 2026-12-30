--!strict

local Types = require("./panel-types")

type Row = Types.Row
type Slot = Types.Slot
type Intent = Types.Intent
type Value = string | number
type Item = { read itemId: string, read label: string }
type PartyTarget = "party_invite" | "party_remove" | "party_transfer_leader" | "formation_invite" | "whisper_open"
type RankTarget = "fellowship_promote" | "fellowship_demote" | "fellowship_transfer"
type Targeted = PartyTarget | RankTarget | "fellowship_invite" | "fellowship_remove"

local GENERIC_REFUSAL = "That did not go through. Refresh and try again in a moment."

local function say(text: { [string]: string }, key: string, default: string, ...: Value): string
	local pattern = text[key] or default
	return if select("#", ...) == 0 then pattern else string.format(pattern, ...)
end

local function cycle<T>(order: { T }, current: T?): T
	local index = if current == nil then 0 else table.find(order, current) or 0
	return order[index % #order + 1]
end

local function summary(what: string, whom: string?, price: string?, fee: string?): { string }
	local lines: { string } = { what }
	for _, line in { whom, price, fee } do
		if line ~= nil and line ~= "" then
			table.insert(lines, line)
		end
	end
	return lines
end

local function slot(key: string, item: Item, count: number): Slot
	return { key = key, itemId = item.itemId, label = item.label, count = count }
end

local function stack(into: { Slot }, prefix: string, item: Item, count: number, chosen: string?, choose: (string) -> ())
	local held = slot(prefix .. item.itemId, item, count)
	held.selected = item.itemId == chosen
	held.activated = function()
		choose(held.itemId)
	end
	table.insert(into, held)
end

local function create(input: Types.Input)
	local projection, state, host, content = input.projection, input.state, input.host, input.content
	local text, pane = content.text, state.pane
	local rows: { Row } = {}
	local section = pane
	local function t(key: string, default: string, ...: Value): string
		return say(text, key, default, ...)
	end
	local function append(row: Row)
		row.section = row.section or section
		if row.section == pane or row.section == "global" then
			table.insert(rows, row)
		end
	end
	local function label(key: string, value: string)
		append({ key = key, kind = "label", text = value })
	end
	local function button(key: string, value: string, activated: () -> ())
		append({ key = key, kind = "button", text = value, activated = activated })
	end
	local function push(key: string, value: string, intent: Intent)
		button(key, value, function()
			host.send(intent)
		end)
	end
	local function actFor(key: string, id: Value, intent: Intent, default: string, ...: Value)
		push(key .. "_" .. id, t(key, default, ...), intent)
	end
	local function ask(key: string, value: string, title: string, lines: { string }, confirm: string, commit: () -> ())
		button(key, value, function()
			host.review({ pane = pane, title = title, lines = lines, confirm = confirm, commit = commit })
		end)
	end
	local function propose(
		key: string,
		value: string,
		title: string,
		lines: { string },
		confirm: string,
		intent: Intent
	)
		ask(key, value, title, lines, confirm, function()
			host.send(intent)
		end)
	end
	local function presence(present: boolean): string
		return if present then t("presence.here", "Here") else t("presence.away", "Away")
	end
	return {
		rows = rows,
		host = host,
		content = content,
		state = state,
		projection = projection,
		t = t,
		name = function(prefix: string, id: string): string?
			return text[prefix .. id]
		end,
		refusal = function(reason: string?, key: string?, default: string?): string
			local known = if reason ~= nil then text[reason] else nil
			return known or t(key or "refusal", default or GENERIC_REFUSAL)
		end,
		section = function(value: string)
			section = value
		end,
		append = append,
		label = label,
		note = function(key: string, default: string, ...: Value)
			label(key, t(key, default, ...))
		end,
		noteFor = function(key: string, id: Value, default: string, ...: Value)
			label(key .. "_" .. id, t(key, default, ...))
		end,
		button = button,
		push = push,
		act = function(key: string, default: string, intent: Intent)
			push(key, t(key, default), intent)
		end,
		actFor = actFor,
		actOn = function(key: string, kind: Targeted, userId: number, default: string, ...: Value)
			actFor(key, userId, { kind = kind, targetUserId = userId }, default, ...)
		end,
		ask = ask,
		propose = propose,
		slots = function(key: string, items: { Slot })
			append({ key = key, kind = "slots", text = "", slots = items })
		end,
		navigation = function(key: string, actions: { Types.RowAction })
			append({ key = key, kind = "navigation", text = "", actions = actions })
		end,
		presence = presence,
		member = function(key: string, displayName: string, role: string, present: boolean)
			append({ key = key, kind = "label", text = displayName, detail = role .. " · " .. presence(present) })
		end,
		safety = function(userId: number, displayName: string)
			local mute = if host.muted(userId) then t("Unmute", "Unmute ") else t("Mute", "Mute ")
			button("Mute_" .. userId, mute .. displayName, function()
				host.toggleMute(userId, displayName)
			end)
			button("Block_" .. userId, t("Block", "Block ") .. displayName, function()
				host.block(userId)
			end)
		end,
	}
end

export type Pen = typeof(create(...))

return table.freeze({ create = create, say = say, cycle = cycle, summary = summary, slot = slot, stack = stack })
