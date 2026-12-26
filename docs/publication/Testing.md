# Testing AI Enemy Director

A change goes through four layers: single Lua modules, small scenes in the real engine, whole wars against test bases, and the Windows host with the real model. Each layer answers a different question.

Use a separate mod folder and a disposable save for every run. The runners write their reports under `out/`. Private saves, logs and host profiles stay on your machine.

## The test wars

This test is behind the figures in the README. It asks how much more an enemy with the mod destroys than the enemy of the base game.

**The game.** [`qa/scenarios/war-map`](../../qa/scenarios/war-map) builds a base with what a player would have there, and lets the enemy come. Pollution, evolution and attack groups are the game's own. A script plays the defender: some time after an attack it repairs and rebuilds, and on every base but Fortress it adds gun turrets. A war lasts 60,000 ticks, about 17 minutes.

**A fair start.** For each seed, the base game alone makes the map and saves it. The base game and 0.42 both start from this one save.

**The build.** The wars were played with the package of 0.42.21 that is released. For 0.43 we did not measure again: it changes what the enemy does with ruins and with animals that explode, and the test bases have neither. To make sure, we played one war (seed 17) on each of the nine bases again with 0.43. Each ended with exactly the same figures as with 0.42.

### What is counted

We count the destroyed buildings by the raw resources they cost: ore, coal, stone and wood. Turrets count.

Walls and gates do not. A wave that chews at a closed wall does no harm to the factory behind it, and the mod tears down only one narrow way. This way of counting dates from 0.35. We chose it after we had seen the first wars of that version, and it favors the mod. The figures here cannot be compared with those we published for other versions, because the scene has changed as well.

### The bases

Each base is a file in [`qa/scenarios/war-map/bases`](../../qa/scenarios/war-map/bases) and works as a factory: its machines have power and material, its turrets are loaded and its trains run. The seed moves the weak places, and it turns and mirrors every base but `classic`.

| Base | What it is | Where it is weak |
| --- | --- | --- |
| `classic` | A square factory with chemical science and two outposts, our oldest test base | One light side with a road through it |
| `starter` | The first hours: small mines, stone furnaces, first science | No wall, and only some lone gun turrets |
| `frontier` | A middling base, its defense half built | Walls that end in the open, no wall in the south, the iron mine outside |
| `corner` | A double wall whose outer line ends at a corner, with drills right behind it | Few turrets elsewhere, a gate, and on some maps an open road |
| `woods` | A base in a dense wood that reaches up to its wall | A gap behind trees |
| `cliffs` | A base in a bowl of cliffs with two passes | One pass has turrets but no wall, and there is a gap in the cliffs |
| `lakes` | A base on a tongue of land, with flamethrower turrets on the way in | The power plant stands outside the wall |
| `outposts` | A factory that lives from four mines far away, by belt and train | The mines are guarded very unevenly |
| `fortress` | A finished late base: a closed ring in depth with lasers, fire and robots | One side has a thinner wall and gun turrets only |
| `large` | More than 30,000 buildings behind one ring | Only for the cost of the mod, not for wars |

For each war the scene also records how long enemy units stood idle in the reach of a loaded turret, how many attacks hurt a building or came behind a line, and how the scouts fared. [`qa/compare_arms.py`](../../qa/compare_arms.py) reports each base by itself.

### 0.42 against the base game

Each number is the mean of 8 wars (seeds 17 to 24) on Nightmare and Factorio 2.1.28, without the model. The base game has no difficulty of this kind. The last column shows how much more 0.42 destroys, and in brackets the 95% interval of a bootstrap over the seeds. When the interval holds zero, the test cannot tell the two apart.

| Value destroyed | Base game | 0.42 | 0.42 against the base game |
| --- | ---: | ---: | --- |
| Starter | 1,776 | 2,285 | +29% (+8% to +58%) |
| Classic | 3,648 | 18,648 | +411% (+223% to +744%) |
| Corner | 620 | 6,757 | +989% (+777% to +1377%) |
| Frontier | 603 | 6,265 | +939% (+772% to +1167%) |
| Woods | 445 | 4,773 | +973% (+650% to +1540%) |
| Cliffs | 1,490 | 12,267 | +723% (+393% to +1602%) |
| Lakes | 1,070 | 8,282 | +674% (+310% to +1425%) |
| Outposts | 1,802 | 14,265 | +691% (+387% to +1103%) |
| Fortress | 472 | 9,844 | +1986% (+1221% to +3606%) |

