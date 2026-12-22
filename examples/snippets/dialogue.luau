--!strict

local Dialogue = require("@play/src/core/dialogue")

type Point = Dialogue.ConversationPoint
local positions: { [string]: Point } = { ["player-1"] = { x = 0, y = 0, z = 0 } }
local published: { [string]: string } = {}
local authored = { title = "Keeper", body = "Well met.", choices = { "Farewell" }, npcId = "npc-a", service = "vendor" }
local function reach(actor: string, speaker: Point): boolean
	return Dialogue.conversation.within(positions[actor], speaker, 10)
end
local function prepare(_actor: string, conversation: Dialogue.ConversationConversation)
	local offered = table.clone(conversation)
	offered.choices = table.clone(conversation.choices)
	table.insert(offered.choices, "Browse goods")
	return offered, { [#offered.choices] = "open_vendor" }
end
local function changed(actor: string, conversation: Dialogue.ConversationConversation?)
	published[actor] = if conversation == nil then "closed" else conversation.title
end

local rules = Dialogue.conversation.rules({ services = { "vendor" }, maxChoiceIndex = 8 })
local sessions = Dialogue.session.new({ admit = rules.admit, reach = reach, prepare = prepare, changed = changed })
local opened = assert(sessions.open("player-1", authored, { x = 3, y = 0, z = 0 }))
local request = rules.request("npc-a", 2)
assert(request.kind == "choice" and sessions.matches("player-1", request.npcId))
local selected = sessions.select("player-1", request.index)
assert(selected.ok and selected.choice.offer == "open_vendor" and #opened.choices == 2)

assert(published["player-1"] == "Keeper" and #authored.choices == 1)
assert(selected.choice.token == sessions.token("player-1") and sessions.offer("player-1", 1) == nil)
assert(rules.choosable(opened, 2) and not rules.choosable(opened, 3))
local beyond = sessions.select("player-1", 3)
assert(not beyond.ok and beyond.reason == "invalid_choice_index")
assert(select(2, sessions.matches("player-1", "npc-b")) == "npc_mismatch")
assert(rules.request("npc-a", 9).kind == "refused" and rules.request(7, 1).kind == "refused")
local token = sessions.token("player-1")
assert(sessions.refresh("player-1", authored) and sessions.token("player-1") == token)
assert(sessions.open("player-1", authored, { x = 3, y = 0, z = 0 }) ~= nil and sessions.token("player-1") ~= token)
assert(rules.admit({ title = "Keeper", body = "Well met.", choices = {}, npcId = "npc-a", service = "bank" }) == nil)
positions["player-1"] = { x = 50, y = 0, z = 0 }
local swept = sessions.sweep()
assert(#swept == 1 and swept[1] == "player-1" and published["player-1"] == "closed")
local closed = sessions.select("player-1", 1)
assert(not closed.ok and closed.reason == "no_active_dialogue" and next(sessions.active()) == nil)

local fired: { number } = {}
local sender = Dialogue.choice.once(function(_conversation: string, index: number)
	table.insert(fired, index)
end)
assert(sender.send("npc-a", 1) and not sender.send("npc-a", 1) and #fired == 1)
sender.refused()
assert(sender.send("npc-a", 1) and sender.send("npc-b", 1) and #fired == 3)
