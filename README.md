# AI Enemy Director (WIP)

<img align="right" width="112" height="112" src="mod/thumbnail.png" alt="AI Enemy Director emblem showing a rust-red armored alien with an amber eye">

**The aliens on Nauvis attack together.** They scout your factory, gather at home, strike one point with everything they have, and when a wall falls, the others come through the same hole.

Factorio 2.0 and 2.1 · Nauvis, with or without Space Age, Quality and Elevated Rails · works on its own, no AI model needed

![A drawn scene in eight steps: a scout walks along a turret line and reports to its nests, the colony saves and hatches a wave, the wave forms up out of reach, strikes at one point, tears a narrow way through the wall, and the hole calls another wave.](docs/publication/gallery/attack.png)
*How an attack is made: scout, report, bank, clutch, form up, strike, tear in, call.*

> **The mod is still in development.** It is complete without an AI model: its own rules play the enemy. One small local model, Liquid d1-2B, can be added on a Windows host. In 16 test wars with 0.40 it was asked at most five times a war, and we could not show that it makes the enemy more dangerous. It is there to be tested further.

## What is new in 0.43

- **Factorio+ is supported** on Factorio 2.1. The Director leads its nests and animals, and everything else in Factorio+ stays as it is.
- **Ruins are left alone.** Only what belongs to players is a target and counts for the growth of the enemy. The ruins that a mod puts on the map are not, but a wave still tears down their walls where they stand in its way, and it keeps clear of their turrets once they have fired.
- **Animals that explode go first.** The blasters of Factorio+ and the animals of Explosive Biters go at a wall or a turret ahead of the others, which keep away from the blast. The base game has no such animals.

**New in 0.42:**

