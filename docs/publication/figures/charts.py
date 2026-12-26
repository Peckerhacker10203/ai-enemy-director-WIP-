"""The pictures with figures: the mod against the base game on each test base and on each difficulty, the cost per tick,
and, by the mod's own rule, how the enemy grows with the factory.

qa/war_comparison.py writes the first two, gallery/comparison.json and gallery/difficulties.json. Each holds maps, the
measures of every series on each base: {"classic": {"base": {"value": ROW, ...}, ...}}. A ROW is
{"value": mean of a run, "between": [low, high]} with the 95% interval, and value is all that fell but walls and gates, in
raw resources. qa/cost_figures.py writes gallery/performance.json.
"""
import math

from .maps import column, meadow, quiet
from .sheet import DARK, HEAD, HEIGHT, INK, LABEL, LEAD, MARGIN, NOTE, SIZE, SOFT, WIDTH, Sheet
from .world import World

# Told apart by every eye on the wells of the windows; the base game is the grey that the others are measured against.
BASE, MOD = "#b8b2aa", "#ec8410"
TOP = 284  # Where the windows below the title begin.
GAP = 28
UNIT = "Destroyed per war, in thousands of raw resources. Walls not counted."


def wall_scene(world):
    """A wave that comes through a wall, for the band beside the title."""
    for x in range(-1, 118):
        if 84 <= x <= 90:
            world.wreck("stone-wall", x + .5, 8.5)
        else:
            world.add("stone-wall", x + .5, 8.5)
    for x in (80, 95, 102, 109):
        world.add("gun-turret", x, 11.2, "north")
    world.wreck("gun-turret", 87, 11.4)
    world.fire(87.5, 11.8)
    for index, (x, y, turn) in enumerate(column([(108, -9), (98, 0), (87.5, 4), (87.5, 10)], 26, wide=3, gap=2.8)):
        world.unit("behemoth-biter" if index < 2 else "big-spitter" if index % 4 == 3 else "big-biter", x, y, turn)


def factory_scene(world):
    """Rows of machines, for the band beside the title."""
    for row, y in enumerate((2.5, 10)):
        for index, x in enumerate(range(65, 118, 8)):
            world.add("electric-furnace" if (index + row) % 2 else "assembling-machine-2", x, y)
            world.add("inserter", x + 2, y, "west")
            world.add("assembling-machine-2", x + 4, y)
            world.add("inserter", x + 6, y, "west")
    for y, direction in ((5.5, "east"), (6.5, "east")):
        for x in range(62, 118):
            world.add("fast-transport-belt", x + .5, y, direction)


def backdrop(game, scene):
    world = World(game, 0, 0, 116, SIZE, seed=12)
    meadow(world)
    scene(world)
    return Sheet(game, world.draw(lambda canvas, factor: quiet(canvas, .7, .65)))


def legend(sheet, right, y, entries):
    """The names of the colours, from the right edge."""
    for color, name in reversed(entries):
        right -= sheet.wide(name, LABEL - 4)
        sheet.text(right, y, name, LABEL - 4, color=SOFT)
        sheet.block((right - 40, y - 26, right - 14, y), color, radius=5)
        right -= 40 + 36


