--!strict

local Value = require("../../src/kernel/value")

export type DataStoreKeyInfo = {
	read GetUserIds: (self: DataStoreKeyInfo) -> { number },
	read GetMetadata: (self: DataStoreKeyInfo) -> { [string]: unknown },
}
export type DataStoreGetOptions = { UseCache: boolean }
export type DataStore = {
	read GetAsync: (self: DataStore, key: string, options: DataStoreGetOptions?) -> (unknown, DataStoreKeyInfo?),
	read UpdateAsync: (
		self: DataStore,
		key: string,
		transform: (current: unknown, keyInfo: DataStoreKeyInfo?) -> ...unknown
	) -> (unknown, DataStoreKeyInfo?),
}
export type DataStoreService = { read GetDataStore: (self: DataStoreService, name: string) -> DataStore }
export type HttpService = { read GenerateGUID: (self: HttpService, wrapInCurlyBraces: boolean?) -> string }
export type Signal<T> = { read Connect: (self: Signal<T>, handler: (T) -> ()) -> () }
export type Player = { read UserId: number, Parent: unknown, read Kick: (self: Player, message: string?) -> () }
export type Players = {
	read PlayerAdded: Signal<Player>,
	read PlayerRemoving: Signal<Player>,
	read GetPlayers: (self: Players) -> { Player },
	read GetPlayerByUserId: (self: Players, userId: number) -> Player?,
}
export type DataModel = { read JobId: string, read BindToClose: (self: DataModel, callback: () -> ()) -> () }
export type Instances = { read new: (className: "DataStoreGetOptions") -> DataStoreGetOptions }
export type Task = {
	read spawn: <A...>(run: (A...) -> (), A...) -> (),
	read delay: (seconds: number, run: () -> ()) -> (),
	read wait: (seconds: number?) -> number,
}
export type Server = {
	read Players: Players,
	read game: DataModel,
	read seat: (userId: number) -> Player,
	read join: (userId: number) -> Player,
	read leave: (player: Player) -> (),
	read kicked: (userId: number) -> string?,
	read close: () -> (),
}
export type World = {
	read DataStoreService: DataStoreService,
	read HttpService: HttpService,
	read Instance: Instances,
	read task: Task,
	read server: (jobId: string) -> Server,
	read stored: (key: string) -> Value.Raw?,
	read put: (key: string, value: unknown) -> (),
	read tag: (key: string, userIds: { number }, metadata: { [string]: unknown }) -> (),
	read tagged: (key: string) -> ({ number }, { [string]: unknown }),
	read fail: (requests: number) -> (),
	read slow: (enabled: boolean) -> (),
	read settle: () -> (),
	read advance: (seconds: number) -> (),
	read writes: () -> number,
	read waits: () -> number,
	read uncachedReads: () -> number,
}

type Tags = { userIds: { number }, metadata: { [string]: unknown } }
type Timer = { at: number, run: () -> (), live: boolean }

local function copy(value: unknown): unknown
	local row = Value.raw(value)
	if row == nil then
		return value
	end
	local out: Value.Raw = {}
	for key, item in row do
		out[key] = copy(item)
	end
	return out
end

local function numbers(value: unknown): { number }
	local out: { number } = {}
	for _, item in Value.raw(value) or {} do
		if type(item) == "number" then
			table.insert(out, item)
		end
	end
	return out
end

local function fields(value: unknown): { [string]: unknown }
	local out: { [string]: unknown } = {}
	for key, item in Value.raw(value) or {} do
		if type(key) == "string" then
			out[key] = copy(item)
		end
	end
	return out
end

