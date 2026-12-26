"""The picture of the mod's window: its four tabs with their controls, and beside each what it does.

Names, texts and defaults are those of the mod's own locale and settings. The figures on the Overview are an example.
"""
from .sheet import HEAD, HEIGHT, INK, MARGIN, NOTE, WIDTH, Sheet

TABS = ("overview", "settings", "resistances", "help")
LEVELS = {"easy": "small", "medium": "medium", "hard": "big", "nightmare": "behemoth"}
HEADING, PAD, STRIP = 36, 26, 66
SAID, BLACK = "#ffc27a", "#141312"
LIGHTS = {"working": "#5fd35f", "yellow": "#ffb21c", "blue": "#4f8cff", "not_working": "#ff5040", "inactive": "#8a857e"}
# What the settings do, in a few words. The boxes stand in the order of the window.
DIFFICULTY, EXPLORING, FIRST_ATTACK = "How strong the enemy is", "What it does past your pollution", "0 means no waiting"
BOXES = {"fed-dynamic-pauses": "A break after it hit you hard", "fed-night-attacks": "Waves set out in the dark",
         "fed-outpost-nests": "It settles where it won an outpost", "fed-factory-growth": "The more land, the more attacks",
         "fed-experience": "Bases use old reports of their scouts", "fed-native-pathing": "Less standing around on the way",
         "fed-native-map-pacing": "The game's own attacks come faster"}
STEPS = "Set each field from 0 to 90%. The green light marks the difficulty in use."


class Tab:
    """One tab of the window in a box of the sheet. A row goes from left to right, and what it does stands at `said`."""

    def __init__(self, sheet, box, name, said):
        self.sheet, self.game = sheet, sheet.game
        sheet.window(box)
        self.left, self.right, self.said = box[0] + PAD, box[2] - PAD, box[0] + said
        x, foot = self.left, box[1] + 10 + STRIP
        for tab in TABS:
            words = self.game.words(f"fed-panel.tab-{tab}")
            wide, shown = sheet.wide(words, NOTE, "Bold") + 44, tab == name
            sheet.slice((x, box[1] + (8 if shown else 14), x + wide, foot + 12), (136, 0) if shown else (102, 0), 8)
            sheet.text(x + wide / 2, foot - 16, words, NOTE, weight="Bold", color=HEAD if shown else BLACK, anchor="ms")
            x += wide
        sheet.slice((box[0] + 8, foot, box[2] - 8, box[3] - 8), (68, 0), 8, centre=(76, 8))
        self.top = foot + 18

    def text(self, x, y, value, size=NOTE, **style):
        self.sheet.text(x, y, value, size, **style)

    def tell(self, y, value):
        self.text(self.said, y, value, color=SAID)

    def light(self, x, y, name):
        self.sheet.disc(x, y, 13, BLACK)
        self.sheet.disc(x, y, 10, LIGHTS[name])

    def well(self, box):
        """A dark card of the window; its rim is thin, so that the text has the room."""
        self.sheet.slice(box, (17, 0), 8, scale=1, centre=(42, 8))

    def button(self, box, words, on=False, icon=None):
        self.sheet.slice(box, (225, 17) if on else (0, 17), 8)
        middle, side = (box[0] + box[2]) / 2, box[3] - box[1] - 12
        if icon:
            middle += (side + 10) / 2
            start = middle - self.sheet.wide(words, NOTE, "SemiBold") / 2
            self.sheet.icon(f"__base__/graphics/icons/{icon}.png", start - 10 - side / 2, (box[1] + box[3]) / 2, side)
        self.text(middle, (box[1] + box[3]) / 2 + 11, words, weight="SemiBold", color=BLACK, anchor="ms")

    def choices(self, y, high, rows):
        """Buttons over the whole width, the chosen one lit: each with its words, whether it is chosen and its icon."""
        gap = 10
        wide = (self.right - self.left - gap * (len(rows) - 1)) / len(rows)
        for index, (words, on, icon) in enumerate(rows):
            x = self.left + index * (wide + gap)
            self.button((x, y, x + wide, y + high), words, on, icon)

    def box(self, y, words, on):
        file = self.game.sheet("__core__/graphics/gui-new.png")
        for corner in [(56, 132), (112, 132)] if on else [(0, 132)]:
            part = file.crop((*corner, corner[0] + 28, corner[1] + 28)).resize((34, 34))
            self.sheet.image.paste(part, (round(self.left), round(y - 28)), part)
        self.text(self.left + 48, y, words)

    def field(self, box, words, on=True):
        self.sheet.slice(box, (0, 17), 8)
        middle = (box[1] + box[3]) / 2
        self.text(box[0] + 20, middle + 11, words, weight="SemiBold", color=BLACK)
        x = box[2] - 34
        self.sheet.polygon([(x - 11, middle - 5), (x + 11, middle - 5), (x, middle + 8)], BLACK)


