--!strict

export type Point = { x: number, y: number, z: number }
export type Position = () -> Point?
export type Reach = { read position: Position, read range: number }
export type Actor = { position: Point, look: Point }
export type Prompt = {
	id: string,
	position: Position,
	range: number,
	label: string,
	onTrigger: (string) -> (),
	facing: number?,
	priority: number?,
	enabled: (() -> boolean)?,
	holdSeconds: number?,
}
export type View = { read id: string, read label: string, read action: string, read holdSeconds: number? }
export type HoldPhase = "started" | "completed" | "cancelled"
export type Host = {
	actor: () -> Actor?,
	clock: () -> number,
	show: (string, View) -> (),
	hide: (string) -> (),
	bind: (string, (boolean) -> ()) -> () -> (),
	hold: ((string, HoldPhase) -> ())?,
}
export type Config = { action: string, margin: number, host: Host }
export type Outcome = "triggered" | "holding"
type Candidate = { prompt: Prompt, priority: number, distance: number }
type Hold = { id: string, startedAt: number, seconds: number }

local EPSILON = 1e-9

local function finite(value: number): boolean
	return value == value and value ~= math.huge and value ~= -math.huge
end

local function distanceBetween(a: Point, b: Point): number
	local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function measure(actor: Point, reach: Reach, tolerance: number): (number?, Point?)
	local range = reach.range
	if not (finite(range) and finite(tolerance) and range >= 0 and tolerance >= 0) then
		return nil, nil
	end
	local at = reach.position()
	if at == nil then
		return nil, nil
	end
	local distance = distanceBetween(actor, at)
	if not (distance <= range + tolerance) then
		return nil, nil
	end
	return distance, at
end

local Prompts = {}

function Prompts.reach(actor: Point, prompt: Reach, tolerance: number): boolean
	return measure(actor, prompt, tolerance) ~= nil
end

function Prompts.facing(actor: Actor, target: Point, maxAngle: number): boolean
	if not (maxAngle >= 0) then
		return false
	end
	local dx, dy, dz = target.x - actor.position.x, target.y - actor.position.y, target.z - actor.position.z
	local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
	if distance <= EPSILON then
		return true
	end
	local look = actor.look
	local length = math.sqrt(look.x * look.x + look.y * look.y + look.z * look.z)
	if not finite(distance) or not finite(length) or length <= EPSILON then
		return false
	end
	local cosine = (dx * look.x + dy * look.y + dz * look.z) / (distance * length)
	return cosine >= math.cos(math.min(maxAngle, math.pi)) - EPSILON
end

