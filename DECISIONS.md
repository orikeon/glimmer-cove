# Decisions log

Deliberate, human-approved deviations from GDD.md. The advisor (`python orchestrate.py ask "..."`) treats this file as more authoritative than the GDD.
Format: `- YYYY-MM-DD  area: what changed vs the GDD, and why.`

- 2026-11-11  Lighting (GDD 10): post-processing set to Brightness 2, ExposureCompensation -0.3, Atmosphere Density 0.22, Bloom 0.25/20/1.5 (night 0.4), Saturation 0.1, Contrast 0.1; the original bloom made highlights blow out.
- 2026-11-11  Telemetry (not in the GDD): tasks T51 and T52 add Creator Analytics reporting (onboarding funnel, custom events, pearl economy, panel opens, Store funnel). It never changes gameplay. Planner MODE: LIVEOPS reads `analytics/<date>/summary.md` and proposes tuning, data-only content and instrumentation tasks.

## 2026-11-12: Beach ramp is dry sand
The island ramps (beach ramp to Shell Flats shore Z 50..62, and the island -> Kelp Shallows / Coral Terraces ramps at X +-110..120) use `sand_dry`, not `sand_wet`, so it blends with the dry shore slab on both sides. Wet sand starts only at the shore -> flats ramp (Z 112..124) and below. GDD 5.x table line "flats and ramps sand_wet" is outdated for this one ramp; DECISIONS outranks GDD.

## 2026-11-14: Island ramps take the biome they lead into; grass back ramp behind the plots
- Island ramps and corner patches use the floor style of the zone they lead into: the Kelp Shallows east apron is kelp floor, the Coral Terraces west apron coral stone, and the Mangrove Maze / Sunset Reef bank corners, north aprons and hip patches use mangrove floor / sunset stone. `sand_dry` stays on the beach ramp and on the beach-side triangle (1-3-4) of the SE / SW corner patches, whose apron-side triangle is kelp / coral, so the material border follows the hip ridge.
- The concave seabed corner between Shell Flats and Coral Terraces (X -150..-120, Z 112..142) is coral stone, so the coral / wet-sand border runs along X -120 and Z 142.
- The pit behind the plots (X -110..110, Z -186..-160, sea floor with a rock skirt face) is replaced by a grass back ramp (hub ground style) from the sea floor at Z -186 up to the island top at Z -160 over X -80..80 (31.6 deg). The T64/T68 walk-outs at X +-80..110 are kept and blended into it (their inner edge follows the back ramp).
- Supersedes the 2026-11-12 dry-sand rule for the Kelp / Coral aprons only (it said the island -> Kelp Shallows / Coral Terraces ramps use `sand_dry`); the beach ramp stays dry sand.

## 2026-11-14: Tide direction: water leaves every zone away from the Z -60 ridge (north row -Z, rest +Z)
- Mangrove Maze and Sunset Reef floors (and their tabs) descend north (-Z, TiltRef -146): 4.252 at the Z -60 seam down to 0.953 at Z -186, so on a falling tide the water leaves them towards the north seabed. Kelp Shallows, Coral Terraces, Shell Flats and Glass Flats keep descending +Z. The seam at Z -60 is a ridge (4.252 on both sides, flush): first to dry, last to flood; there is no valley anywhere. Their floor slabs now reach Z -60, so the T64/T68 bank ramp (Z -72..-60) is gone, and the bank corner + north apron along the island side are one apron ramp (Z -160..-60).
- Rule (Config.World.SeawardByZone, MapAudit.tilt): every slab descends in its zone's direction (default +Z); two slabs with different directions may only meet at their high edges (a ridge), never at their low edges (a valley).
- Supersedes T64's one-direction rule (a: every slab descends +Z). T64's aprons / walk-outs (b) stay, as do the T68 / T69 / T74 additions (hip patches, seabed ramps, grass back ramp).

