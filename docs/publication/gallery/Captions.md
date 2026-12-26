# AI Enemy Director gallery

The first twelve images are for the mod portal, in this order. Each measured or recorded one is drawn from the data file beside it.

**How an attack is made.** A drawn scene, not a recording. A scout walks along your line, outside the reach of every turret it sees, and carries its report home: turrets, gaps and targets. The colony saves credits, more of them where your pollution reaches its nests, and hatches units to fill up the wave. The wave forms up outside the reach of the turrets its base knows and strikes at one point. If the line is closed there, it tears a gap into the wall. The hole then calls the other waves nearby.

**They resist what kills them.** The biter, the spitter and the scout in their five sizes, to one scale. When a wave is beaten, its base learns which types of damage killed it, and every animal of its next waves resists all of them. The table shows how much at most, by the number of types that your defense deals at a place. The animals keep their names, and those of other mods learn in the same way; they are not drawn. A weapon that is new works in full until the base has learned it, except against three types and more: there the animals resist all damage. Small animals stop at 50%, the scout learns nothing, and the Nightmare size comes on Nightmare only. Sizes and percentages come from the mod's own files. [Source](../../../mod/campaign/adaptation.lua)

**Land costs.** How many times as strong the enemy is, by the chunks of 32 by 32 tiles on Nauvis that hold at least one building. The curves are the mod's own rule and no measurement: nothing changes up to 30 chunks, and there is no upper end. The number multiplies what the colonies earn and save, their animals, clutches, fronts and scouts. The size of one wave stays as it is. The setting **Enemy grows with your factory** turns it off. [How it grows](../../How-the-director-works.md#how-the-enemy-grows-with-the-factory)

**One window, four tabs.** The mod's window, which the button with its symbol opens, and beside each control what it does. It is drawn from the mod's own texts and the defaults of its settings, and is not a screenshot: the tabs are laid out wider than in the game, and the notes in orange stand only here. The state, the strength and the attacks on the Overview are an example. Only admins see them and change settings. Every resistance is a number of your own from 0 to 95%. [What the tabs show](../Portal-FAQ.md#what-does-the-window-show)

**A breakthrough.** A recorded war of 0.42 on Nightmare, on the test base @@BREAKTHROUGH_BASE@@ and Factorio 2.1.28, without the model. It is the one of 8 wars in which the mod destroyed the most inside the factory, not a typical one. The base game played the same start save. Shown is the greatest raid of the war, @@BREAKTHROUGH_MINUTES@@ minutes in which several waves came in and never 30 seconds passed without a loss: orange are the recorded ways of all animals that came into the factory during it, and they stand where they stood when half of its buildings had fallen. Red ground marks everything that fell in the whole war. Not shown are attacks that never got in. The value counts neither walls nor turrets. [Plotted data](breakthrough.json)

**Nine test bases.** The bases on which we compare the mod with the base game, from the first hours to a late fortress, drawn from what stood on the map in Factorio 2.1.28 before the first tick. Walls and turrets are marked. They are not to one scale, and Classic, Woods and Fortress are cut: the two outposts, most of the wood and the iron mine are not shown. Another seed of the map turns a base (all but Classic) and moves its weak places. [Plotted data](bases.json)

**The mod on nine bases.** 8 test wars of 17 minutes for each bar, on Factorio 2.1.28 from the same start saves: the base game, and 0.42 on Nightmare without the model. Shown is the mean value of what the enemy destroyed, in raw resources, turrets included and walls not counted ([why](../Testing.md#what-is-counted)). Compare each base with itself: they differ much in what there is to lose. The thin lines are 95% intervals. [Plotted data](comparison.json)

**Four difficulties.** 8 test wars of 17 minutes for each bar, on the test bases Classic and Frontier and Factorio 2.1.28, with 0.42 and without the model. The difficulty is a setting of the mod, so the base game has one bar. The value is counted as in the picture before, without walls. The other seven bases were not played on Easy, Medium and Hard. The thin lines are 95% intervals. [Plotted data](difficulties.json)

**Round the end of the wall.** One wave of 0.40, recorded on a test map in Factorio 2.1.28. The wall with its gun turrets ends 49 tiles south of the straight way, and the test gives the base the sightings of every gun. The wave of 24 medium biters walks round the end, stays out of reach of every gun and takes the target behind the line. No unit died, and nothing of the line was damaged. The orange way is that of the leading group, and every biter stands where it was. Not shown: a wave whose base has not seen the end attacks head-on. [Plotted data](round-the-end.json)

**The scouting loop.** One scout's trip with 0.40, recorded on a test map in Factorio 2.1.28. The scout leaves its nest along the rising pollution, shown as red ground, and meets a line of gun, flamethrower and laser turrets. The blue area is the reach of all of them together. It walks along the line without ever entering it, finds a gap of 30 tiles, sees a solar panel through it, 72 tiles away, and walks home along its own trail, the dashed line. Its report ties the panel to the gap, so a wave on the panel goes through the gap. [Plotted data](scouting-loop.json)

**Who decides?** The mod's rules decide everything. With the Windows host, the small local model Liquid d1-2B may answer two questions: where a wave strikes, and what a group that defends a nest does. The rules apply when it is off, late or wrong. The four scenes are drawn, not recorded.

**What it costs a large factory.** 0.42 on Nightmare on our test base Large: more than 30,000 buildings on about 280 chunks and twelve enemy bases, on Factorio 2.0.77 and 2.1.28. On the left, the time of the mod's script with its event handlers, on the version where it takes longer. The rows below it are of its regular work, which comes every 15 ticks, and show the higher value of the two versions. On the right, the time of one whole update of the game, four runs each without and with the mod, taken by turns from one save. Measured on our test PC; the host and the model were not running. [Plotted data](performance.json)

## Only in the documents

**The way home.** One scout's way home with 0.40, recorded on a test map in Factorio 2.1.28. The test places an unarmed gun turret inside the 26 tiles that the scout keeps from a gun. The scout backs away from it. The test then puts it back where it started, as a scout that lags behind its group would stand, and the orange way begins there: it walks on, goes round the gun and delivers its report. The gray line is its trail up to there. [Plotted data](scout-way-home.json)

## Drawing them again

Install Pillow and [`lupa`](https://pypi.org/project/lupa/) for Python and run `python docs/publication/draw_figures.py --game-dir "PATH/TO/Factorio/data"`. The ground, the buildings, the animals, the font and the window frames are Wube Software's and come from the installed game, which is only read. The ways, places and figures come from the data files here and from the mod's own tables. [Figure source](../draw_figures.py)

| Data | Written by |
| --- | --- |
| `breakthrough.json`, `round-the-end.json`, `scouting-loop.json`, `scout-way-home.json` | [`qa/record_ways.py`](../../../qa/record_ways.py) |
| `bases.json` | [`qa/gallery_ground.py`](../../../qa/gallery_ground.py) |
| `comparison.json`, `difficulties.json` | [`qa/war_comparison.py`](../../../qa/war_comparison.py) |
| `performance.json` | [`qa/cost_figures.py`](../../../qa/cost_figures.py) |
