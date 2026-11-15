# Glimmer Cove: Game Design Document

Working title: **Glimmer Cove**. Creatures are called **Glims**. Market reasoning is in `MARKET.md`.
Section numbers are referenced by `tasks.json` (for example "GDD 7.1"). Numbers in this file are the
source of truth for `src/shared/Config.luau` and `src/shared/Data/*.luau`.

---

## 1. Pitch and audience

**Pitch.** The sea in Glimmer Cove follows a real clock: every ten minutes the tide rolls out and the
seabed opens up, so you run out with your bucket, flip shells, catch little glowing Glims and parade them
home to your own cove pool, where they make pearls even while you are away. High tide, night, the
half-hourly Spring Tide, the day of the week and a two-week season each bring different Glims, so there
is always a reason to look at the sea right now.

**Audience.** Ages 7 to adult. Calm collectors (pool, journal, decor), short-session mobile players
(3 minute check-in) and friends playing together (lighthouse, splashing pools, gifts). Roblox maturity
target: Minimal. Servers hold 8 players (set Max Players = 8 in the experience settings).

## 2. Core loop and hook

**Hook.** The sea is the clock, your catches walk behind you, and your pool keeps working while you sleep.

**Micro-loop (30 to 90 s).** Walk onto the flats, hold the prompt on a shell (0.9 s), a Glim pops out
with a reveal card, it joins the parade behind you; repeat until the bucket is full (5 to start); walk
home (about 10 s); delivery pays pearls and fills the lighthouse; spend pearls on one upgrade; go again.

**Tide loop (2 to 5 min).** One tide phase (4.5 min): low tide favours Shell Flats, high tide favours the
shore floaters and Kelp Shallows, bubbles rise in Coral Terraces all the time. A phase is 2 to 4 trips.

**Session (15 to 30 min).** 2 to 3 full tide cycles, at least one Spring Tide, the three daily quests,
one or two lighthouse fills.

**Check-in (3 min).** Spawn at your cove, collect the clam (offline pearls), claim the streak day, set a
new resident, one trip on the nearest ring.

**First 60 seconds.**
1. 0 to 5 s: spawn on the plaza facing the sea. Banner names the current tide and what to do. A guide
   beam points at the nearest node.
2. 5 to 25 s: first shell flipped, reveal card "Pip, Common, NEW!". New species give triple XP, so
   level 2 arrives on the third new catch.
3. 25 to 45 s: bucket full, toast "Bucket full! Bring them home", beam points to the player's cove.
4. 45 to 60 s: delivery fanfare, pearls, the first three new Glims hop into the pool on their own and
   start making pearls, the Cove button pulses: "Bigger Bucket: 25 pearls".

**Retention loop.**
```
            +--------------------- seasons (14 days): track tiers, season variant -------------------+
            |   +---------------- weekly: weekly quest, weekday themes, streak weeks -------------+  |
            |   |   +----------- daily: 3 quests + trio bonus, streak day, rested XP -----------+ |  |
            |   |   |   +------ tide cycle (10 min): low / high / Spring Tide, Tide Haul ----+  | |  |
            |   |   |   |   +- trip (60-90 s): catch -> parade -> deliver -> upgrade ----+   |  | |  |
            v   v   v   v   v                                                             |   |  | |  |
  LOGIN -> clam (offline pearls) -> trips -> lighthouse fills -> Glow Hour -> quests -> claim -+---+--+-+--+
            ^                                                                                  |
            +---- away: pool keeps filling the clam (50% rate, capped, never decays) <--------+
```
Nothing is ever taken away: no decay, no streak reset, unclaimed season rewards are granted at rollover.

## 3. Mechanics

### 3.1 World clock (`WorldClock`, pure functions of `workspace:GetServerTimeNow()`)

All servers show the same sea. `now` is Unix time in seconds.

| Clock | Rule |
|---|---|
| Tide cycle | 600 s. `cycle = floor(now / 600)`, `t = now % 600`. Low `[0,270)`, Rising `[270,300)`, High `[300,570)`, Falling `[570,600)`. Low tide therefore starts at every clock minute ending in 0. |
| Spring Tide | A cycle is a Spring cycle when `cycle % 3 == 0` (starts at :00 and :30 of every hour). |
| Water level (Y of the water surface) | High 4.5. Low -6. Spring low -12. Rising and Falling move between the low of the cycle they belong to (Falling uses the next cycle's low) and High. |
| Tide curve (T77) | Band-weighted eased level (`WorldClock.tideLevel`, `Config.Tide.Curve`): inside the plateau band (Y -5.3..4.25, all zone floor tops) the level moves at a constant, slower speed; above / below it (ramp tops, seabed depth) about 5x faster per stud; a short trapezoid ease starts and stops it softly at High / Low. Phase windows above are unchanged; the waterline crosses a plateau at about 14 studs/s (Spring 15.5) instead of 20 (31.5). |
| Tide group | "Low" during Low, "High" during Rising, High and Falling. Spawning uses the group. |
| Day and night | 2400 s cycle. `d = now % 2400`. Day `[0,1680)` maps to `ClockTime` 6 to 18, night `[1680,2400)` maps 18 to 30 (wrap at 24). One Spring Tide in four falls at night ("Moonlit Spring Tide", every 2 hours). |
| Day index | `floor(now / 86400)` (UTC). Weekday `= (dayIndex + 3) % 7`, 0 = Monday. Week index `= floor((dayIndex + 3) / 7)`. |
| Season | Epoch 1767571200 (Mon 2026-01-05 00:00 UTC), length 1209600 s. `number = floor((now - epoch) / length)`, row `= Seasons[(number % #Seasons) + 1]`. |

Warning banners: 30 s before a tide change, 120 s before a Spring Tide.

### 3.2 World mods (`WorldMods.get(now)`)

One merged table of multipliers, built from the weekday theme (6.5), the season row (6.4) and Glow Hour
(3.8). Every system reads it instead of knowing about events.

`{ Xp, Pearls, Lighthouse, RarityWeight = {[rarity]=mult}, ArchetypeWeight = {[archetype]=mult}, VariantChance = {[variantId]=mult} }`,
all defaulting to 1. Multipliers from different sources multiply. `Pearls` applies to release pearls and
pool production. Glow Hour sets `Xp = 2`, `Pearls = 2` and never touches odds.

### 3.3 Zones, areas and nodes

A **zone** is a data row (7.2) with a rectangle, an archetype (how its geometry is generated), a catch
type and a tool family. A zone has one or more **areas** (sub-rectangles at a fixed floor height) that
own the spawn **nodes**. A node is one catchable thing: a server-owned invisible anchor Part tagged
`GlimNode` (12.7); the client draws the visuals.

- Each area has `Nodes = { Low = n, High = n }`: target node count per tide group. Areas flagged
  `SpringOnly` are active only while a Spring cycle is in its Low phase.
- Every second, per area: if alive nodes < target and the area's respawn timer has passed, spawn one node
  at a random point inside the area, at least 8 studs from other nodes (8 attempts). If the target drops
  (tide change), surplus nodes are removed, oldest first.
- Respawn delay after a catch: zone `Respawn` seconds.
- Candidate species for a roll: species rows (7.1) whose `Zone` and `Areas` match, whose `Tide` is "Any"
  or equals the tide group, and whose `Time` is "Any" or matches day/night. Weight
  `= Rarity.Weight * WorldMods.RarityWeight[rarity] * WorldMods.ArchetypeWeight[archetype]`.
- Variant roll, in this order, first success wins: golden, season variant, moonlit (night only), pearly.
  Chance `= base chance * WorldMods.VariantChance[id]` (4.3).
- Under-level players can walk anywhere and see everything; catching in a locked zone shows
  "Reach level N to catch here".

### 3.4 Catching

Common rules (server, `CatchService.tryCatch`): profile loaded; node alive; player level >= zone
`UnlockLevel`; distance from the character root to the node <= 14 studs; at least 0.25 s since the
player's previous catch; bucket not full (else toast "Bucket full! Bring them home", at most once per
3 s). On success: species and variant are decided, the journal count rises, XP is paid, the Glim joins
the bucket, the node is consumed.

**XP per catch** = `Rarity.Xp * zone.XpMult * area.XpMult * 3 if new species:variant * Derived.XpMult *
tool.XpMult * (NightXpMult at night, DayXpMult by day) * (BuddyXpMult if another player within 30 studs,
else SoloXpMult) * 1.5 if rested * (1 + 0.01 * mastery rank of the family) * WorldMods.Xp`, rounded,
minimum 1. Baseline buddy bonus without any charm: BuddyXpMult starts at 1.1, SoloXpMult at 1.

| Catch type | Zone | Node look | Rule |
|---|---|---|---|
| **Scoop** | Shell Flats | A shell. Species hidden until caught. 8% of shells are **Glowing** (zone `GlowChance`): they roll only among Rare or better candidates (all candidates if none). | `ProximityPrompt`, hold `Derived.HoldTime * tool.HoldMult`, max distance 10. |
| **Lure** | Kelp Shallows | A visible Glim (species decided at spawn). **Shy**: if any player stays within 12 studs for 0.6 s while the node is not charmed, it darts to another point in the area at least 30 studs from every player. | Same prompt (max distance 9). The Chime ability charms nodes so they hold still. A fast enough hold time can also beat the 0.6 s. |
| **Bubble** | Coral Terraces | A Glim inside a bubble (species decided at spawn) that rises from the floor at 2.2 studs/s and pops at Y 34, then respawns. | No prompt: the server catches it for the first player whose root is within 5.5 studs. The Updraft ability reaches high bubbles. |

