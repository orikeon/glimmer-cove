--!strict
-- Server-side game event bus (GDD 12.3, events in 12.8). Listeners run synchronously, each isolated in pcall.

export type Listener = (player: Player, event: string, amount: number, ctx: { [string]: any }?) -> ()

local Bus = {}

local listeners: { Listener } = {}

function Bus.on(fn: Listener)
	table.insert(listeners, fn)
end

function Bus.fire(player: Player, event: string, amount: number, ctx: { [string]: any }?)
	for _, fn in listeners do
		local ok, err = pcall(fn, player, event, amount, ctx)
		if not ok then
			warn(`[Bus] listener error on "{event}": {tostring(err)}`)
		end
	end
end

return Bus
