--!strict

local Animator = require("../../src/roblox/animator")
local Bindings = require("../../src/roblox/input-bindings")
local Camera = require("../../src/roblox/camera")
local Contexts = require("../../src/roblox/input-contexts")
local Labels = require("../../src/roblox/screen-labels")
local Motion = require("../../src/core/motion")
local Nameplates = require("../../src/roblox/nameplates")

type Node = { name: string, kind: string, children: { [string]: Node } }

local attackNode: Node = { name = "Attack", kind = "action", children = {} }
local moveNode: Node = { name = "Move", kind = "action", children = {} }
local worldNode: Node = { name = "World", kind = "context", children = { Attack = attackNode, Move = moveNode } }
local inputRoot: Node = { name = "Input", kind = "folder", children = { World = worldNode } }
local waited = 0
local input = Contexts.create({
	find = function(node: Node, name: string): Node?
		return node.children[name]
	end,
	wait = function(node: Node, name: string, _seconds: number): Node?
		waited += 1
		return node.children[name]
	end,
	clock = function(): number
		return waited * 0.1
	end,
	isContext = function(node: Node): boolean
		return node.kind == "context"
	end,
	asAction = function(node: Node): Node?
		return if node.kind == "action" then node else nil
	end,
	name = function(node: Node): string
		return node.name
	end,
	minimumWait = 0.25,
})
local world = input.context(inputRoot, { "World" }, { "Attack", "Move" }, 5)
assert(world == worldNode and waited == 3)
assert(input.action(world, "Attack") == attackNode)

local actions: { Bindings.Action<string> } = {
	{
		id = "attack",
		context = "world",
		keyboard = { "F" },
		gamepad = "ButtonX",
		touch = "button",
		affordance = "Attack",
	},
	{
		id = "guard",
		context = "world",
		keyboard = { "G" },
		gamepad = "ButtonX",
		chord = "ButtonL1",
		touch = "button",
		affordance = "Guard",
	},
	{
		id = "confirm",
		context = "dialog",
		keyboard = { "Return" },
		gamepad = "ButtonA",
		touch = "button",
		affordance = "Confirm",
	},
}
local bindings = Bindings.create(actions, { ButtonX = "X", ButtonL1 = "LB" }, "ButtonL1")
local keys = { F = 1, G = 2, ButtonX = 3, ButtonL1 = 4 }
local function released(_name: string): boolean
	return false
end
local function chordHeld(name: string): boolean
	return name == "ButtonL1"
