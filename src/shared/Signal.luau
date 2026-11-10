--!strict
-- Lightweight signal without BindableEvent. Listeners run in their own thread via task.spawn.

export type Connection = {
	Connected: boolean,
	Disconnect: (self: Connection) -> (),
}

export type Signal = {
	Connect: (self: Signal, fn: (...any) -> ()) -> Connection,
	Once: (self: Signal, fn: (...any) -> ()) -> Connection,
	Fire: (self: Signal, ...any) -> (),
	DisconnectAll: (self: Signal) -> (),
}

type Listener = {
	fn: (...any) -> (),
	connection: Connection,
}

local Signal = {}

function Signal.new(): Signal
	local listeners: { Listener } = {}

	local function remove(listener: Listener)
		local index = table.find(listeners, listener)
		if index then
			table.remove(listeners, index)
		end
	end

	local self = {} :: Signal

	function self.Connect(_: Signal, fn: (...any) -> ()): Connection
		local listener: Listener
		local connection = { Connected = true } :: Connection
		function connection.Disconnect(conn: Connection)
			if not conn.Connected then
				return
			end
			conn.Connected = false
			remove(listener)
		end
		listener = { fn = fn, connection = connection }
		table.insert(listeners, listener)
		return connection
	end

	function self.Once(sig: Signal, fn: (...any) -> ()): Connection
		local connection: Connection
		connection = sig:Connect(function(...: any)
			connection:Disconnect()
			fn(...)
		end)
		return connection
	end

	function self.Fire(_: Signal, ...: any)
		-- Snapshot so listeners may connect/disconnect while firing.
		local snapshot = table.clone(listeners)
		for _, listener in snapshot do
			if listener.connection.Connected then
				task.spawn(listener.fn, ...)
			end
		end
	end

	function self.DisconnectAll(_: Signal)
		for _, listener in table.clone(listeners) do
			listener.connection:Disconnect()
		end
	end

	return self
end

return Signal