def bars(sheet, box, title, groups, widest=92, size=54, most=None):
    """A window with columns in groups, all from zero on one scale. groups: [(name, [(colour, row)])]. most: the top of the
    scale, where another window shares it."""
    sheet.window(box)
    sheet.text(box[0] + 32, box[1] + 60, title, LABEL, weight="SemiBold", color=HEAD)
    well = (box[0] + 18, box[1] + 92, box[2] - 18, box[3] - 18)
    sheet.well(well)
    text = lambda row: f"{row['value'] / 1000:.1f}"
    left, right, base = well[0] + 28, well[2] - 28, well[3] - 84
    height = base - well[1] - 40 - size
    most = most or max(row["between"][1] for _, columns in groups for _, row in columns)
    room = (right - left) / len(groups)
    seat = min(widest + 14, room * .86 / max(len(columns) for _, columns in groups))
    # The numbers of neighbours must not touch.
    size = min(size, math.floor(size * (seat - 8) / max(sheet.wide(text(row), size, "Bold") for _, columns in groups for _, row in columns)))
    for index, (name, columns) in enumerate(groups):
        middle = left + room * (index + .5)
        for place, (color, row) in enumerate(columns):
            centre = middle + (place - (len(columns) - 1) / 2) * seat
            top, low, high = (base - height * value / most for value in (row["value"], *row["between"]))
            half = seat / 2 - 5
            sheet.block((centre - half, top, centre + half, base), color, radius=min(8, (base - top) / 2), corners=(True, True, False, False))
            for grow, ink in ((3, DARK), (0, INK)):
                sheet.block((centre - 2 - grow, high - grow, centre + 2 + grow, low + grow), ink)
                for level in (high, low):
                    sheet.block((centre - 10 - grow, level - 2 - grow, centre + 10 + grow, level + 2 + grow), ink)
            sheet.text(centre, high - 18, text(row), size, weight="Bold", anchor="ms")
        sheet.text(middle, base + 54, name, LABEL, anchor="ms", color="#e8e4de")
    sheet.block((left, base, right, base + 3), "#6b6660")


def comparison(game, data):
    """The mod and the base game on every test base."""
    sheet = backdrop(game, wall_scene)
    sheet.title(f"Mod {data['mod']} on nine bases", f"{data['seeds']} test wars of {data['ticks'] / 3600:.0f} minutes for each bar.")
    box = (MARGIN, TOP, WIDTH - MARGIN, HEIGHT - 96)
    colors = {"base": BASE, "mod": MOD}
    bars(sheet, box, UNIT, [(name.capitalize(), [(color, series[key]["value"]) for key, color in colors.items()])
                            for name, series in data["maps"].items()])
    legend(sheet, box[2] - 32, TOP + 60, [(BASE, "Base game"), (MOD, f"Mod {data['mod']}")])
    sheet.note(f"Factorio {data['engine']}, {data['difficulty'].capitalize()}, same start saves. The bases differ in what there is to lose. "
               "Thin lines: 95% intervals.", x=WIDTH / 2, y=HEIGHT - 42, anchor="ms")
    return sheet.image


def difficulties(game, data):
    """The four difficulties of the mod and the base game, on some of the test bases."""
    sheet = backdrop(game, wall_scene)
    sheet.title("Four difficulties", f"Mod {data['mod']}, {data['seeds']} test wars of {data['ticks'] / 3600:.0f} minutes for each bar.")
    # One scale for all windows, so that a bar means the same in each.
    box = (MARGIN, TOP, WIDTH - MARGIN, HEIGHT - 96)
    names = {"base": "Base game", "easy": "Easy", "medium": "Medium", "hard": "Hard", "nightmare": "Nightmare"}
    panels = [(f"{name.capitalize()}: destroyed, in thousands of raw resources", [(names[key], [(BASE if key == "base" else MOD, series[key]["value"])]) for key in names])
              for name, series in data["maps"].items()]
    most = max(columns[0][1]["between"][1] for _, groups in panels for _, columns in groups)
    wide = (box[2] - box[0] - GAP * (len(panels) - 1)) / len(panels)
    for index, (title, groups) in enumerate(panels):
        left = box[0] + (wide + GAP) * index
        bars(sheet, (left, box[1], left + wide, box[3]), title, groups, 130, most=most)
    sheet.note(f"Factorio {data['engine']}, two of the test bases, same start saves. Walls not counted. Thin lines: 95% intervals.",
               x=WIDTH / 2, y=HEIGHT - 42, anchor="ms")
    return sheet.image