### 3.5 Bucket and delivery

- The bucket is session state: a list of `{ s = speciesId, v = variantId, p = release pearls, l = lighthouse points }`.
  Capacity `Derived.BucketCap` (5 base).
- `p = Rarity.Release * variant.PearlMult * zone.PearlMult * area.PearlMult * tool.PearlMult`, fixed at catch time.
- Carried Glims follow the player in a line, each in a small bubble (visible to everyone).
- **Delivery** is automatic: every 0.5 s the server delivers the bucket of any player standing within
  16 studs of their own pool centre. Pearls `= sum(p) * Derived.PearlMult * WorldMods.Pearls`,
  `* 1.25` if the bucket was full ("Full bucket!"). Lighthouse points `= sum(l)` (3.8).
- A player who leaves with Glims in the bucket gets the delivery silently before the save.

### 3.6 Cove: pool, residents, clam

- Each player owns one of 8 plots while in the server (first free plot on join).
- **Residents.** The pool has `Derived.PoolSlots` slots (3 base, up to 12). A slot holds one
  `species:variant` key the player has caught at least once; a key can be in only one slot. When a new
  key is discovered and a slot is empty it is placed automatically.
- **Production per resident per minute** = `Rarity.Pool * variant.PearlMult * trait factor * bond factor`.
  Pool rate = sum over residents `* Derived.PoolMult * WorldMods.Pearls`.
- **Traits** come from the body archetype, so the pool is a small loadout:

| Archetype | Trait | Effect per resident |
|---|---|---|
| Blob | Pearler | production x1.3 |
| Shell | Keeper | +20 min clam capacity |
| Puff | Tutor | +3% XP |
| Star | Beacon | +10% lighthouse points |
| Fin | Guide | +0.4 walk speed |

- **Bond.** Catch counts of a key give stars at 1, 5, 15, 40, 100 catches (1 to 5 stars). Bond factor
  `= 1 + 0.2 * (stars - 1)`. Duplicates therefore always matter.
- **Clam.** Production accrues into `pendingPearls`, capped at `rate per minute * Derived.ClamCapMinutes`
  (60 min base). The owner collects with a prompt on the clam. Offline time (up to 7 days) accrues at 50%
  of the rate into the same cap. Nothing decays.
- **Rested.** After 6 or more hours away the next 20 catches give +50% XP ("Well rested").

### 3.7 Abilities

One ability button. The ability is chosen by the zone the player stands in (outside any zone: Dash).

| Family | Ability | Effect | Cooldown |
|---|---|---|---|
| Net (Scoop zones, hub, coves) | **Dash** | +9 walk speed for 2.5 s | 12 s |
| Bell (Lure zones) | **Chime** | nodes within 26 studs are charmed (do not flee) for 5 s | 7 s |
| Wand (Bubble zones) | **Updraft** | the client sets its own upward velocity to 85 studs/s (about 18 studs high) | 5 s |

Tool mods (5.2) scale cooldown, radius, duration and power. A family's ability is usable from the level
that unlocks its first zone. Keyboard Q, gamepad ButtonY, touch button above the jump button.

### 3.8 Lighthouse, Glow Hour, Tide Haul

- **Lighthouse (co-op).** Every delivery adds its lighthouse points
  (`* Derived.LighthouseMult * WorldMods.Lighthouse`) to a server-wide meter. Goal `= 40 + 15 * players`.
  When full: **Glow Hour** for 180 s (XP x2, pearls x2 for everyone), the meter resets, every player who
  contributed to that fill gets 3 Tide Stars and `20 * level` pearls, banner for all.
- **Tide Haul (light competition).** Catches are counted per player per tide cycle. When Low ends, a
  banner names the top hauler; they get 2 Tide Stars, everyone with 3 or more catches gets 1.
- Standard `leaderstats`: Level, Glims (journal entries).

### 3.9 Social (default Roblox chat only, no trading)

- **Splash.** A prompt on another player's pool. The owner gains 2 minutes of pool production (cap
  applies), the visitor 10 XP and 1 Tide Star. Once per owner per day, at most 5 per day.
- **Gift.** From the Friends panel, send a Friendship Shell to a player in the server: they get
  `25 * their level` pearls and 2 Tide Stars, the sender 1 Tide Star. Nothing leaves the sender's
  inventory. At most 3 gifts per day, one per target per day.
- **Friends.** Each Roblox friend in the same server gives +5% pool production (max +20%).
- **Buddy.** Catching within 30 studs of another player gives +10% XP.

### 3.10 Travel helpers

- **Home** button: teleports to the player's cove. Cooldown 10 s.
- **Visit** (Friends panel): teleports to the visitor spot of another player's cove. Same cooldown.

## 4. Progression and economy

### 4.1 Currencies

| Currency | Earned from | Spent on | Can be bought |
|---|---|---|---|
| **Pearls** | deliveries, clam, quests, lighthouse | upgrades, tools, charms, pearl decor | no |
| **Star Shells** | streak, weekly quest, sets, mastery, season tiers, trio bonus | cosmetics and special decor at fixed prices | yes (fixed pouch) |
| **Tide Stars** | quests, lighthouse, Tide Haul, splash, gifts, mastery | season track tiers (reset each season) | no |

### 4.2 Rarity

| Rarity | Weight | XP | Release pearls | Pool pearls/min | Lighthouse points | Colour |
|---|---|---|---|---|---|---|
| Common | 100 | 5 | 6 | 4 | 1 | #B8C4CC |
| Uncommon | 40 | 10 | 14 | 8 | 2 | #6BEA8C |
| Rare | 12 | 25 | 40 | 18 | 4 | #5CB8FF |
| Epic | 3 | 60 | 120 | 40 | 8 | #C77DFF |
| Legendary | 0.5 | 150 | 400 | 100 | 20 | #FFC53D |

### 4.3 Variants (recolours, each is its own journal entry)

| Id | Name | Base chance | Condition | PearlMult | Look |
|---|---|---|---|---|---|
| normal | (none) | remainder | | 1 | species colours |
| pearly | Pearly | 1/40 | | 1.5 | body #FFF4F8, Reflectance 0.25, accent unchanged |
| moonlit | Moonlit | 1/20 | night | 1.5 | body colour darkened to 45%, accent Neon |
| golden | Golden | 1/250 | | 3 | body #FFC53D Reflectance 0.35, accent #FFF1A8 |
| season variant | from the season row | 1/30 | its season | 2 | body = season Color, accent = season Color2 |

### 4.4 XP and levels

`xpToNext(level) = floor(40 * level ^ 1.6)`. Every level opens a choice, not only a number.

| Level | XP to next | Total XP | Unlocks |
|---|---|---|---|
| 1 | 40 | 0 | Shell Flats, Trusty Net, Dash, 3 pool slots, journal |
| 2 | 121 | 40 | Goals: daily quests, weekly quest, streak, season track |
| 3 | 232 | 161 | Charm slot 1 and the first three charms |
| 4 | 367 | 393 | Kelp Shallows, Brass Bell (Chime), Pearl Diver charm |
| 5 | 525 | 760 | Cove decor (4 slots), Swift Net and Heavy Net, Night Owl charm |
| 6 | 703 | 1285 | Charm slot 2, Caretaker and Beacon charms, decor slot 5 |
| 7 | 900 | 1988 | Coral Terraces, Reed Wand (Updraft), Buddy charm |
| 8 | 1114 | 2888 | Wide Bell and Long Bell, decor slot 6 |
| 9 | 1345 | 4002 | Loadout presets (2) |
| 10 | 1592 | 5347 | Gust Wand and Breeze Wand, decor slot 7, title "Tidewalker" |

Later: decor slot 8 at level 12; content waves add zones at levels 12, 16 and 20. No level cap.
`Config.Unlocks = { Goals = 2, Charm1 = 3, Decor = 5, Charm2 = 6, Presets = 9 }`;
decor slot unlock levels `{5, 5, 5, 5, 6, 8, 10, 12}`.

### 4.5 Upgrades (pearls)

Cost of the next level `= floor(Base * Growth ^ level + 0.5)` where `level` is the current level (0 first).

| Id | Name | Effect per level | Max | Base | Growth | First five costs |
|---|---|---|---|---|---|---|
| bucket | Bigger Bucket | +1 bucket capacity (5 base) | 15 | 25 | 1.55 | 25, 39, 60, 93, 144 |
| scoop | Quick Hands | hold time x0.93 (0.9 s base) | 10 | 40 | 1.6 | 40, 64, 102, 164, 262 |
| stride | Sea Legs | +0.6 walk speed (16 base) | 10 | 60 | 1.6 | 60, 96, 154, 246, 393 |
| pool | Pool Nook | +1 resident slot (3 base) | 9 | 120 | 2.0 | 120, 240, 480, 960, 1920 |
| clam | Pearl Clam | +30 min clam capacity (60 base) | 12 | 80 | 1.7 | 80, 136, 231, 393, 668 |

### 4.6 Pacing check

First trip: 5 commons = 30 pearls and three residents at 4 to 5 pearls/min, first upgrade at 25 pearls
inside the first minute. Level 5 after about 10 minutes, level 10 after about 60 to 90 minutes. A mid
player (6 residents, mostly Uncommon and Rare) earns 60 to 100 pearls/min from the pool and 100 to 200
per trip. All numbers are data and expected to be tuned after the first playtest.

## 5. Horizontal progression

### 5.1 Map