## 2026-11-14: Tide curve: band-weighted eased level (plateau band slower, ramps/depth faster), timing unchanged
- Rising / Falling no longer use smoothstep. `WorldClock.tideLevel` spends phase time per stud of level by weight: 1 inside the plateau band `Config.Tide.Curve` BandBottom -5.3 .. BandTop 4.25 (the lowest / highest zone slab top), OutsideWeight 0.2 more than Blend 0.3 studs outside it (linear in between), on a trapezoid ease (EaseFrac 0.08) so the level still starts and stops softly. Peak waterline speed on the 1.5 deg plateaus drops from 20 to about 13.8 studs/s (Spring 31.5 to about 15.5); kelp/coral crossing about 12.6 s (Spring 11.3 s), shell flats 5.8 s (5.2 s).
- Tide timing (Cycle 600, Low 270, Rise 30, High 270, Fall 30), levels and geometry (PlateauTiltDeg 1.5, Zones) are unchanged; Progress stays time-based, so the HUD tide bar and every Group / Phase reader are unaffected.
- MapAudit.sweep checks every non-Seabed area for peak waterline speed (Audit.TideMaxSpeed 15, Spring 17) and that the band still matches the slab extremes.
- Supersedes the GDD 3.1 smoothstep tide curve. Larger gains need more tilt per zone (zone layout rework), a separate decision.

## 2026-11-14: Ability charges (start 1, max 3), 1/3 cooldown refund per catch in the ability's zone, +1 charge level rewards
- Every ability has charges: it starts with Config.AbilityCharges.Base 1 once unlocked (unlock levels unchanged: Dash 1, Chime 4, Updraft 7), up to Max 3. Charges are fractional: one full effective cooldown (tool CooldownMult included) recharges one charge, and the next charge starts right away. Using the ability spends 1 and needs at least 1.
- Catching a Glim in a zone of the ability's family refunds RefundFraction 1/3 of one charge, which is 1/3 of the full cooldown, not of the time left. It carries into the next charge and is lost when all charges are full. The family is the caught node's zone Family (Bus "Catch" ctx.Family): Dash (Net) <- Shell Flats (incl. its seabed shelf areas), Glass Flats; Chime (Bell) <- Kelp Shallows, Mangrove Maze; Updraft (Wand) <- Coral Terraces, Sunset Reef. The server decides, rate-limited (RefundInterval).
- Charges are saved in the profile (abilityCharges, chargesAt; a missing family means full, so existing players start full). They recharge on the wall clock, offline too. A tool swap keeps progress and only changes the recharge speed. The cooldown no longer resets on rejoin.
- Max charges come from the level (Config.AbilityCharges.Levels), +1 each: 11 Dash, 15 Chime, 17 Updraft, 18 Dash, 19 Chime, 21 Updraft. These were the free levels; nothing existing moved. They are announced through Config.LevelUnlocks, not granted through LevelRewards.
- Not in the GDD (3.7 has a single cooldown per ability). Tasks T80 (charges and refund) and T81 (level rewards).

## 2026-11-14: Kelp zones are a thicket / maze
- Kelp Shallows has 140 kelp stalks, mostly in 20 dense clumps with glades between (a thicket). Mangrove Maze has 170 stalks: 9 tall winding hedges (the maze walls) plus 6 clumps and singles. The layout is pure and seeded (`src/shared/KelpLayout.luau`, Config.World.Kelp), shared by the builder and the spawner.
- Variety comes from the one `kelp_stalk` mesh (no new asset): four proportion shapes (Tall, Standard, Bushy, Sprig; 3.8 to 16.3 studs tall), a lean of up to 9 deg about the foot, random yaw, and a 25% share of untextured stalks tinted in the zone palette (Mangrove Maze uses its own Color / Color2).
- 45% of the non-hedge stalks are low-graphics detail: the client hides them below graphics level 4 (hedges always stay). No kelp casts shadows.
- Glims in Kelp-archetype zones spawn 1.5-4.5 x the stalk's horizontal size from a non-detail stalk 85% of the time (the Lure dart too); otherwise, or when no such spot passes the T72 checks, uniformly as before.
- Part budget +205 (MaxWorldParts 1400 -> 1605).
- Supersedes GDD 8 "45 kelp stalks" and the GDD 8 kelp part budget (200).