def growth(game):
    """How many times as strong the enemy is, by the land that is built on."""
    # The hardest is the brightest. Each curve bears its name at its end.
    levels = (("nightmare", "#ff6a3d"), ("hard", MOD), ("medium", "#f2c14e"), ("easy", BASE))
    most, high = 5000, 45
    sheet = backdrop(game, factory_scene)
    sheet.title("Land costs", "The more chunks you build on, the stronger the enemy. No upper end.")
    foot, middle = HEIGHT - 96, MARGIN + 1560
    box = (MARGIN, TOP, middle, foot)
    sheet.window(box)
    sheet.text(box[0] + 32, TOP + 60, "How many times as strong the enemy is", LABEL, weight="SemiBold", color=HEAD)
    well = (box[0] + 18, TOP + 92, box[2] - 18, foot - 18)
    sheet.well(well)
    left, right, top, base = well[0] + 90, well[2] - 330, well[1] + 40, well[3] - 132
    across = lambda chunks: left + (right - left) * chunks / most
    up = lambda factor: base - (base - top) * factor / high
    for factor in range(0, high + 1, 5):
        sheet.block((left, up(factor) - 1, right, up(factor) + 1), "#6b6660" if factor == 0 else "#3a3835")
        if factor % 10 == 0:
            sheet.text(left - 18, up(factor) + 11, f"{factor}×" if factor else "0", NOTE, color=SOFT, anchor="rs")
    for chunks in range(0, most + 1, 1000):
        sheet.text(across(chunks), base + 46, f"{chunks:,}", NOTE, color=SOFT, anchor="ms")
    sheet.text((left + right) / 2, base + 92, "Chunks with at least one building", NOTE + 2, color="#e8e4de", anchor="ms")
    for level, color in levels:
        # Steep at first, so the steps are narrow there.
        spots = [chunks for chunks in range(0, 300, 10)] + list(range(300, most + 1, 50))
        sheet.line([(across(chunks), up(game.growth(level, chunks))) for chunks in spots], 9, color, casing=4)
        end = up(game.growth(level, most))
        sheet.disc(right, end, 13, DARK)
        sheet.disc(right, end, 9, color)
        sheet.text(right + 34, end + 14, f"{level.capitalize()} {game.growth(level, most):.0f}×", LABEL, weight="SemiBold")

    box = (middle + GAP, TOP, WIDTH - MARGIN, foot)
    sheet.window(box)
    sheet.text(box[0] + 32, TOP + 60, "In numbers", LABEL, weight="SemiBold", color=HEAD)
    well = (box[0] + 18, TOP + 92, box[2] - 18, foot - 18)
    sheet.well(well)
    seats = [well[0] + place for place in (164, 296, 442, 556, 736)]
    y = well[1] + 66
    sheet.text(seats[0], y, "Chunks", NOTE, color=SOFT, anchor="rs")
    for seat, (level, color) in zip(seats[1:], reversed(levels)):
        sheet.text(seat, y, level.capitalize(), NOTE - 2, color=color, weight="SemiBold", anchor="rs")
    rows = (30, 100, 300, 1000, 2500, 5000, 10000)
    space = (well[3] - y - 30) / len(rows)
    for index, chunks in enumerate(rows):
        level = y + space * (index + .68)
        sheet.block((well[0] + 24, y + space * index + 22, well[2] - 24, y + space * index + 24), "#3a3835")
        sheet.text(seats[0], level, f"{chunks:,}", LABEL, weight="SemiBold", anchor="rs", color="#e8e4de")
        for seat, (name, _) in zip(seats[1:], reversed(levels)):
            factor = game.growth(name, chunks)
            sheet.text(seat, level, f"{factor:.0f}×" if factor >= 10 or factor == 1 else f"{factor:.1f}×", LABEL, anchor="rs")
    sheet.note("By the mod's own rule, not measured. A chunk is 32 by 32 tiles. Up to 30 of them the enemy stays as it is.",
               x=WIDTH / 2, y=HEIGHT - 42, anchor="ms")
    return sheet.image


