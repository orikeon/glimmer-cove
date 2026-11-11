# Decisions log

Deliberate, human-approved deviations from GDD.md. The advisor (`python orchestrate.py ask "..."`) treats this file as more authoritative than the GDD.
Format: `- YYYY-MM-DD  area: what changed vs the GDD, and why.`

- 2026-11-11  Lighting (GDD 10): post-processing set to Brightness 2, ExposureCompensation -0.3, Atmosphere Density 0.22, Bloom 0.25/20/1.5 (night 0.4), Saturation 0.1, Contrast 0.1; the original bloom made highlights blow out.
- 2026-11-11  Telemetry (not in the GDD): tasks T51 and T52 add Creator Analytics reporting (onboarding funnel, custom events, pearl economy, panel opens, Store funnel). It never changes gameplay. Planner MODE: LIVEOPS reads `analytics/<date>/summary.md` and proposes tuning, data-only content and instrumentation tasks.
