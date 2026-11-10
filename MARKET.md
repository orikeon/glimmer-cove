# MARKET.md: what works on Roblox in 2026, and what we build from it

Written before the GDD. Sources: the notes in `BRIEF.md` (Nov 2026) plus a web check on 2026-11-10.
Tracker numbers are approximate and differ between trackers; treat them as orders of magnitude.

## 1. The market in my own words

**Two kinds of hit sit side by side.**
- *Chaotic collect / hatch / steal games.* A plot that shows off rare creatures, a very short reward loop
  (grab, hatch, earn, upgrade) and other players as the source of drama. They reach enormous peaks and
  fall fast when the single joke wears out.
- *Calm "come back daily" games* (Grow a Garden, Fish It). Things keep growing while you are away, stock
  and weather rotate on a clock, and the session is a relaxed check-in that often turns into half an hour.
  Smaller peaks, healthier tails.

**Evergreens** survive on identity instead of novelty: Brookhaven (free-form social play, almost no
update pressure), Adopt Me! (pets plus collection and cosmetic updates a young player understands at
once), Blox Fruits (deep long-term progression), Murder Mystery 2 (seasonal events that spike and settle).

**Retention patterns that repeat:** daily rewards and streaks, limited-time content every one to two
weeks, collection sets, co-op that makes inviting a friend the natural move, rested or offline bonuses
instead of decay.

**Hard numbers from the brief:** sessions under 6 minutes die (D1 below 10%); hits sit at 19+ minute
sessions with several sessions a day; more than half of players log in at least twice daily. Plain
simulators, simple obbies and generic tycoons are saturated.

**Money:** repeatable developer products earn the most, passes sell permanent perks, Premium payouts
reward time spent, rewarded video reaches non-spenders, and one expensive pass anchors the mid tiers.

## 2. What the web check confirmed or added (2026-11-10)