```
                        +--- Journal: 39 species x up to 5 variants, bond stars (duplicates matter)
                        +--- Sets: 10 sets (by tide, by time, by zone, by variant, by rarity)
  COLLECT --------------+
                        +--- Pool residents: traits per archetype (pearls / clam / XP / lighthouse / speed)

                        +--- Shell Flats  -> Net  -> Dash    (calm scooping, hidden reveals)
  PLAY DIFFERENTLY -----+--- Kelp Shallows -> Bell -> Chime   (stealth and timing)
                        +--- Coral Terraces -> Wand -> Updraft (jumping and height)
                        +--- Mastery per activity: Net, Bell, Wand, Care (10 ranks each)

                        +--- Tools: 3 per family, every one a trade-off
  BUILD ----------------+--- Charms: 8, two slots, every one a plus and a minus
                        +--- Presets: saved loadouts

                        +--- Titles, trails, follower bubbles
  EXPRESS --------------+--- Cove decor: up to 8 slots, 8 archetypes recoloured by data
                        +--- The parade of Glims behind you and the residents in your pool
```
Vertical (levels, five upgrades) only raises capacity and speed. Everything else is a sideways choice.

### 5.2 Tools (sidegrades; mods apply only while catching or using the ability in a zone of that family)

Mod fields, default 1: `HoldMult, XpMult, PearlMult, CooldownMult, RadiusMult, DurationMult, PowerMult`.

| Id | Family | Name | Level | Price (pearls) | Mods | Line shown to the player |
|---|---|---|---|---|---|---|
| net_trusty | Net | Trusty Net | 1 | 0 | none | Balanced. |
| net_swift | Net | Swift Net | 5 | 400 | HoldMult 0.6, PearlMult 0.85, CooldownMult 0.8 | Faster scoops and Dash, 15% fewer release pearls. |
| net_heavy | Net | Heavy Net | 5 | 400 | HoldMult 1.35, PearlMult 1.3 | Slower scoops, 30% more release pearls. |
| bell_brass | Bell | Brass Bell | 4 | 0 | none | Balanced. |
| bell_wide | Bell | Wide Bell | 8 | 900 | RadiusMult 1.4, DurationMult 0.7 | Bigger Chime, shorter charm. |
| bell_long | Bell | Long Bell | 8 | 900 | DurationMult 1.5, CooldownMult 1.3 | Longer charm, slower recharge. |
| wand_reed | Wand | Reed Wand | 7 | 0 | none | Balanced. |
| wand_gust | Wand | Gust Wand | 10 | 1500 | PowerMult 1.3, CooldownMult 1.3 | Higher Updraft, slower recharge. |
| wand_breeze | Wand | Breeze Wand | 10 | 1500 | CooldownMult 0.6, PowerMult 0.85 | Quicker Updraft, lower jump. |

Tools with price 0 are owned automatically from their level.

### 5.3 Charms (two slots, global, every charm has a plus and a minus)

Mod fields: `BucketAdd, SpeedAdd` (added), `XpMult, PearlMult, PoolMult, LighthouseMult, NightXpMult, DayXpMult, BuddyXpMult, SoloXpMult` (multiplied).

| Id | Name | Level | Price | Mods |
|---|---|---|---|---|
| charm_tidewalker | Tidewalker | 3 | 150 | SpeedAdd +2.5, BucketAdd -1 |
| charm_pockets | Deep Pockets | 3 | 150 | BucketAdd +3, SpeedAdd -1.5 |
| charm_scholar | Scholar | 3 | 150 | XpMult 1.2, PearlMult 0.85 |
| charm_pearldiver | Pearl Diver | 4 | 300 | PearlMult 1.25, XpMult 0.9 |
| charm_nightowl | Night Owl | 5 | 300 | NightXpMult 1.4, DayXpMult 0.9 |
| charm_caretaker | Caretaker | 6 | 500 | PoolMult 1.2, BucketAdd -1 |
| charm_beacon | Beacon | 6 | 500 | LighthouseMult 2, PearlMult 0.9 |
| charm_buddy | Buddy | 7 | 500 | BuddyXpMult 1.25, SoloXpMult 0.92 |

No tool or charm changes odds (15, rule 3).

### 5.4 Mastery (tracks Net, Bell, Wand, Care)

Net, Bell, Wand gain 1 point per catch with that family; Care gains 1 per delivery and 1 per clam
collection. Rank thresholds (total points): 10, 30, 75, 150, 300, 600, 1000, 1500, 2500, 4000.
Passive per rank: +1% XP for that family (Care: +1% pool production).

Rank rewards, same shape for every track: 1: 5 Tide Stars. 2: PearlsPerLevel 40. 3: title (Scooper,
Charmer, Bubbler, Caretaker). 4: 10 Tide Stars. 5: trail (trail_net, trail_bell, trail_wand,
trail_care). 6: PearlsPerLevel 100. 7: 20 Star Shells. 8: 15 Tide Stars. 9: PearlsPerLevel 200.
10: 50 Star Shells.

### 5.5 Collection sets

A set is complete when every member species has been caught (any variant), or when its rule is met.

| Id | Name | Members or rule | Rewards |
|---|---|---|---|
| set_first_tide | First Tide | pip, scuttle, dune_puff, bobber, foamy | 10 Star Shells, PearlsPerLevel 50 |
| set_low_tide | Low Tide Crew | pip, scuttle, dune_puff, coin_star, mudskip, pearlback, sunny_star, tide_baron | title_shell_seeker, 15 Star Shells |
| set_high_tide | Floaters | bobber, foamy, drifter, jellybell, prism_puff | trail_foam |
| set_night_shift | Night Shift | glowpip, moon_star, glowmoss, lantern_fin, neon_polyp, aurora_jelly | title_night_owl, decor lantern_blue |
| set_spring | Spring Tide Treasures | deepfin, abyss_puff, grand_clam, moonwhale | bubble_gold, 30 Star Shells |
| set_kelp | Kelp Folk | hopper, leafling, reedfin, knotty, kelp_sprite, emerald_glider, tangle_king, kelp_elder | 25 Star Shells, PearlsPerLevel 150 |
| set_coral | Reef Friends | bubblet, coral_puff, polyp, reef_hopper, rosy_shell, sky_jelly, anemone_dancer, coral_crown | 25 Star Shells, PearlsPerLevel 200 |
| set_pearly_five | Pearly Five | rule: 5 different species caught as pearly | trail_pearl |
| set_moonlit_five | Moonlit Five | rule: 5 different species caught as moonlit | bubble_moon |
| set_legends | Legends | rule: 3 different Legendary species | title_legend, decor fountain_gold |

### 5.6 Cosmetics (slots Title, Trail, Bubble)

- **Title**: text over the head. **Trail**: a two-colour `Trail` behind the character. **Bubble**: colour
  of the follower bubbles around carried Glims.
- Row: `{ Id, Slot, Name, Color, Color2?, Text?, Price? }`. `Price` is in Star Shells; rows without a
  price are reward-only. Full v1 list with colours is in the cosmetics task; ids used by rewards:
  titles `title_regular, title_tidewalker, title_shell_seeker, title_night_owl, title_legend,
  title_scooper, title_charmer, title_bubbler, title_caretaker, title_keeper, title_supporter,
  title_sunchaser, title_festival_star, title_lamplighter, title_night_guide`; trails `trail_sea (40),
  trail_coral (40), trail_foam, trail_pearl, trail_net, trail_bell, trail_wand, trail_care,
  trail_sparkle_pink, trail_sparkle_blue, trail_sparkle_gold, trail_sunset, trail_sunset_gold,
  trail_lantern, trail_lantern_gold`; bubbles `bubble_mint (30), bubble_rose (30), bubble_gold,
  bubble_moon, bubble_sunset, bubble_lantern, bubble_premium`.

### 5.7 Cove decor

Each plot has 8 decor anchors. A slot shows one owned decor item; the same item may be used in several
slots. Row: `{ Id, Name, Archetype, Color, Color2, Pearls? | Shells? }`. Archetypes (primitive builders,
at most 8 Parts each): Lantern, Flag, Palm, Bench, Buoy, Sandcastle, Arch, Fountain.

Ids: pearls `lantern_warm (200), flag_red (150), flag_teal (150), palm_small (300), bench_drift (250),
buoy_stripe (200), sandcastle (500), shell_arch (800), fountain_shell (2500)`; Star Shells
`arch_coral (60), fountain_pearl (80)`; reward-only `lantern_blue, fountain_gold, golden_lantern,
fest_flag, fest_lantern, fest_arch, fest_palm, fest_bench, fest_buoy, sunset_flag, sunset_arch,
sunset_lantern, sunset_palm, sunset_fountain, lantern_flag, lantern_arch, lantern_lamp, lantern_bench,
lantern_fountain`.

### 5.8 Presets

A preset stores the equipped tool of each family and both charms. 2 presets from level 9 (+3 with the
Loadout Pro pass). Applying a preset is instant and free.

## 6. Retention systems

### 6.1 Daily quests

Three per UTC day per player, picked without repeats from the pool rows whose level range fits, with
`Random.new(dayIndex * 7919 + userId)`. Each pays `PearlsPerLevel 30` and 5 Tide Stars. Claiming all
three pays the **Daily Trio** bonus: 5 Tide Stars and 5 Star Shells. Old quests are simply replaced.

