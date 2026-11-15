--!strict
-- Node height audit (T71), Studio only, off by default. Turn on with Config.Dev.NodeAudit = true or by setting
-- the Workspace attribute Config.Dev.NodeAuditAttribute ("NodeAudit") to true, also mid-session.
-- For every live node of every area it prints: area id, node id, anchor position, rest Y (RestY attribute),
-- ZoneUtil.groundY at that X/Z and the piece kind that won (Slab / Ramp / Quad / Island / SeaFloor), the Y of a
-- downward ray against the built map only (Geometry.root: zone pieces, hub, decor; CanCollide parts; nodes live
-- in Workspace.Nodes, players and the client-only water are never in that folder) and the deltas:
--   delta  = visual bottom at rest (RestY - nodeHalfHeight) - ray Y   (by design = Config.Spawn.LiftMargin)
--   ground = ZoneUtil.groundY - ray Y                                  (0 where helper and map agree)
--   sink   = highest hit of the footprint ring (SpawnService.footprint at ZoneUtil.nodeFootRadius, T72) - visual
--            bottom (positive = buried; by design -LiftMargin), printed with the instance that ring hit was on
-- SINK flags sink > Config.Dev.NodeAuditTolerance; the summary reports the worst sink overall and per zone.
-- NOTE (T86): the audit has no separate on-decor flag; the ring comes from SpawnService.footprint, whose decor rule
-- (onDecor) already treats Config.World.SpawnSurfaceTag parts (Terraces mesa tops without coral) as ground, so a
-- node resting on such a top is judged like one on a map piece. No duplicate decor logic lives here.
-- A node is FLAGGED when |bottom - rest surface - LiftMargin| > Config.Dev.NodeAuditTolerance (DELTA, rest surface =
-- the ring maximum), on SINK, when the ray hits nothing (MISS), or when a
-- non-rising node's anchor is off its RestY (MOVED: a writer bypassed SpawnService). Runs once after the world
-- is built and again after every tide group / spring change, each run starting with the summary (counts per
-- zone, worst delta). Changes nothing in the world.
local RunService = game:GetService("RunService")

-- Gate first: outside Studio nothing else runs (no WaitForChild, no require).
if not RunService:IsStudio() then
	return
end

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local D = Config.Dev

local function enabled(): boolean
	return D.NodeAudit == true or Workspace:GetAttribute(D.NodeAuditAttribute) == true
end

-- Off by default: sleep on the attribute signal (no polling, no further require) until someone turns it on.
while not enabled() do
	Workspace:GetAttributeChangedSignal(D.NodeAuditAttribute):Wait()
end

local WorldClock = require(Shared:WaitForChild("WorldClock"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))
local ServerRoot = script.Parent.Parent
local World = ServerRoot:WaitForChild("World")
local Geometry = require(World:WaitForChild("Geometry"))
local ZoneBuilder = require(World:WaitForChild("ZoneBuilder"))
local SpawnService = require(ServerRoot:WaitForChild("Services"):WaitForChild("SpawnService"))

type Node = SpawnService.Node

local LOG_PREFIX = "[NodeAudit]"
local KIND_BUBBLE = "Bubble"
local NONE = "-"

local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Include
params.RespectCanCollide = true

local function fmt(n: number): string
	return string.format("%.2f", n)
end

local function vec(v: Vector3): string
	return `({fmt(v.X)}, {fmt(v.Y)}, {fmt(v.Z)})`
end

-- Worst sink starts at -inf (no node measured yet).
local function sinkLabel(n: number): string
	return if n == -math.huge then NONE else fmt(n)
end

local function tideLabel(): string
	local now = WorldClock.now()
	local low = WorldClock.tide(now).Group == "Low"
	local spring = WorldClock.springActive(now)
	if low then
		return if spring then "spring low" else "normal low"
	end
	return if spring then "high (spring)" else "high"
end

type ZoneStats = {
	Count: number,
	Flagged: number,
	Worst: number,
	WorstAt: string,
	WorstSink: number,
	WorstSinkAt: string,
}

