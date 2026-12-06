--!strict

export type HitClass = "light" | "heavy" | "finisher"
export type Durations = { read light: number, read heavy: number, read finisher: number }
export type Host<B, T> = {
	clock: () -> number,
	connect: (() -> ()) -> () -> (),
	tracks: (B) -> { T },
	speed: (T) -> number,
	adjust: (T, number) -> (),
	playing: (T) -> boolean,
}
export type Pause<B> = {
	read hit: (class: HitClass, bodies: { B }) -> number,
	read release: () -> (),
	read held: () -> number,
}
export type Rgb = { read r: number, read g: number, read b: number }
export type FlashStyle = { color: Rgb?, fill: number?, seconds: number?, linger: number? }
export type FlashHost<N, H> = {
	present: (N) -> boolean,
	mount: (N, Rgb, number) -> (H?, () -> ()),
	fade: (H, number) -> (),
	schedule: (number, () -> ()) -> (),
}

type Held<T> = { track: T, speed: number, releaseAt: number }

local HitPause = {}

HitPause.DEFAULT_DURATIONS = table.freeze({ light = 0.05, heavy = 0.095, finisher = 0.13 })
HitPause.DEFAULT_FLASH = table.freeze({
	color = table.freeze({ r = 1, g = 1, b = 1 }),
	fill = 0.4,
	seconds = 0.09,
	linger = 0.02,
})

function HitPause.classify(heavy: boolean, finisher: boolean): HitClass
	if finisher then
		return "finisher"
	end
	return if heavy then "heavy" else "light"
end

function HitPause.create<B, T>(host: Host<B, T>, durations: Durations?): Pause<B>
	local chosen: Durations = durations or HitPause.DEFAULT_DURATIONS
	assert(chosen.light >= 0 and chosen.heavy >= 0 and chosen.finisher >= 0)
	local order: { Held<T> } = {}
	local index: { [T]: Held<T> } = {}
	local disconnect: (() -> ())? = nil

	local function restore(entry: Held<T>)
		index[entry.track] = nil
		if host.playing(entry.track) then
			host.adjust(entry.track, entry.speed)
		end
	end

	local function stop()
		local current = disconnect
		disconnect = nil
		if current ~= nil then
			current()
		end
	end

	local function step()
		local now = host.clock()
		local kept: { Held<T> } = {}
		local due: { Held<T> } = {}
		for _, entry in order do
			table.insert(if now >= entry.releaseAt then due else kept, entry)
		end
		order = kept
		for _, entry in due do
			restore(entry)
		end
		if #order == 0 then
			stop()
		end
	end

	local function hit(class: HitClass, bodies: { B }): number
		local seconds = if class == "finisher"
			then chosen.finisher
			elseif class == "heavy" then chosen.heavy
			else chosen.light
		local releaseAt = host.clock() + seconds
		for _, body in bodies do
			for _, track in host.tracks(body) do
				local entry = index[track]
				if entry ~= nil then
					entry.releaseAt = math.max(entry.releaseAt, releaseAt)
				else
					entry = { track = track, speed = host.speed(track), releaseAt = releaseAt }
					index[track] = entry
					table.insert(order, entry)
					host.adjust(track, 0)
				end
			end
		end
		if #order > 0 and disconnect == nil then
			disconnect = host.connect(step)
		end
		return seconds
	end

	local function release()
		local all = order
		order = {}
		for _, entry in all do
			restore(entry)
		end
		stop()
	end

	local function held(): number
		return #order
	end

	return table.freeze({ hit = hit, release = release, held = held })
end

function HitPause.flasher<N, H>(host: FlashHost<N, H>, style: FlashStyle?): (target: N) -> boolean
	local given: FlashStyle = style or {}
	local color = given.color or HitPause.DEFAULT_FLASH.color
	local fill = given.fill or HitPause.DEFAULT_FLASH.fill
	local seconds = given.seconds or HitPause.DEFAULT_FLASH.seconds
	local linger = given.linger or HitPause.DEFAULT_FLASH.linger
	assert(fill >= 0 and fill <= 1 and seconds >= 0 and linger >= 0)
	return function(target: N): boolean
		if host.present(target) then
			return false
		end
		local handle, dispose = host.mount(target, color, fill)
		if handle == nil then
			dispose()
			return false
		end
		host.fade(handle, seconds)
		host.schedule(seconds + linger, dispose)
		return true
	end
end

return table.freeze(HitPause)
