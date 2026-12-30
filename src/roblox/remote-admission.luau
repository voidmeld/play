--!strict
--!native

local Bucket = require("../core/net/internal/bucket")
local Events = require("./remote-events")
local Lanes = require("./internal/admission-lanes")
local Payload = require("../core/net/payload")
local RateLimit = require("../core/net/rate-limit")
local Read = require("../core/internal/read")
local Result = require("../kernel/result")
local Value = require("../kernel/value")

export type Handler<P> = (P, Payload.Arguments) -> ()
export type InvokeHandler<P> = (P, ...unknown) -> ...unknown
export type Refusal<P> = {
	read player: P,
	read handler: Handler<P> | InvokeHandler<P>,
	read handlerId: number,
	read channel: string,
	read reason: string,
	read payloadSize: number,
}
export type Options<P> = {
	lane: RateLimit.Config?,
	cost: (number | ((P, ...unknown) -> number))?,
	refused: ((P, string) -> ())?,
	refusedRecord: ((Refusal<P>) -> ())?,
	refusedArgs: InvokeHandler<P>?,
}
export type Invoker<P> = { read call: (P, ...unknown) -> ...unknown, read remove: () -> () }
export type Lane<P> = { read admit: (P, ...unknown) -> boolean, read remove: () -> () }
export type Dispatch = { accepted: number, refused: number, reason: string? }
export type Dependencies<E, P> = {
	clock: () -> number,
	keyFor: (P) -> string,
	budget: (string) -> RateLimit.Config,
	payload: Payload.Config?,
	decode: ((...unknown) -> Result.Result<Payload.Arguments>)?,
	maxChannels: number?,
	maxHandlers: number?,
	maxKeys: number?,
	maxText: number?,
	refusalWindow: number?,
	noticePolicy: ("window" | "streak")?,
	retainBudgets: boolean?,
	spawn: ((() -> ()) -> ())?,
	connect: (E, (P, ...unknown) -> ()) -> () -> (),
	own: (() -> ()) -> (),
	notify: (string, P, string) -> (),
}
type Entry<P> = {
	id: number,
	handler: Handler<P>,
	original: Handler<P> | InvokeHandler<P>,
	invoke: InvokeHandler<P>?,
	options: Options<P>,
	laneNotice: string,
	costNotice: string,
	active: boolean,
}
type Sender = Lanes.Sender
type Channel<P> = {
	budget: RateLimit.Config,
	references: number,
	entries: { Entry<P> },
	senders: { [string]: Sender },
	senderCount: number,
	busy: { [string]: boolean },
	notices: { [string]: number? },
	refusing: boolean,
}