end
assert(#bindings.forContext("world") == 2 and #bindings.forContext("dialog") == 1)
assert(bindings.matchesInput("attack", keys.F, keys, released))
assert(bindings.matchesInput("attack", keys.ButtonX, keys, released))
assert(not bindings.matchesInput("guard", keys.ButtonX, keys, released))
assert(bindings.matchesInput("guard", keys.ButtonX, keys, chordHeld))
assert(bindings.gamepadLabel("guard") == "LB+X")

local pair: { Camera.Subject } = {
	{ right = -4, up = 0, forward = -1, radius = 2 },
	{ right = 4, up = 0, forward = 1, radius = 3 },
}
local portrait = Camera.fitDistance(pair, 390 / 844, 70, 0.8)
local desktop = Camera.fitDistance(pair, 1920 / 1080, 70, 0.8)
assert(desktop > 0 and portrait > desktop)
local observed = 0
local framing = Camera.chooseFit({ 15, 30 }, { 45, -45 }, function(pitch: number, yaw: number)
	observed += 1
	local clear = if yaw > 0 then portrait * 0.5 else portrait
	return { pitch = pitch, yaw = yaw, distance = math.min(clear, portrait) }, clear, portrait
end)
assert(framing ~= nil and framing.pitch == 15 and framing.yaw == -45 and framing.distance == portrait)
assert(observed == 2)

local plates = Nameplates.model({
	tones = {
		ally = { widthPx = 160, heightPx = 52, nameTextSizePx = 20, minimumTextHeightPx = 16, maxDistance = 40 },
		rival = {
			widthPx = 150,
			heightPx = 28,
			nameTextSizePx = 20,
			minimumTextHeightPx = 18,
			maxDistance = 60,
			showsHealth = true,
		},
	},
	healthBar = { heightPx = 14, gapPx = 3, textSizePx = 12, levelWidthPx = 36 },
})
local viewport = { width = 390, height = 844 }
type Seen = { id: string, tone: string, distance: number, x: number, y: number, occluded: boolean, focused: boolean }
local seen: { Seen } = {
	{ id = "actor-a", tone = "rival", distance = 12, x = 195, y = 300, occluded = false, focused = true },
	{ id = "actor-b", tone = "ally", distance = 9, x = 205, y = 310, occluded = false, focused = false },
	{ id = "actor-c", tone = "ally", distance = 20, x = 195, y = 600, occluded = true, focused = false },
	{ id = "actor-d", tone = "ally", distance = 80, x = 100, y = 100, occluded = false, focused = false },
}
local projected: { Nameplates.ScreenPlate } = {}
for _, subject in seen do
	local meta = assert(plates.meta(subject.id, subject.tone))
	local view = plates.viewForDistance(subject.tone, subject.distance, subject.focused)
	local admitted = Nameplates.admitsToScreen({
		visibleAtDistance = view.visible,
		occluded = subject.occluded,
		focused = subject.focused,
	})
	if admitted then
		local layout = plates.layoutFor(meta, viewport.width)
		local height = plates.screenHeightPx(layout, subject.tone)
		assert(layout.widthPx <= viewport.width)
		table.insert(projected, {
			id = subject.id,
			distanceStuds = subject.distance,
			rect = Labels.rect(subject.x - layout.widthPx / 2, subject.y - height, layout.widthPx, height),
			priority = if subject.focused then 2 else nil,
		})
	end
end
assert(#projected == 2)
local screen =
	Nameplates.screen({ maximum = 8, farDistance = 30, farCount = 2, focusPriority = 2, defaultPriority = 0 })
local placed = screen.placementForScreen(projected, nil, 0, Labels.rect(0, 0, viewport.width, viewport.height))
assert(placed["actor-a"] ~= nil and not placed["actor-a"].collapsed)
assert(placed["actor-b"] ~= nil and placed["actor-b"].collapsed)
assert(placed["actor-c"] == nil and placed["actor-d"] == nil)

local locomotion: Motion.LocomotionConfig = {
	gaits = { { name = "idle", speed = 0 }, { name = "walk", speed = 0.5 }, { name = "run", speed = 10 } },
	settle = 0.15,
}
local calls: { string } = {}
local scrubbed: { string } = {}
local animator = Animator.create({
	host = {
		load = function(clip: string): string?
			table.insert(calls, "load " .. clip)
			return clip
		end,
		play = function(track: string, _fade: number)
			table.insert(calls, "play " .. track)
		end,
		stop = function(track: string, _fade: number)
			table.insert(calls, "stop " .. track)
		end,
		setSpeed = function(_track: string, speed: number)
			table.insert(scrubbed, `speed {speed}`)
		end,
		setTime = function(_track: string, seconds: number)
			table.insert(scrubbed, `time {seconds}`)
		end,
		length = function(_track: string): number
			return 1
		end,
		playing = function(_track: string): boolean
			return true
		end,
		destroy = function(track: string)
			table.insert(calls, "destroy " .. track)
		end,
		clock = os.clock,
	},
	gaits = { idle = "clip-idle", walk = "clip-walk", run = "clip-run" },
	actions = { swing = "clip-swing" },
})
local settle = Motion.locomotion.new(locomotion)
local shown: { string } = {}
for frame, speed in { 0, 6, 6, 12, 6, 12, 12, 12, 12 } do
	local gait = Motion.locomotion.step(locomotion, settle, speed, (frame - 1) * 0.05)
	assert(animator.locomotion(gait))
	table.insert(shown, gait)
end
assert(table.concat(shown, " ") == "idle idle idle walk walk walk walk run run")
assert(
	table.concat(calls, ", ")
		== "load clip-idle, play clip-idle, load clip-walk, stop clip-idle, play clip-walk, load clip-run, stop clip-walk, play clip-run"
)

local swing: Motion.ActionTiming = { anticipation = 0.25, contact = 0.125, recovery = 0.5 }
local swingMarks: Motion.ActionMarks = { contact = 0.5, recovery = 0.75, ending = 1 }
local phases: { string } = {}
for _, frame in { { 0 }, { 0.25 }, { 0.5 }, { 0.75 }, { 0.8125, 0.0625 }, { 1, 0.25 }, { 1.375, 0.625 } } do
	local elapsed, confirmed = frame[1], frame[2]
	local phase = Motion.action.phase(swing, elapsed, confirmed)
	local at, speed = Motion.action.outcomePosition(swing, elapsed, swingMarks, confirmed)
	animator.action("swing", phase, at, speed)
	table.insert(phases, phase)
end
assert(table.concat(phases, " ") == "anticipation hold hold hold contact recovery done")
assert(
	table.concat(scrubbed, ", ") == "speed 2, time 0, speed 0, time 0.5, speed 2, time 0.625, speed 0.5, time 0.8125"
)
assert(calls[#calls] == "stop clip-swing" and animator.locomotion("run"))

local codec = Motion.pose.codec({ gaits = { "idle", "walk", "run" }, actions = { "swing" }, elapsedStep = 0.02 })
local sent: Motion.PoseSample = { gait = shown[#shown], elapsed = 0, yaw = math.rad(90), seq = 255 }
local packet = assert(codec.encode(sent))
assert(#packet == codec.size and codec.size == 5)
local received = assert(codec.decode(packet))
assert(received.gait == "run" and received.action == nil and received.seq == 255)
assert(math.abs(received.yaw - math.rad(90)) <= math.pi / 256)
assert(Motion.pose.newer(nil, received.seq))
local turned: Motion.PoseSample =
	{ gait = "run", elapsed = 0, yaw = math.rad(120), seq = Motion.pose.following(sent.seq) }
assert(not codec.changed(sent, { gait = "run", elapsed = 0, yaw = math.rad(90), seq = turned.seq }))
assert(codec.changed(sent, turned))
local following = assert(codec.decode(assert(codec.encode(turned))))
assert(following.seq == 0 and Motion.pose.newer(received.seq, following.seq))
assert(not Motion.pose.newer(following.seq, received.seq))
local refused, reason = codec.decode(string.sub(packet, 1, 4))
assert(refused == nil and reason == "pose_wrong_length")

local remote = Animator.create({
	host = {
		load = function(clip: string): string?
			return clip
		end,
		play = function(track: string, _fade: number)
			table.insert(calls, "remote play " .. track)
		end,
		stop = function(_track: string, _fade: number) end,
		setSpeed = function(_track: string, _speed: number) end,
		setTime = function(_track: string, _seconds: number) end,
		length = function(_track: string): number
			return 1
		end,
		playing = function(_track: string): boolean
			return true
		end,
		destroy = function(_track: string) end,
		clock = os.clock,
	},
	gaits = { idle = "clip-idle", walk = "clip-walk", run = "clip-run" },
	actions = { swing = "clip-swing" },
})
assert(remote.locomotion(following.gait) and calls[#calls] == "remote play clip-run")
remote.dispose()
animator.dispose()
assert(animator.loaded() == 0 and not animator.locomotion("idle"))
print(
	"Client presentation: input contexts, bindings, camera fit, name plates, gait and held action animation and pose sync passed"
)
