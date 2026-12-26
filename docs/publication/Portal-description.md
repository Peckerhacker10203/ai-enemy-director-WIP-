<!--
Mod portal texts for upload. Two fields, limits checked on 2026-11-30:
- Summary: at most 500 characters. Source: https://wiki.factorio.com/Mod_details_API
  (edit_details request body: "summary: Short description of the mod. Max length 500"; title: 1 to 250 characters).
- Description: Markdown. The same page documents no maximum length for "description"
  ("Long description of the mod in markdown format"), and https://wiki.factorio.com/Mod_portal_API lists no limit either.
Paste the text between SUMMARY and DESCRIPTION into the portal's Summary field and everything after DESCRIPTION into the
Description field. qa/test_publication.py checks the length of the summary.
Upload twelve images in this order: attack, enemies, growth, window, breakthrough, bases, comparison, difficulties,
round-the-end, scouting-loop, decision-roles, performance. scout-way-home stays in the documents. The captions are in gallery/Captions.md.
-->

<!-- SUMMARY -->
The aliens on Nauvis attack together. Scouts search your walls, waves strike one point with mass, and when a wall falls, others come through the same hole. They resist what kills them, so mix your defenses. The more land you build on, the more come. Leads Factorio+, Armoured Biters, Bob's Enemies, Frost, Explosive and Toxic Biters and Arachnids, and more than 70 other mods were tested with it. For Factorio 2.0 and 2.1, Space Age optional. Works on its own, a small local AI model is optional.

<!-- DESCRIPTION -->
**The aliens on Nauvis attack together.** They scout your factory, gather at home, strike one point with everything they have, and when a wall falls, the others come through the same hole.

- **Works on its own.** Install it from the Mods menu and play, alone or in multiplayer, on Windows or Linux. No AI model is needed.
- **Biters and spitters.** The attackers are those of the base game, a fifth size on Nightmare and the animals of other mods. What kills them, they learn to resist. They know only what their own units have seen.
- **Four difficulties**, from Easy to Nightmare, which you can change during play.
- **Works in a running save.** Keep a backup.

> **The mod is still in development.** One small local model, Liquid d1-2B, can be added on a Windows host. In 16 test wars with 0.40 it was asked at most five times a war, and we could not show that it makes the enemy more dangerous. It is there to be tested further. The mod is complete without it.

## A breakthrough

1. **They gather at home.** Your pollution raises attack groups, as in the base game. A small group now waits at its base until it has the size of a real wave.
2. **They strike one point.** A wave goes where its base saw the weakest defense, walks round the end of a line it has seen and takes down the turrets that cover its way. Where a closed line stops it, it tears a gap into the wall.
3. **They recognize the hole.** When a turret or a wall falls in sight of a wave, the colony knows that spot as a way in.
4. **Reinforcements come.** Waves nearby, also those that still wait at home, are called to the hole.
5. **Inside, they destroy what keeps you running.** Buildings without turret cover come first, and among them power and running production. When nothing is left around them, they search on.
6. **They remember.** A later attack can use the hole again for ten minutes, or until an alien sees it closed. A hole that only killed them is a trap, and their base avoids it until one of its units sees that the guns there are gone.

## What is new in 0.43

- **Factorio+ is supported** on Factorio 2.1. The Director leads its nests and animals, and everything else in Factorio+ stays as it is.
- **Ruins are left alone.** Only what belongs to players is a target and counts for the growth of the enemy. The ruins that a mod puts on the map are not, but a wave still tears down their walls where they stand in its way, and it keeps clear of their turrets once they have fired.
- **Animals that explode go first.** The blasters of Factorio+ and the animals of Explosive Biters go at a wall or a turret ahead of the others, which keep away from the blast. The base game has no such animals.

**New in 0.42:**

