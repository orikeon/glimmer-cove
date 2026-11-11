--!strict
-- Client state store (GDD 12.4, 12.6). Mirrors the server view: StateSync patches merge in,
-- GetState provides the first full snapshot. Listeners fire per key.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

type Listener = (value: any) -> ()

local State = {}

local store: { [string]: any } = {}
local listeners: { [string]: { [number]: Listener } } = {}
local nextListenerId = 0
local isReady = false
local waiting: { thread } = {}
local started = false

local function fire(key: string, value: any)
	local bucket = listeners[key]
	if bucket == nil then
		return
	end
	-- Snapshot so listeners may disconnect while firing; each runs in its own thread.
	for _, fn in table.clone(bucket) do
		task.spawn(fn, value)
	end
end

local function merge(patch: { [any]: any })
	for key, value in patch do
		if type(key) == "string" then
			store[key] = value
			fire(key, value)
		end
	end
end

local function markReady()
	if isReady then
		return
	end
	isReady = true
	local threads = waiting
	waiting = {}
	for _, thread in threads do
		task.spawn(thread)
	end
end

function State.ready()
	if isReady then
		return
	end
	table.insert(waiting, coroutine.running())
	coroutine.yield()
end

function State.isReady(): boolean
	return isReady
end

function State.get(key: string): any
	return store[key]
end

function State.onChanged(key: string, fn: Listener): () -> ()
	nextListenerId += 1
	local id = nextListenerId
	local bucket = listeners[key]
	if bucket == nil then
		bucket = {}
		listeners[key] = bucket
	end
	(bucket :: { [number]: Listener })[id] = fn
	local current = store[key]
	if current ~= nil then
		fn(current)
	end
	return function()
		local b = listeners[key]
		if b then
			b[id] = nil
			if next(b) == nil then
				listeners[key] = nil
			end
		end
	end
end

function State.init()
	store = {}
end

function State.start()
	if started then
		return
	end
	started = true

	-- Connect patches before the first GetState so nothing sent in between is lost.
	Remotes.event("StateSync").OnClientEvent:Connect(function(patch: any)
		if type(patch) == "table" then
			merge(patch)
		end
	end)

	local getState = Remotes.func("GetState")
	task.spawn(function()
		while true do
			local ok, result = pcall(function()
				return getState:InvokeServer()
			end)
			if ok and type(result) == "table" then
				merge(result)
				markReady()
				return
			end
			task.wait(Config.Remote.GetStateRetry)
		end
	end)
end

return State