| Finding | Source | Why it matters to us |
|---|---|---|
| Steal An Egg averaged about 1.5M players a day over Aug 7 to Nov 9, 2026; trackers record an all-time peak near 14.3M on Sep 19, 2026. Average playtime 15.5 min, 7 players per server. The brief's "~1.6M CCU" matches the daily average, not the peak. | [Statroblox](https://statroblox.com/top-100/2026), [Rolimon's](https://www.rolimons.com/game/107778070777162) | Creature collecting with a show-off base is still the largest audience. Small servers (7 to 8) are normal for plot games. |
| Its September event runs on a clock: every 30 minutes the map is invaded and players earn an event currency for an event shop. | [timesaver.gg](https://timesaver.gg/blog/steal-an-egg-dr-scramble-event) | Recurring world events on a fixed short timer plus an event currency is the current event template. |
| Escape Tsunami For Brainrots peaked near 5.0M on Jan 24, 2026 and now sits at a few thousand players; average playtime 11.7 min. | [Rolimon's](https://www.rolimons.com/game/131623223084840) | "Run out, grab, get back before the wave" is a strong hook, but a single-note chaotic loop does not hold. Keep the hook, add depth and calm. |
| Steal a Brainrot was reported above 25M concurrent in Oct 2025; its monthly peaks shrank through 2026, though it still out-populates Grow a Garden (median about 143k vs 31k in early Sep 2026). | [ROLearn](https://rolearn.dev/case-studies/brainrot-game-meme-culture-25m-ccu/), [earnaldo](https://earnaldo.com/blog/grow-a-garden-vs-steal-a-brainrot) | Meme-driven identity ages. An original, friendly creature cast ages better. |
| Murder Mystery 2 and Blox Fruits were back in the live top five during Halloween events; Brookhaven leads all-time visits (about 88B). | [Zing charts](https://zing.co.uk/industry-resources/roblox/charts/), [Statista](https://www.statista.com/statistics/1220905/roblox-most-visited-games/) | Seasonal events reliably lift evergreens. Plan a season framework from day one. |
| Rewarded video ads are open to all ads-eligible creators. The reward must be a developer product that is also sold in the in-game shop, worth roughly 3 to 10 Robux, never randomized, never a progress gate. The game needs about 2,000 monthly visitors first. | [Roblox docs](https://create.roblox.com/docs/production/promotion/rewarded-video-ads) | Our ad reward is the cheapest fixed boost product; the feature ships switched off. |
| Paid random items now explicitly include anything bought with Robux *or with currency bought with Robux*, and also **luck boosts and other probability modifiers**. They need numeric odds disclosure and `PolicyService` gating. | [Roblox docs](https://create.roblox.com/docs/production/monetization/paid-random-items) | Hard design rule: nothing a player can pay for may touch odds. Odds change only through free world events. |

Not verified: the session-length and D1 figures and the "half log in twice daily" figure (taken from the brief as given).

## 3. Design patterns extracted

1. **A plot that displays what you collected.** The base is the trophy shelf and the income source.
2. **A reveal every 10 to 20 seconds.** The loop is "small action, surprise, number goes up".
3. **A shared clock.** Stock rotations, invasions and weather make "now" different from "later" and give friends something to call out.
4. **Out-and-back runs with a soft timer.** A trip has a beginning, a peak and a return; the timer creates tension without needing a penalty.
5. **Things happen while you are away.** Offline growth turns a 3 minute check-in into a reason to stay.
6. **Collections with visible gaps.** Silhouettes and "4 of 6" counters pull harder than raw power.
7. **Events as data.** The same systems are re-skinned every two weeks with a new currency sink.
8. **Friends make it better, strangers cannot make it worse.** Co-op meters and gifts, no item trading, no theft from young players.
9. **Sidegrades over ladders.** Choices that change how you play keep older players without walling off new ones.
10. **Fair money.** Fixed, visible contents; convenience and decoration; one anchor pass; boosts that also help the whole server.

## 4. Three concepts

### A. Glimmer Cove (tide-clock creature collecting)
A warm island where the sea follows a real clock. Every ten minutes the tide goes out and the seabed
opens up; players run out with a bucket, flip shells and catch small glowing creatures called Glims, then
carry them home in a parade to their own cove pool, where the Glims make pearls even while the player is
offline. High tide, night, the half-hourly Spring Tide and the day of the week each bring different
creatures. Other zones use other tools (a bell to charm shy Glims, a wand to ride updrafts after bubbles).
The whole server fills a lighthouse together to trigger a glow hour.

### B. Cloud Shepherds (co-op herding in the sky)
Players herd fluffy cloud animals across floating islands into pens before the wind changes, then breed
and decorate a sky ranch. Strong co-op fantasy, but the fun depends on flocking behaviour and physics
that are hard to make reliable from code that cannot be playtested during the build, and the loop has
fewer natural collection gaps.

### C. Night Market Makers (cozy stall crafting)
Players gather ingredients by day, craft snacks and trinkets, and run a decorated stall for rotating
visitors at night. Good expression and daily rhythm, but it leans on economy balance, raises an
expectation of player-to-player trading (moderation risk), and its first minute is menus, not action.

## 5. Scores (1 = weak, 5 = strong)

| Criterion | A. Glimmer Cove | B. Cloud Shepherds | C. Night Market Makers |
|---|---|---|---|
| Retention (daily and weekly reasons, long sessions) | 5 | 3 | 4 |
| Horizontal depth (sets, zones, builds, expression) | 5 | 3 | 4 |
| Buildable from primitives, robust without playtests | 4 | 2 | 4 |
| Broad appeal, ages 7 to adult | 5 | 4 | 3 |
| Guideline safety | 5 | 5 | 4 |
| **Total** | **24** | **17** | **19** |

## 6. Decision: build A, Glimmer Cove

- **It is a composite, not a copy.** It takes the display plot and constant reveals of the collect games
  (patterns 1, 2), the out-and-back run of the tsunami games with the penalty removed (4), the offline
  growth and calm of the garden and fishing games (5), and a world clock that is the sea itself (3).
  No stealing, no memes, no borrowed characters.
- **The clock is free content.** Tide, day and night, Spring Tide, weekday themes and two-week seasons
  are all computed from server time, so every server shows the same sea and "now" always matters.
- **It is safe to specify.** Catching uses `ProximityPrompt` (touch, gamepad and keyboard for free),
  creatures are a handful of body shapes recoloured by data, and the tide is one moving water plane.
  Nothing depends on physics tricks or on a single asset.
- **Horizontal by construction.** Each zone has its own tool and ability, charms and tools are trade-offs,
  pool residents have traits, and the journal, sets, mastery, cosmetics and cove decor all grow sideways.
- **Fits the money rules.** Purchases are convenience, decoration, deterministic boosts and a server-wide
  glow hour that benefits everyone. Odds are never for sale.

Risks and answers: a new player may arrive at high tide (answer: the shore ring always has creatures and
the tutorial text adapts); walking to the cove could feel slow (answer: 10 second walk, Dash ability, a
Home button); many systems (answer: every one is a data table plus a small service, and the vertical
slice is playable after the first third of the tasks).
