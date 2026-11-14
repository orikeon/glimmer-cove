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