local function world(): World
	local values: { [string]: unknown } = {}
	local tags: { [string]: Tags } = {}
	local parked: { thread } = {}
	local timers: { Timer } = {}
	local now = 0
	local failing = 0
	local slow = false
	local writes, waits, uncachedReads, guids = 0, 0, 0, 0

	local function resume<A...>(thread: thread, ...: A...)
		local ran, failure = coroutine.resume(thread, ...)
		if not ran then
			error(tostring(failure), 0)
		end
	end

	local function request()
		if slow then
			table.insert(parked, coroutine.running())
			coroutine.yield()
		end
		if failing > 0 then
			failing -= 1
			error("DataStore request was throttled", 0)
		end
	end

	local function settle()
		while true do
			local thread = table.remove(parked, 1)
			if thread == nil then
				break
			end
			resume(thread)
		end
	end

	local dataStore: DataStore = {
		GetAsync = function(_self: DataStore, key: string, options: DataStoreGetOptions?): (unknown, DataStoreKeyInfo?)
			request()
			if options ~= nil and not options.UseCache then
				uncachedReads += 1
			end
			return copy(values[key]), nil
		end,
		UpdateAsync = function(
			_self: DataStore,
			key: string,
			transform: (current: unknown, keyInfo: DataStoreKeyInfo?) -> ...unknown
		): (unknown, DataStoreKeyInfo?)
			request()
			local held = tags[key]
			local info: DataStoreKeyInfo? = nil
			if values[key] ~= nil then
				info = {
					GetUserIds = function(_info: DataStoreKeyInfo): { number }
						return if held ~= nil then table.clone(held.userIds) else {}
					end,
					GetMetadata = function(_info: DataStoreKeyInfo): { [string]: unknown }
						return if held ~= nil then fields(held.metadata) else {}
					end,
				}
			end
			local nextValue, userIds, metadata = transform(copy(values[key]), info)
			if nextValue == nil then
				return nil, nil
			end
			writes += 1
			values[key] = copy(nextValue)
			tags[key] = { userIds = numbers(userIds), metadata = fields(metadata) }
			return copy(nextValue), info
		end,
	}

	local task: Task = {
		spawn = function<A...>(run: (A...) -> (), ...: A...)
			resume(coroutine.create(run), ...)
		end,
		delay = function(seconds: number, run: () -> ())
			table.insert(timers, { at = now + seconds, run = run, live = true })
		end,
		wait = function(seconds: number?): number
			waits += 1
			settle()
			return seconds or 0
		end,
	}

	local function advance(seconds: number)
		local target = now + seconds
		while true do
			local due: Timer? = nil
			for _, timer in timers do
				if timer.live and timer.at <= target and (due == nil or timer.at < due.at) then
					due = timer
				end
			end
			if due == nil then
				break
			end
			due.live = false
			now = due.at
			task.spawn(due.run)
			settle()
		end
		now = target
	end

	local function server(jobId: string): Server
		local present: { Player } = {}
		local kicks: { [number]: string } = {}
		local closers: { () -> () } = {}
		local arrivals: { (Player) -> () } = {}
		local departures: { (Player) -> () } = {}

		local function fire(handlers: { (Player) -> () }, player: Player)
			for _, handler in handlers do
				task.spawn(handler, player)
			end
		end
		local function leave(player: Player)
			local index = table.find(present, player)
			if index == nil then
				return
			end
			table.remove(present, index)
			player.Parent = nil
			fire(departures, player)
		end
		local players: Players = {
			PlayerAdded = {
				Connect = function(_self: Signal<Player>, handler: (Player) -> ())
					table.insert(arrivals, handler)
				end,
			},
			PlayerRemoving = {
				Connect = function(_self: Signal<Player>, handler: (Player) -> ())
					table.insert(departures, handler)
				end,
			},
			GetPlayers = function(_self: Players): { Player }
				return table.clone(present)
			end,
			GetPlayerByUserId = function(_self: Players, userId: number): Player?
				for _, player in present do
					if player.UserId == userId then
						return player
					end
				end
				return nil
			end,
		}
		local function seat(userId: number): Player
			local player: Player = {
				UserId = userId,
				Parent = players,
				Kick = function(self: Player, message: string?)
					kicks[userId] = message or ""
					leave(self)
				end,
			}
			kicks[userId] = nil
			table.insert(present, player)
			return player
		end
		return table.freeze({
			Players = players,
			game = {
				JobId = jobId,
				BindToClose = function(_self: DataModel, callback: () -> ())
					table.insert(closers, callback)
				end,
			},
			seat = seat,
			join = function(userId: number): Player
				local player = seat(userId)
				fire(arrivals, player)
				return player
			end,
			leave = leave,
			kicked = function(userId: number): string?
				return kicks[userId]
			end,
			close = function()
				for _, callback in closers do
					task.spawn(callback)
				end
			end,
		})
	end

	return table.freeze({
		DataStoreService = {
			GetDataStore = function(_self: DataStoreService, name: string): DataStore
				assert(name == "Profiles", "the bootstrap opens the Profiles store")
				return dataStore
			end,
		},
		HttpService = {
			GenerateGUID = function(_self: HttpService, wrapInCurlyBraces: boolean?): string
				assert(wrapInCurlyBraces == false, "a session id has no braces")
				guids += 1
				return "generated-" .. tostring(guids)
			end,
		},
		Instance = {
			new = function(_className: "DataStoreGetOptions"): DataStoreGetOptions
				return { UseCache = true }
			end,
		},
		task = task,
		server = server,
		stored = function(key: string): Value.Raw?
			return Value.raw(copy(values[key]))
		end,
		put = function(key: string, value: unknown)
			values[key] = copy(value)
		end,
		tag = function(key: string, userIds: { number }, metadata: { [string]: unknown })
			tags[key] = { userIds = table.clone(userIds), metadata = fields(metadata) }
		end,
		tagged = function(key: string): ({ number }, { [string]: unknown })
			local held = tags[key]
			if held == nil then
				return {}, {}
			end
			return table.clone(held.userIds), fields(held.metadata)
		end,
		fail = function(requests: number)
			failing = requests
		end,
		slow = function(enabled: boolean)
			slow = enabled
		end,
		settle = settle,
		advance = advance,
		writes = function(): number
			return writes
		end,
		waits = function(): number
			return waits
		end,
		uncachedReads = function(): number
			return uncachedReads
		end,
	})
end

return table.freeze({ world = world })