local function audit(reason: string)
	local S = Config.Spawn
	local W = Config.World
	local tolerance = D.NodeAuditTolerance
	local floor = W.SeaFloor.Top - W.SeaFloor.Thickness - S.RayEndDepth
	params.FilterDescendantsInstances = { Geometry.root() }

	local lines: { { Flagged: boolean, Text: string } } = {}
	local stats: { { Id: string, Stats: ZoneStats } } = {}
	local total, flaggedTotal, misses = 0, 0, 0
	local worst, worstAt = 0, NONE
	local worstSink, worstSinkAt = -math.huge, NONE

	for _, zone in Config.Zones do
		local zs: ZoneStats =
			{ Count = 0, Flagged = 0, Worst = 0, WorstAt = NONE, WorstSink = -math.huge, WorstSinkAt = NONE }
		table.insert(stats, { Id = zone.Id, Stats = zs })
		local nodes: { Node } = SpawnService.nodesInZone(zone.Id)
		table.sort(nodes, function(a: Node, b: Node): boolean
			return a.Id < b.Id
		end)
		for _, node in nodes do
			local position = node.Part.Position
			local rest = SpawnService.restOf(node)
			local bottom = rest - ZoneUtil.nodeHalfHeight(node.Kind)
			local groundY, _, piece = ZoneUtil.groundPiece(position.X, position.Z)
			local top = math.max(groundY, position.Y) + S.RayStartHeight
			local hit = Workspace:Raycast(Vector3.new(position.X, top, position.Z), Vector3.new(0, floor - top, 0), params)
			local id = `{zone.Id}/{node.Area.Id}#{node.Id}`
			local flags: { string } = {}
			local rayText, deltaText, groundText, hitText = NONE, NONE, NONE, NONE
			-- Footprint ring (T72): the spawner's own sampling at the kind's foot radius.
			local fp = SpawnService.footprint(position.X, position.Z, ZoneUtil.nodeFootRadius(node.Kind))
			local ringY = fp.MaxY
			local ringHit = fp.MaxHit
			local sinkText, ringText = NONE, NONE
			if ringY and ringHit then
				local sink = ringY - bottom
				sinkText = fmt(sink)
				ringText = `{fmt(ringY)} on {ringHit.Instance:GetFullName()}`
				if sink > tolerance then
					table.insert(flags, "SINK")
				end
				if sink > zs.WorstSink then
					zs.WorstSink, zs.WorstSinkAt = sink, id
				end
				if sink > worstSink then
					worstSink, worstSinkAt = sink, id
				end
			end
			if hit then
				local rayY = hit.Position.Y
				local delta = bottom - rayY
				-- Deviation from the designed gap: the bottom rests LiftMargin above the rest surface, so a buried
				-- node and a floating node by the same amount are judged symmetrically.
				-- NOTE (T72): the rest surface is now the highest footprint ring hit, not the centre ray; on a
				-- legal slope (<= MaxSlopeDeg) the two differ by up to R*tan(MaxSlopeDeg), so DELTA is judged
				-- against the ring maximum when the ring hit anything ('delta' still prints the centre gap).
				local restSurface = ringY or rayY
				local deviation = math.abs(bottom - restSurface - S.LiftMargin)
				rayText, deltaText, groundText = fmt(rayY), fmt(delta), fmt(groundY - rayY)
				hitText = hit.Instance:GetFullName()
				if deviation > tolerance then
					table.insert(flags, "DELTA")
				end
				if deviation > zs.Worst then
					zs.Worst, zs.WorstAt = deviation, id
				end
				if deviation > worst then
					worst, worstAt = deviation, id
				end
			else
				misses += 1
				table.insert(flags, "MISS")
			end
			if node.Kind ~= KIND_BUBBLE and math.abs(position.Y - rest) > D.NodeAuditMoveEpsilon then
				table.insert(flags, "MOVED")
			end
			local flagged = #flags > 0
			zs.Count += 1
			total += 1
			if flagged then
				zs.Flagged += 1
				flaggedTotal += 1
			end
			table.insert(lines, {
				Flagged = flagged,
				Text = `{if flagged then "FLAG " .. table.concat(flags, ",") .. " " else ""}{id} {node.Kind} `
					.. `anchor {vec(position)} restY {fmt(rest)} bottom {fmt(bottom)} | groundY {fmt(groundY)} `
					.. `[{piece}] | rayY {rayText} on {hitText} | delta {deltaText} ground {groundText} `
				.. `| ringMaxY {ringText} sink {sinkText}`,
			})
		end
	end

	-- Summary first (T71): one block per run, then the per-node lines.
	print(
		`{LOG_PREFIX} {reason}, tide {tideLabel()}: {total} nodes, {flaggedTotal} flagged, {misses} ray misses, `
			.. `worst |delta - LiftMargin| {fmt(worst)} at {worstAt} (expected delta = LiftMargin {fmt(S.LiftMargin)}, `
			.. `tolerance {fmt(tolerance)}), worst sink {sinkLabel(worstSink)} at {worstSinkAt} `
			.. `-> {if flaggedTotal == 0 then "PASS" else "FAIL"}`
	)
	for _, entry in stats do
		local zs = entry.Stats
		print(
			`{LOG_PREFIX}   {entry.Id}: {zs.Count} nodes, {zs.Flagged} flagged, `
				.. `worst |delta - LiftMargin| {fmt(zs.Worst)} at {zs.WorstAt}, `
				.. `worst sink {sinkLabel(zs.WorstSink)} at {zs.WorstSinkAt}`
		)
	end
	-- Gentle spawn counters (T87): near-player vs fallback (randomPoint) spawns per Bubble area since server start.
	local near = SpawnService.nearSpawnStats()
	local keys: { string } = {}
	for key in near do
		table.insert(keys, key)
	end
	table.sort(keys)
	for _, key in keys do
		local ns = near[key]
		print(`{LOG_PREFIX}   gentle spawn {key}: {ns.Near} near player, {ns.Fallback} fallback`)
	end
	for _, line in lines do
		if line.Flagged then
			warn(`{LOG_PREFIX} {line.Text}`)
		else
			print(`{LOG_PREFIX} {line.Text}`)
		end
	end
end

-- One pending run at a time, NodeAuditDelay after the trigger so the areas have (re)spawned their nodes.
local pending = false
local function schedule(reason: string)
	if pending then
		return
	end
	pending = true
	task.delay(D.NodeAuditDelay, function()
		pending = false
		if not enabled() then
			return
		end
		local ok, err = pcall(audit, reason)
		if not ok then
			warn(`{LOG_PREFIX} audit failed: {tostring(err)}`)
		end
	end)
end

-- Re-enabling mid-session runs again right away (after the delay).
Workspace:GetAttributeChangedSignal(D.NodeAuditAttribute):Connect(function()
	if enabled() then
		schedule("enabled")
	end
end)

if not ZoneBuilder.waitBuilt(Config.Spawn.WorldWaitTimeout) then
	warn(`{LOG_PREFIX} world not built after {Config.Spawn.WorldWaitTimeout}s; auditing anyway`)
end
schedule("world built")

local lastTide = tideLabel()
while true do
	task.wait(D.NodeAuditPoll)
	local tide = tideLabel()
	if tide ~= lastTide then
		lastTide = tide
		schedule(`tide -> {tide}`)
	end
end