0.42 destroys more than the base game on all nine bases, and the whole interval lies above zero on each of them.

![Nine test bases from above, from a few machines with lone guns to a fortress behind rows of walls, with their walls and turrets marked.](gallery/bases.png)

![Bars for the base game and 0.42 on each of nine test bases: the value destroyed in a war, walls not counted.](gallery/comparison.png)

### The difficulties

The same wars on Easy, Medium and Hard, on two of the bases. The columns for the base game and Nightmare are those of the table above.

| Value destroyed | Base game | Easy | Medium | Hard | Nightmare |
| --- | ---: | ---: | ---: | ---: | ---: |
| Classic | 3,648 | 3,543 | 5,658 | 7,787 | 18,648 |
| Frontier | 603 | 1,177 | 1,398 | 2,951 | 6,265 |

On Classic, Medium, Hard and Nightmare destroy more than the base game, and 8 wars cannot tell Easy from the base game. On Frontier, Easy, Medium, Hard and Nightmare destroy more than the base game. 8 wars cannot tell Easy from Medium.

![Bars for the base game and for Easy, Medium, Hard and Nightmare on two test bases: the value destroyed in a war, walls not counted.](gallery/difficulties.png)

[`qa/war_comparison.py`](../../qa/war_comparison.py) writes the [data by base](gallery/comparison.json) and the [data by difficulty](gallery/difficulties.json) from the wars, also the value inside the walls, the turrets and the units lost.

### What the test does not show

