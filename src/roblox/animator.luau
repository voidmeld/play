--!strict

export type Phase = "anticipation" | "hold" | "contact" | "recovery" | "done"
export type Host<C, T> = {
	load: (C) -> T?,
	play: (T, number) -> (),
	stop: (T, number) -> (),
	setSpeed: (T, number) -> (),
	setTime: (T, number) -> (),
	length: (T) -> number,
	destroy: (T) -> (),
}
export type Config<C, T> = {
	host: Host<C, T>,
	gaits: { [string]: C },
	actions: { [string]: C },
	fade: number?,
	actionFade: number?,
	report: ((reason: string, name: string) -> ())?,
}
export type Animator = {
	read locomotion: (gait: string) -> boolean,
	read action: (actionId: string, phase: Phase, position: number, speed: number?) -> boolean,
	read stopAll: () -> (),
	read dispose: () -> (),
	read loaded: () -> number,
}

local Animator = {}

Animator.DEFAULT_FADE = 0.2
Animator.DEFAULT_ACTION_FADE = 0.1

function Animator.create<C, T>(config: Config<C, T>): Animator
	local host = config.host
	local gaits = table.clone(config.gaits)
	local actions = table.clone(config.actions)
	local fade = config.fade or Animator.DEFAULT_FADE
	local actionFade = config.actionFade or Animator.DEFAULT_ACTION_FADE
	assert(fade >= 0 and actionFade >= 0, "animator_fade_must_not_be_negative")
	local report = config.report
	local tracks: { [C]: T } = {}
	local order: { T } = {}
	local failed: { [C]: boolean } = {}
	local reported: { [string]: boolean } = {}
	local disposed = false
	local gait: string? = nil
	local gaitTrack: T? = nil
	local gaitShown = false
	local actionId: string? = nil
	local actionTrack: T? = nil
	local actionPhase: Phase? = nil
	local actionSpeed = 0
	local actionTime = 0

	local function tell(reason: string, name: string)
		local key = reason .. ":" .. name
		if reported[key] then
			return
		end
		reported[key] = true
		if report ~= nil then
			report(reason, name)
		end
	end

	local function resolve(clips: { [string]: C }, name: string): T?
		local clip = clips[name]
		if clip == nil then
			tell("clip_missing", name)
			return nil
		end
		local cached = tracks[clip]
		if cached ~= nil then
			return cached
		end
		if failed[clip] then
			return nil
		end
		local track = host.load(clip)
		if track == nil then
			failed[clip] = true
			tell("load_failed", name)
			return nil
		end
		tracks[clip] = track
		table.insert(order, track)
		return track
	end

	local function locomotion(name: string): boolean
		if disposed then
			return false
		end
		if name == gait then
			return gaitShown
		end
		gait = name
		local track = resolve(gaits, name)
		gaitShown = track ~= nil
		if track == nil then
			return false
		end
		local previous = gaitTrack
		if previous == track then
			return true
		end
		if previous ~= nil then
			host.stop(previous, fade)
		end
		gaitTrack = track
		host.play(track, fade)
		return true
	end

	local function within(track: T, position: number): number
		local length = host.length(track)
		return if length > 0 then math.clamp(position, 0, length) else math.max(0, position)
	end

	local function finish()
		local track = actionTrack
		actionId, actionTrack, actionPhase = nil, nil, nil
		if track ~= nil then
			host.stop(track, actionFade)
		end
	end

	local function action(id: string, phase: Phase, position: number, speed: number?): boolean
		if disposed then
			return false
		end
		if phase == "done" then
			if id == actionId then
				finish()
			end
			return false
		end
		local wanted = if phase == "hold" then 0 else (speed or 0)
		local track = actionTrack
		if id ~= actionId or track == nil then
			if id == actionId then
				return false
			end
			finish()
			actionId = id
			local started = resolve(actions, id)
			if started == nil then
				return false
			end
			actionTrack, actionPhase, actionSpeed = started, phase, wanted
			actionTime = within(started, position)
			host.play(started, actionFade)
			host.setSpeed(started, wanted)
			host.setTime(started, actionTime)
			return true
		end
		local at = within(track, position)
		local resync = phase ~= actionPhase or wanted ~= actionSpeed
		actionPhase = phase
		if wanted ~= actionSpeed then
			actionSpeed = wanted
			host.setSpeed(track, wanted)
		end
		if resync or (wanted == 0 and at ~= actionTime) then
			host.setTime(track, at)
		end
		actionTime = at
		return true
	end

	local function stopAll()
		if disposed then
			return
		end
		local moving = gaitTrack
		gait, gaitTrack, gaitShown = nil, nil, false
		if moving ~= nil then
			host.stop(moving, fade)
		end
		finish()
	end

	local function dispose()
		if disposed then
			return
		end
		local moving, acting = gaitTrack, actionTrack
		disposed = true
		gait, gaitTrack, gaitShown = nil, nil, false
		actionId, actionTrack, actionPhase = nil, nil, nil
		if moving ~= nil then
			host.stop(moving, 0)
		end
		if acting ~= nil and acting ~= moving then
			host.stop(acting, 0)
		end
		local owned = order
		order = {}
		table.clear(tracks)
		for _, track in owned do
			host.destroy(track)
		end
	end

	local function loaded(): number
		return #order
	end

	return table.freeze({
		locomotion = locomotion,
		action = action,
		stopAll = stopAll,
		dispose = dispose,
		loaded = loaded,
	})
end

return table.freeze(Animator)
