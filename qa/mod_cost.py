"""Measure what the mod costs on a base of the war map (Linux or WSL). Run it on a quiet machine: the times are those of the machine.

python3 qa/mod_cost.py --engine HEADLESS.tar.xz --package GAME_ZIP --seed 57 --output RESULTS

Every measurement plays the same ticks from one save, which the base game alone has made. --seed makes this save and
keeps it as RESULTS/start.zip. --save takes one that is there, so that two versions of the mod or two calls measure
the same base. No inference host runs.

The whole update: the engine's benchmark plays the save by turns without and with the mod. The difference is all that
the mod brings: its script, the units it leads with their paths, and what they do to the factory. The script of the
war map, which plays the player, runs in both.
The script: a server plays the save, and the mod's profiler tells the time of each slot of its regular work and that
of its event handlers since the slot before. The slots while scouts are out are told on their own as well.
"""
import argparse
import json
import math
from pathlib import Path
import re
import shutil
import sys
import tarfile
import tempfile
from zipfile import ZipFile

import war_runs
from compat20_scenarios import PRODUCT, digest, logged, native_server, stage, write_json
from engines import ENGINES

ARMS = dict(base=['base', war_runs.MOD], mod=['base', PRODUCT, war_runs.MOD])
PROBE = PRODUCT + '-qa'
FINISHED = 'PHASES-FINISHED'
CONTROL = """script.on_init(function()
  remote.call('factorio-enemy-director','profile_phases',true)
  storage.finish=game.tick+%d
end)
script.on_event(defines.events.on_tick,function(event)
  if event.tick%%60==0 then log('SCOUTS-OUT '..event.tick..' '..remote.call('factorio-enemy-director','status').active_recon) end
  if event.tick~=storage.finish then return end
  log('PHASE-STATUS '..helpers.table_to_json(remote.call('factorio-enemy-director','status')))
  log('%s')
end)
"""
SLOT = re.compile(r'work phase (\d) tick (\d+) Duration: ([\d.]+)ms')
OUT = re.compile(r'SCOUTS-OUT (\d+) (\d+)')
HANDLERS = re.compile(r'event handlers until tick (\d+) Duration: ([\d.]+)ms')


# No step of the game takes five seconds. A clock that was set back while the engine measured gives the time as
# a number just below 2^64, one that was set forward as the time it jumped: one such tick would move the whole mean.
LONGEST_MS = 5_000


def checked(times):
    """The times in ms, refused when the clock of the machine jumped during the run."""
    jumped = sum(not 0 <= time <= LONGEST_MS for time in times)
    if jumped:
        raise ValueError(f'The clock of the machine jumped during the run: {jumped} of {len(times)} times are none. Measure again.')
    return times


def summarize(times):
    ordered = sorted(times)
    at = lambda share: round(ordered[math.ceil(len(ordered) * share) - 1], 3)
    return dict(count=len(ordered), mean_ms=round(sum(ordered) / len(ordered), 4), p50_ms=at(.5), p95_ms=at(.95),
                p99_ms=at(.99), max_ms=round(ordered[-1], 3))


def updates(log, ticks, mods):
    """The time of each whole update in ms and the checksum of the world at the end, from the log of one benchmark."""
    loaded = sorted(re.findall(r'(?m)^\s*[\d.]+ Checksum of ([^:\n]+): \d+\s*$', log))
    if loaded != sorted(mods):
        raise ValueError(f'Expected the mods {sorted(mods)}, but the engine loaded {loaded}')
    rows = re.findall(r'(?m)^t(\d+),(\d+),\s*$', log)
    if not re.search(r'(?m)^tick,wholeUpdate,\s*$', log) or [int(tick) for tick, _ in rows] != list(range(ticks)):
        raise ValueError('The log does not hold every update of the benchmark')
    checksum, = re.findall(r'(?m)^\s*checksum:.*?(\S+)\s*$', log)
    return checked([int(time) / 1_000_000 for _, time in rows]), checksum