function Prompts.create(config: Config)
	local host, action, margin = config.host, config.action, config.margin
	assert(type(action) == "string" and action ~= "", "prompt_action_invalid")
	assert(finite(margin) and margin >= 0, "prompt_margin_invalid")
	local prompts: { [string]: Prompt } = {}
	local winner: string? = nil
	local hold: Hold? = nil
	local pressed = false
	local disposed = false

	local function endHold(phase: HoldPhase)
		local current = hold
		if current == nil then
			return
		end
		hold = nil
		if host.hold ~= nil then
			host.hold(current.id, phase)
		end
	end

	local function present(nextId: string?)
		local previous = winner
		if previous == nextId then
			return
		end
		if hold ~= nil then
			endHold("cancelled")
		end
		winner = nextId
		if previous ~= nil then
			host.hide(previous)
		end
		local prompt = if nextId ~= nil then prompts[nextId] else nil
		if prompt ~= nil then
			host.show(
				prompt.id,
				table.freeze({ id = prompt.id, label = prompt.label, action = action, holdSeconds = prompt.holdSeconds })
			)
		end
	end

	local function fire(prompt: Prompt)
		prompt.onTrigger(prompt.id)
	end

	local function admit(actor: Actor, prompt: Prompt): (number?, string?)
		if prompt.enabled ~= nil and not prompt.enabled() then
			return nil, "prompt_disabled"
		end
		local distance, at = measure(actor.position, prompt, 0)
		if distance == nil or at == nil then
			return nil, "out_of_range"
		end
		if prompt.facing ~= nil and not Prompts.facing(actor, at, prompt.facing) then
			return nil, "not_facing"
		end
		return distance, nil
	end

	local function candidates(actor: Actor): { [string]: Candidate }
		local found: { [string]: Candidate } = {}
		for id, prompt in prompts do
			local distance = admit(actor, prompt)
			if distance ~= nil then
				found[id] = { prompt = prompt, priority = prompt.priority or 0, distance = distance }
			end
		end
		return found
	end

	local function choose(found: { [string]: Candidate }): string?
		local best: Candidate? = nil
		for _, candidate in found do
			if
				best == nil
				or candidate.priority > best.priority
				or (candidate.priority == best.priority and candidate.distance < best.distance)
				or (
					candidate.priority == best.priority
					and candidate.distance == best.distance
					and candidate.prompt.id < best.prompt.id
				)
			then
				best = candidate
			end
		end
		if best == nil then
			return nil
		end
		local held = if winner ~= nil then found[winner] else nil
		if held ~= nil and held.priority == best.priority and best.distance >= held.distance - margin then
			return held.prompt.id
		end
		return best.prompt.id
	end

	local function update(): string?
		if disposed then
			return nil
		end
		local actor = host.actor()
		present(if actor ~= nil then choose(candidates(actor)) else nil)
		local current = hold
		local prompt = if current ~= nil then prompts[current.id] else nil
		if current ~= nil and prompt ~= nil and host.clock() - current.startedAt >= current.seconds then
			endHold("completed")
			fire(prompt)
		end
		return winner
	end

	local function trigger(): (Outcome?, string?)
		if disposed then
			return nil, "disposed"
		end
		if pressed then
			return nil, "already_pressed"
		end
		local prompt = if winner ~= nil then prompts[winner] else nil
		if prompt == nil then
			return nil, "no_winner"
		end
		local actor = host.actor()
		if actor == nil then
			return nil, "no_actor"
		end
		local distance, reason = admit(actor, prompt)
		if distance == nil then
			return nil, reason
		end
		pressed = true
		local seconds = prompt.holdSeconds
		if seconds ~= nil and seconds > 0 then
			hold = { id = prompt.id, startedAt = host.clock(), seconds = seconds }
			if host.hold ~= nil then
				host.hold(prompt.id, "started")
			end
			return "holding", nil
		end
		fire(prompt)
		return "triggered", nil
	end

	local function release()
		pressed = false
		endHold("cancelled")
	end

	local function register(prompt: Prompt): () -> ()
		assert(not disposed, "prompts_disposed")
		assert(type(prompt.id) == "string" and prompt.id ~= "", "prompt_id_invalid")
		assert(prompts[prompt.id] == nil, "prompt_duplicate")
		assert(finite(prompt.range) and prompt.range > 0, "prompt_range_invalid")
		assert(prompt.facing == nil or (prompt.facing >= 0 and prompt.facing <= math.pi), "prompt_facing_invalid")
		assert(prompt.priority == nil or finite(prompt.priority), "prompt_priority_invalid")
		assert(
			prompt.holdSeconds == nil or (finite(prompt.holdSeconds) and prompt.holdSeconds >= 0),
			"prompt_hold_invalid"
		)
		local owned: Prompt = table.clone(prompt)
		prompts[owned.id] = owned
		return function()
			if prompts[owned.id] ~= owned then
				return
			end
			if winner == owned.id then
				present(nil)
			end
			prompts[owned.id] = nil
		end
	end

	local unbind = host.bind(action, function(down: boolean)
		if down then
			trigger()
		else
			release()
		end
	end)

	local function dispose()
		if disposed then
			return
		end
		present(nil)
		disposed = true
		pressed = false
		table.clear(prompts)
		unbind()
	end

	return table.freeze({
		register = register,
		update = update,
		trigger = trigger,
		release = release,
		winner = function(): string?
			return winner
		end,
		holding = function(): string?
			return if hold ~= nil then hold.id else nil
		end,
		dispose = dispose,
	})
end

return table.freeze(Prompts)