local function new<E, P>(deps: Dependencies<E, P>)
	local maxChannels, maxHandlers = deps.maxChannels or math.huge, deps.maxHandlers or math.huge
	local maxKeys, maxText = deps.maxKeys or math.huge, deps.maxText or math.huge
	for _, limit in { deps.maxChannels, deps.maxHandlers, deps.maxKeys, deps.maxText } do
		assert(Value.whole(limit, 1, 1000000) ~= nil, "invalid admission bound")
	end
	local refusalWindow = deps.refusalWindow or 1
	assert(Value.finite(refusalWindow) and refusalWindow > 0, "invalid refusal window")
	assert(
		deps.noticePolicy == nil or deps.noticePolicy == "window" or deps.noticePolicy == "streak",
		"invalid notice policy"
	)
	local payload = if deps.payload ~= nil then Payload.create(deps.payload) else nil
	local maxArguments = if deps.payload ~= nil and deps.decode == nil
		then deps.payload.bounds.maxArguments
		else math.huge
	local function decode(...: unknown): Result.Result<Payload.Arguments>
		if deps.decode ~= nil then
			return deps.decode(...)
		end
		assert(payload ~= nil, "payload decoder required")
		return payload.decode(...)
	end
	assert(payload ~= nil or deps.decode ~= nil, "payload decoder required")
	local channels: { [string]: Channel<P> } = {}
	local releases: { [() -> ()]: boolean } = {}
	local nextId = 0
	local invokers: { [string]: boolean } = {}
	local disposed = false
	local function own(release: () -> ())
		releases[release] = true
		local ok, problem = pcall(deps.own, function()
			releases[release] = nil
			release()
		end)
		if not ok then
			releases[release] = nil
			release()
			error(problem, 0)
		end
	end
	local function served(name: string): number
		local channel = channels[name]
		return if channel ~= nil then #channel.entries else 0
	end
	local function ignore(_player: P, _args: Payload.Arguments) end
	local function add(
		name: string,
		handler: Handler<P>,
		supplied: Options<P>?,
		invoke: InvokeHandler<P>?,
		standalone: boolean?
	): (() -> (), Entry<P>, Channel<P>)
		assert(not disposed and Value.opaque(name, maxText) ~= nil, "channel_invalid")
		assert(standalone or not invokers[name], "invoke_already_registered")
		local channel = channels[name]
		assert(invoke == nil or channel == nil or #channel.entries == 0, "channel_already_registered")
		if channel == nil then
			assert(Read.count(channels) < maxChannels, "channels_full")
			local budget = table.clone(deps.budget(name))
			assert(Lanes.validBudget(budget), "budget_invalid")
			channel = {
				budget = budget,
				references = 0,
				entries = {},
				senders = {},
				senderCount = 0,
				busy = {},
				notices = {},
				refusing = false,
			}
		end
		assert(channel.references < maxHandlers, "handlers_full")
		local options: Options<P> = if supplied ~= nil then table.clone(supplied) else {}
		Lanes.adopt(options, channel.budget)
		nextId += 1
		local entry: Entry<P> = {
			id = nextId,
			handler = handler,
			original = handler,
			invoke = invoke,
			options = options,
			laneNotice = "lane:" .. nextId,
			costNotice = "cost:" .. nextId,
			active = true,
		}
		if invoke ~= nil then
			entry.original = invoke
			invokers[name] = true
		end
		channels[name] = channel
		channel.references += 1
		if not standalone then
			channel.entries = table.clone(channel.entries)
			table.insert(channel.entries, entry)
		end
		local function remove(): ()
			if not entry.active then
				return
			end
			entry.active = false
			channel.references -= 1
			if entry.invoke ~= nil then
				invokers[name] = nil
			end
			local index = table.find(channel.entries, entry)
			if index ~= nil then
				channel.entries = table.clone(channel.entries)
				table.remove(channel.entries, index)
			end
			for _, sender in channel.senders do
				sender.lanes[entry.id] = nil
			end
			if channel.references == 0 and channels[name] == channel and not deps.retainBudgets then
				channels[name] = nil
			end
		end
		return remove, entry, channel
	end
	local function register(name: string, handler: Handler<P>, supplied: Options<P>?): () -> ()
		local remove = add(name, handler, supplied, nil, nil)
		return remove
	end
	local function registerRaw(name: string, handler: InvokeHandler<P>, options: Options<P>?): () -> ()
		local function run(player: P, args: Payload.Arguments)
			handler(player, table.unpack(args, 1, args.n))
		end
		local remove, entry = add(name, run, options, nil, nil)
		entry.original = handler
		return remove
	end
	local function refuseAt(
		name: string,
		player: P,
		entries: { Entry<P> },
		reason: string,
		args: Payload.Arguments,
		now: number,
		notices: Lanes.Notices
	): Payload.Arguments?
		if notices.refusing then
			return nil
		end
		notices.refusing = true
		local response: Payload.Arguments? = nil
		for _, entry in entries do
			if entry.options.refused ~= nil then
				pcall(entry.options.refused, player, reason)
			end
			if entry.options.refusedRecord ~= nil then
				pcall(
					entry.options.refusedRecord,
					table.freeze({
						player = player,
						handler = entry.original,
						handlerId = entry.id,
						channel = name,
						reason = reason,
						payloadSize = args.n,
					})
				)
			end
			local refusedArgs = entry.options.refusedArgs
			if refusedArgs ~= nil then
				local ok, returned = pcall(function(): Payload.Arguments?
					local function run(): Payload.Arguments
						return table.pack(refusedArgs(player, table.unpack(args, 1, args.n)))
					end
					if deps.spawn ~= nil and entry.invoke == nil then
						deps.spawn(function()
							run()
						end)
						return nil
					end
					return run()
				end)
				if ok then
					response = returned
				end
			end
		end
		local noticeKey = if deps.noticePolicy ~= "streak" or #entries ~= 1
			then reason
			elseif reason == "lane_limited" then entries[1].laneNotice
			elseif reason == "cost_invalid" then entries[1].costNotice
			else reason
		local last = notices.notices[noticeKey]
		if last == nil or (deps.noticePolicy ~= "streak" and now - last >= refusalWindow) then
			notices.notices[noticeKey] = now
			pcall(deps.notify, name, player, reason)
		end
		notices.refusing = false
		return response
	end
	local function laneRefusal(
		sender: Sender,
		entry: Entry<P>,
		player: P,
		args: Payload.Arguments,
		now: number
	): string?
		local lane = entry.options.lane
		if lane == nil then
			return nil
		end
		local refusal = Lanes.spend(sender, entry.id, lane, entry.options.cost, player, args, now)
		if refusal == nil and deps.noticePolicy == "streak" then
			sender.notices[entry.laneNotice] = nil
			sender.notices[entry.costNotice] = nil
		end
		return refusal
	end
	local function lane(name: string, options: Options<P>?): Lane<P>
		local remove, entry, channel = add(name, ignore, options, nil, true)
		local function admit(player: P, ...: unknown): boolean
			if disposed or not entry.active then
				return false
			end
			local key, now = deps.keyFor(player), deps.clock()
			local args = table.pack(...)
			local timed = Value.finite(now)
			local keyed = Value.opaque(key, maxText) ~= nil
			local sender = if timed and keyed then Lanes.senderFor(channel, key, now, maxKeys) else nil
			local bucket = if sender ~= nil then sender.lanes[entry.id] else nil
			local reason: string? = if not timed or (bucket ~= nil and now < bucket.lastRefill)
				then "clock_invalid"
				elseif not keyed then "key_invalid"
				elseif sender == nil then "senders_full"
				else laneRefusal(sender, entry, player, args, now)
			if reason ~= nil then
				refuseAt(name, player, { entry }, reason, args, if timed then now else 0, sender or channel)
			end
			return reason == nil
		end
		own(remove)
		return table.freeze({ admit = admit, remove = remove })
	end
	local function handle(entry: Entry<P>, player: P, args: Payload.Arguments): Payload.Arguments?
		local invoke = entry.invoke
		if invoke ~= nil then
			return table.pack(invoke(player, table.unpack(args, 1, args.n)))
		end
		if deps.spawn ~= nil then
			deps.spawn(function()
				entry.handler(player, args)
			end)
		else
			entry.handler(player, args)
		end
		return nil
	end
	local function serveEntries(
		name: string,
		channel: Channel<P>,
		key: string,
		sender: Sender,
		entries: { Entry<P> },
		player: P,
		args: Payload.Arguments,
		now: number
	): (Dispatch?, Payload.Arguments?)
		local decoded = if args.n <= maxArguments then decode(table.unpack(args, 1, args.n)) else nil
		if decoded == nil or not decoded.ok then
			return nil, nil
		end
		local value = decoded.value
		local response: Payload.Arguments? = nil
		local accepted, refused = 0, 0
		for _, entry in entries do
			if disposed or channels[name] ~= channel or channel.senders[key] ~= sender then
				break
			end
			if not entry.active then
				continue
			end
			local refusal = laneRefusal(sender, entry, player, value, now)
			if refusal == nil then
				local handled, reply = pcall(handle, entry, player, value)
				if handled then
					accepted += 1
					response = reply or response
					continue
				end
			end
			refused += 1
			response = refuseAt(name, player, { entry }, refusal or "handler_failed", args, now, sender) or response
		end
		return { accepted = accepted, refused = refused }, response
	end
	local function dispatch(name: string, player: P, ...: unknown): (Dispatch, Payload.Arguments?, boolean)
		local channel = channels[name]
		if disposed or channel == nil then
			return { accepted = 0, refused = 0, reason = "channel_missing" }, nil, false
		end
		local args = table.pack(...)
		local entries = channel.entries
		local now = deps.clock()
		local key = deps.keyFor(player)
		local timed = Value.finite(now)
		local keyed = Value.opaque(key, maxText) ~= nil
		local sender = if timed and keyed then Lanes.senderFor(channel, key, now, maxKeys) else nil
		local reason = if not keyed
			then "key_invalid"
			elseif not timed then "clock_invalid"
			elseif sender == nil then "senders_full"
			elseif channel.busy[key] then "invocation_busy"
			elseif now < sender.bucket.lastRefill then "clock_invalid"
			elseif not Bucket(sender.bucket, channel.budget, now, 1) then "channel_limited"
			else "payload_invalid"
		local admitted = reason == "payload_invalid"
		if sender ~= nil and admitted then
			if deps.noticePolicy == "streak" then
				sender.notices.channel_limited = nil
			end
			channel.busy[key] = true
			local ran, result, response = pcall(serveEntries, name, channel, key, sender, entries, player, args, now)
			if not ran or result ~= nil then
				channel.busy[key] = nil
			end
			if ran and result ~= nil then
				return result, response, true
			end
			if not ran then
				reason = "dispatch_failed"
			end
		end
		local response = refuseAt(name, player, entries, reason, args, if timed then now else 0, sender or channel)
		if reason == "payload_invalid" then
			channel.busy[key] = nil
		end
		return { accepted = 0, refused = #entries, reason = reason }, response, admitted
	end
	local function receive(name: string, player: P, ...: unknown): Dispatch
		return (dispatch(name, player, ...))
	end
	local function dispatchAdmitted(name: string, player: P, ...: unknown): boolean
		local _, _, admitted = dispatch(name, player, ...)
		return admitted
	end
	local function serveInvoke(name: string, handler: InvokeHandler<P>, options: Options<P>?): Invoker<P>
		local remove, entry = add(name, ignore, options, handler, nil)
		local function call(player: P, ...: unknown): ...unknown
			if not entry.active or disposed then
				return nil
			end
			local _, response = dispatch(name, player, ...)
			if response == nil then
				return nil
			end
			return table.unpack(response, 1, response.n)
		end
		own(remove)
		return table.freeze({ call = call, remove = remove })
	end
	local transport = Events.transport({
		register = register,
		served = served,
		connect = deps.connect,
		receive = function(name: string, player: P, ...: unknown)
			receive(name, player, ...)
		end,
		own = function(release: () -> ())
			releases[release] = true
			deps.own(function()
				releases[release] = nil
				release()
			end)
		end,
	})
	local function serve(name: string, event: E, handler: Handler<P>, options: Options<P>?): () -> ()
		local release = transport.serve(name, event, handler, options)
		return function()
			releases[release] = nil
			release()
		end
	end
	local function forget(key: string)
		for _, channel in channels do
			if channel.senders[key] ~= nil then
				channel.senders[key] = nil
				channel.senderCount -= 1
			end
		end
	end
	local function dispose()
		if disposed then
			return
		end
		disposed = true
		for release in releases do
			release()
		end
		table.clear(releases)
		table.clear(channels)
		table.clear(invokers)
	end
	return table.freeze({
		serve = serve,
		register = register,
		registerRaw = registerRaw,
		serveInvoke = serveInvoke,
		lane = lane,
		dispatch = dispatchAdmitted,
		receive = receive,
		forget = forget,
		served = served,
		dispose = dispose,
	})
end

return table.freeze({ new = new })