def performance(game, data):
    """The time of the mod's script and of a whole update on a large factory."""
    engines, budget = data["engines"], 1000 / 60
    mean = lambda values: sum(values) / len(values)
    # The script on the engine where it takes longer.
    whole = lambda engine: sum(engine["script_ms"].values())
    slower = max(engines, key=whole)
    tick, slot = whole(slower), {key: max(engine["slot_ms"][key] for engine in engines) for key in ("mean", "p95", "max")}
    sheet = backdrop(game, factory_scene)
    sheet.title("What it costs a large factory", "More than 30,000 buildings, without the model.")
    foot, middle = HEIGHT - 96, MARGIN + 1190
    box = (MARGIN, TOP, middle, foot)
    sheet.window(box)
    left, right = box[0] + 44, box[2] - 44
    sheet.text(left, TOP + 60, "The mod's script", LABEL, weight="SemiBold", color=HEAD)
    sheet.text(left - 8, TOP + 300, f"{tick:.1f} ms", 230, weight="Bold")
    sheet.text(left, TOP + 366, f"a tick on average, on Factorio {slower['engine']}", LEAD, color="#e8e4de")
    level = TOP + 430
    sheet.block((left, level, right, level + 44), "#171615", radius=8)
    sheet.block((left, level, left + (right - left) * tick / budget, level + 44), MOD, radius=8)
    sheet.text(right, level + 92, f"{budget:.1f} ms: the whole tick at 60 UPS", NOTE, color=SOFT, anchor="rs")
    stats = ((f"{slot['mean']:.1f} ms", "a step of its regular work, on average"), (f"{slot['p95']:.1f} ms", "or more in one step of twenty"),
             (f"{slot['max']:.0f} ms", f"the longest step in {data['ticks']:,} ticks"))
    for index, (value, meaning) in enumerate(stats):
        y = TOP + 672 + 126 * index
        sheet.block((left, y - 86, right, y - 84), "#45413d")
        sheet.text(left + 210, y, value, 64, weight="Bold", anchor="rs")
        sheet.text(left + 246, y - 4, meaning, LABEL, color="#e8e4de")

    box = (middle + GAP, TOP, WIDTH - MARGIN, foot)
    sheet.window(box)
    sheet.text(box[0] + 32, TOP + 60, "One whole update of the game", LABEL, weight="SemiBold", color=HEAD)
    legend(sheet, box[2] - 32, TOP + 60, [(BASE, "without"), (MOD, "with the mod")])
    well = (box[0] + 18, TOP + 92, box[2] - 18, foot - 18)
    sheet.well(well)
    zero, end, base = well[0] + 44, well[2] - 60, well[3] - 92
    most = 5 * math.ceil(max([budget] + [run for engine in engines for runs in engine["update_ms"].values() for run in runs]) / 5)
    at = lambda value: zero + (end - zero) * value / most
    for value in range(0, most + 1, 5):
        sheet.block((at(value) - 1, well[1] + 60, at(value) + 1, base), "#3a3835")
        sheet.text(at(value), base + 48, f"{value} ms" if value else "0", NOTE, color=SOFT, anchor="ms")
    space = (base - well[1] - 60) / len(engines)
    for index, engine in enumerate(engines):
        y = well[1] + 60 + space * index
        sheet.text(zero + 4, y + 66, f"Factorio {engine['engine']}", LABEL, weight="SemiBold")
        for seat, (key, color) in enumerate((("base", BASE), ("mod", MOD))):
            runs, level = engine["update_ms"][key], y + 98 + 106 * seat
            sheet.block((zero, level, at(mean(runs)), level + 84), color, radius=8, corners=(False, True, True, False))
            sheet.text(at(max(runs)) + 34, level + 58, f"{mean(runs):.1f} ms", 48, weight="Bold")
            for run in runs:
                sheet.disc(at(run), level + 42, 13, DARK)
                sheet.disc(at(run), level + 42, 9, INK)
    sheet.line([(at(budget), well[1] + 56), (at(budget), base)], 4, INK, dash=(16, 12), share=.8)
    sheet.text(at(budget) + 14, well[1] + 52, "60 UPS", NOTE, color=SOFT)
    sheet.note(f"Mod {data['mod']}, {data['difficulty'].capitalize()}, on the test base Large. Dots: the runs of {data['ticks']:,} ticks. "
               "Measured on our test PC.", x=WIDTH / 2, y=HEIGHT - 42, anchor="ms")
    return sheet.image