| Id | Text | Bus event | Target | Levels |
|---|---|---|---|---|
| d_catch | Catch %d Glims | Catch | 20 | 1+ |
| d_deliver | Bring home %d Glims | Deliver | 15 | 1+ |
| d_full | Deliver %d full buckets | FullBucket | 2 | 1+ |
| d_clam | Collect from your clam %d times | CollectPearls | 3 | 1+ |
| d_discover | Discover %d new Glim | Discover | 1 | 1 to 8 |
| d_rare | Catch %d Rare or better Glims | CatchRare | 2 | 2+ |
| d_night | Catch %d Glims at night | CatchNight | 5 | 2+ |
| d_high | Catch %d Glims at high tide | CatchHigh | 8 | 2+ |
| d_ability | Use your ability %d times | Ability | 5 | 2+ |
| d_splash | Splash %d pools | Splash | 2 | 3+ |
| d_kelp | Catch %d Glims in Kelp Shallows | CatchZone:kelp_shallows | 10 | 4+ |
| d_coral | Catch %d Glims in Coral Terraces | CatchZone:coral_terraces | 10 | 7+ |

### 6.2 Weekly challenge

One per week, the same for everyone: `WeeklyPool[(weekIndex % #WeeklyPool) + 1]`. Pays `PearlsPerLevel
200`, 30 Tide Stars, 15 Star Shells.

| Id | Text | Bus event | Target |
|---|---|---|---|
| w_deliver | Bring home %d Glims | Deliver | 150 |
| w_lighthouse | Help light the lighthouse %d times | LighthouseLit | 5 |
| w_rare | Catch %d Rare or better Glims | CatchRare | 25 |
| w_catch | Catch %d Glims | Catch | 300 |

### 6.3 Login streak with grace, rested

- One claim per UTC day (button in Goals). `gap = today - lastDay`.
  First ever claim: count 1. `gap` 1 to 3 (up to two missed days): count + 1. Larger gap: the player
  restarts the current week, `count = floor((count - 1) / 7) * 7 + 1`. Completed weeks are never lost.
- Reward for day `((count - 1) % 7) + 1`: 1: PearlsPerLevel 20. 2: 5 Tide Stars. 3: PearlsPerLevel 40.
  4: 5 Star Shells. 5: PearlsPerLevel 60. 6: 10 Tide Stars. 7: 20 Star Shells and PearlsPerLevel 100.
- Finishing day 7 adds a completed week. Week rewards: 1 week: title_regular. 2 weeks: 30 Star Shells.
  4 weeks: 60 Star Shells. 8 weeks: 120 Star Shells.
- Rested XP: see 3.6.

### 6.4 Seasons (rotate every 14 days, data rows)

- Tide Stars fill a track of 10 tiers, 30 stars per tier. Free track for everyone; the premium track is
  an optional developer product bought per season. Every reward is listed in the panel before purchase.
- A season row also carries a variant (4.3) that can appear on any Glim during the season, and optional
  `Mods` merged into the world mods.
- Rollover: when the season number changes, free rewards of reached but unclaimed tiers (and premium
  ones if owned) are granted automatically, then stars and claims reset. Seasons repeat in rotation, so
  missed cosmetics come back; the panel says so.

| Field | Season 1 | Season 2 |
|---|---|---|
| Id / Name | sunset / Sunset Festival | lantern / Lantern Nights |
| Color / Color2 | #FF9E5E / #FFD86B | #7C6BFF / #FFE9A8 |
| Variant | sunset "Sunset", 1/30, PearlMult 2 | lantern "Lantern", 1/30, PearlMult 2 |
| Mods | none | `VariantChance = { moonlit = 2 }` |
| Free 1 to 10 | PearlsPerLevel 40; 10 Shells; trail_sunset; PearlsPerLevel 60; decor sunset_flag; 15 Shells; title_sunchaser; PearlsPerLevel 100; 25 Shells; decor sunset_arch | PearlsPerLevel 40; 10 Shells; trail_lantern; PearlsPerLevel 60; decor lantern_flag; 15 Shells; title_lamplighter; PearlsPerLevel 100; 25 Shells; decor lantern_arch |
| Premium 1 to 10 | bubble_sunset; 20 Shells; decor sunset_lantern; PearlsPerLevel 80; trail_sunset_gold; 30 Shells; decor sunset_palm; PearlsPerLevel 150; title_festival_star; decor sunset_fountain | bubble_lantern; 20 Shells; decor lantern_lamp; PearlsPerLevel 80; trail_lantern_gold; 30 Shells; decor lantern_bench; PearlsPerLevel 150; title_night_guide; decor lantern_fountain |

### 6.5 Weekday themes (UTC, free, the only place where odds change)

| Day | Name | Mods | Line |
|---|---|---|---|
| Mon | Shell Monday | ArchetypeWeight Shell 3 | Shell Glims are everywhere today. |
| Tue | Twin Tides | Pearls 1.25 | 25% more pearls today. |
| Wed | Star Shower | ArchetypeWeight Star 3 | Star Glims are everywhere today. |
| Thu | Deep Thursday | RarityWeight Rare 2 | Rare Glims show up twice as often. |
| Fri | Lantern Friday | Lighthouse 2 | The lighthouse fills twice as fast. |
| Sat | Pearly Saturday | VariantChance pearly 2 | Pearly Glims are twice as likely. |
| Sun | Sunday Stroll | Xp 1.25 | 25% more XP today. |

## 7. Content tables

### 7.1 Species (v1: 39). Colours are primary / accent.

Row: `{ Id, Name, Archetype, Rarity, Zone, Areas, Tide, Time, Color, Accent }`.

**Shell Flats** (`shell_flats`)

| Id | Name | Archetype | Rarity | Areas | Tide | Time | Colours |
|---|---|---|---|---|---|---|---|
| pip | Pip | Blob | Common | shore, flats | Low | Any | #FFD97A / #FF9E5E |
| scuttle | Scuttle | Shell | Common | shore, flats | Low | Any | #FFB38A / #C96F4A |
| dune_puff | Dune Puff | Puff | Common | flats | Low | Any | #FFF1CF / #F2C879 |
| mudskip | Mudskip | Fin | Uncommon | shore, flats | Low | Any | #9C8B5E / #6FA37A |
| coin_star | Coin Star | Star | Uncommon | flats | Low | Day | #FFC53D / #FFF1A8 |
| pearlback | Pearlback | Shell | Rare | flats | Low | Any | #FFF4F8 / #FF9EC4 |
| sunny_star | Sunny Star | Star | Rare | flats | Low | Day | #FF8A3D / #FFE45C |
| tide_baron | Tide Baron | Shell | Epic | flats | Low | Any | #3D6BFF / #FFC53D |
| bobber | Bobber | Blob | Common | shore | High | Any | #6FE3E1 / #FFFFFF |
| foamy | Foamy | Puff | Common | shore | High | Any | #FFFFFF / #BFEFFF |
| drifter | Drifter | Fin | Uncommon | shore | High | Any | #2FB8A6 / #FFE45C |
| jellybell | Jellybell | Blob | Rare | shore | High | Any | #FF9EC4 / #C77DFF |
| prism_puff | Prism Puff | Puff | Epic | shore | High | Day | #C77DFF / #6FE3E1 |
| glowpip | Glowpip | Blob | Uncommon | shore, flats | Any | Night | #7DFF9B / #1F6B4A |
| moon_star | Moon Star | Star | Rare | shore, flats | Any | Night | #BFD9FF / #5C7BFF |
| deepfin | Deepfin | Fin | Rare | shelf | Low | Any | #23408F / #5CE8FF |
| abyss_puff | Abyss Puff | Puff | Epic | shelf | Low | Any | #3B2A6B / #FF7BD5 |
| grand_clam | Grand Clam | Shell | Legendary | shelf | Low | Any | #7B4FD6 / #FFC53D |
| moonwhale | Moonwhale | Fin | Legendary | shelf | Low | Night | #1E2A6B / #E8F6FF |

**Kelp Shallows** (`kelp_shallows`, area `grove`)

| Id | Name | Archetype | Rarity | Tide | Time | Colours |
|---|---|---|---|---|---|---|
| hopper | Kelp Hopper | Blob | Common | Any | Any | #7ED36F / #2B7A55 |
| leafling | Leafling | Puff | Common | Any | Any | #B6E86F / #5DBB63 |
| knotty | Knotty | Shell | Uncommon | Any | Any | #8C6B4A / #7ED36F |
| reedfin | Reedfin | Fin | Uncommon | High | Any | #3FA66B / #FFE45C |
| kelp_sprite | Kelp Sprite | Star | Rare | High | Day | #5CFFB8 / #FFFFFF |
| emerald_glider | Emerald Glider | Fin | Rare | High | Any | #1FA67A / #B6FFDF |
| tangle_king | Tangle King | Puff | Epic | High | Any | #2B7A55 / #FFC53D |
| glowmoss | Glowmoss | Blob | Uncommon | Any | Night | #9BFF6B / #1F4A3A |
| lantern_fin | Lantern Fin | Fin | Epic | Any | Night | #23406B / #FFD86B |
| kelp_elder | Kelp Elder | Shell | Legendary | High | Any | #1F5C45 / #B6FFDF |

**Coral Terraces** (`coral_terraces`, area `terraces`)