- **Mods with enemies of their own are led, too.** Their nests found bases and send scouts, and their animals join the waves and learn resistances. Tested with Armoured Biters, Bob's Enemies, Frost, Explosive and Toxic Biters, Arachnids, Proto-biters and Water Spitters. Bob's Enemies is no longer blocked.
- **More than 70 other mods were tested,** each together with the Director, one by one. The mod portal shows those that ran as optional. See "Compatibility".
- **Attacks run through.** The front of a wave no longer stops in sight of your guns to wait for its spitters. The spitters attack at once when the front does, and large attacks find their ways sooner.
- **Adapted animals keep their plain names.** A big biter is a big biter in the target lists of your turrets and in the statistics, whatever it resists. Point the mouse at it, and a line above it says what that is. See "It learns from what kills it".
- **Any percent from 0 to 95.** The highest resistances on the tab **Resistances** are number fields now.
- **Fewer short stutters on large factories.** The script makes less garbage and spreads its long steps over several ticks.
- **Nobody stands around alone.** Scouts that find no safe way home and groups stuck between trees free themselves.

[Full changelog](https://github.com/Davidoo1709/ai-enemy-director-WIP-/blob/main/mod/changelog.txt)

## What the difficulty changes

| | Easy | Medium | Hard | Nightmare |
| --- | --- | --- | --- | --- |
| Animals in a wave at evolution 1, Factorio 2.1 | about 14 | about 21 | about 28 | about 50 |
| Animals in a wave at evolution 1, Factorio 2.0 | 32 | 48 | 64 | 112 |
| Scouts follow your pollution | no | yes | yes | yes |
| Attacks on a factory without pollution at a nest | no | no | yes | yes |
| Who helps an attacked nest | nobody | its own base | bases within 96 tiles | bases within 160 tiles |
| Bases strike together | no | no | with a large factory | yes |
| Highest resistance against one, two, three types of damage | 25%, 25%, 25% | 50%, 50%, 25% | 80%, 70%, 50% | 90%, 80%, 75% |
| Strength with 300 and with 2,500 chunks built on | 1.8 and 3 times | 2.6 and 6.4 times | 3.8 and 13 times | 5.3 and 25 times |
| A wave hunts a player on foot | no | with up to 8 animals | with up to 24 | with up to 24 |
| Attacks while you are away at a nest | no | no | yes | yes |
| Nests at won outposts | no | no | yes | yes |

A wave has a number of places. On Factorio 2.1 a big animal takes two and a behemoth three, on 2.0 every animal takes one. That is why waves of large animals are smaller on 2.1.

## What your defense is up against

On Medium and above, a pale scout can follow your pollution to the factory, up to about 380 tiles. It walks along your turret line, out of reach, and looks for a gap, the end of the line or a building that no turret covers. What it brings home decides where the next wave goes, so your weakest side counts more than your strongest one.

A closed wall alone only costs a wave time, turrets without power or ammunition stop nobody, and every wave nearby is on its way to an open hole. Outposts, artillery and you yourself are targets as well.

The enemy is not all-knowing. It goes by what its own units have seen or felt, and a dead scout reports nothing. In our tests scouts found the ends of lines up to about 200 tiles from a nest, but none behind a lake. A wave whose base knows nothing of a line attacks it head-on.

## It learns from what kills it

When a wave is beaten, its base learns which type of damage killed it. The animals of its next waves resist it, every one of them, and the longer you kill them in the same way, the more they resist. If you use two types, each animal resists both. Its name stays what it was, and a line above the animal under your mouse says what it resists.

**So mix your defenses.** A weapon that is new to a base works in full until the base has learned it, except against waves that already resist all damage, as they do against three types and more. On Hard and Nightmare the highest resistance falls with a second type of damage and again with a third, on Medium with a third. It goes by damage types, so the turrets of other mods count as well. It gets no more than 50% while you cannot build a turret that deals another type.

## Land costs

The mod counts the chunks of Nauvis that hold at least one building of yours. Up to 30 chunks change nothing. From there on every further chunk makes the enemy stronger, without an upper end: it earns more, keeps more animals and sends more waves and scouts. One wave does not get larger. There are more of them, and they cost more UPS. A compact factory is easier to hold than a wide one.

Both can be switched off during play.

## Measured

We built nine test bases, from the first hours to a late fortress, and let the enemy attack each of them for 17 minutes. A script plays the defender: it repairs and rebuilds, and on most bases it adds gun turrets. Each number is the mean of 8 wars on Nightmare from the same start saves: what the destroyed buildings cost in raw resources, without walls.

| Destroyed per war | Base game | Mod 0.42 |
| --- | ---: | ---: |
| Starter | 1,776 | 2,285 |
| Classic | 3,648 | 18,648 |
| Corner | 620 | 6,757 |
| Frontier | 603 | 6,265 |
| Woods | 445 | 4,773 |
| Cliffs | 1,490 | 12,267 |
| Lakes | 1,070 | 8,282 |
| Outposts | 1,802 | 14,265 |
| Fortress | 472 | 9,844 |

Compare each base with itself, because they differ in what there is to lose. 0.42 destroys more than the base game on all nine, and on none of them can chance alone explain the difference. These wars were played with 0.42.

We built the bases ourselves, a script is no human player, and single wars on the same base differ by thousands. The wars ran on Factorio 2.1.28 only. The test says nothing about long games or your own defenses, and next to nothing about the growth with your land, because the bases are small. [All figures, also for the other difficulties](https://github.com/Davidoo1709/ai-enemy-director-WIP-/blob/main/docs/publication/Testing.md)

## Settings worth knowing

Admins find the map settings below in the mod's window, on the tabs **Settings** and **Resistances**, and in Factorio's Mod settings.

- **Difficulty** (map setting): Medium by default.
- **Exploring beyond your pollution** (map setting): where no nest smells your smoke, scouts walk out in every direction to find your factory, on Medium after 60 minutes of the map, on Hard after 30 and on Nightmare after 15. On Hard and Nightmare the colony then attacks it. Set it to **Scouts** for scouting without those attacks, or to **Off**.
- **Large attacks find their way sooner** (map setting, on by default): when many groups set out together, the game looks for more of their ways at a time, so they stand around less. It counts for every unit on the map, also those of other mods, and takes a little more computing time while groups look for a way. Switch it off before you remove the mod, and the map gets its own values back.
- **First own attack not before minute** (map setting, 0 by default): the Director sends no attack of its own before that minute of the map. Attack groups that your pollution raises keep coming.
- **Attack at night only** (map setting, off by default): waves set out in the dark only. An open hole in a wall still draws them out by day, and those that are out fight on.
- **Nests at won outposts** (map setting, on by default): on Hard and Nightmare the enemy may settle where it destroyed an outpost. It needs enemy expansion on the map.
- **Adapt to your weapons** (map setting, on by default): the animals of a wave resist the damage that your defense deals. When you switch it off, no new ones come, and those that live stay as they are.
- **Highest resistance** (twelve map settings, on the tab **Resistances**): one for each difficulty and for one, two, and three or more types of damage, any percent from 0 to 95.
- **Enemy grows with your factory** (map setting, on by default): switch it off, and the size of your factory does not matter.

## Commands for admins

`/enemy-director` alone lists the orders: `status`, `credits N`, `attack [place]`, `hunt PLAYER`, `scout [place]`, `pause MINUTES`, `resume` and `calm`. A place is a map tag or two numbers. All admins read each order. Other mods can give the same orders through a remote interface. [All orders](https://github.com/Davidoo1709/ai-enemy-director-WIP-/blob/main/docs/Commands.md)

## Start playing

**Without the model, or joining a game:** back up your save and install **AI Enemy Director** from Factorio's Mods menu. The tab **Model and help** of its window then says **No model connected**. That is how it should be.

**With the model, solo or as host on Windows x64:** back up your save, close Factorio, extract the matching host ZIP and run `Start.cmd`. It installs the mod, downloads the model (1.1 GB) with its runtime and starts Factorio through Steam. Wait for **The model is ready** on the tab **Model and help**.

- **Factorio 2.0.77** · [Game and Windows host 0.43.20](https://github.com/Davidoo1709/ai-enemy-director-WIP-/releases/tag/v0.43.20)
- **Factorio 2.1.28 and later 2.1 patches** · [Game and Windows host 0.43.21](https://github.com/Davidoo1709/ai-enemy-director-WIP-/releases/tag/v0.43.21)

**Updating?** Back up your save. It goes on in 0.43, but it cannot go back to an older version. If you use the host, take the new host ZIP, too.

[How the Director works](https://github.com/Davidoo1709/ai-enemy-director-WIP-/blob/main/docs/How-the-director-works.md) · [FAQ: setup, difficulty, data](https://mods.factorio.com/mod/factorio-enemy-director/faq)

## Compatibility

Works on Nauvis with the base game, and with Space Age, Quality and Elevated Rails. Mods with enemies of their own are led, too: Factorio+, Armoured Biters, Bob's Enemies, Frost, Explosive and Toxic Biters, Arachnids and Proto-biters were tested. More than 70 other mods for industry, logistics, weapons and comfort were tested together with it, one by one. Mods with an enemy AI of their own stay blocked.

**Space Age, Quality, Elevated Rails** and, on Factorio 2.1, **Recycler** are named as optional mods. None is needed. The Director judges turrets by the range and health of their quality, and it knows the turrets of Space Age. On other planets it does nothing.

**The Director goes by what a thing is and does,** and not by a list of names. That holds for buildings, turrets, ground, nests and animals. So a mod that nobody tested should work as well, as long as it gives the enemy no orders of its own.

| Kind | Tested together with the Director |
| --- | --- |
| Enemies | Factorio+ (on Factorio 2.1), Armoured Biters, Bob's Enemies, Frost Biters, Explosive Biters, Toxic Biters, Arachnids, Proto-biters, Water Spitters |
| Overhauls | Krastorio 2, Pyanodons mods, Bob's mods |
| Weapons | Bob's Warfare, Rampant Arsenal (Fork), Combat mechanics overhaul, Grappling Gun |
| Industry and logistics | AAI Loaders, Cargo Ships, Project Cybersyn, Fluid Must Flow, Loaders Modernized and more |
| Comfort | Helmod, Recipe Book, Rate Calculator, Milestones, FNEI, YARM and more |
| Other | Alien Biomes, Alien Loot Economy |

[All tested mods, their limits and what we did not try](https://mods.factorio.com/mod/factorio-enemy-director/faq)

Each was played with the Director for a few minutes on a small test base, alone or with the mods it needs. Krastorio 2 was played together with Frost, Explosive and Toxic Biters. Packs of 5 to 31 mods ran without an error for some minutes. Long games and multiplayer were not tried. The dependencies page names them as **optional**. None of them is needed.

**Blocked:** both editions declare 51 mods incompatible that control the enemy, among them **Rampant, fixed**, **Enemy Race Manager** and **Enemy AI Enhancement**: two controllers would give the same group different orders. The edition for Factorio 2.0 blocks **Factorio+** as well, because we tested it on 2.1 alone. With a blocked mod active, Factorio turns the Director off and the other mod keeps running.

AI Enemy Director is a free, unofficial community mod. Its own code is supplied as is under MIT. Third-party terms and mandatory rights under applicable law remain in effect. [License](https://github.com/Davidoo1709/ai-enemy-director-WIP-/blob/main/LICENSE) · [Third-party notices](https://github.com/Davidoo1709/ai-enemy-director-WIP-/blob/main/packaging/legal/Third-party-components.txt)