## 2026-11-14: Kelp Glims need Chime
- Quick Hands (HoldTime upgrades) and the equipped tool's HoldMult apply only to the families in `Config.Catch.HoldBonusFamilies` (Net: Shell Flats, Glass Flats). Bell-family Lure Glims (Kelp Shallows, Mangrove Maze) always take `Config.Base.HoldTime` 0.9 s. With the ~3.1-stud approach from FleeRadius 12 to the prompt, the best case (WalkMax 40) is 0.08 + 0.9 = 0.98 s, always longer than the 0.6-0.8 s flee window (FleeDelay 0.6 sampled every 0.1 s), so only Chime's charm lets a player catch them. The server checks the prompt hold time (`Config.Lure.HoldCheck`, Tolerance 0.15 s).
- Maxed shell scooping is unchanged: 0.436 s with Quick Hands 10, 0.218 s with Feather Net.
- Supersedes GDD 3.4 Lure row "A fast enough hold time can also beat the 0.6 s" and GDD 4.5 "Quick Hands: hold time x0.93" for Lure nodes.
- Alternative considered: keep Quick Hands everywhere and lower FleeDelay to 0.3 (rejected: halves the shy time for every player, new ones too, and any future hold or speed bonus breaks it again). Switch back by data only: add Bell = true to HoldBonusFamilies.
- The server hold check measures HoldBegan -> trigger (the hold end is kept, not cleared) with a prompt-range timer fallback (`HoldCheck.RangeSlack`); it never relies on the HoldEnded / Triggered order (T85).

## 2026-11-14: Chime makes kelp Glims curious
- Every Lure Glim charmed by a Chime turns to face the player who rang (client visual, CharmTurnSpeed 8 rad/s, towards the ringer's root, else where the Chime rang) and steps up to 4 studs (Config.Lure.Approach.MaxStep) towards the ringer once per Chime, never ending closer than 6 studs (StopDistance) horizontally; no step under 1 stud (MinStep). The server tries the full step, then half of it, through the same spawn checks as a dart (own area, MinSpacing 8, footprint / slope / decor rules, T71/T72 rest height); if neither passes the Glim stays put. The step only ever shortens the distance to the ringer.
- The flee rule after the charm is unchanged.
- Extends GDD 3.7 (Chime charms nodes so they do not flee). Task T84.
- 2026-11-15  Terraces: mesa tops without coral are spawn surfaces (SpawnSurface tag); bubbles keep >= MinRise (10) studs of rise below TopY (T86).
- 2026-11-15  Gentle Coral spawn: most bubbles appear 9-26 studs around players in the zone, max 4 per player, random spawn otherwise (T87).
- 2026-11-15  Zone Respawn applies only after a catch; an unclaimed Bubble pop waits Bubble.ExpireRespawn (1 s) before the area may spawn again (T88).
- 2026-11-15  High tide: water deeper than the character's head (per avatar, Swim.HeadAbove + EnterMargin) floats players at the surface at 0.6 speed instead of Terrain swimming; seabed no longer walkable at high tide (T89/T90).
- 2026-11-15  Floating now starts when the head would be under water (per avatar: HipHeight + root half height + Swim.HeadAbove + EnterMargin, exit below stand height + FloatDepth); Shell Flats and Glass Flats float at high tide (T91).
- 2026-11-15  Distant islands are client-only decor in Workspace.Horizon, built from Parts/meshes, outside the walls, Detail only at graphics >= 4 (T92).
- 2026-11-15  Sailboat and gulls are client decor in Workspace.Horizon: boat position synced by WorldClock (Detail tier, graphics >= 4), gulls only at graphics >= 7 and hidden at night (T93).
- 2026-11-15  Terrain Clouds layer added for the horizon (Cover 0.45, Density 0.4, white), created once by LightingService from Config.Lighting.Clouds (T94).
- 2026-11-15  Horizon islands are meshes (MeshFactory, Far pieces untextured haze colour) that follow the tide level: every static piece's bottom sits Config.Horizon.Sink below WorldClock.tide().Level, so no geometry is ever under the waterline; Ball domes, Discs, wet rings and Cylinder plinths removed (T95).
- 2026-11-15  All horizon islands keep their mesh textures (one mesh looks the same everywhere, apart from size and yaw); distance haze comes only from the Lighting Atmosphere; untextured Far silhouettes and Colors.Far removed (T97).
- 2026-11-15  Horizon parts use the matte Config.Horizon.Material (Fabric), Reflectance 0, Neon only for lit lights (night windows, lamp blink, boat lantern); Lighting unchanged (T98).
- 2026-11-15  Horizon material is Plastic (T99): Fabric removed because the part material's pattern is laid over MeshPart textures and smeared the islands; Plastic is rougher than SmoothPlastic with near-uniform fine noise. Fallback if a pattern still shows: SmoothPlastic. Never patterned materials on textured horizon meshes. Reflectance 0 and Neon-while-lit unchanged (T99).