- **We built the bases ourselves.** We tried to build them as players do, but they are nine bases and not yours.
- **We used the bases while we built the mod.** We tried changes for 0.42 on them with seeds 1 to 8. The figures here come from seeds 17 to 24. On these we tried no change of 0.42, but our final wars of earlier versions were played on them, and we had looked for weak points of the mod in those. The bases themselves are the same all along, and that may favor the mod a little.
- **A script is no human player.** It does not hunt scouts, fight in person or change its plan. So the wars show nothing of what the enemy does about a player on foot, or while he is away at a nest.
- **Single wars swing widely.** On the same base one war can end with almost nothing lost and the next with thousands. Only the mean of many wars says something, and 8 are few: a small difference stays hidden.
- **One version of the game.** The wars ran on Factorio 2.1.28 only. On 2.0.77 we ran the scenes below and measured the cost, but no wars.
- **No other mods.** No war was played with one. [Real mods](#real-mods) had short fights of their own.
- **Next to nothing of the growth with your land.** The bases hold about 8 to 45 chunks with buildings, and the enemy begins to grow at 30. Only on Fortress is it a little stronger for that. [A large factory](#a-large-factory) has a run of its own.
- **Little of the adaptation.** In 17 minutes a base sees few beaten waves. A long game has many more of them.
- **One stage at a time.** Each war starts with a finished base and lasts 17 minutes. The test says nothing about games of many hours, Space Age or very large factories.
- **No model.** The model did not play in these wars. [With the model](#with-the-model) has wars of their own.

### With the model

We played 16 more wars of 0.40 with Liquid d1-2B on the Windows host, on Classic and Corner, on Nightmare and Factorio 2.1.28. They began with the same start saves as the wars without it (seeds 17 to 24).

| Value destroyed | With the model against without it |
| --- | --- |
| Classic | +5% (-17% to +33%) |
| Corner | -3% (-20% to +14%) |

**We could not show that the model makes the enemy more dangerous.** Both intervals hold zero. The host asked the model at most five times in a war, and in 8 of the 16 wars an answer changed what the rules would have done. Three of these 8 ended better for the enemy and five worse. With so few questions, 16 wars cannot tell its choices from chance.

The model got 36 questions. No answer was late or invalid. The model was not played again with 0.42: its two questions are the same.

### Attacks at night only

This setting is off unless you turn it on. We played 8 wars of 0.40 with it on Classic and on Frontier, on Nightmare and Factorio 2.1.28 with seeds 1 to 8, and set them against the wars of the same seeds without it.

| Value destroyed | Classic | Frontier |
| --- | --- | --- |
| Attack at night only | -29% (-49% to -5%) | -4% (-14% to +9%) |

With it, the enemy destroyed less on Classic. In two further wars we wrote down every wave that left its base: by day, waves left only for an open hole.

### A large factory

The test bases are small. So we also ran 0.42 on the save of a large player-built factory, on Nightmare and Factorio 2.1.28, for 26 minutes of the game on a server without a player. It is one save and one run, and nobody defended it but its turrets, walls and robots. The save is private and not in this repository.

| | |
| --- | ---: |
| Chunks with buildings, about | 1,700 |
| Strength of the enemy by the rule of growth | 19 times |
| Animals out in waves at once, at most | 1,330 |
| Script of the mod, ms a tick | 1.1 |
| Whole update of the game, ms | 7 |
| One working tick in a hundred takes at least, ms | 8 |
| Longest tick of the script, ms | 104 |

At 60 UPS a tick has 16.7 ms, so the longest ones can show as a short stutter. The longest was one tick alone, and the next one took 47 ms. Easy, Medium and Hard were not played on it.

### A recorded war

![A test factory from above: walls, turrets and buildings that fell lie as wrecks on red ground, and orange lines show the recorded ways of the animals that came in.](gallery/breakthrough.png)

Of the 8 wars of 0.42 on Cliffs, this is the one in which the mod destroyed the most inside the factory. It is no typical one. [`qa/record_ways.py`](../../qa/record_ways.py) played it once more from the same save and wrote down where every animal went; it takes the recording only when the same buildings fall in the same ticks.

<details>
<summary>Run it yourself</summary>

Use Python 3.12 or later on Linux or WSL, with the official headless archive of the engine and the built game ZIP:

```sh
python3 qa/war_runs.py --engine factorio-headless_linux_2.1.28.tar.xz --package factorio-enemy-director_0.42.21.zip --output out/war-map --base all --arm base --arm alone --difficulty nightmare --seeds 17-24
```

- Keep the output folder. [`qa/compare_arms.py`](../../qa/compare_arms.py) sets the next version against it, on the same bases and seeds, and no war of the older version is played again: `python3 qa/compare_arms.py old=out/war-map new=out/war-next --pair old/alone new/alone`.
- `--base corner` plays one base. The option can be repeated, and `--base all` plays every one but `large`. Without it `classic` is played.
- `--difficulty nightmare` sets the difficulty of the mod. Without it that is Medium.
- `--nests 8` leaves 8 of the 24 nests of `classic`, spread over its four enemy bases: the war of a small colony.
- `--quiet` plays the war of a clean factory: no native group forms, and the colony has a full bank.

[`qa/war_bases.py`](../../qa/war_bases.py) checks that the bases work. Each one plays ten minutes without enemies:

```sh
python3 qa/war_bases.py --engine factorio-headless_linux_2.1.28.tar.xz --base all --seeds 1-8 --output out/war-bases
```

[`qa/war_comparison.py`](../../qa/war_comparison.py) compares the mod and its difficulties with the base game for the pictures, and [`qa/compare_arms.py`](../../qa/compare_arms.py) gives the gains with their intervals. [`qa/war_figures.py`](../../qa/war_figures.py) compares the mod with and without the model. [`draw_figures.py`](draw_figures.py) draws the images. [Which script writes which data](gallery/Captions.md#drawing-them-again)

</details>

## Cost per tick

We measured 0.42 on our test base Large, on Nightmare and without the model. Large has more than 30,000 buildings and twelve enemy bases around it. It holds about 280 chunks with buildings, so by the rule of growth the enemy there is about 5 times as strong. One save was played four times without and four times with the mod, by turns, for 30,000 ticks each. The table shows the means of these runs. The script was then timed in a run of its own.

| ms | Factorio 2.0.77 | Factorio 2.1.28 |
| --- | ---: | ---: |
| Whole update without the mod | 1.8 | 1.7 |
| Whole update with the mod | 2.9 | 3.1 |
| Regular work of the script, per tick | 0.37 | 0.42 |
| Its event handlers, per tick | 0.09 | 0.12 |
| One step of the regular work, mean | 0.4 | 0.4 |
| One step in twenty takes at least | 2.1 | 2.5 |
| Longest step | 20 | 25 |

The script does its regular work in steps, one every 15 ticks. With a factory as large as this one it is split into parts, so that most ticks have one, and each part counts as a step of its own. The first row of the script spreads it over all ticks. The handlers answer the game's events, such as hits, deaths and births. The whole update holds all that the mod brings: its script, the units it leads with their paths, and what they do to the factory. At 60 UPS a tick has 16.7 ms.

![The time of the mod's script on a large test factory, and bars for the time of a whole update without and with the mod on two versions of Factorio.](gallery/performance.png)

[`qa/mod_cost.py`](../../qa/mod_cost.py) measures the cost on a base of the war map, `large` unless `--base` names another. Run it on a quiet machine:

```sh
python3 qa/mod_cost.py --engine factorio-headless_linux_2.1.28.tar.xz --package factorio-enemy-director_0.42.21.zip --seed 1 --difficulty nightmare --output out/mod-cost
```

It keeps the save as `start.zip`. With `--save` in place of `--seed`, another version of the mod is measured on the same base.

## Real mods

Up to 0.41 the Director was checked with a small test mod of our own only. For 0.42 we ran it together with real mods from the mod portal, on the headless server. Factorio+ was tested for 0.43.

**One by one.** Each mod ran alone with the Director and the mods it needs itself, without the list of blocked mods. First came 20 seconds on a new map, then a fight: a base of nests against a walled factory with six gun turrets, on Nightmare, 12,000 ticks (3 minutes and 20 seconds), with one seed and a full bank. The mods for Factorio 2.1 ran on 2.1.28, those that exist for 2.0 only on 2.0.77. A mod passed when no error came and waves got inside the walls.

**Mods with enemies** had longer fights of 12,000 to 24,000 ticks against bases of their own nests. We looked whether the nests found a base, whether clutches of their animals hatch, whether a wave with them gets inside the walls and whether its target falls. Armoured Biters and Bob's Enemies ran on both engines, the others on 2.1.28. Bob's Enemies and Toxic Biters joined a running save. Bob's Enemies, Explosive Biters, Toxic Biters and Armoured Biters were removed from one. [All mods by name, and their limits](Portal-FAQ.md#does-the-director-work-with-other-mods)

**Factorio+** 2.12.9 ran on 2.1.28 with builds of 0.43: fights of 12,000 and 24,000 ticks against bases of vanilla nests, of all its nests and of its blaster nests, one of them with Space Age, and three natural maps of 36,000 ticks with its ruins and a small factory 150 tiles from a nest. We looked for errors, whether waves got inside the walls, whether a ruin became a target and whether the scouts found the factory without help. It was also added to a running save and removed again. Explosive Biters was played once more, too.

**What came out.** All mods that we name passed. With Factorio+, no ruin became a target, and on all three maps the waves destroyed the factory. With Rampant, fixed the Director got no wave out, so it stays blocked. Three more mods did not run on 2.1.28, and did not without the Director either.

**What this does not show.** It was one base, one seed and some minutes for each mod. Most ran with the released package. Armoured Biters, Proto-biters, Water Spitters and Bob's Enemies on 2.0.77 ran with a build shortly before it. The scene filled the bank and named the target. Packs of 5 to 31 mods ran without an error for some minutes. Long games and multiplayer were not tried. We did not measure how hard a game becomes, nor what the mods cost in UPS.

## 1. Lua specs

The more than 100 specs in [`qa/lua`](../../qa/lua) load the modules from `mod/` into Lua 5.2 and drive them through game fixtures, without starting Factorio. They cover each rule on its own: waves, holes, traps, targets, resistances, growth, scouts, budgets and the saves of earlier releases. Install [`lupa`](https://pypi.org/project/lupa/) for Python, then run from the repository root:

```powershell
python qa/lua/check_swarm.py
python qa/lua/test_replicas.py
```

`check_swarm.py` gives every spec a process of its own, as many at a time as there are cores, and reports every spec that fails. With the path of one spec it runs only that one.

`test_replicas.py` runs a host and a guest in two separate Lua machines and checks that their game state stays the same. Multiplayer depends on it.

<details>
<summary>Which spec checks what</summary>

| Spec | Rule |
| --- | --- |
| `wave_adoption`, `waves_lifecycle`, `wave_cycle` | The Director takes over the game's attack groups, gathers them and fills them up. |
| `stock_looks`, `joint_strike` | How a waiting wave walks about, and when the clutches leave: of those that go alone one in each update, and those of several bases for a joint strike. |
| `first_attack`, `night` | When the first attack of the Director leaves on a new map, attacks at night only, and waves that come when a place is dark. |
| `wave_targets`, `outpost`, `target_order` | Where a wave goes and what it attacks first. |
| `woods` | What a wood costs a wave, and the barer way through it. |
| `wave_staging`, `attack_chain`, `focus_fire` | The place before the defense, front and support and how they arrive together, one turret after another. Also what a front does that stands or waits under fire, or is stuck between trees. |
| `wave_march` | What a wave on its way does under fire: one hit never turns it, and it decides once for all its members. |
| `wave_hunt`, `wave_search` | Which player on foot a wave goes after and when it leaves him, and how it searches on inside. |
| `wave_life` | Whole lives of waves with all rules at once, played through the events of the game. |
| `fire_arc`, `turret_cover` | Which ground a turret covers: a flamethrower turret only the side it faces, a gun or laser turret all around. |
| `defences`, `fence`, `turret_priors` | What a turret or a wall of any mod is, told by what it does: its shots, its magazines, its reach and dead zone, and fences that count as walls. |
| `dig` | The way in through a closed line: the fastest one, how wide it must be, and what is closed. |
| `route` | The way round the end of a line: the least exposed way, the cap of twice the direct way, the crossing where the fewest turrets fire. |
| `focus_way`, `killing_ground`, `fire_weight` | The front row first, the dead behind the same turrets, a turret counted by its damage. |
| `breach`, `line_crossing` | The hole, the call, and the way inside. |
| `traps`, `probe` | What a base avoids, and how it looks again. |
| `adaptation`, `resistance`, `role_table`, `nightmare_nests` | What a base learns from beaten waves, which step it answers with and who is marked; what a marked animal resists of a hit, and that every adapted animal of 0.41 becomes a plain one; the Nightmare sizes in ordinary nests. |
| `enemy_families`, `species`, `nest_registry` | Which nests and animals of other mods the Director leads, their role, price and places, the turrets' target lists, and nests that a mod exchanges. |
| `factory_size`, `large_factory`, `strike_share`, `work_phases` | The count of the built chunks, the factor, what it multiplies, how the bases share word, purchases and strikes with a large factory, and how the script spreads its work over the ticks. |
| `hatch_spots`, `weak_wave` | Where waiting animals stand, and what a few animals do before a strong line. |
| `admin_commands` | The orders of an admin and of other mods, their answers and their limits. |
| `wave_questions` | What the model is asked, and the rule when no answer comes. |
| `nest_defense` | How a nest is defended, and how a fight that lasts calls the nests around: who comes, how many, and who stays. |
| `native_economy` | How much room the game gets for its search for ways, that the map's own values come back, and that a save of 0.41 gets its own price back. |
| `wave_log`, `wave_log_waves` | The wave and trail log of the support report: bounds, order and size. |
| `trail`, `perimeter`, `wall_walk`, `way_home`, `lost_routes` | The scout on the pollution trail, along a line, past trees and rocks, on its way home, after losses and after trails that led nowhere. |
| `scout_sight` | How far a scout sees turrets and buildings, and what it makes of a building behind a line. |
| `scout_report`, `vanished_cards`, `lure` | What scouts and waves report as gone, and the decoys. |
| `led_astray` | A scout that the game leads round a wood toward a turret, and one that falls behind its group. |
| `ask_neighbours` | When a base asks the bases around for an open target or for turrets on its ways, who answers, what comes along and what stays out. |
| `messenger`, `relay`, `book_turrets`, `compat_rules` | How a messenger walks and what it carries, which turrets a base keeps, and which updates let it forget. |
| `recon_ledger`, `scout_stock`, `wave_economy`, `difficulty_order` | Budgets for scouting, scouts and waves, and that a harder colony is never the poorer one. |
| `colonies` | The jobs of the colonies, the way of their parties round known turrets, supplies when one way is closed, nests at won outposts, and settlers and artillery. |
| `panel_lines`, `control` | The words and numbers of the window, and what its buttons do. |
| `war_map`, `war_bases`, `war_idle` | The plans of the test bases, and what counts as standing idle. |
| `migration_011`, `migration_020` | Saves from 0.11 and 0.20. |
| `silent_deaths` | A whole game in which units, groups and a nest vanish without an event, as when another mod removes them. |

</details>

## 2. Scenes in both engines

The scenes in [`qa/scenarios`](../../qa/scenarios) build a small situation on a real Nauvis map and run it in Wube's headless engines. **Every test runs on the last Factorio 2.0 (2.0.77) and on the newest 2.1 (now 2.1.28), and on no older one.** [`qa/engines.py`](../../qa/engines.py) holds the two, and its 2.1 entry moves on with each new release of the game. The 2.1 package needs the version it is tested on. A fixture answers in place of the Windows host where a scene needs one. A scene passes only when every assertion holds.

```sh
python3 qa/compat21_scenarios.py --headless-archive factorio-headless_linux_2.1.28.tar.xz --package factorio-enemy-director_0.42.21.zip --previous-package factorio-enemy-director_0.41.21.zip --previous-package factorio-enemy-director_0.40.21.zip --previous-package factorio-enemy-director_0.35.21.zip --previous-package factorio-enemy-director_0.34.21.zip --previous-package factorio-enemy-director_0.33.21.zip --previous-package factorio-enemy-director_0.32.21.zip --previous-package factorio-enemy-director_0.20.21.zip --previous-package factorio-enemy-director_0.11.21.zip
python3 qa/compat20_scenarios.py --engine factorio-headless_linux_2.0.77.tar.xz --package factorio-enemy-director_0.42.20.zip --previous-package factorio-enemy-director_0.41.20.zip --previous-package factorio-enemy-director_0.40.20.zip --previous-package factorio-enemy-director_0.35.20.zip --previous-package factorio-enemy-director_0.34.20.zip --previous-package factorio-enemy-director_0.33.20.zip --previous-package factorio-enemy-director_0.32.20.zip --previous-package factorio-enemy-director_0.20.20.zip --previous-package factorio-enemy-director_0.11.20.zip
```

Add `--case scout-loop` to run one scene. The `--previous-package` files are older releases of the same edition: `migration-030` writes saves with 0.20, 0.32, 0.33, 0.34 and 0.35, `adaptation` one with 0.40 and one with 0.41, `pathing` one with 0.35 and `scout-loop` one with 0.11, and the new version loads them.

<details>
<summary>Examples</summary>

| Scene | What it shows |
| --- | --- |
| `engine-calls` | The engine's commands do what the wave rules expect of them. |
| `engine-calls` (`priors`, `arcs`) | The damage a wave expects from each turret against what the turret does, and the side to which units see a flamethrower turret face against where it really fires. |
| `takeover-probe` | Taking over a native attack group works as the mod needs it. |
| `scout-loop` | A scout follows the trail, searches a line, finds a gap of 30 tiles, goes round a new turret on its way home and reports. |
| `real-pollution` | Coal boilers pollute the air on their own, with no pollution put on the map by the scene. The nests that the plume reaches become scent origins, hatch their own scouts and send one on the trail, and the base learns of the boilers. |
| `nest`, `wounded-escort` | Groups defend a nest and bring the wounded home. |
| `target-choice`, `purpose-targets` | Which building a group attacks first. |
| `adaptation` | A marked animal loses to every hit what an animal loses that resists as much by its prototype, and a herd of them holds out as long. A wave is marked as it sets out. Saves of 0.40 with role units and of 0.41 with adapted animals go on, and so does one that loses a mod with a damage type of its own. A scout in a ring of walls gets out. |
| `foreign-nests` | Nests and animals of a small test mod of our own that exchanges the nests of the game: scouts and clutches hatch there, a wave razes its target, an animal that the mod sends off comes back. The mod joins a running save and leaves one. |
| `tech-progression` | The mod knows which turrets a force can build, and so when more than 50% is fair. |
| `nightmare-nests` | Ordinary nests hatch the Nightmare sizes only with Nightmare hatching. |
| `factory-growth` | 400 chunks with a building each: the count finds them all, the factor follows, and four bases strike together. The count goes on in the loaded save and ends with the setting. |
| `admin-commands` | The orders of an admin, on Nauvis with the base game, with Quality, Elevated Rails and Recycler each alone, and with Space Age and all of them. |
| `migration-030`, `mod-removed` | A save of 0.20, 0.32, 0.33, 0.34 and 0.35 goes on in this version, with 0.34 and 0.35 also from a wave at a closed wall, and a save goes on without the mod. |
| `engine-calls` (`round`, `half`, `blind`, `aside`) | A wave goes round the end of a line its base knows, and what it does with a line its base knows half or not at all. |
| `engine-calls` (`corner`, `corner_blind`, `corner_stage`, `corner_march`) | A closed double wall with drills behind it. A wave tears its way in, whether its base knows the turrets, only the drills or nothing at all. The drills and the turrets have to fall. |
| `engine-calls` (`corner_panels`, `corner_solid`) | The same with solar panels in the line, and as the line. |
| `engine-calls` (`woods`) | A wave comes through a wood to a mine behind it, with enough of its units left. |
| `engine-calls` (`works`, `works_walled`, `works_panels`) | A wave inside an open factory razes on. Where a closed ring stands round its target, it tears a gap into it. |
| `scout-loop` (`wood-walk`) | A scout beside a walled factory in the woods stays out of the reach of every turret it knows. |
| `scout-loop` (`messenger`) | A messenger walks round the same factory, delivers its report and comes home. |
| `scout-loop` (`line-end`) | A scout follows a turret line to its end and files it. |
| `scout-loop` (`line-woods`) | The same past trees, rocks and a cliff. |
| `scout-loop` (`closed-wall`) | A scout that a closed wall holds gives the way up and comes home in time. |
| `nest-help` | A car shoots at a nest, and the units of another base come, fight and walk home. A wave that gathers there answers too. An artillery turret shells a nest from out of sight, and waves go for it until ten minutes after its last shot. While a player attacks a nest, a base farther away strikes at his factory. With attacks at night only, waves wait for the dark. |
| `clean-factory` | Without any smoke, a scout roams, sees a factory 240 tiles away and walks home. The base attacks it on Hard and Nightmare. With **Scouts** it only knows the factory, with **Off** no scout hatches. When the player destroys the base while a scout stands at it, the scout goes too. |
| `awkward` | Buildings, turrets, walls and ground as other mods bring them, rebuilt in a small test mod of our own: hidden helper parts, turrets that only heal, a reach of 224 tiles, trees that units walk through, a ford, thousands of recipes. It also shows turrets without power or ammunition, and a scout before a turret of long reach. |
| `live-wall` | Places where waves went wrong in a real game: a wave rounds a double wall under fire, goes in through a hole and razes what is behind it. A player stands, walks, runs or drives beside a wave. |
| `won-outpost` | A wave destroys an outpost and founders settle beside it. A place where a nest fell to artillery stays empty. |
| `joint-strike` | Two bases strike together and arrive at about the same time. |
| `idle-bank` | A full bank on a map without pollution: when Nightmare and Hard send their waves, and that on Medium a bought clutch waits ten minutes for a group of the game before it leaves alone. |
| `pathing` | Hundreds of groups that set out in one tick, with **Large attacks find their way sooner** on and off, and a save of 0.35 that gets its own path price back. |
| `director-panel` | The window opens in every state of its four tabs, for an admin and for another player. Every control changes its setting, and a change in the game's own menu shows in the open window. |
| `pacing`, `settings`, `live-difficulty` | The settings do what they say, also during play. |

</details>

## 3. The Windows host and the real model

[`qa/engine_model_run.py`](../../qa/engine_model_run.py) runs the game ZIP against the packaged host with Liquid d1-2B on a private headless server. The model decides two things, and each has its scene: `wave` asks it where a wave strikes, `defense` what a group that defends a nest does. A scene passes once the answer is applied.

```powershell
python qa/engine_model_run.py --factorio $factorioExe --zip $gameZip --host-exe $hostDll --installed-host $modelInstall --scene wave --output $privateOutput
```

`qa/HostChecks/check_models.py` checks the host and its model server without the game. The scripts in [`qa/model-value`](../../qa/model-value) compare the model's answers with the rules on recorded situations.

The host has its own .NET 10 checks for the connection to the game, the watchdog, setup and recovery after a broken installation:

```powershell
dotnet run --project qa/HostChecks/Bridge/BridgeChecks.csproj
dotnet run --project qa/SetupChecks/SetupChecks.csproj
```

## 4. Texts and release archives

`python -B -m unittest discover -s qa -p "test_*.py"` runs the checks of the tools, the incompatible mods, the changelog format and these documents: links, images and the length of the portal summary.

`python -B qa/publication_archives.py --factorio-series 2.1` checks a staged release: archive names, checksums, the game ZIP inside the host download, the host's files and the gallery. The release workflow runs it for both editions.
