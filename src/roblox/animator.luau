--!strict

export type Phase = "anticipation" | "hold" | "contact" | "recovery" | "done"
export type Host<C, T> = {
	load: (C) -> T?,
	play: (T, number) -> (),
	stop: (T, number) -> (),
	setSpeed: (T, number) -> (),
	setTime: (T, number) -> (),
	length: (T) -> number,
	playing: (T) -> boolean,
	destroy: (T) -> (),
	clock: () -> number,
}
export type Config<C, T> = {
	host: Host<C, T>,
	gaits: { [string]: C },
	actions: { [string]: C },
	fade: number?,
	actionFade: number?,
	retrySeconds: number?,
	loadAttempts: number?,
	report: ((reason: string, name: string) -> ())?,
}
export type Animator = {
	read locomotion: (gait: string) -> boolean,
	read action: (actionId: string, phase: Phase, position: number, speed: number?) -> boolean,
	read stopAll: () -> (),
	read dispose: () -> (),
	read loaded: () -> number,
}
type Failure = { attempts: number, at: number }

local Animator = {}

Animator.DEFAULT_FADE = 0.2
Animator.DEFAULT_ACTION_FADE = 0.1
Animator.DEFAULT_RETRY_SECONDS = 5
Animator.DEFAULT_LOAD_ATTEMPTS = 3

function Animator.create<C, T>(config: Config<C, T>): Animator
	local host = config.host
	local gaits = table.clone(config.gaits)
	local actions = table.clone(config.actions)
	local fade = config.fade or Animator.DEFAULT_FADE
	local actionFade = config.actionFade or Animator.DEFAULT_ACTION_FADE
	local retrySeconds = config.retrySeconds or Animator.DEFAULT_RETRY_SECONDS
	local loadAttempts = config.loadAttempts or Animator.DEFAULT_LOAD_ATTEMPTS
	assert(fade >= 0 and actionFade >= 0, "animator_fade_must_not_be_negative")
	assert(retrySeconds >= 0, "animator_retry_seconds_must_not_be_negative")
	assert(loadAttempts >= 1, "animator_load_attempts_must_be_positive")
	local report = config.report
	local tracks: { [C]: T } = {}
	local order: { T } = {}
	local failures: { [C]: Failure } = {}
	local missing: { [string]: boolean } = {}
	local unloaded: { [string]: boolean } = {}
	local disposed = false
	local gait: string? = nil
	local gaitTrack: T? = nil
	local gaitShown = false
	local actionId: string? = nil
	local actionTrack: T? = nil
	local actionPhase: Phase? = nil
	local actionSpeed = 0
	local actionTime = 0

	local function tell(told: { [string]: boolean }, reason: string, name: string)
		if told[name] then
			return
		end
		told[name] = true
		if report ~= nil then
			report(reason, name)
		end
	end

	local function resolve(clips: { [string]: C }, name: string): T?
		local clip = clips[name]
		if clip == nil then
			tell(missing, "clip_missing", name)
			return nil
		end
		local cached = tracks[clip]
		if cached ~= nil then
			return cached
		end
		local failure = failures[clip]
		if failure ~= nil and (failure.attempts >= loadAttempts or not (host.clock() - failure.at >= retrySeconds)) then
			return nil
		end
		local track = host.load(clip)
		if track == nil then
			failures[clip] = { attempts = if failure ~= nil then failure.attempts + 1 else 1, at = host.clock() }
			tell(unloaded, "load_failed", name)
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
		if name == gait and gaitShown then
			return true
		end
		gait = name
		gaitShown = false
		local track = resolve(gaits, name)
		gaitShown = track ~= nil
		if track == nil then
			return false
		end
		local previous = gaitTrack
		if previous == track then
			return true
		end
		gaitTrack = track
		if previous ~= nil and previous ~= actionTrack then
			host.stop(previous, fade)
		end
		if track ~= actionTrack then
			host.play(track, fade)
		end
		return true
	end

	local function within(length: number, position: number): number
		local from = if position > 0 then position else 0
		return if length > 0 then math.min(from, length) else from
	end

	local function begin(track: T, phase: Phase, wanted: number, at: number)
		actionTrack, actionPhase, actionSpeed, actionTime = track, phase, wanted, at
		host.play(track, actionFade)
		host.setSpeed(track, wanted)
		host.setTime(track, at)
	end

	local function finish()
		local track = actionTrack
		actionId, actionTrack, actionPhase = nil, nil, nil
		if track == nil then
			return
		end
		if track == gaitTrack then
			host.play(track, fade)
		else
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
		if id ~= actionId then
			finish()
			actionId = id
		end
		local track = actionTrack
		if track == nil then
			local started = resolve(actions, id)
			if started == nil then
				return false
			end
			begin(started, phase, wanted, within(host.length(started), position))
			return true
		end
		local length = host.length(track)
		local at = within(length, position)
		local resync = phase ~= actionPhase
			or wanted ~= actionSpeed
			or at < actionTime
			or (wanted == 0 and at ~= actionTime)
		local resting = wanted > 0 and length > 0 and at >= length
		if resync and not resting and not host.playing(track) then
			begin(track, phase, wanted, at)
			return true
		end
		actionPhase, actionTime = phase, at
		if wanted ~= actionSpeed then
			actionSpeed = wanted
			host.setSpeed(track, wanted)
		end
		if resync then
			host.setTime(track, at)
		end
		return true
	end

	local function stopAll()
		if disposed then
			return
		end
		local moving, acting = gaitTrack, actionTrack
		gait, gaitTrack, gaitShown = nil, nil, false
		actionId, actionTrack, actionPhase = nil, nil, nil
		if moving ~= nil then
			host.stop(moving, fade)
		end
		if acting ~= nil and acting ~= moving then
			host.stop(acting, actionFade)
		end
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
