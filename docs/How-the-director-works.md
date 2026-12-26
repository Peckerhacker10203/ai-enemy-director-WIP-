# How the Director works

In the base game, pollution raises attack groups, and each group walks at your factory on its own. The Director leaves the raising to the game and takes over what comes after: when a group leaves, where it strikes, what it attacks first and what the others do when it opens a hole. It uses only what the colony's own units have seen. A nest measures the pollution in the chunks around it, because a nest absorbs what reaches its own chunk. Of the rest of the map only the ground is read, water and land.

![A drawn scene in eight steps: a scout walks along a turret line and reports to its nests, the colony saves and hatches a wave, the wave forms up out of reach, strikes at one point, tears a narrow way through the wall, and the hole calls another wave.](publication/gallery/attack.png)

## A wave, step by step

**1. It gathers at home.** The game forms attack groups from pollution as always. On Nauvis the Director takes over each one, except the parties that go out to build new nests. A group smaller than about four fifths of its base's wave size waits at its nests, and the next groups and the units the colony hatched join it. The wave size grows with evolution, and never above the map's own limit for groups:

| | Easy | Medium | Hard | Nightmare |
| --- | ---: | ---: | ---: | ---: |
| Wave size at evolution 0, in places | 8 | 12 | 16 | 20 |
| Wave size at evolution 1, in places | 32 | 48 | 64 | 112 |
| Longest wait at home | 1.5 min | 3 min | 3 min | 2 min |

The size counts places, as the game's own groups do. On Factorio 2.1 a small or medium animal takes one place, a big one two and a behemoth three, so at evolution 1 a Nightmare wave has about 50 animals and a Medium one about 21. On Factorio 2.0 every animal takes one place, and the same waves have 112 and 48.

**Waiting animals do not stand in a block.** Each one that waits at its nest has a post of its own, 7 to 20 tiles from the nest and 4 tiles from the next animal, or closer where the ground is full. It lies out of the reach of the turrets its base knows. A wave that waits for more animals walks from one side of its nests to another and rests a few seconds at each place. One that waits at its gathering place for the others of a joint strike walks 20 tiles back and forth. [Posts](../mod/campaign/nest_posts.lua)

**A few animals wait for company.** A wave below a quarter of its size does not go at a line that it cannot beat by what its base knows. It takes a target with a fair chance, or the pollution trail where it knows no turret. If there is neither, it waits for the next group or clutch of its base, at most three minutes on Nightmare and five on the other difficulties. Then it goes all the same. [Setting out](../mod/campaign/wave_dispatch.lua)

With **Attack at night only** on, waves of any size wait here for the dark, and then leave one after another. An open hole in reach ends either wait at once. [Waiting at home](../mod/campaign/wave_home.lua) · [Waves](../mod/campaign/waves.lua)

**2. It chooses a target.** An open hole nearby comes first. Next come outposts that lie apart, have no turret cover and can be reached without passing through turret fire. After that, the base looks at all areas it knows and takes the one with the weakest defense seen on the way and the fewest recent losses. A known gap makes an area more attractive. A building that was seen counts for ten minutes, a turret until a unit sees it gone. A base that has seen no building sends its wave along the pollution. [Targets](../mod/campaign/wave_targets.lua)