def overview(sheet, box):
    tab, words = Tab(sheet, box, "overview", 720), sheet.game.words
    y, wide = tab.top, tab.said - 30
    tab.well((tab.left, y, wide, y + 92))
    sheet.icon("__base__/graphics/icons/medium-biter.png", tab.left + 54, y + 46, 76)
    tab.text(tab.left + 106, y + 40, words("fed-panel.state-coming"), HEADING, weight="Bold", color=HEAD)
    tab.text(tab.left + 106, y + 78, words("fed-panel.growing", 24), color="#d5d0c9")
    tab.tell(y + 58, "What the colonies do now")
    y += 134
    tab.text(tab.left, y, words("fed-panel.strength"), weight="Bold", color=HEAD)
    tab.text(wide, y, words("fed-panel.strength-value", 96, 180), anchor="rs")
    sheet.slice((tab.left, y + 14, wide, y + 38), (296, 48), 8, scale=1)
    sheet.block((tab.left + 4, y + 18, tab.left + 4 + (wide - tab.left - 8) * 96 / 180, y + 34), "#ff9e1c", radius=4)
    tab.tell(y + 10, "What they have saved for it")
    y += 56
    room = (wide - tab.left - 20) / 3
    for index, (name, count) in enumerate((("waves", 2), ("scouts", 1), ("growing", 24))):
        x = tab.left + index * (room + 10)
        tab.well((x, y, x + room, y + 58))
        tab.text(x + room / 2, y + 40, f"{count} {words(f'fed-panel.tile-{name}', count)}", weight="SemiBold", anchor="ms")
    tab.tell(y + 40, "How many are out or hatching")
    y += 72
    tab.well((tab.left, y, wide, y + 100))
    for index, (minutes, count, target, light, result) in enumerate(((14, 41, "target-building", "not_working", "broke_in"),
                                                                    (31, 36, "target-turret", "working", "beaten"))):
        line = y + 40 + 44 * index
        tab.text(tab.left + 16, line, words("fed-panel.age-minutes", minutes), color="#b5b0a9")
        tab.text(tab.left + 190, line, str(count), weight="Bold", anchor="rs")
        tab.text(tab.left + 226, line, words(f"fed-panel.{target}"))
        tab.light(tab.left + 420, line - 11, light)
        tab.text(tab.left + 446, line, words(f"fed-panel.result-{result}"))
    tab.tell(y + 60, "Where they went, how it ended")


def settings(sheet, box):
    tab, words, default = Tab(sheet, box, "settings", 640), sheet.game.words, sheet.game.default
    y = tab.top + 32

    def heading(setting, does):
        tab.text(tab.left, y, words(f"mod-setting-name.{setting}"), HEADING - 2, weight="Bold", color=HEAD)
        tab.tell(y, does)

    def options(setting, icons=None):
        return [(words(f"string-mod-setting.{setting}-{value}"), value == default(setting), icons and f"{icons[value]}-biter")
                for value in sheet.game.allowed(setting)]

    heading("fed-difficulty", DIFFICULTY)
    tab.choices(y + 14, 62, options("fed-difficulty", LEVELS))
    y += 118
    heading("fed-exploring", EXPLORING)
    tab.choices(y + 14, 48, options("fed-exploring"))
    y += 104
    heading("fed-first-attack", FIRST_ATTACK)
    tab.choices(y + 14, 48, [(str(minute), minute == default("fed-first-attack"), None) for minute in (0, 30, 60, 120)])
    y += 106
    for setting, does in BOXES.items():
        short = f"fed-panel.box-{setting}"
        tab.box(y, words(short if short in sheet.game.locale else f"mod-setting-name.{setting}"), default(setting))
        tab.tell(y, does)
        y += 42


def resistances(sheet, box):
    tab, words, default = Tab(sheet, box, "resistances", 520), sheet.game.words, sheet.game.default
    y = tab.top + 32
    tab.box(y, words("mod-setting-name.fed-adaptation"), default("fed-adaptation"))
    tab.tell(y, "Resisting enemies on or off")
    y += 50
    tab.text(tab.left, y, words("fed-panel.resistances-text"))
    y += 54
    first, gap = tab.left + 222, 12
    wide = (tab.right - first - 2 * gap) / 3
    for types in (1, 2, 3):
        tab.text(first + (types - 1) * (wide + gap) + 4, y, words(f"fed-panel.resistance-types-{types}"), weight="SemiBold")
    y += 14
    for level in LEVELS:
        tab.light(tab.left + 14, y + 26, "working" if level == default("fed-difficulty") else "inactive")
        tab.text(tab.left + 40, y + 37, words(f"string-mod-setting.fed-difficulty-{level}"))
        for types in (1, 2, 3):
            x = first + (types - 1) * (wide + gap)
            tab.field((x, y, x + wide, y + 52), f"{default(f'fed-resistance-{level}-{types}')}%")
        y += 60
    tab.text(tab.left, y + 34, STEPS, color=SAID)


def support(sheet, box):
    tab, words = Tab(sheet, box, "help", 520), sheet.game.words
    y, wide = tab.top + 30, tab.said - 40
    tab.light(tab.left + 16, y - 11, "inactive")
    tab.text(tab.left + 48, y, words("fed-panel.model-waiting"), HEADING - 2, weight="Bold", color=HEAD)
    tab.tell(y, "That is fine, the mod works without it")
    tab.button((tab.left, y + 14, wide, y + 60), words("fed-panel.check"))
    tab.tell(y + 48, "Asks for the optional local AI model")
    y += 98
    tab.box(y, words("mod-setting-name.fed-reference-mode"), sheet.game.default("fed-reference-mode"))
    tab.tell(y, words("fed-panel.note-fed-reference-mode"))
    tab.button((tab.left, y + 16, wide, y + 62), words("fed-panel.support-save"))
    tab.tell(y + 50, "A file to send if something looks wrong")


def window(game):
    sheet = Sheet(game, "#35362f")
    sheet.title("One window, four tabs", "The button with this symbol opens it. Only admins change settings.")
    left, middle, right, top, foot, gap = MARGIN, WIDTH / 2, WIDTH - MARGIN, 278, HEIGHT - 80, 28
    overview(sheet, (left, top, middle - gap / 2, top + 484))
    resistances(sheet, (left, top + 484 + gap, middle - gap / 2, foot))
    settings(sheet, (middle + gap / 2, top, right, top + 740))
    support(sheet, (middle + gap / 2, top + 740 + gap, right, foot))
    sheet.note("Drawn from the mod's own texts and defaults, not a screenshot. The numbers on the Overview are an example.",
               x=WIDTH / 2, anchor="ms")
    return sheet.image