| Id | Name | Archetype | Rarity | Tide | Time | Colours |
|---|---|---|---|---|---|---|
| bubblet | Bubblet | Blob | Common | Any | Any | #FF9EC4 / #FFFFFF |
| coral_puff | Coral Puff | Puff | Common | Any | Any | #FF8FA3 / #FFB067 |
| polyp | Polyp | Star | Uncommon | Any | Any | #FFB067 / #FF6B5E |
| reef_hopper | Reef Hopper | Fin | Uncommon | Any | Day | #5CB8FF / #FFE45C |
| rosy_shell | Rosy Shell | Shell | Rare | Any | Any | #FF7BA8 / #FFF4F8 |
| sky_jelly | Sky Jelly | Blob | Rare | High | Any | #8CCBFF / #FFFFFF |
| anemone_dancer | Anemone Dancer | Star | Epic | Any | Day | #C77DFF / #FF9EC4 |
| neon_polyp | Neon Polyp | Star | Rare | Any | Night | #FF5CF0 / #5CFFF0 |
| aurora_jelly | Aurora Jelly | Blob | Epic | Any | Night | #5CFFB8 / #C77DFF |
| coral_crown | Coral Crown | Star | Legendary | Any | Any | #FF6B5E / #FFC53D |

### 7.2 Zones

Row: `{ Id, Name, Order, UnlockLevel, CatchType, Family, Archetype, Rect = {MinX, MaxX, MinZ, MaxZ},
XpMult, PearlMult, Respawn, GlowChance?, Pieces = {...}, Params = {...}, Areas = {...} }`.
Piece (the walkable geometry of the zone, built generically): `{ Kind = "Slab", MinX, MaxX, MinZ, MaxZ,
Top, Bottom, Material, Color, Variant }` or `{ Kind = "Ramp", From, To, Width, Material, Color, Variant }`.
The archetype only adds decoration on top (Flats: rocks; Kelp: stalks and rocks; Terraces: mesas and coral).
Area: `{ Id, MinX, MaxX, MinZ, MaxZ, Y, Nodes = {Low, High}, SpringOnly?, XpMult?, PearlMult? }`.

| Zone | Level | Catch / family | Archetype | Rect X, Z | Mults (XP, pearls) | Respawn | Areas |
|---|---|---|---|---|---|---|---|
| shell_flats "Shell Flats" | 1 | Scoop / Net | Flats | -120..120, 62..290 | 1, 1 | 5 s | shore: Z 62..112, Y 2, Nodes 10/10. flats: Z 124..204, Y -2, Nodes 16/0. shelf: Z 224..288, Y -10, Nodes 10/0, SpringOnly, area mults 2, 2. All X -116..116. GlowChance 0.08 |
| kelp_shallows "Kelp Shallows" | 4 | Lure / Bell | Kelp | 120..320, -60..112 | 1.6, 1.6 | 8 s | grove: X 128..312, Z -52..104, Y 2, Nodes 6/16 |
| coral_terraces "Coral Terraces" | 7 | Bubble / Wand | Terraces | -320..-120, -60..112 | 2.4, 2.4 | 6 s | terraces: X -312..-128, Z -52..104, Y 2, Nodes 12/12 |

Archetype parameters: Flats `Params = { Rocks = 24, Seed = 3 }`. Kelp `Params = { Stalks = 45, Rocks = 12, Seed = 11 }`.
Terraces `Params = { Cell = 34, Mesa = 30, Step = 5, Levels = 4, Seed = 7 }`.
A new zone in a content wave is a new row that reuses an archetype and a catch type.

## 8. World layout (everything is generated from Parts by server code)

Axes: +Z is south (towards the open sea), +X is east. Ground heights are the Y of the walkable top face.

| Piece | Geometry |
|---|---|
| Sea floor | Block top Y -10, X -360..360, Z -190..300 (size 720 x 2 x 490, centre 0, -11, 55). Sand #B79A6B, variant `seabed_deep`. |
| Boundary | 4 invisible collidable walls, 4 thick, Y -12..110, on the sea floor edges. |
| Island | Block top Y 6, X -110..110, Z -160..50 (size 220 x 16 x 210, centre 0, -2, -55). Grass #7ED36F, variant `island_grass`. Sides read as cliff: four thin Slate #8D8478 skirt slabs (variant `cliff_rock`). |
| Plaza | Sand overlay 0.4 thick, X -60..60, Z -20..50, top Y 6.4, #F4D9A0, variant `sand_dry`. `SpawnLocation` (12 x 1 x 12, transparent) at (0, 6.5, 30), facing +Z. |
| Lighthouse | At (-84, 6, 20). Mesh `lighthouse` 16 x 46 x 16 or primitive fallback. Rock base 3 high; a Neon lamp Part named `Lamp` sits at 88% of the tower height. Tagged `Lighthouse`. |
| Beach ramp | Tilted slab from (0, 6, 50) to (0, 2, 62), width 220. |
| Shell Flats | Shore slab top Y 2, X -120..120, Z 62..112. Ramp (0, 2, 112) to (0, -2, 124), width 240. Flats slab top Y -2, Z 124..204. Ramp (0, -2, 204) to (0, -10, 220), width 240. The shelf (Z 220..290) is the sea floor itself, marked with rocks. Shore #F4D9A0 `sand_dry`, flats and ramps #D9B77E `sand_wet`. About 24 scattered rocks. |
| Kelp Shallows | Slab top Y 2, X 120..320, Z -60..112, #6FA37A `kelp_floor`, plus a filler slab X 110..120, Z -60..62 so there is no trench beside the island. Ramp from the island east edge (110, 6, 0) to (120, 2, 0), width 80. 45 kelp stalks (CanCollide off), 12 rocks. |
| Coral Terraces | Slab top Y 2, X -320..-120, Z -60..112, #F2B8A8 `coral_stone`, plus a filler slab X -120..-110, Z -60..62. Ramp from (-110, 6, 0) to (-120, 2, 0), width 80. 5 x 4 grid of mesas, cell 34, mesa 30 x 30, mesa top = 2 + 5 * (((ix + iz) % 4) + 1) (heights 5 to 20 above the floor, neighbours differ by one step so every mesa is reachable by normal jumps). Coral clusters on some mesas. |
| Coves | 8 plots, pad 44 x 44, centres X in {-78, -26, 26, 78}, Z in {-76, -128}, on the island top. Plot index 1 to 8, row by row. Local layout (plot faces +Z): pool centre (0, 0, -4) radius 10; clam (14, 0, 12); sign (-14, 0, 18); visitor/spawn spot (0, 0, 16) looking at the pool; decor anchors 1 to 8 at (-17,-17), (0,-19), (17,-17), (-19,-3), (19,-3), (-18,8), (-4,19), (6,19); 12 resident spots on a circle of radius 6.5 around the pool centre. |
| Hub decoration | 6 palms and 6 lantern posts along the plaza edges, 6 rocks. Lantern posts and palms collide through one invisible cylinder collider each (T100, T101); the visual meshes stay non-colliding. Colliders are placed from per-mesh Config offsets (Config.World.Props.Lantern / Palm.Collider) in native mesh units, because MeshFactory pivots a mesh on its bounding-box centre, not on the post / trunk (T101). Mesh lanterns (T102): an L-shaped collider (vertical post cylinder + arm block) measured at server start by raycasts against a PreciseConvexDecomposition copy of the uploaded mesh (server/World/PropProbe), because the .obj axes do not match the uploaded asset; nothing under the lamp, so players can stand there; a self-check warns if the post collider is off the measured post; if the probe fails, the T101 Config spec is the (unverified) fallback. Every collider is tagged PropCollider; in Studio workspace:SetAttribute("DebugColliders", true) shows them as red adornments through the meshes. Palms collide by trunk only, stopping under the crown so players walk under the leaves. Every hub palm, mesh or primitive fallback (zero asset IDs), uses the same Palm.Collider spec (Offset (0.02, 0.3), Diameter 1.9, Height 5 native; fallback k = scale); the fallback trunk is centred on that offset so the 1.9 collider covers its 1.6 trunk. Nodes keep Config.Spawn.PropClearance.Lantern / .Palm (X/Z) away from lanterns and palms. |
| Horizon (client decor) | Built once by the client controller `Horizon` into a client-local `Workspace.Horizon` folder (never on the server, never streamed, not counted in the server part budget). Distant islands are meshes (T95: `horizon_island_green`, `horizon_island_peaks`, `horizon_atoll`, `horizon_islet` via `MeshFactory.build`, uniform fit into a target box, then meshes are stretched per axis to the layout box (MaxStretch 5), RenderFidelity Performance; no Ball domes, Discs or Cylinder plinths), with palms, a 5-window village, 8 `beach_rock` sea stacks and a far lighthouse with a blinking lamp at night, layout in `src/shared/Data/Horizon.luau`, tuning in `Config.Horizon`. Every island mesh keeps its own texture (T97), so two pieces of the same mesh look identical apart from size, yaw and haze; distance haze comes only from the Lighting Atmosphere (no per-island tint; the untextured Far silhouettes were removed). Zero-id fallback ridges use the Sand / Grass / Rock colours. Every static piece rides the tide: its bottom sits `Sink` (1.5 studs) below `WorldClock.tide().Level` and all of them move with one `workspace:BulkMoveTo` when the level changed by more than 0.25 studs, so nothing ever shows under the semi-transparent sea. Palms, windows and the lighthouse are snapped onto their island mesh by a downward ray (a miss skips the prop). With zero mesh ids each island is a flat Block plus a two-Wedge ridge above the waterline. Pure decor: anchored, matte Plastic (Config.Horizon.Material, T99: Fabric was dropped because its weave pattern smeared the mesh textures; Reflectance 0; Neon only for lit lights), Transparency 0, no collisions, no touch, no queries, no shadows; every built footprint lies outside the walls + 80 studs and inside the sea edge - 40. Base folder (8 island meshes + lighthouse + lamp) always; Detail folder (8 stacks, palms, windows) only at graphics >= 4. Living horizon (T93): a primitive sailboat (7 parts: wood hull + Wedge bow, cabin, mast, white main sail and jib Wedges, a lantern that is Neon only at night) circles the origin at radius 620, one counter-clockwise lap per 900 s, position derived from `WorldClock.now()` so all clients agree, riding the tide level with gentle bob and roll (graphics >= 4); its path is sampled every 2 degrees at build and must stay 15 studs clear of every island / stack footprint and the walls + 80 rectangle. 11 gulls in 3 flocks (2 white Wedge wings each, 22 parts) circle over Shell Flats, Coral and Kelp, flapping and gliding, moved with one `workspace:BulkMoveTo` every 0.1 s, flocks beyond 500 studs from the camera skipped; graphics >= 7 only, hidden at night. Low graphics: no boat, no gulls; hidden tiers do no per-tick work. Bounds, boat clearance (on the built bounding boxes), mesh fit and part budget (110: about 66 parts at full graphics with meshes, 99 with zero mesh ids) are checked with warnings at build. |