- **Turrets count by their damage**, compared with a gun turret: from half a one up to four. A flamethrower turret weighs more than a gun turret. A turret is judged by the weakest ammunition you can make for it, until somebody has seen it fire, and with your research on damage and shooting speed. [Turret fire](../mod/campaign/turret_fire.lua)
- **A flamethrower turret fires only to the side it faces.** Units see which side that is, and a wave counts the turret only on ground it can hit: when it chooses its way, gathers, waits or goes round a line. Scouts keep clear of it on all sides, as of every turret. One that is known from an older save counts on all sides until a unit sees it again.
- **All ways under fire.** When turrets fire on the way to every target a base knows, it asks its neighbours for an open one, on Hard and Nightmare (see [What a base remembers](#what-a-base-remembers)).
- **Losses count for the guns that caused them.** Where the same turrets also fire on the way to the next area, the dead count there too, so a wave does not try the same line again a few tiles further along.
- **Decoys.** Where a wave found no more than three unguarded buildings, such small sites come after all other targets for ten minutes. A base that knows nothing else still goes for two or three of them, but not for a single one.
- **Belts and pipes** behind turrets come after every better target. Open ones keep their place.
- **Silent turrets.** A turret without power, ammunition, fuel or fluid shows it to everybody who sees it. For 30 seconds after that look a wave does not count it, unless it fires in the meantime. Scouts keep clear of it all the same.
- **Dark places.** With **Learn from past reports** on, a base remembers at what time of day a machine stood without power twice. A wave whose target lies there leaves so that it arrives then, up to a minute later than it would.
- **Only turrets known.** A wave on the pollution trail keeps 8 tiles outside the reach of the turrets its base knows, and makes for a known gap near its way. The first building it sees becomes its target. If the trail ends without one, it attacks the weakest turret its own units saw, or else the one in its base's notes to which the way lies under the least fire. It turns home only when nobody knows a turret. [Trail march](../mod/campaign/wave_trail.lua)

**3. It strikes one point.** The wave walks to a place outside the reach of the turrets it knows, round the others on its way. For a straight attack that place lies at least 40 tiles before the target, or at the base if that is nearer, because a base rarely knows every turret. From there it goes straight, by the left or right flank, through a known gap, or round the end of a line. It attacks the turrets that cover its way one after another and leaves the rest alone. Biters go in front, spitters come behind them. It does not gather among buildings its base knows of, and before turrets that reach 45 tiles and more it keeps farther away. While it waits, it does not run at turrets it only sees, and it goes at once when it is hit. [Order of targets](../mod/campaign/target_order.lua) · [Front and support](../mod/campaign/wave_chain.lua)

![A recorded wave on a test map: 24 biters walk from their nest round the open end of a wall with gun turrets, stay out of their reach and take the target behind the line.](publication/gallery/round-the-end.png)

- **Front and spitters arrive together.** Where its spitters are slow, the front waits once, at the place the wave sets out from, and not again on its way. The spitters stop about 30 tiles before the first guns until the front is nearly there. Then they attack what the front attacks, from their own range, and do not follow it step by step. When the front fights sooner than planned, they come to it at once.
- **No stop before the guns.** When an order fails within 30 tiles of known guns, the next try comes at once.
- **The front row first.** The wave takes the turrets in the order of its way: the one that costs it the least walking and shooting, then on from there. So it opens the front row before it goes at what stands behind it.
- **The way that costs the least.** Of the ways it knows, the wave takes the one on which most of its units survive. If two are alike, it takes the one with less damage and less time under fire.
- **Woods cost time.** A group squeezes through a dense wood at about an eighth of its pace, and stands under fire that much longer. A wave counts this in its plan. Where the ways are otherwise alike it takes the side with fewer trees, it breaks in where a glade leads to the line if that is faster, and it goes round a line only if the trees do not make that way too long. [Woods](../mod/field/woods.lua)
- **It learns your ammunition.** Survivors report how hard your turrets hit. After a fight against piercing or uranium rounds the next wave expects them.
- **Too weak?** Then the wave joins another one that is on its way, uses a known gap or takes another target whose way is free or which it can beat. If there is none, it attacks all the same.
- **At the goal** a wave that came head-on fights everything around it. One that came round the end of a line or through a gap keeps its strike small enough to stay out of the fire it has just avoided.

**On the way under fire.** A wave on its way does not turn on whoever shoots at it. It learns of a turret nobody knew from the animal that was hit, and looks for a way round it. When a tenth of the wave is lost within 15 seconds and the way does not soon lead out of the fire, the whole wave breaks in where it stands: first the turrets that have it under fire, then its target. A wave that comes to a stand under fire breaks in at once. If its plan leads through a gap, it goes on through that gap afterwards. A player who follows a wave and costs it as much is answered by the whole wave, too. [March](../mod/campaign/wave_march.lua)

**A player on foot.** From Medium on, a wave that was sent goes after a player on foot who comes near and whom it can reach. It sends a party of its nearest animals, up to 8 on Medium and 24 on Hard and Nightmare, and the rest goes on with its order; a small wave goes as a whole. The party leaves him when he is dead or away, sits in a vehicle, or stands among turrets that cost it too much, and joins its wave again. A turret set down beside a wave that razes something is one of its next targets. No wave is ever sent for a player. [Hunt](../mod/campaign/wave_hunt.lua)

**Round the end of a line.** When its base has seen where a line of turrets ends, a wave walks round that end instead of along the outside of the line under fire. It searches a way on a grid of 16-tile cells and takes the one that enters the fewest turret reaches. A way that stays free of every reach is taken if it is no more than twice as long as the direct one. Otherwise the wave crosses where the fewest turrets fire. A wave that has set out re-plans when a turret it did not know comes into view. A hole that the base knows keeps its rank before such a way, unless the base has seen an open end of the line. [Route search](../mod/field/route.lua)

Two limits. A wave whose base knows nothing of a line still attacks it head-on, and the next wave then knows it. The search reads turrets, not walls: a wall without turrets can still stand on the way. The wave then looks for its own way in, as told below.

**Through a closed line.** Before the game sends units through a wall, it searches all the ground around your factory for another way, and until then they stand there. So a wave whose front has neither moved nor hit anything for a second looks for the way in itself. Under fire, a front stands when most of its animals do, even if a few still walk. It searches 48 by 48 tiles for the fastest way: round the end of a line nearby, or through the line where the least time is lost. Every building in the way counts, a wall like a solar panel, by the health it has left and the damage this wave does to it. A building that a script protects closes the way there. The units tear these buildings down one after another, all of them at the same one, until the gap is wide enough for the group. Then the wave goes on to its target. [Way in](../mod/campaign/wave_dig.lua) · [Search](../mod/field/dig.lua)

- **Not only on the attack.** A wave that meets a line, or stands in the reach of a turret, on the way to its gathering place leaves for its target from there. One on its way home gets out in the same way.
- **Under fire.** When the way is open but a turret reaches the wave where it stands, it attacks that turret first and then goes on. A wave that is already tearing its way through a hole its base knows goes on.
- **Two tries.** When a way in brings no headway, the wave looks for another one at least 8 tiles away. If that fails as well, it attacks everything around its target. When that brings nothing either, it takes another target or goes home: after 20 seconds without headway, or after about three when it only stands under fire. An attack that nobody hinders and that still does not come on is over after five seconds, or 20 toward a far target. After it has destroyed something behind the line it may break in again.

**4. It fights on.** A wave fights until it is dead or finds nothing more that it can attack. If your repairs outrun its damage, it gives that target up and takes the next one. When nothing stands any more where it strikes, it goes on as soon as any of its animals is there. A front that is stuck between trees for ten seconds steps back 16 tiles and goes on from there, and the second time at one place it goes home. [Steps of a wave](../mod/campaign/wave_steps.lua)

## When the line breaks

**The hole.** When a turret, a wall or a gate falls in sight of a wave, the spot is recorded as a breach. The wave that opened it goes in if at least half of it is left, it has two places for each turret seen at the hole, and no more than one of them covers the way through. Otherwise it widens the hole first, towards the side with fewer turrets. Nobody widens at a turret that has fallen or cannot fire.

**Through the hole.** A wave crosses a hole in a wall where the wall is open, and a gap between turrets at its middle. It forms up out from your line, on ground its biggest unit can stand on, with every unit 8 tiles outside the reach of the turrets it knows around the hole, or 48 tiles out if no place is that clear, and crosses from there. If its way along your line runs through turret fire, it first goes farther out. The group walks its centre all the way to each of these places, so its spread does not eat into the margin.

**The call.** Waves of any base nearby are called to the hole, also those that wait at home. The radius is 96 tiles on Easy, 128 on Medium, 160 on Hard and 192 on Nightmare. Each base calls at most once every ten seconds. The called waves widen the hole or go through it. A wave that is tearing down a way in of its own is not called away from it.

**Darkness calls, too.** When a wave fells a power plant or a pole and then sees turrets there without power, the waves nearby are called to that place in the same way, for 30 seconds or until the turrets fire again.

**Inside.** A wave behind your line answers no more calls. It destroys what stands around it and keeps at it. It breaks off for another way in only when it hits a wall, or when other buildings close its way. It goes from building to building: those without turret cover first, and among them power, then factories that make ammunition, weapons or turret fuel, then other running machines. Its spitters begin at the other end, so that both do not wait for the same building.

**Searching on.** When nothing is left around a wave inside your factory, it goes for the nearest building that it or its base knows within 160 tiles and whose straight way is free of turrets. If it knows none, it looks on in steps of 32 tiles, first along belts, pipes and poles. After three looks without a find it walks home. A wave that razed an outpost goes home at once. [Search](../mod/campaign/wave_search.lua)

![A test factory from above: walls, turrets and buildings that fell lie as wrecks on red ground, and orange lines show the recorded ways of the animals that came in.](publication/gallery/breakthrough.png)

**Afterwards.** The hole stays a weak point in the base's notes for ten minutes. A wave that comes home alive through it keeps it there longer. A turret rebuilt in it or a wall seen closed ends it. [Breaches](../mod/field/breach.lua)

## What a base remembers

- **Deaths.** The colony counts where its units die, in squares of 32 tiles. Half of the count fades every five minutes, so a killing ground is avoided for a while.
- **Traps.** A hole where a wave lost at least half of its units and destroyed nothing behind it is a trap. So is a hole from which a second wave did not come back. No wave is sent there any more. The base forgets a trap when a wave comes back alive after destroying something there, or when a unit sees that its turrets are gone. If the base knows of no turret there, as after a fight with you in person, one look at the whole place without a turret is enough. [Traps](../mod/field/traps.lua)
- **What killed its waves.** The types of damage in the last eight beaten waves. See [How the enemy learns resistances](#how-the-enemy-learns-resistances).
- **A second look.** On Medium and above, a scout can look again at a place where a wave was lost.
- **Dead ends.** Smoke does not always rise towards the factory: a wood can swallow it on the way, and then every trail climbs to the same empty spot. So a base remembers for ten minutes in which directions a trail showed nothing of you. The next scout, or the next wave without a target, leaves in the direction farthest from them and walks on even where the pollution does not rise. [Dead ends](../mod/field/dead_ends.lua)
- **Shared notes.** Nests within 32 tiles of the first one form a base, up to 16 nests. They share one notebook, so a report survives the nest that sent the scout. It holds up to 256 turrets. When it is full, it drops fallen turrets first, then those that stand on no way to a target. [Bases](../mod/field/bases.lua)
- **Messengers.** On Hard and Nightmare a base sends a messenger with each fresh report to the bases around, within 144 tiles on Hard and 320 on Nightmare. It also tells of the turrets around the building. That is why a base that never sent a scout can know your factory. The messenger walks round the turrets its base knows. When there is no way round, or half of its time is over, it turns back, and its own base hears what it saw. If a messenger does not get through, the next one goes to another base first.
- **Asking the neighbours.** On Hard and Nightmare a base also asks for itself. When a wave chooses its target and turrets fire on the way to every target its base knows, or animals died there lately, the base asks up to eight of the nearest bases within the reach of its messengers. They name the buildings that their own units saw in the last ten minutes and that no turret covers, with the turrets around them. Once six targets in its notebook are ones it was only told of, a base asks no more, so it does not forget what its own scouts saw. Question and answer go from nest to nest at once, so there is no messenger to catch. What a base was only told, it does not pass on in this way. A base that knows no target does not ask: its wave follows the pollution. [Scout reports](../mod/field/intelligence.lua)
- **Turrets on the way.** In the same way, and as far, a base asks its neighbours for the turrets beside the ways to its first targets. So a wave can go round a place that only another base has seen.
- **The real reach.** Some ammunition carries farther than its turret. Nobody looks into a magazine: a base learns it when its units are hit from beyond the known reach twice, and goes by it for ten minutes. Rockets and other shots that follow their target teach nothing. [Defences](../mod/compat/defences.lua)
- **Daughters.** A new nest on Hard and Nightmare brings along the open targets that its mother's base knows, six at most.
- **After an update.** The bases keep all of this when Factorio, this mod or another mod is updated. Only when turrets, the enemy's units, walls or the startup settings of this mod have changed do they forget the turrets, gaps and line ends they knew, because these were measured with the old weapons. The buildings they have seen stay known, and so do the traps unless the turrets changed. [Rules of the save](../mod/compat/rules.lua)

With **Learn from past reports** on, a base also looks for new sites where power lines led to one before, comes back at the time of day when a machine had no power and stops searching for single radars.

## Scouts

![A scout's recorded trip on a test map: it follows the pollution to a turret line, walks along it out of reach, looks through a 30-tile gap at a solar panel and walks home.](publication/gallery/scouting-loop.png)

**A stock of scouts.** The pale scout biter sees turrets from 100 tiles away. Machines, power plants, labs, roboports and large poles it sees from 80, and everything else, walls and belts for example, from 40. It is fast and never joins an attack. It has a small bite, so that it can free itself where walls shut it in. Scouts hatch, two at a time, at the nest that your pollution reaches most, and that nest keeps a small stock of its own. Where no nest smells any pollution, scouts hatch at the nest they roam from (see below). [Scout stock](../mod/campaign/brood.lua)

**Along the pollution.** On Medium and above, scouts walk in legs of 32 tiles towards more pollution, for up to 12 legs or about 380 tiles. Easy has short trips only. [Trail scouting](../mod/field/trail_legs.lua)

**Along your walls.** A scout plans every leg at least 8 tiles outside the reach of each turret it has seen, by the real reach of that very turret. So it passes a gun turret at 26 tiles and a rocket turret at 44. Turrets that reach farther than about 83 tiles close no way to it, as nobody could walk round them. When no way forward is safe, it has found a defended line. It follows the line and looks for a weak point: a stretch of at least 24 tiles that no seen turret's reach comes within 8 tiles of, or a building that no seen turret covers. Between two gun turrets that means more than about 76 tiles; between two laser turrets, about 88. Where 256 turrets or more stand within its view of 100 tiles, it goes by those within 40. Where even these are 64 or more, it cannot tell where the line ends and turns home. [Along a line](../mod/field/perimeter.lua)

**To the end of the line.** Where a line ends, the scout goes round it, sees the open ground behind it and files the end in its base's notes. When a tree, a rock, a cliff or a building stands where it wants to walk, it passes up to 4 tiles beside it. A far end can take several trips: a trip that ran out of time or was stopped by woods or cliffs notes where it was, and the next one goes on from there. The scouts of our tests found the ends of lines up to about 200 tiles from a nest in up to five trips. Not found: a line that a lake cuts, and a line more than about 200 tiles from every nest. A filed end expires after ten minutes, like a gap. [Gaps and ends](../mod/field/line_notes.lua)

**Where there is no pollution.** When no nest of the map smells any pollution, one scout at a time walks straight out from a nest, in each of eight directions in turn. Where a scout reads pollution on the way, it becomes a normal trail scout from there. It starts after 60 minutes of the map on Medium, 30 on Hard and 15 on Nightmare, and walks out 192, 288 and 384 tiles. Easy does not do it. On Hard and Nightmare, a base that learns of a factory this way attacks it. Medium only scouts. The map setting **Exploring beyond your pollution** is a ceiling above this: **Scouts and attacks** (default), **Scouts** or **Off**.

**Home again.** The scout turns home when its time runs short, when it is hit or when it has seen an unguarded building worth an attack and the straight way there is free of turret fire. What stands behind a line goes into its report, but does not turn it home. A single cheap building does not send it home early. A scout that finds no safe way home for ten seconds runs home on the way on which the fewest turrets fire. It reports at the nearest living nest of its base, also which buildings and turrets it no longer found. [Scout reports](../mod/field/intelligence.lua)

**Lost scouts.** A base that loses a scout avoids the direction it was sent in for five minutes. After two losses in similar directions, the next scout can come with up to four escorts. [Lost routes](../mod/field/lost_routes.lua)

<details>
<summary>Trail scouting in detail</summary>

- **Start.** The most polluted nests with a scout in stock take turns. A nest on an island or on a shore that water closes sends no trail scouts.
- **Direction.** At each stop the scout compares the pollution where it stands with five points 32 tiles ahead, all within its sight. Two legs without a rise end the way out. At water it follows the shore.
- **Caution.** The scout checks its walk from where it really stands, out and home. When a new turret comes into sight, it stops and plans again. The game leads it round woods, cliffs and water on a way of its own. When that comes within 4 tiles of the reach of a turret it knows, the scout ends the walk and takes another one. When every direction has a recent loss, it keeps 16 tiles from turret reach instead of 8, until it meets the first line.
- **Searching a line.** It moves in steps of 16 tiles, up to 24 to each side as far as its time allows, towards more pollution first.
- **Held up.** A scout that a closed wall or rocks hold at one spot for ten seconds gives that way up. When its group walks on without it, the group forms anew around the scout.

![A scout's recorded way home: a gun turret stands beside its trail, and the scout goes round it, about 26 tiles away.](publication/gallery/scout-way-home.png)

</details>

## Nests help each other

A nest that is attacked defends itself with its own units. When the fight lasts, the nests around help. A fight at a base counts once its hits span two seconds, and a single shot in passing calls nobody. Each nest around that is not under attack itself sends the units it has above its garrison, the nearest to the fight first, as a party of its own. The units of a clutch that was bought for an attack stay. The party walks to the fight, attacks around it as long as it goes on, and then walks home. Its units are free units of their nest again.

| | Easy | Medium | Hard | Nightmare |
| --- | ---: | ---: | ---: | ---: |
| Bases that help | none | its own | within 96 tiles | within 160 tiles |
| Nests that send units, at most | - | 2 | 4 | 6 |
| Units, at most | - | 8 | 16 | 32 |

A wave that gathers at a base in this radius comes too, and walks back afterwards. A nest also answers a turret, artillery turret or artillery wagon that shells it from more than 36 tiles away, even though no unit sees it: that turret becomes a target of the base, one at a time for each base, until ten minutes after its last shot or until a unit sees it gone. On Hard and Nightmare the bases around hear of it and go for it while the base under fire has no wave of its own. One base at a time goes. A nest sends nobody whose straight way leads through the reach of a turret its bases know. The turrets that reach the fight, and the ones beside them in the same line, do not count: they are what the helpers come for. Nobody goes to a place where half as many helpers as would come have died lately. Helping costs no credits and no front. [Nest help](../mod/campaign/nest_help.lua)

Help from far away is slow: a party from 160 tiles needs well over 1,600 ticks, and a nest that falls within seconds is gone by then.

## The search for a way

The game itself looks for the ways of all groups, a few at a time. With a large factory a hundred groups can be out, and those that wait for their way stand still, also in sight of your guns. The map setting **Large attacks find their way sooner** (on by default, on every difficulty) gives the game five times its usual room for this search. The time that all ways take stays the same. It falls into fewer ticks.

These are values of the map, and they count for every unit on it, those of other mods too. Values that are higher already stay as they are, and the Director yields to another mod or an admin who changes them. Switching the setting off gives the saved values back. If you remove the Director while it is on, they stay in the map, so switch it off first.

Up to 0.41 a setting in its place made it dearer for units to walk through walls and rocks. A save gets its own price back when it is loaded. A wave goes round the end of a line by its own [search](#a-wave-step-by-step). [Native economy](../mod/campaign/native_economy.lua)

## How the enemy learns resistances

A colony hatches units to fill up its waves, paid from its wave credits: the animals that its nests hatch at the current evolution, those of other mods too. On Nightmare there is a fifth size from evolution 0.95 on, with half as much health again as a behemoth. The scout is a unit of this mod, too.

The game knows resistances only by kind of animal. So an animal that adapts stays the kind it is and carries a mark: which types of damage it resists, and how much. When a hit lands, the script gives back the part that the animal resists, by the same rules as the game: first a fixed part goes off, then the percent. This also holds for a hit that would kill. Name, look, health, speed, bite and price stay as they are, and so do the target lists of turrets and the kills in the statistics. A line above the animal under your mouse says what it resists. [Resistances](../mod/campaign/resistance.lua) · [The line](../mod/interface/resistance_hint.lua)

![The biter, the spitter and the scout in five sizes, and beside them how much of the damage they resist against a defense of one, two and three types on each difficulty.](publication/gallery/enemies.png)

- **Which types.** Those that turrets and ammunition deal in your game, mods included. In the base game these are physical, laser, fire and explosion, and Space Age adds electric. An animal resists one type, two, or all types of the list. [Damage types](../mod/campaign/damage_types.lua)
- **How a base learns.** It keeps the last eight beaten waves and the damage that killed them. Survivors tell of it. When nobody comes back, the base shares the dead out by the fire of the turrets it knows on the way. A wave counts by the part of it that fell, so small waves teach as much as large ones, and it does not matter how long ago it was.
- **Neighbours.** On Hard and Nightmare a base also counts the beaten waves of the bases that its messengers reach.
- **Which step.** The first step comes after two beaten waves on Hard and Nightmare, three on Medium and six on Easy, whatever killed them. Each further one takes fewer. On Nightmare the highest comes with the seventh.
- **In its time.** However many waves are beaten at once, a base climbs one step after the other: to 50% after four minutes, to 70% after three more, then in one to one and a half minutes for each further step. On Nightmare it takes about a third of that. It climbs against each type on its own, from the wave on in which that type first counts. A type that killed none of the last eight waves is new again.
- **How many kinds of defense.** The base looks at what kills at its target. A type counts from 15% of the dead there on, and until it falls below 10%. How far it goes beyond that does not matter. The more types count, the lower the highest step:

| Highest step | Easy | Medium | Hard | Nightmare |
| --- | ---: | ---: | ---: | ---: |
| One type | 25% | 50% | 80% | 90% |
| Two types | 25% | 50% | 70% | 80% |
| Three or more | 25% | 25% | 50% | 75% |

- **Fairness.** More than 50% comes only while every hostile force can build a turret that deals another type. Small animals never have more than 50%.
- **Small hits.** Against a type that comes in many small hits, as from guns and lasers, an animal also takes a fixed part off each hit, more for larger animals. From the highest steps of Nightmare on (90% for one type, 80% for two, 75% for all) it does without.
- **Tough animals of other mods.** One with more health than a Nightmare biter resists less, so that it becomes no tougher than that one is at 90%.
- **One answer for the wave.** Every animal of a wave resists all types that count, at the lowest step the base has reached against any of them.
- **A new weapon.** It works in full until it counts and the base has climbed to 50% against it, or to the highest step where that is lower. Until then the waves go on resisting the others as if it were not there. Then they resist it as well.
- **Three types and more.** These animals resist all damage, at the step that the base has reached against three of the types. So they also resist a fourth type it has never met.
- **Who.** All of a wave. A clutch hatches so already. The rest is marked as the wave sets out. An animal that already stops as much of the damage at the target keeps what it has. So after a change of the defense or of the settings some animals can still resist more than the table says, until they die.

What the enemy plans with is real: a wave of adapted animals expects less harm from the guns it resists. The map setting **Adapt to your weapons** turns all of this off. Twelve more, on the tab **Resistances** of the window, hold the highest percent for each difficulty and number of types, any number from 0 to 95. A base stops there on its way up the steps, and a number above 90 raises the last one. [Adaptation](../mod/campaign/adaptation.lua)

## How the enemy grows with the factory

The mod counts the chunks of Nauvis, 32 by 32 tiles each, that hold at least one building of a force the enemy fights. What the building is does not matter: a rail through the land takes it as a factory does. The count goes round all chunks of the map, 16 every 15 ticks, so a large map takes a few minutes. No single building changes more than one chunk.

Up to 30 chunks the enemy is as the difficulty has it. From there on its strength is (chunks / 30) to the power of 0.25 on Easy, 0.42 on Medium, 0.58 on Hard and 0.728 on Nightmare. It has no upper end.

![Curves for Easy, Medium, Hard and Nightmare: how many times as strong the enemy is, by the number of chunks with buildings, and a table of the same numbers.](publication/gallery/growth.png)

**Why these numbers.** The line around a factory grows with about the square root of its land. So with a power above a half, on Hard and Nightmare, each piece of the line is pressed harder the more land you take. On Easy and Medium the pressure on each piece falls.

**What is multiplied:** income, also that from pollution, the bank, the animals the Director may lead and keep, clutches, fronts, scouts and their credits, and the number of nests it knows. Those near your factory come first. The pause after a heavy attack comes later and is shorter by the same factor. The size of a single wave stays. More pressure comes from more waves.

**A large factory.** From twice the strength on, at about 78 chunks on Nightmare, 100 on Hard, 156 on Medium and 480 on Easy, the colonies also work in another way. Bases of Hard and Nightmare pass on their targets, and neighbours buy one after another and strike one place together, with one way and one plan. A bank that is more than a quarter full buys the dearest animals. To keep the game smooth, the script spreads its work over more ticks: the waves and trips take turns, and the parts of a plan take a tick each. So a wave may start a few seconds later.

The map setting **Enemy grows with your factory** turns this off. [Count and factor](../mod/field/factory_size.lua)

## Budgets

The colony pays for the units it hatches and recruits with wave credits. Scouting has slots and credits of its own, so it never takes the place of an attack. The colony gains one recon credit every 30 seconds. A scouting trip costs one, and a clutch of two scouts costs two.

| | Easy | Medium | Hard | Nightmare |
| --- | ---: | ---: | ---: | ---: |
| Fronts at once, defending nests included | 1 | 1 | 2 | 3 |
| Scouting missions at once | 1 | 2 | 2 | 3 |
| Recon credits held at most | 4 | 6 | 8 | 10 |
| Smallest scout stock | 1 | 2 | 2 | 3 |
| Scouts on the pollution trail | no | yes | yes | yes |
| Rest after a heavy attack of its own units | 120 s | 90 s | 60 s | 30 s |
| Rest after waves destroyed many machines | 10 min | 6 min | - | - |

The longer rest follows when waves destroy eight machines or poles with no more than 30 seconds between two. It counts from the last one, and it ends with the setting **Rest after a heavy attack**. All numbers of this section are those up to 30 chunks. With more land [they grow](#how-the-enemy-grows-with-the-factory).

**The first attack.** On a new map the colony sends no attack of its own until one of three things is so: your force can make a turret that shoots, a base has heard of one, or an hour has passed since scouts began to roam (on Easy counted as on Medium). The setting **First own attack not before minute** can hold it back longer. Attack groups that your pollution raises come as in the base game. [First attack](../mod/campaign/first_attack.lua)

The groups that your pollution raises cost no credits and are not limited by fronts. A defence of a nest takes a front but costs no credits. The Director leads it from Medium up; on Easy the units of an attacked nest fight on their own. [Wave budget](../mod/campaign/wave_budget.lua)

**Colony jobs.** On Hard and Nightmare, where the enemy expansion of the map is on, spare units also found new nests and bring them supplies. Beside a nest that was hit again and again from one side they build a worm: a small one at first, a medium one from evolution 0.3, a big one from 0.5 and a behemoth from 0.9. Their parties walk round the turrets their base knows. Where there is no way round, nobody leaves for that place for 30 seconds, and supplies go to the other young nests meanwhile. A nest that two deliveries in a row did not reach asks another nest nearby for them. They keep out of the range of artillery their base knows, and a place where a nest fell to artillery rests for an hour. These jobs take a front and credits, and they leave the units alone that were bought for an attack. [Colonies](../mod/campaign/colonies.lua)

**Nests at won outposts.** On Hard and Nightmare, where a wave destroyed an outpost and came back into call of its nests, the colony may found a nest beside the ruins. An outpost counts as won when machines fell there and nobody knows of another one within 64 tiles. At most three such nests stand on the map at a time, with 20 minutes between two. The founders go home when they find a machine within 64 tiles, or a turret or a nest within 32. The distances of the map's own expansion hold. The setting **Nests at won outposts** turns this off. [Won places](../mod/campaign/won_places.lua)

**While you are away.** On Hard and Nightmare, when a player on foot, in a car or tank or with a spidertron attacks nests for more than ten seconds, the bases beyond the reach of help, but within that of a messenger, hear of it. Those that know a target send what they have ready, and buy a clutch out of turn. This happens at most once in five minutes. [Away strikes](../mod/campaign/away_strike.lua)

**The economy by difficulty.** The map settings `fed-wave-*` hold the base values, and the difficulty scales them. The table shows the result at the default settings.

| | Easy | Medium | Hard | Nightmare |
| --- | ---: | ---: | ---: | ---: |
| Credit income per half minute | 2 to 6 | 2 to 6 | 3 to 9 | 8 to 24 |
| Most that pollution adds | 12 | 12 | 18 | 36 |
| Bank, at most | 180 | 180 | 270 | 360 |
| Units hatched at most / clutches | 96 / 8 | 96 / 8 | 144 / 12 | 180 / 16 |
| Least clutch, share of the target wave | 1/2 | 1/2 | 3/4 | all |
| A ready clutch goes without a native group after | 10 min | 10 min | 1 min | 20 s |
| A base buys only for a target it knows | no | no | yes | yes |

**What grows, and with what.** Income and bank grow with the spare units at the nests, up to the upper values with about 60 of them. Two units at each nest do not count, on every difficulty. While a nest lives, the bank has room for the price of one wave, so a colony without spare units can save for one, too. The factors of the difficulty hold from the start. Three things grow with evolution up to 0.2, so that the first hour is not flooded: the wave size on Nightmare, the least clutch and the readiness to attack alone. Of several clutches that are ready to leave alone, one sets out at a time, a second apart, so that the game does not plan all their ways in one update.

**On Hard and Nightmare** a base that knows a target starts a cycle of its own, saves for it and attacks without waiting for a group that your pollution raised. A base that knows no target buys nothing, and its clutches stay at its nests as a reserve.

**On Nightmare** a base buys only once the bank is full or holds 1.6 credits for each place of a wave, so a clutch that goes alone has about the size of a whole wave. When two bases wait for a clutch, the colony saves for both if the bank has the room. A ready clutch waits up to a minute for another base, but only if that one knows a target and its clutch hatches in time, so that both can leave together. Bases that are ready together strike at about the same time, each from its own side, as many as fronts are allowed. The one with the longest way leaves first, and at its gathering place each waits for those that are still on their way. They leave one after another, a second apart. After such a strike the colony rests for a minute instead of 30 seconds.

**On Easy and Medium** a base that knows no target may hatch a clutch, too, but it leaves room for a whole wave of a base that knows one. [Economy](../mod/campaign/wave_budget.lua)

**Animals that came home** without a wave go out again with the next one.

## Orders of an admin

An admin can give orders with `/enemy-director`: attack a place, hunt a player, send a scout, give credits, pause, or let the colonies forget. The orders go through the rules above. An attack still needs credits and time to hatch, and walls and turrets count as always. Other mods can give the same orders. [All commands](Commands.md) · [Orders](../mod/campaign/admin_orders.lua)

## The expansions

Space Age, Quality and Elevated Rails are optional mods for the Director. It plays on Nauvis only, also with them. A turret of higher quality counts with its real reach, and rocket, Tesla and railgun turrets are judged like any other. Elevated rails are railways. A captive nest belongs to you: it is a target and never a base of the enemy.

## Other mods

The Director asks what a thing is and does, and not what it is called. So it can deal with buildings, turrets and ground that a mod brings.

- **Turrets.** The data stage reads what the shots of every turret do, with the weakest ammunition for it, all pellets of a shot counted. A turret that only heals or collects loot is no danger. One whose damage cannot be read counts as two gun turrets until somebody has seen it fire. What a base observes of the fire of a foreign turret it files for that turret alone.
- **Very long reach.** Turrets that reach more than 64 tiles close no way to a wave, but their fire counts in its estimate. A turret that cannot hit what is near to it is judged that way.
- **Walls.** A small building that blocks the way and hurts whoever touches it, such as a laser fence, counts as a wall. A wall that heals faster than a wave bites is no way in.
- **Buildings.** Power plants that a mod builds as an energy interface count as power. Hidden helper parts that nobody can select are no targets, and what a script protects is no way through.
- **Ruins.** A target, and land that counts for the growth, belongs to the force `player` or to a force that has players, online or not. What a mod puts on a force of its own, like the ruins of Factorio+, is no target. Its walls are torn down where they stand in the way, and its turrets are avoided once they have hit somebody.
- **Nests.** A nest is a spawner that owns animals and hatches at least one that joins attacks for pollution. It founds a base like those of the game. When a mod exchanges a nest for another one at the same place, the new one keeps the base and its notes. [Nests](../mod/compat/enemy_families.lua)
- **Animals.** An animal that joins attacks for pollution and walks on the ground fights in the waves. One that spits or reaches six tiles and more counts as a spitter, any other as a biter. Its price goes by its health times its damage. Heavy ones take more places in a wave, up to ten. The colonies buy none with more than 45,000 health. Flying animals stay in the groups of the game. The same rule gives a price to animals of the game that a mod made stronger. [Animals](../mod/compat/species.lua)
- **Animals that explode.** An animal whose attack also hits its own side and kills it, or whose death hurts what stands around it, goes at a wall or a turret ahead of the others, if the wave has at least two of them. The rest of the wave waits before the reach of the first turret until those are in it, keeps 12 tiles away, and goes on by itself once they are gone. The game data say which animals explode. The base game has none. [Order of march](../mod/campaign/wave_chain.lua)
- **Animals that a mod sends away.** Where a script takes an animal out of its wave and lets it wander, it is called back, at most once in ten seconds. [Strays](../mod/campaign/wave_strays.lua)
- **Ground.** Trees that units walk through are no wood, and water they can wade through is no barrier.

Each of the tested mods was played with the Director for a few minutes, one by one. Mods with an enemy AI of their own stay blocked, as two would give the same groups different orders. [Which mods we tested, their limits, and which are blocked](publication/Portal-FAQ.md#does-the-director-work-with-other-mods) · [Defences](../mod/compat/defences.lua)

## Rules and the model

![Four drawn scenes with a question each: the mod's rules answer all of them, and the local model may answer two.](publication/gallery/decision-roles.png)

The rules of the mod play the whole game. The Windows host adds one model, Liquid d1-2B, which is asked two questions:

1. **Where does this wave strike, or does it wait?** The game asks once, when the wave stands before your defense. One that meets your line before it gets there is not asked about. The list of answers holds only targets that its base knows. Another target is on it only if the base knows of no stronger defense and no more losses there than at the one the rule chose. A wave can wait only while another wave is on its way to it. [Wave questions](../mod/campaign/wave_decisions.lua)
2. **What does a group that defends a nest do?** It can go on, wait outside the fire or bring its wounded home.

A wave waits five seconds for its answer at most. When an answer is late or no longer fits the situation, the rule decides. How a wave attacks, what it does at a hole, what the colony hatches, where scouts go: all of that is rules. [Reply checks](../mod/inference/map_session.lua)

Why so little? Earlier versions gave models more to decide, and our tests did not show a more dangerous enemy for it. Nor do the 16 test wars with 0.40, in which it was asked at most five times a war. Today's models are not yet good enough to replace very well written scripts. The one that stays is there so that it can be tested further. [What the test shows](publication/Testing.md#with-the-model)

<details>
<summary>Where the model runs and what is shared</summary>

The host runs the model on your PC and sends its choices into the shared game, so all players see the same groups and orders. Observations of the game stay on the host PC. An admin can choose **Save support report** on the tab **Model and help** to see the questions asked, answered and late and the scouting trips. The report also lists the newest 16 waves with the target each took, the other targets it weighed, the way it walked, what happened on the way and why it ended, and the newest 16 trail trips with where they went and why they turned. Coordinates are rounded to tiles. [FAQ: data](publication/Portal-FAQ.md#what-data-leaves-the-computer)

</details>
