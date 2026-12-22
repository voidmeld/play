--!strict

export type Host<T> = {
	available: () -> boolean,
	spawn: (() -> ()) -> (),
	publish: (string, T) -> (),
	subscribe: (string, (unknown) -> ()) -> () -> (),
	warn: (string, string) -> (),
}

local Messaging = {}

function Messaging.native<S, C>(resolve: (
	"MessagingService"
) -> S & {
	read PublishAsync: (S, string, unknown) -> (),
	read SubscribeAsync: (S, string, (unknown) -> ()) -> C & { read Disconnect: (C) -> () },
})
	local function publish(topic: string, payload: unknown)
		local service = resolve("MessagingService")
		service:PublishAsync(topic, payload)
	end
	local function subscribe(topic: string, receive: (unknown) -> ()): () -> ()
		local service = resolve("MessagingService")
		local connection = service:SubscribeAsync(topic, receive)
		local active = true
		return function()
			if active then
				active = false
				connection:Disconnect()
			end
		end
	end
	return table.freeze({ publish = publish, subscribe = subscribe })
end

function Messaging.bind<T>(host: Host<T>, topic: string, decode: (unknown) -> T?)
	local function publish(payload: T)
		if not host.available() then
			host.warn("publish", "messaging_unavailable")
			return
		end
		host.spawn(function()
			local ok, failure = pcall(host.publish, topic, payload)
			if not ok then
				host.warn("publish", tostring(failure))
			end
		end)
	end
	local function subscribe(onNotice: (T) -> ()): (() -> ())?
		if not host.available() then
			host.warn("subscribe", "messaging_unavailable")
			return nil
		end
		local ok, disconnect = pcall(host.subscribe, topic, function(message: unknown)
			local notice = decode(message)
			if notice ~= nil then
				onNotice(notice)
			end
		end)
		if not ok then
			host.warn("subscribe", tostring(disconnect))
			return nil
		end
		return function()
			local disconnected, failure = pcall(disconnect)
			if not disconnected then
				host.warn("unsubscribe", tostring(failure))
			end
		end
	end
	return table.freeze({ publish = publish, subscribe = subscribe })
end

return table.freeze(Messaging)