- **Mods with enemies of their own are led, too.** Their nests found bases and send scouts, and their animals join the waves and learn resistances. Tested with Armoured Biters, Bob's Enemies, Frost, Explosive and Toxic Biters, Arachnids, Proto-biters and Water Spitters. Bob's Enemies is no longer blocked.
- **More than 70 other mods were tested,** each together with the Director, one by one. The mod portal shows those that ran as optional. [Which ones](docs/publication/Portal-FAQ.md#does-the-director-work-with-other-mods)
- **Attacks run through.** The front of a wave no longer stops in sight of your guns to wait for its spitters. The spitters attack at once when the front does, and large attacks find their ways sooner.
- **Adapted animals keep their plain names.** A big biter is a big biter in the target lists of your turrets and in the statistics, whatever it resists. Point the mouse at it, and a line above it says what that is. [How it learns](#it-learns-from-what-kills-it)
- **Any percent from 0 to 95.** The highest resistances on the tab **Resistances** are number fields now.
- **Fewer short stutters on large factories.** The script makes less garbage and spreads its long steps over several ticks.
- **Nobody stands around alone.** Scouts that find no safe way home and groups stuck between trees free themselves.

[All changes](mod/changelog.txt)

## A breakthrough

1. **They gather at home.** Your pollution raises attack groups, as in the base game. The Director takes them over and lets a small group wait at its base, up to three minutes on Medium, until it has the size of a real wave.
2. **They come with mass and strike one point.** A wave goes where its base saw the weakest defense. It walks round the turrets it knows and round the end of a line it has seen, stops out of their reach and then takes down, one by one, the turrets that cover its way. Single shots on the way do not draw it off. Where a closed line stops it, it tears a gap into the wall. It fights until it is dead or finds nothing more that it can attack.
3. **They recognize the hole.** When a turret or a wall falls in sight of a wave, the colony knows that spot as a way in.
4. **Reinforcements come.** Waves nearby, also those that still wait at home, are called to the hole. They widen it or go through.
5. **Inside, they go for what keeps you running.** Buildings without turret cover come first, and among them power and running production before the rest. When nothing is left around them, they search on.
6. **They remember.** The hole stays a target for ten minutes, or until an alien sees it closed, so a later attack can use it again. A hole that only killed them is a trap. Their base avoids it until one of its units sees that the guns there are gone.

![A test factory from above: walls, turrets and buildings that fell lie as wrecks on red ground, and orange lines show the recorded ways of the animals that came in.](docs/publication/gallery/breakthrough.png)
*One recorded breakthrough, on the test base Cliffs. It is the strongest of 8 wars there, not a typical one.*

![A recorded wave on a test map: 24 biters walk from their nest round the open end of a wall with gun turrets, stay out of their reach and take the target behind the line.](docs/publication/gallery/round-the-end.png)
*One recorded wave. Its base has seen where the line ends.*

## How strong the waves are

The size of a wave follows evolution and the difficulty, and it counts places. On Factorio 2.1 a small or medium animal takes one place, a big one two and a behemoth three. On Factorio 2.0 every animal takes one.

| | Easy | Medium | Hard | Nightmare |
| --- | ---: | ---: | ---: | ---: |
| Places at evolution 0 | 8 | 12 | 16 | 20 |
| Places at evolution 1 | 32 | 48 | 64 | 112 |
| Animals at evolution 1, Factorio 2.1 | about 14 | about 21 | about 28 | about 50 |
| Animals at evolution 1, Factorio 2.0 | 32 | 48 | 64 | 112 |

Hard and Nightmare differ in more than size: their colonies earn more, attack a factory they found even without your pollution, send help from nest to nest, strike while you are away at a nest and settle where they won an outpost. [What the difficulty changes](docs/publication/Portal-FAQ.md#what-do-the-difficulty-settings-change)

## What it changes, measured

We built nine test bases, from the first hours to a late fortress, and let the enemy attack each of them for 17 minutes. A script plays the defender: it repairs and rebuilds, and on most bases it adds gun turrets. We count what the destroyed buildings cost in raw resources, without walls. Each bar is the mean of 8 wars from the same start saves.

![Nine test bases from above, from a few machines with lone guns to a fortress behind rows of walls, with their walls and turrets marked.](docs/publication/gallery/bases.png)
*The nine test bases.*

![Bars for the base game and 0.42 on each of nine test bases: the value destroyed in a war, walls not counted.](docs/publication/gallery/comparison.png)
*The mod against the base game on each base, on Nightmare.*

On Nightmare, 0.42 destroys more than the base game on all nine bases, and on none of them can chance alone explain the difference. These wars were played with 0.42.

![Bars for the base game and for Easy, Medium, Hard and Nightmare on two test bases: the value destroyed in a war, walls not counted.](docs/publication/gallery/difficulties.png)
*The difficulties of the mod against the base game, on two of the bases.*

**What the test cannot tell.** We built the bases ourselves, and a script is no human player. Single wars on the same base differ by thousands. Each war starts with a finished base and lasts 17 minutes, so the test says nothing about long games or your own defenses. The bases are small, so it shows next to nothing of the growth with your land. The wars ran on Factorio 2.1.28 only. [How we test, with all figures](docs/publication/Testing.md#the-test-wars)

**What it costs.** On our largest test base, with more than 30,000 buildings and on Nightmare, the mod's script takes 0.54 ms a tick on Factorio 2.1.28 and 0.45 ms on 2.0.77. At 60 UPS a tick has 16.7 ms. A larger factory brings more waves, and they cost more. [Cost per tick](docs/publication/Testing.md#cost-per-tick)

![The time of the mod's script on a large test factory, and bars for the time of a whole update without and with the mod on two versions of Factorio.](docs/publication/gallery/performance.png)
*What the mod costs our largest test base, without the model.*

## Scouts come first

- **Scouts find the factory.** On Medium and above, a pale scout can follow your pollution from its nest, up to about 380 tiles. It sees turrets from 100 tiles away, the important buildings of a factory from 80 and everything else from 40. It joins no attack and keeps clear of the turrets it has seen.
- **They search your walls.** A scout that meets a turret line walks along it, 8 tiles outside its reach, and looks for a gap or for a building that no turret covers. A building it sees behind the line goes into its report, too.
- **What they bring home counts.** What no alien saw, no wave is sent to. Without any sighting, a wave follows the pollution. If its base knows turrets but no building, the wave keeps clear of them on its way and in the end attacks the one where the least fire falls on it.
- **They find the end of your line.** A scout follows a line to its end, past trees, rocks and cliffs and over several trips if the end is far, and its base remembers it. In our tests it found ends up to about 200 tiles from a nest, but none behind a lake.
- **They tell what is gone.** When a building or a turret that the base knew no longer stands, a scout that looks there reports it.
- **Bases talk.** On Hard and Nightmare a messenger carries a fresh report to the bases around, together with the turrets it knows there. It walks round turrets like a scout. A base that finds guns on every way to its targets also asks the nests around for an open one, as far as its messengers go. It asks them for the turrets on its ways, too. Such questions need no messenger.
- **They look beyond your pollution.** Where no nest smells your smoke, scouts walk out in every direction: Medium after 60 minutes of the map, Hard after 30, Nightmare after 15. On Hard and Nightmare a colony that finds a factory this way attacks it, even without pollution.
- **Losses teach them.** A base avoids the direction in which it lost a scout for five minutes. After two losses, the next scout can come with up to four escorts.

![A scout's recorded trip on a test map: it follows the pollution to a turret line, walks along it out of reach, looks through a 30-tile gap at a solar panel and walks home.](docs/publication/gallery/scouting-loop.png)
*A scout finds a gap in a turret line and carries it home.*

![A scout's recorded way home: a gun turret stands beside its trail, and the scout goes round it, about 26 tiles away.](docs/publication/gallery/scout-way-home.png)
*A turret placed on its way home does not stop a scout. It goes around.*

## How to defend yourself

- **Mix your defenses.** Against one type of damage the enemy resists the most.
- **Guard every side.** The waves go where their base saw the weakest defense, and a line that stops in the open is a way round.
- **Back your walls with turrets.** A closed wall alone only costs a wave time.
- **Keep power and ammunition flowing.** Turrets that cannot fire stop nobody.
- **Repair a hole at once,** and put turrets behind the wall, too.
- **Cover your outposts,** also after you have won one back.
- **Hunt the scouts.** The colony attacks what its units have seen, and a dead scout reports nothing.
- A powered **Swarm sensor** puts enemies within 12 tiles on your circuit network.

## It learns from what kills it

The attackers are biters and spitters in five sizes: those of the base game, and on Nightmare a fifth. Animals of other mods come with them. When a wave is beaten, its base learns which type of damage killed it. The animals of its next waves resist it, every one of them, and the longer you kill them in the same way, the more they resist. Against guns and lasers together each animal resists both. They look as before and keep their names. A line above the animal under your mouse says what it resists, such as "resists physical 80%, laser 80%".

| Highest resistance | Easy | Medium | Hard | Nightmare |
| --- | ---: | ---: | ---: | ---: |
| Your defense deals one type of damage | 25% | 50% | 80% | 90% |
| Two types | 25% | 50% | 70% | 80% |
| Three or more | 25% | 25% | 50% | 75% |

**So mix your defenses.** A type counts when it does at least 15% of the killing at a place. A weapon that is new to a base works in full until the base has learned it, except against waves that already resist all damage, as they do against three types and more. The enemy goes by damage types and not by names, so the turrets of other mods count as well. It gets no more than 50% while you cannot build a turret that deals another type, and small animals never get more.

![The biter, the spitter and the scout in five sizes, and beside them how much of the damage they resist against a defense of one, two and three types on each difficulty.](docs/publication/gallery/enemies.png)
*The enemies in five sizes, and what each of them resists at most.*

To play without it, switch off **Adapt to your weapons** on the tab **Resistances** of the mod's window. There you can also set every number of the table, from 0 to 95%.

## Land costs

The enemy grows with the land you build on. The mod counts the chunks of Nauvis, 32 by 32 tiles each, that hold at least one building of yours, even if it is only a rail. Up to 30 chunks change nothing. From there on every further chunk makes the enemy stronger, and there is no upper end. It earns more, keeps more animals, sends more waves and scouts and attacks at more places at once. One wave does not get larger. There are more of them.

![Curves for Easy, Medium, Hard and Nightmare: how many times as strong the enemy is, by the number of chunks with buildings, and a table of the same numbers.](docs/publication/gallery/growth.png)
*How many times as strong the enemy is, by the land you build on.*

A compact factory is easier to hold than a wide one. To play without it, switch off **Enemy grows with your factory** on the tab **Settings**. [What grows, and what it costs in UPS](docs/publication/Portal-FAQ.md#how-does-the-enemy-grow-with-my-factory)

## Set it up as you like

![The four tabs of the mod's window with their controls and a few words on what each does: Overview, Settings, Resistances, and Model and help.](docs/publication/gallery/window.png)
*The four tabs of the window, drawn from the mod's own texts and defaults.*

The button with the mod's symbol at the top left opens the window. Admins can change every setting in it during play. [What the tabs show](docs/publication/Portal-FAQ.md#what-does-the-window-show)

## Who decides

![Four drawn scenes with a question each: the mod's rules answer all of them, and the local model may answer two.](docs/publication/gallery/decision-roles.png)
*The mod's rules decide. The model may answer two questions.*

Without the host program the rules answer everything. With it, Liquid d1-2B runs on your own PC and may choose where a wave strikes and what a group that defends a nest does. The game checks every answer. If one is late or wrong, the rule applies. No game data goes to the Internet.

## Editions and requirements

| Your Factorio | Mod release |
| --- | --- |
| 2.0.77 | [AI Enemy Director 0.43.20](https://github.com/Davidoo1709/ai-enemy-director-WIP-/releases/tag/v0.43.20) |
| 2.1.28 and later 2.1 patches | [AI Enemy Director 0.43.21](https://github.com/Davidoo1709/ai-enemy-director-WIP-/releases/tag/v0.43.21) |

- **Every player** needs the game mod, on Windows or Linux. Guests get it by syncing with the server.
- **The map** needs hostile nests on Nauvis and peaceful mode off. It works with base Factorio and with Space Age, Quality and Elevated Rails. Other planets are left alone.
- **The model is optional.** It needs **Windows x64**, the **.NET 10 Desktop Runtime x64** and about 1.5 GB of graphics memory beside the game. Setup downloads 1.1 GB for the model and 26 to 770 MB for the program that runs it, depending on your hardware. Only the host of a multiplayer game needs it.
- **Other mods.** The Director goes by what a building, a turret, a nest or an animal is and does, and not by its name. Mods with enemies of their own are led, too: Factorio+, Armoured Biters, Bob's Enemies, Frost, Explosive and Toxic Biters, Arachnids and Proto-biters were tested. More than 70 other mods for industry, logistics, weapons and comfort were tested together with it, one by one and for a few minutes each. 51 mods that control the enemy are declared incompatible, among them **Rampant, fixed**, **Enemy Race Manager** and **Enemy AI Enhancement**. Factorio+ works on Factorio 2.1 and is blocked on 2.0. [Which mods we tested, and what we did not try](docs/publication/Portal-FAQ.md#does-the-director-work-with-other-mods)

## Quick start

**Without the model:** back up your save, install **AI Enemy Director** from Factorio's Mods menu and play. The tab **Model and help** of its window then says **No model connected**. That is how it should be.

**With the model, on Windows:**

1. Back up your save and close Factorio.
2. Extract the whole matching `-host_` ZIP from the release and run `Start.cmd`. It installs the game mod, downloads the model and starts Factorio through Steam.
3. Load the map, open the window with the mod's symbol at the top left and wait for **The model is ready** on the tab **Model and help**.

**Updating?** Back up your save. It goes on in 0.43, but it cannot go back to an older version. Coming from 0.30 or later, the bases keep what they know, and waves under way go on. If you use the host, take the new host ZIP: mod and host belong together. [Details, also for 0.20](docs/publication/Portal-FAQ.md#how-do-i-update-and-what-happens-to-my-save)

[Mod Portal](https://mods.factorio.com/mod/factorio-enemy-director) · [Windows host guide](packaging/Windows-Host-Guide.txt) · [FAQ](docs/publication/Portal-FAQ.md)

## Learn more

- [How the Director works](docs/How-the-director-works.md): waves, holes, traps, scouts, resistances, the growth with your factory, the economy and the model.
- [Commands for admins](docs/Commands.md)
- [FAQ](docs/publication/Portal-FAQ.md): setup, difficulty, other mods, data and troubleshooting.
- [Testing](docs/publication/Testing.md): how every change is checked, on the last Factorio 2.0 and the newest 2.1 only, the bases our test wars are played on, and all measured figures.
- [Changelog](mod/changelog.txt)

## Feedback and development

If a group surprises you, open the affected map, select **Save support report** on the tab **Model and help** and attach it to an issue with your Factorio version, mod list and what you saw. Ideas and pull requests are welcome. I used AI assistance to develop, document and test this mod. [Open an issue](https://github.com/Davidoo1709/ai-enemy-director-WIP-/issues/new) · [Pull requests](https://github.com/Davidoo1709/ai-enemy-director-WIP-/pulls)

<details>
<summary>Build and verify the release archives on Windows</summary>

Use PowerShell 7 and the .NET 10 SDK. The game ZIP build uses Windows PowerShell 5.1 to match the release compression. This example builds the 2.1 edition. Set `$series = '2.0'` for the 2.0 edition.

```powershell
$series = '2.1'
. ./packaging/Windows-Payload.ps1
$version = Get-DirectorReleaseVersion (Get-Location).Path $series
powershell.exe -NoProfile -File ./packaging/Build-Mod.ps1 -FactorioSeries $series -OutputDirectory "out/publication/$version/portal"
./packaging/Build-Windows.ps1 -FactorioSeries $series
./packaging/Build-PublicWindows.ps1 -FactorioSeries $series
python -B qa/publication_archives.py --factorio-series $series
```

The archive check verifies the game ZIP included in the host download. [Release workflow](.github/workflows/release.yml)

</details>

AI Enemy Director is a free, unofficial community mod. The project's original code and documentation are provided as is under MIT. Mandatory rights and remedies under applicable law remain available. The game, third-party mods, libraries and models retain their own terms. [MIT license](LICENSE) · [Third-party notices](packaging/legal/Third-party-components.txt) · [Player notice](mod/Player-notice.txt)