def slots(log, ticks):
    """The times of each phase and those of the event handlers before each slot, from a log that holds every slot of the run."""
    # The game plays on until the server gets its order to quit.
    log = log.partition(FINISHED)[0]
    phases = {phase: [] for phase in range(4)}
    whole = 0
    for phase, tick, time in SLOT.findall(log):
        phases[int(phase)].append(float(time))
        # With a large factory a slot has further parts in the ticks after it: each is a step of its own.
        whole += int(tick) % 15 == 0
    if abs(whole - ticks / 15) > 1:
        raise ValueError('The log does not hold every slot of the run')
    handlers = {tick: float(time) for tick, time in HANDLERS.findall(log)}
    if handlers.keys() != {tick for _, tick, _ in SLOT.findall(log)}:
        raise ValueError('The log does not hold the event handlers of every slot')
    for times in [*phases.values(), list(handlers.values())]:
        checked(times)
    return phases, list(handlers.values())


def scouting(log, ticks):
    """The times of the slots while scouts are out. The probe tells once in 60 ticks how many are."""
    log = log.partition(FINISHED)[0]
    out = {int(tick): int(count) for tick, count in OUT.findall(log)}
    if len(out) < ticks // 60:
        raise ValueError('The log does not tell all the time how many scouts are out')
    return [float(time) for _, tick, time in SLOT.findall(log) if out.get(int(tick) // 60 * 60)]


def made_for_both(save):
    """Whether the war map made the save and the mod has not been in it. On another save the scene would build its base anew."""
    with ZipFile(save) as archive:
        # The world keeps the names of its mods in plain text.
        world, = [archive.read(name) for name in archive.namelist() if name.endswith('/level-init.dat')]
    return war_runs.MOD.encode() in world and PRODUCT.encode() not in world


def measure_updates(commands, ticks, rounds, output):
    """The benchmark of both arms in every round. They take turns at the first place."""
    runs, worlds = {arm: [] for arm in ARMS}, {arm: set() for arm in ARMS}
    for number in range(1, rounds + 1):
        for arm in sorted(ARMS, reverse=number % 2 == 0):
            command, save = commands[arm]
            log = logged([*command, '--benchmark', save, '--benchmark-ticks', str(ticks), '--benchmark-runs', '1',
                          '--benchmark-verbose', 'wholeUpdate'], output / f'update-{number}-{arm}.log', timeout=3600)
            times, checksum = updates(log, ticks, ARMS[arm])
            runs[arm].append(summarize(times))
            worlds[arm].add(checksum)
            print(f"round {number}, {arm}: {runs[arm][-1]['mean_ms']} ms", flush=True)
    if any(len(checksums) != 1 for checksums in worlds.values()):
        raise ValueError('The runs of one arm did not end in the same world')
    means = {arm: round(sum(run['mean_ms'] for run in runs[arm]) / rounds, 4) for arm in ARMS}
    return dict(mean_ms=means, mod_ms=round(means['mod'] - means['base'], 4), runs=runs)


def measure_script(command, mods, save, server, series, ticks, log):
    probe = mods / f'{PROBE}_1.0.0'
    probe.mkdir()
    write_json(probe / 'info.json', dict(name=PROBE, version='1.0.0', title='Phase times', author='QA',
        factorio_version=series, dependencies=['base', PRODUCT]))
    (probe / 'control.lua').write_text(CONTROL % (ticks, FINISHED))
    listing = json.loads((mods / 'mod-list.json').read_bytes())
    listing['mods'].append(dict(name=PROBE, enabled=True))
    write_json(mods / 'mod-list.json', listing)
    text = native_server(command, save, server, log, FINISHED, seconds=3600)
    phases, handlers = slots(text, ticks)
    every = [time for times in phases.values() for time in times]
    scouts = scouting(text, ticks)
    return dict(regular_ms_per_tick=round(sum(every) / ticks, 4), handlers_ms_per_tick=round(sum(handlers) / ticks, 4),
                slots=summarize(every), scouts_out=summarize(scouts) if scouts else None, phases={phase: summarize(times) for phase, times in phases.items()},
                handlers=summarize(handlers), work=json.loads(re.search(r'PHASE-STATUS (.*)', text)[1])['work'])


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--engine', type=Path, required=True, help='Official Linux headless archive')
    parser.add_argument('--package', type=Path, required=True, help='Built game ZIP of the same series')
    start = parser.add_mutually_exclusive_group(required=True)
    start.add_argument('--seed', type=int, help='Make the war map of this seed')
    start.add_argument('--save', type=Path, help='A save that the war map has made with the base game alone')
    parser.add_argument('--base', choices=war_runs.BASES, default=war_runs.LARGE, help='That the save is made of')
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--ticks', type=int, default=30000, help='Of each run')
    parser.add_argument('--rounds', type=int, default=4, help='Runs of each arm for the whole update')
    parser.add_argument('--difficulty', choices=war_runs.DIFFICULTIES, default='medium')
    args = parser.parse_args()
    if not sys.platform.startswith('linux'):
        parser.error('The Linux headless engine requires Linux or WSL.')
    if args.ticks < 600 or args.rounds < 2 or args.rounds % 2:
        parser.error('Give at least 600 ticks and an even number of rounds, so that each arm is first as often')
    archive = digest(args.engine)
    series = next((series for series, engine in ENGINES.items() if engine.sha256 == archive), None)
    if not series:
        parser.error('The archive is none of the supported official engines.')
    if args.save and not made_for_both(args.save):
        parser.error('--save must be a save that the war map has made without the mod')
    version = ENGINES[series].version
    settings = war_runs.play_settings(war_runs.ARMS['alone'], args.difficulty, False)
    args.output.mkdir(parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory(prefix='fed-cost-') as temp:
        scratch = Path(temp)
        with tarfile.open(args.engine) as files:
            files.extractall(scratch, filter='data')
        engine = scratch / 'factorio'
        # A rebuild must not change the package between two runs.
        package = scratch / args.package.name
        shutil.copyfile(args.package, package)
        start_save = args.output / 'start.zip'
        shutil.copyfile(args.save or war_runs.start_save(engine, scratch / 'start', series, args.ticks, args.seed, base=args.base), start_save)

        def prepare(name, package=None, settings=None):
            command, mods, world, server = stage(engine, scratch / name)
            war_runs.install(mods, series, args.ticks, 1000, package, settings, version, base=args.base)
            save = world / 'saves/start.zip'
            shutil.copyfile(start_save, save)
            return command, mods, save, server

        base, mod, script = prepare('base'), prepare('mod', package, settings), prepare('script', package, settings)
        result = dict(engine=version, mod=war_runs.edition(package), mod_sha256=digest(package),
                      start_world_sha256=war_runs.world_digest(start_save), base=args.base, ticks=args.ticks, difficulty=args.difficulty)
        result['update'] = measure_updates(dict(base=(base[0], base[2]), mod=(mod[0], mod[2])), args.ticks, args.rounds, args.output)
        command, mods, save, server = script
        result['script'] = measure_script(command, mods, save, server, series, args.ticks, scratch / 'script.log')
        # The log is read while the engine writes it, which a Windows folder does not always allow to WSL.
        shutil.copyfile(scratch / 'script.log', args.output / 'script.log')
    write_json(args.output / 'result.json', result)
    update, own = result['update'], result['script']
    print(f"Whole update: {update['mean_ms']['base']} ms without the mod, {update['mean_ms']['mod']} ms with it")
    print(f"Script: {own['regular_ms_per_tick']} ms a tick of regular work, {own['handlers_ms_per_tick']} ms of event handlers, "
          f"longest slot {own['slots']['max_ms']} ms, while scouts were out "
          + (f"{own['scouts_out']['max_ms']} ms in {own['scouts_out']['count']} slots" if own['scouts_out'] else 'none'))


if __name__ == '__main__':
    main()