Water is not a server Part: every client owns one local water plane (2048 x 60 x 2048, top at the tide
level, #3EC6D8, Transparency 0.45, no collisions). Players wade in shallow water; where the water is deeper
than the character's head (per avatar, Swim.HeadAbove + EnterMargin above the standing root) they float at the
surface (client buoyancy, swim animation, Swim.SpeedMult speed) and cannot walk on the seabed. They stand again
once the feet of the floating character reach the ground (depth < standing root height + Swim.FloatDepth).
At high tide this includes Shell Flats and Glass Flats. The sea stays a client-local Part, no Terrain water. When the camera is
below the surface the screen gets a blue tint and the underwater ambience.

Part budget: hub about 90, flats 40, kelp 200, terraces 60, coves 8 x (12 + up to 64 decor), nodes at
most 60 anchors with client visuals of about 8 Parts each built only within 220 studs. Target under
1500 Parts in view. `StreamingEnabled` is already on in `default.project.json`.

## 9. UI

Mobile first. Built in code with the existing `Ui` and `Responsive` libraries (UIScale, safe areas,
thumbstick and jump zones kept free). Minimum touch target 60 x 48 UI units. One panel open at a time.

**HUD (ScreenGui named `HUD`, required by the loading screen)**
- Top centre pill: pearls (count-up tween) and Star Shells.
- Top left card ("tide card", the `Goal` slot of `Responsive`): tide name and countdown with a thin bar;
  second line: next Spring Tide countdown or "Spring Tide now!"; third line: lighthouse meter. At night the tide line ends with "(night)".
- Left column (desktop) or top row (touch) of side buttons: Journal, Cove, Gear, Goals, Friends, Store.
  Badges ("!") when something is claimable.
- Bottom centre: bucket bar ("Bucket 3/5", pulses when full), XP bar and level chip above it, Home chip.
- Bottom right: ability button (name, cooldown countdown, key hint on desktop).
- Toasts (stack of 4, 2.5 s) and big banners under the pill.

**Panels** (shared `Panel` helper: title, close button, tabs, scrolling list, design size
640 x 440, 900 x 560 on touch: `Config.Panel.Size` / `SizeTouch`)
- **Journal**: tabs Glims (grid per zone, silhouettes for unknown, viewport icons, bond stars, variant
  dots), Sets (progress and Claim), Mastery (four bars and next reward).
- **Cove**: tabs Pool (slots, pick resident, rate and clam cap), Upgrades (five rows), Decor (slots and
  owned items, small shop).
- **Gear**: tabs Tools, Charms, Presets, Style (cosmetics and the Star Shell shop).
- **Goals**: tabs Today (3 quests + trio + streak claim), Week (weekly quest, weekday theme list),
  Season (track with both rows, stars, time left).
- **Friends**: players in the server with Visit and Gift buttons.
- **Store**: passes and products with exact contents and Robux prices, the optional rewarded ad button.

**Feedback.** Every catch: pop sound, particle burst in the rarity colour, reveal card (name, rarity,
"NEW!" or bond progress, XP). Rare or better: sparkle sound, bigger card, screen-edge glow. Delivery:
Glims hop into the pool, pearls fly to the pill, chime. Level up: fanfare, banner with the unlock text.
Buttons pop (`Ui.pop`) and click. Tide change: bell and banner. Glow Hour: lighthouse beam, warm tint.

## 10. Art direction

**Shared style sentence (used in every generation prompt):** "stylized toy-like cozy seaside look,
chunky rounded shapes, bright saturated pastel colours, soft matte surfaces, clean readable silhouette".

**Primitive-first.** Blocks for land, tilted slabs for ramps, Cylinders for the pool, tower and trunks,
Balls for Glims, bubbles, lamps and rocks. Materials: Sand, Grass, Slate, SmoothPlastic for creatures,
Neon for anything that glows. Glims are two-colour toys with big dark eyes (two black Balls with a
white dot), which reads at a distance and at low quality.

| Use | Hex |
|---|---|
| Dry sand / wet sand / sea floor | #F4D9A0 / #D9B77E / #B79A6B |
| Grass / rock / wood | #7ED36F / #8D8478 / #B9814F |
| Water day / water night | #3EC6D8 / #2B5C9E |
| Pool water / pearl | #4FD0E0 / #FFFFFF |
| Lighthouse white / stripe / lamp | #FFF6E5 / #FF6B5E / #FFD86B |
| Kelp light / dark | #3FA66B / #2B7A55 |
| Coral pink / orange / violet | #FF8FA3 / #FFB067 / #B58CFF |
| UI panel / accent / good / bad / text | #17304A / #FFD86B / #6BEA8C / #FF5E6C / #FFFFFF |

**Lighting.** `Technology` is left at the place default (cannot be set by script). Brightness 2,
Ambient #8FA6B8, OutdoorAmbient #B8C7D6, ColorShift_Top #FFF1D0, EnvironmentDiffuseScale 0.6,
EnvironmentSpecularScale 0.4, GlobalShadows on, ShadowSoftness 0.4, ExposureCompensation -0.3.
Atmosphere: Density 0.22, Offset 0.1, Color #CFEFFF, Decay #9ED8F0, Glare 0.2, Haze 1.2.
Clouds (Terrain, server-created, replicated): Cover 0.45, Density 0.4, Color #FFFFFF (white).
Bloom: Intensity 0.25, Size 20, Threshold 1.5 (night: Intensity 0.4). ColorCorrection: Saturation 0.1,
Contrast 0.1, TintColor #FFF8EC (underwater: TintColor #9ED8FF, Glow Hour: TintColor #FFE9C2).
`ClockTime` follows the world clock on each client.

**Meant to be upgraded by assets later:** the five Glim bodies (untextured meshes tinted by code), the
shell node, lighthouse, clam, palm, kelp, coral, rock, lantern post, and the ground materials. Nothing
depends on them.

## 11. Sound direction

Clean, short, friendly game sounds: soft pops, chimes, a ship bell, light whooshes. No music tracks.
Three quiet ambience loops (shore day, night, underwater) cross-fade. UI sounds are neutral and quick.
Volumes live in the `VOLUMES` table of `SoundLib` (loops 0.1 to 0.15, frequent SFX 0.35 to 0.5).
Every sound goes through `SoundLib.play(name)` / `Sound.play(name)`, which is silent when the id is empty.

## 12. Technical architecture

### 12.1 Files

```
src/shared/   Config.luau (tuning; re-exports Data), Data/*.luau (content rows), Remotes, Signal, Format,
              RewardText, WorldClock, WorldMods, ZoneUtil, GlimInfo, SetInfo
              existing: Assets, Materials (generated), Meshes (generated), MaterialLib, MeshFactory, SoundLib, Perf
src/server/   Main.server.luau, Bus, RateLimit, Roll, ProfileTemplate
              Services/<Name>.luau, World/{Geometry, Props, ZoneBuilder, CoveBuilder, DecorBuilder}.luau,
              Nodes/{Scoop, Lure, Bubble}.luau
src/client/   Main.client.luau, Controllers/<Name>.luau, Lib/{Ui, Responsive, Sound}.luau (existing),
              Lib/{Panel, GlimBuilder, Fx}.luau
src/replicatedfirst/Loading.client.luau (existing)
```
Content rows live in `src/shared/Data/*.luau` and are exposed as `Config.<Name>`; tuning numbers live in
`Config.luau`. Adding content means adding rows. `_reference/` holds modules of an earlier project and is
not part of the game; it may be read for patterns.

Existing helpers and their rules:
- `MaterialLib.apply(part, variantName, fallbackMaterial, fallbackColor)`: uses a baked `MaterialVariant`
  when present, otherwise the plain material and colour. Variants are baked into the place file with
  `tools/bake_materials.luau`; code never creates `MaterialVariant`s at runtime.
- `MeshFactory.build(name, targetSize, opts)` returns `(Model?, Vector3?)`, `MeshFactory.buildPart(name,
  targetSize, opts)` returns `MeshPart?` for single-part meshes, `MeshFactory.has(name)`. Both yield
  (call from a task). nil means "use the primitive fallback".
- `Perf.decor(instance, collide, shadow?)` for every decorative Part.
- The loading screen waits for the Player attribute `SpawnReady == true` and a ScreenGui named `HUD`.

### 12.2 Module pattern

Server services and client controllers return a table with `init()` and `start()`. `Main` requires the
names in its `ORDER` list (skipping missing ones with a warning), calls every `init`, then every `start`,
each inside `pcall`. `init` registers providers and handlers and never yields; `start` connects events
and starts loops. Each task that adds a service or controller appends its name to `ORDER`.

On the server `start` functions run one after another and must not yield (spawn loops and slow work with
`task.spawn`). On the client every `start` runs in its own `task.spawn`, so a controller may wait for
`State.ready()` without holding up the others.

Server order: DataService, StateService, StatService, EconomyService, ProgressService, WorldService,
LightingService, PlotService, CatchService, SpawnService, CoveService, UpgradeService, AbilityService,
LighthouseService, QuestService, LoginService, SeasonService, LoadoutService, MasteryService,
SetService, CosmeticService, DecorService, SocialService, MonetizationService.

Client order: State, Toasts, TideController, Hud, NodeVisuals, CatchFx, CoveVisuals, AbilityController,
CovePanel, JournalPanel, GoalsPanel, Badges, EventBanner, GearPanel, FriendsPanel, StorePanel, Tutorial,
Ambience, GamepadNav, LayoutAudit.

### 12.3 Server APIs (contract between tasks)

| Module | Public API |
|---|---|
| `Bus` | `fire(player, event, amount, ctx?)`, `on(fn(player, event, amount, ctx))`. Events in 12.8. |
| `RateLimit` | `check(player, key, minInterval): boolean` (true = allowed); cleared on leave. |
| `Roll` | `species(zone, area, tier): SpeciesRow?`, `variant(speciesRow): string`. |
| `DataService` | `get(player): Profile?`, `onLoaded(fn(player, profile))` (also fires for players already loaded), `onLeaving(fn(player, profile))` (runs before the final save), `save(player)`. Profile shape comes from `ProfileTemplate.new()`; loaded data is deep-filled from it. |
| `StateService` | `provide(key, fn(player, profile) -> any)`, `sync(player, ...keys)`, `syncAll(player)`. Serves `GetState`. |
| `StatService` | `addSource(name, fn(player, profile, d))`, `recompute(player)`, `get(player): Derived`, `setTempSpeed(player, add, seconds)`. |
| `EconomyService` | `addPearls(player, n, source)`, `spendPearls(player, n): boolean`, `addShells`, `spendShells`, `grant(player, reward, source)`, `grantAll(player, rewards, source)`, `registerKind(kind, fn(player, reward, source))`. |
| `ProgressService` | `xpToNext(level)`, `addXp(player, amount, source)`, `unlocked(profile, feature): boolean`. |
| `PlotService` | `getPlot(player): Plot?`, `getPlotByIndex(i): Plot`, `ownerOf(i): Player?`, `onAssigned(fn(player, plot))`, `teleportHome(player)`, `teleportTo(player, plot)`. `Plot = { Index, Model, Center, PoolCenter, Pool, Clam, SpawnCFrame, Anchors: {CFrame} }`. |
| `SpawnService` | `nodeFromPart(part): Node?`, `nodesInZone(zoneId): {Node}`, `randomPoint(area, minDistanceFromPlayers?): Vector3?`. `Node = { Id, Zone, Area, Kind, Part, Tier, SpeciesId?, VariantId?, SpawnedAt, State, Alive, Consume }`. Node behaviours live in `src/server/Nodes/<CatchType>.luau`: `{ Kind, Visible, create(node), step(node, dt)? }`. |
| `CatchService` | `tryCatch(player, node): boolean`, `getBucket(player): {BucketItem}`, `takeBucket(player): {BucketItem}`, `setToolModsProvider(fn)`, `toolMods(player, family): ToolMods`. |
| `CoveService` | `accrue(player)`, `rate(player): number`, `addMinutes(player, minutes)`, `deliver(player)`, `offlineGain(player): number`. |
| `AbilityService` | `resync(player)`. |
| `LighthouseService` | `contribute(player, points)`, `startGlow(seconds, reason)`. |
| `SeasonService` | `addStars(player, n, source)`, `setPremium(player)`. |
| `LoadoutService` | `toolMods(player, family): ToolMods`. |
| `CosmeticService` / `DecorService` | `own(player, id)`. |
| `MonetizationService` | `hasPass(player, key): boolean`. |

`Derived` (from `StatService`): `BucketCap, HoldTime, WalkSpeed, PoolSlots, ClamCapMinutes, XpMult,
PearlMult, PoolMult, LighthouseMult, NightXpMult, DayXpMult, BuddyXpMult, SoloXpMult, CharmSlots,
DecorSlots, PresetSlots, AutoCollect, ToolHold` (per family multiplier) and `HoldTimes` (per family
final hold time). Base values come from `Config.Base` and the upgrade levels; sources then adjust them;
finally BucketCap >= 1 and WalkSpeed is clamped to 8..40. The hold time is a feel setting applied to
the prompt on the client; the server enforces distance, bucket size and the 0.25 s catch interval.

Reward: `{ Kind, Amount?, Id? }`, kinds `Pearls, PearlsPerLevel, StarShells, Stars, Xp, Cosmetic, Decor,
Charm, Tool`. `RewardText.describe(reward, level): string` (shared) gives the player-facing line.

### 12.4 Client modules

| Module | API |
|---|---|
| `State` | `ready()` (yields until the first `GetState`), `get(key)`, `onChanged(key, fn(value)) -> disconnect`. |
| `Toasts` | `show(text, kind)`, `banner(title, text, color?, duration?)`. |
| `Panel` | `create({ Name, Title, Tabs: {string}?, Size: Vector2? }) -> { Gui, Frame, Tabs: {[string]: Frame}, open(), close(), toggle(), isOpen(), setTab(name), addTab(name) -> Frame, onOpen(fn), onTab(fn) }`, `list(parent) -> ScrollingFrame`, `row(parent, height?) -> Frame`, `rowHeight()`, `button(parent, text, size?) -> TextButton`, `sideButton(name, text, order, panel) -> TextButton`, `closeAll()`. Side button orders: Journal 1, Cove 2, Gear 3, Goals 4, Friends 5, Store 6. |
| `GlimBuilder` | `build(speciesId, variantId, scale) -> Model` (anchored, no collisions, PrimaryPart set), `colors(speciesId, variantId) -> (Color3, Color3)`. |
| `Fx` | `burst(position, color, count)`, `ring(position, radius, color, seconds)`, `floatText(position, text, color)`; all pooled. |

### 12.5 Remotes (folder `ReplicatedStorage.Remotes`, created by the server from `Remotes.luau`)

Server to client RemoteEvents:

| Name | Payload |
|---|---|
| StateSync | `{ [key] = value }` patch (keys in 12.6) |
| Toast | `{ Text: string, Kind: "info" | "good" | "bad" | "event" }` |
| Banner | `{ Title: string, Text: string, Color: Color3?, Duration: number? }` |
| CatchResult | `{ Species, Variant, IsNew: boolean, Xp: number, Count: number, Cap: number, Bond: number }` |
| DeliverResult | `{ Items: {{ s, v }}, Pearls: number, Full: boolean, Points: number }` |
| LevelUp | `{ Level: number, Unlocks: {string} }` |
| AbilityFx | `{ UserId, Ability: string, Position: Vector3, Radius: number, Duration: number }` |

Client to server RemoteEvents (every handler validates types and ranges and is rate limited):

| Name | Arguments |
|---|---|
| BuyUpgrade | `id: string` |
| SetResident | `slot: number, key: string` ("" clears) |
| GoHome | none |
| VisitCove | `userId: number` |
| UseAbility | none |
| ClaimQuest | `kind: "daily" | "weekly" | "trio", index: number` |
| ClaimStreak | none |
| ClaimSeasonTier | `track: "free" | "premium", tier: number` |
| BuyGear | `kind: "Tool" | "Charm", id: string` |
| EquipGear | `kind: "Tool" | "Charm", id: string, slot: number` (slot ignored for tools; id "" clears a charm slot) |
| SavePreset / ApplyPreset | `index: number` |
| ClaimSet | `id: string` |
| BuyCosmetic | `id: string` |
| EquipCosmetic | `slot: "Title" | "Trail" | "Bubble", id: string` ("" clears) |
| BuyDecor | `id: string` |
| SetDecor | `slot: number, id: string` ("" clears) |
| SendGift | `userId: number` |
| WatchAd | none |
| TutorialDone | none |

RemoteFunction: `GetState()` returns the full table of state keys.

### 12.6 State keys (client view)

`pearls, shells, level, xp, xpNext, upgrades, glims` (map key -> count)`, residents` (array of keys, ""
for empty)`, pool` (`{ Pending, Rate, Cap }`)`, bucket` (array of `{ s, v }`)`, stats` (Derived)`, plot`
(index)`, tools` (`{ Owned, Equipped }`)`, charms` (`{ Owned, Equipped }`)`, presets, mastery, sets,
cosmetics` (`{ Owned, Equipped }`)`, decor` (`{ Owned, Slots }`)`, quests, streak, season, boosts, passes,
store, social, abilities` (per family: name, cooldown, numbers, unlocked)`, counts` (`profile.stats`)`,
tutorial`. Each key is provided by the service that owns it; views such as `quests`, `streak`, `season`
and `mastery` already contain the texts the client shows.

### 12.7 Tags and attributes

- Tag `GlimNode` on node anchor Parts. Attributes: `Kind` ("Shell" | "Glim" | "Bubble"), `ZoneId`,
  `Tier` ("Plain" | "Glow"), `SpeciesId` and `VariantId` (visible kinds only), `Charmed` (boolean).
- Tag `CovePlot` on plot Models. Attributes: `PlotIndex`, `OwnerUserId` (0 = free), `OwnerName`,
  `Residents` (comma-separated keys), `Pending` (whole pearls in the clam). Children: `Pad`, `Pool`,
  `Clam`, `Sign`, `Decor` (Folder).
- Tag `Lighthouse` on the lighthouse Model (child Part `Lamp`).
- Workspace attributes: `LighthouseProgress`, `LighthouseGoal`, `GlowUntil` (server time, 0 = off).
- Player attributes: `SpawnReady`, `PlotIndex`, `Bucket` (comma-separated `species:variant`),
  `Title`, `Trail`, `Bubble` (cosmetic ids, "" = none).

### 12.8 Bus events

`Catch` (ctx `{ Species, Variant, Rarity, ZoneId, Family, IsNew, Night, High }`), `CatchRare` (Rare or
better), `CatchNight`, `CatchHigh`, `CatchZone:<zoneId>`, `Discover` (new key; ctx `{ Key }`),
`Deliver` (amount = Glims delivered; ctx `{ Points, Pearls }`), `FullBucket`, `CollectPearls`
(amount 1; ctx `{ Pearls }`), `BuyUpgrade`, `Ability` (ctx `{ Family }`), `Splash`, `Gift`,
`LighthouseLit`, `LevelUp` (ctx `{ Level }`), `QuestClaim`.

### 12.9 Saved data (DataStore `GlimmerCove_v1`, key `p_<userId>`)

```
{ v = 1,
  pearls = 0, shells = 0, xp = 0, level = 1,
  upgrades = { bucket = 0, scoop = 0, stride = 0, pool = 0, clam = 0 },
  glims = {},                      -- ["species:variant"] = times caught
  residents = {},                  -- array of keys, "" = empty
  pendingPearls = 0, lastAccrue = 0, lastSeen = 0, rested = 0,
  tools = { Owned = { net_trusty = true }, Equipped = { Net = "net_trusty", Bell = "bell_brass", Wand = "wand_reed" } },
  charms = { Owned = {}, Equipped = { "", "" } },
  presets = {},                    -- array of { Tools = {...}, Charms = {...} }
  mastery = { Net = 0, Bell = 0, Wand = 0, Care = 0 }, masteryRank = { Net = 0, Bell = 0, Wand = 0, Care = 0 },
  sets = {},                       -- [setId] = true when claimed
  cosmetics = { Owned = {}, Equipped = { Title = "", Trail = "", Bubble = "" } },
  decor = { Owned = {}, Slots = { "", "", "", "", "", "", "", "" } },
  quests = { day = 0, daily = {}, trio = false, week = 0, weekly = { id = "", p = 0, c = false } },  -- daily: { id, p, c }
  streak = { count = 0, lastDay = 0, weeks = 0 },
  season = { number = -1, stars = 0, free = {}, premium = {}, hasPremium = false },
  social = { day = 0, gifts = {}, splashes = {} },   -- userId strings -> true for today
  boosts = { pearlUntil = 0 },
  stats = { catches = 0, delivered = 0, lit = 0 },
  purchases = {},                  -- [purchaseId] = unix time, last 50
  tutorial = false }
```
Load with `pcall` and retries (backoff 1, 2, 4 s); if loading fails the player gets a temporary profile
that is never saved. Save on leave, on `BindToClose` and every 120 s. Studio without API access works
with temporary profiles.

### 12.10 Rules for all code

- The server owns pearls, shells, stars, XP, the bucket, the journal, residents, purchases. The client
  only draws and asks.
- Every client remote: `typeof` check of every argument, string length <= 40, integer and range checks,
  `RateLimit.check` (0.2 s default), profile must be loaded.
- Paid things never change odds (15). Odds change only through `WorldMods` rows that are free for all.
- Effects are pooled (`Fx`), node visuals are built only near the camera, decorative Parts go through
  `Perf.decor`, no per-frame work on the server, server loops tick at 0.1 to 5 s.
- Works with every asset id empty: meshes fall back to primitives, materials to plain Material and
  Color3, sounds to silence.

## 13. Monetization (optional, fair, ids and prices in `src/shared/Data/Store.luau`)

An id of 0 disables the entry: the card shows "Coming soon" and `MarketplaceService` is never called.

| Key | Type | Robux | Gives exactly | Why it does not block free players |
|---|---|---|---|---|
| keeper | Pass (anchor) | 799 | Clam auto-collects every 60 s while online; clam capacity x2; title "Keeper"; decor Golden Lantern | Convenience and a bigger rest buffer. Free players collect by hand and earn the same rate. |
| big_bucket | Pass | 149 | +3 bucket capacity | Fewer walks home. The free bucket upgrade reaches 20. |
| loadout_pro | Pass | 99 | +3 loadout presets | Convenience only. |
| festival_decor | Pass | 129 | 6 decor items: fest_flag, fest_lantern, fest_arch, fest_palm, fest_bench, fest_buoy | Cosmetic. |
| sparkle_trails | Pass | 79 | trails sparkle pink, blue, gold; title "Supporter" | Cosmetic, donation style. |
| tide_snack | Product | 9 | Pool production x2 for 10 minutes (time stacks) | Deterministic speed-up. Also the rewarded ad reward. |
| glow_bell | Product | 49 | Starts a Glow Hour (3 min, XP x2 and pearls x2) for the whole server | A gift to everyone present; the lighthouse gives the same for free. |
| star_pouch | Product | 59 | 60 Star Shells | Cosmetic currency that is also earned by play. |
| season_premium | Product | 249 | Unlocks the premium track of the current season (10 listed rewards) | Cosmetics and a few pearl bundles; the free track has its own 10 rewards. |
| Roblox Premium | Perk | | +10% pool production, bubble_premium | Small thank-you; supports Premium payouts through longer sessions. |
| Rewarded ad | Optional | | One tide_snack per watched ad, player-initiated, at most once per 10 minutes | Off by default (`Config.Monetization.RewardedAds.Enabled = false`); the game needs about 2,000 monthly visitors to be eligible. |

Every card states the exact contents before the purchase prompt. No timers on offers, no pop-ups during
play, no "last chance" messages. The Store button never shows a badge.

## 14. Content waves after the first version (data only)

| Wave | Theme | Adds |
|---|---|---|
| 1 | Moonlit Shores | 10 species spread over the three zones (new night and high-tide Glims), 2 seasons (Coral Carnival, Pearl Moon) with their variants and 20 rewards each (10 cosmetics and 10 decor rows), 4 daily and 2 weekly quests, 2 sets, 2 charms |
| 2 | Mangrove Maze | New zone (Kelp archetype, Lure, level 12) north of Kelp Shallows (X 120..320, Z -186..-60) with 8 species, 2 bells, 1 set, 2 daily quests, 4 decor rows |
| 3 | Sunset Reef and Glass Flats | Two zones: Sunset Reef (Terraces archetype, Bubble, level 16) north of Coral Terraces, and Glass Flats (Flats archetype, Scoop, level 20) south of Kelp Shallows; 12 species, 2 nets, 2 wands, 3 charms, a new variant "Coral" (1/60), 2 seasons (Tide Fair, Star Harvest), 3 sets |

Each wave is one task that only touches `src/shared/Data/*.luau`. If a wave needs code, the systems are wrong.

## 15. Compliance checklist

1. All ages: no violence, no scary content, no damage, no death. Glims are caught gently and live in a pool.
2. No copyrighted or branded content, no real brands, original names and creatures only.
3. **No paid random items.** Nothing bought with Robux or with Star Shells is random or changes any
   probability. Tools, charms and passes have no odds fields. Odds change only through weekday themes,
   seasons, night and Spring Tide, which are free and identical for everyone.
4. Every purchase shows its exact contents first. Prices are in Robux in data.
5. No pay-to-win walls: every zone, tool, charm and Glim is reachable for free. Paying saves time or decorates.
6. No dark patterns: no decay, no streak loss, no countdown offers, no forced ads, no purchase pop-ups,
   seasons return, unclaimed season rewards are granted automatically.
7. Social safety: default Roblox chat only, no custom text input, no trading; gifts create a fixed
   reward and move nothing between inventories. Signs show `DisplayName` only.
8. No off-platform links or asks. No requests for likes, favourites or follows in exchange for rewards.
9. Rewarded ads follow the Roblox rules: player-initiated, reward disclosed, reward is a fixed
   developer product, never a gate, shown from a panel while the character is safe.
10. Data: only gameplay progress is stored, keyed by UserId.

## 16. Out of scope (deliberately not built)

Player-to-player trading or item transfer. Stealing from other players. Combat, health, enemies.
Diving, free swimming in 3D or boats (deep water only floats players at the surface, GDD 8). Free placement building (decor uses
fixed anchors). Custom chat, guilds, global leaderboards (`OrderedDataStore`). Pets that fight or level
by feeding. Paid currency for pearls. Loot boxes, wheels, eggs or any paid chance. Music tracks.
Session locking across servers (single `SetAsync` with retries is accepted for v1). Localisation
(English strings in data, ready to be moved to a table later).

## 17. Build phases (see tasks.json)

| Phase | Tasks | Result |
|---|---|---|
| A. Vertical slice | T01 to T23 | First playable: clock, island, Shell Flats, catch, parade, cove, pearls, upgrades, save, HUD, journal |
| B. Retention | T24 to T29 | Lighthouse and Tide Haul, quests, streak and rested, seasons, Goals panel, event banners |
| C. Horizontal | T30 to T43 | Kelp Shallows and Coral Terraces with their mechanics, abilities, tools and charms, mastery, sets, cosmetics, decor, social, monetization |
| D. Content waves | T44 to T46 | Three data-only waves |
| E. Polish | T47 to T50 | Tutorial, juice, ambience, performance and device pass |

The first playable version is phase A (23 tasks). The game is playable in Studio from T19 on.
