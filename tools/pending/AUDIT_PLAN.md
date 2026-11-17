# Аудит и чистка кода: T134–T154

Цель: убрать мёртвый код и дубли, упростить, выровнять паттерны, закрыть дыры в серверной валидации и утечки соединений на клиенте. **Поведение игры не меняется.** Каждая задача сама проверяет grep'ом ссылки перед удалением и пишет в финальном сообщении списки «KEPT (unsure)» и «TO DELETE». Номера = порядок выполнения (add_task.py раздаёт T-NEXT по порядку).

Замеры на 2026-11-17: src/ = 40 669 строк, 124 файла.

## Перед стартом (вручную, один раз)

1. `tasks.json` сейчас помечен как изменённый (похоже, только переводы строк). Закоммить его или откати, иначе `build` откажется стартовать без `--allow-dirty`.
2. У кодера нет `rm`/`git rm`/`git mv`: в `orchestrate.py`, `TOOLS["coder"]` добавь `Bash(git rm:*),Bash(git mv:*)`. Без этого T134 и удаление файлов в остальных задачах уйдут в список «TO DELETE» (тогда удалишь руками).

## Порядок и зависимости

| # | Задача | Сфера | Строк | Зависит от |
|---|---|---|---|---|
| T134 | repo_hygiene | `_reference/`, отслеживаемые *.bak, tools/preview_*, make_template.py | вне src | — |
| T135 | environment_sound | Horizon, Ambience, Lighting, Fx, SoundLib, MeshFactory, **Quality.onChanged** | ~2 550 | — |
| T136 | loading_streaming | Loading.client, Perf, Main.client | ~1 150 | — |
| T137 | glims_client | NodeVisuals, CatchFx, AbilityController, KelpDetail, Swim, **общий rarityColor** | ~2 650 | T135 |
| T138 | ui_libs | Panel, Ui, Responsive, SlotGrid, Inventory, ItemIcon, **новый Lib/Read.luau** | ~2 900 | — |
| T139 | hud_small_ui | Hud, Toasts, State, Tutorial, EventBanner, Badges, Settings, GamepadNav, LayoutAudit, Dev-пробы | ~2 860 | T138 |
| T140 | goals_journal_panels | GoalsPanel, JournalPanel | ~1 690 | T138 (T137) |
| T141 | gear_friends_panels | GearPanel, FriendsPanel | ~1 360 | T138 |
| T142 | cove_panel | CovePanel (самый большой файл) | 2 352 | T138 (T137) |
| T143 | server_core | DataService, State, Stat, Economy, RateLimit, **новый server/Util.luau** | ~1 115 | — |
| T144 | server_progression | Progress, Upgrade, Mastery, Quest, Login, Season, Set | ~1 470 | T143 |
| T145 | server_social_meta | Social, Safety, Settings, Telemetry | ~990 | T143 |
| T146 | server_gear_cosmetics | Loadout, Cosmetic | ~860 | T143 |
| T147 | server_cove_economy | Cove, Decor, Plot, Lighthouse, DecorPrice | ~2 170 | T143 |
| T148 | monetization | MonetizationService, Data/Store, StorePanel | ~1 110 | T138, T143 |
| T149 | glims_server | Spawn, Catch, Ability, Nodes/*, Roll, KelpLayout | ~2 670 | T143 |
| T150 | world_zones | WorldService, ZoneBuilder, Geometry, Props, PropProbe, ZoneUtil | ~2 750 | — |
| T151 | cove_build_visuals | CoveBuilder, CoveUpgradeBuilder, DecorBuilder, CoveVisuals | ~2 930 | T135, T147, T150 |
| T152 | map_audit_tide | MapAudit, MapProbe, NodeAudit, WorldClock, TideController | ~2 040 | T150, T151 |
| T153 | config_shared | Config.luau целиком, Remotes, Signal, Format | 2 191+ | все выше |
| T154 | tools_orchestrate | orchestrate.py, tools/*.py | ~1 050+ | запускать отдельно |

Логика порядка: сначала то, что не трогает код игры (T134), потом изолированный клиент (окружение, загрузка, визуалы ловли), потом UI (сначала библиотеки, потом панели), потом сервер (сначала ядро и общий Util, потом сервисы, монетизация в конце серверного блока), потом карта (самое рискованное, под MapAudit/MapProbe), затем сами аудиторы, в конце Config целиком и пайплайн.

## Проверка после каждой задачи (Reign, Studio)

- Play Solo, Output без новых ошибок и предупреждений.
- Для серверных задач с ремоутами: локальный сервер на 2 игрока.
- T149–T153: MapAudit / MapProbe / NodeAudit — те же сводки, ноль проблем. Перед T150 сохрани их вывод, чтобы сравнить.
- Если что-то сломалось: `git revert <коммит задачи>`, коммиты маленькие, по одному на задачу.

## Уже найдено при планировании

- `toast()` скопирован в 13 серверных сервисах (11 побайтно одинаковые), `levelOf` в 9 файлах, `finite` в 5, `validId` в 3 → server/Util.luau (T143).
- `num`/`tbl`/`str` читалки State скопированы в 10+ клиентских панелях → client/Lib/Read.luau (T138).
- Подписка на `SavedQualityLevel` скопирована 5 раз (Horizon, KelpDetail, CoveVisuals ×3) → `Quality.onChanged` (T135).
- 12 ключей Config без единой ссылки (остатки шаблонного проекта: Supercell, Immunity, Siphon и т.п.).
- Все 36 Remotes используются с обеих сторон, все контроллеры и сервисы подключены в ORDER: мёртвых модулей в src нет.
- «Дубль LayoutAudit» — это копия в `_reference/`, живой файл один (src/client/Controllers/LayoutAudit.luau).
- Dev-скрипты (MapProbe, NodeAudit, LayoutProbe, InventoryProbe, SoundCalibrate) уже закрыты `RunService:IsStudio()`.
