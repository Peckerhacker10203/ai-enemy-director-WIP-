"""The installed game as a source of pictures: its prototypes, its sprites and its way to blend them.

The data stage of core and base runs in lupa, so every size, shift, tint and direction comes from the game's own
prototypes, and the units of the mod, what a scout sees, how the enemy grows, its settings
and its texts come from the mod's own files. Nothing is written to the installation.
"""
from collections import namedtuple
from functools import lru_cache
from pathlib import Path
import re
import sys

from PIL import Image, ImageChops, ImageFont

ROOT = Path(__file__).resolve().parents[3]
# The world has 32 pixels to a tile at scale 1.
TILE = 32

# What the data stage needs besides the prototypes' own files. Modules are looked up as the game does it: by their mod,
# from the root of the mod that asks, beside the file that asks, and in core's library.
STAGE = r'''
local loaded,folders={},{}
local function run(path,name)
  folders[#folders+1]=path:match("^(.*)/[^/]*$")
  local result=assert(load(read_file(path..".lua"),"@"..path))(name)
  folders[#folders]=nil
  return result
end
function require(name)
  local path=name:gsub("%.lua$",""):gsub("^__([%w-]+)__[/.]","%1/"):gsub("%.","/")
  local folder=folders[#folders]
  for _,place in ipairs{path,folder:match("^[^/]+").."/"..path,folder.."/"..path,"core/lualib/"..path} do
    if loaded[place]==nil and read_file(place..".lua") then
      local result=run(place,name)
      loaded[place]=result==nil and true or result
    end
    if loaded[place]~=nil then return loaded[place] end
  end
  error("no module "..name.." for "..folder)
end
-- Any defines.group.name reads as its own name; only the directions need their numbers.
local function names(group)
  return setmetatable({},{__index=function(_,key) return group.."."..key end})
end
defines=setmetatable({direction={}},{__index=function(own,key)
  own[key]=setmetatable({},{__index=function(_,name) return key=="prototypes" and names(name) or key.."."..name end})
  return own[key]
end})
for index,name in ipairs{"north","northnortheast","northeast","eastnortheast","east","eastsoutheast","southeast",
  "southsoutheast","south","southsouthwest","southwest","westsouthwest","west","westnorthwest","northwest","northnorthwest"} do
  defines.direction[name]=index-1
end
log=function() end
table_size=function(list) local count=0 for _ in pairs(list) do count=count+1 end return count end
mods={core="",base=""}
settings={startup={}}
feature_flags=setmetatable({},{__index=function() return false end})
for _,path in ipairs{"core/lualib/dataloader","core/data","base/data"} do run(path) end
-- From here on for the mod: its units, and how much of the damage they come to resist.
folders[1]="mod/campaign"
roles=require("campaign.roles")
data:extend(require("campaign.role_prototypes").units(data.raw))
-- The highest resistance a player lets the enemy have as the settings come, by difficulty and number of damage types.
highest={}
for _,setting in ipairs(require("campaign.resistance_settings").list) do
  highest[setting.difficulty]=highest[setting.difficulty] or {}
  highest[setting.difficulty][setting.types]=setting.default
end
run("mod/settings")
far_sight=require("campaign.brood_units").far_sight
-- How many times as strong the enemy is on a difficulty, by the chunks with buildings.
function growth(difficulty,chunks)
  return require("field.factory_size").factor({factory_growth=true,difficulty=difficulty},chunks)
end
'''


def runtime():
    # lupa may stand beside the repository's other test tools instead of in the Python that draws.
    sys.path.insert(0, str(ROOT / "out/lua-python"))
    try:
        from lupa.lua52 import LuaRuntime
    except ImportError as error:
        raise SystemExit("Install lupa for Python: the pictures read the prototypes of the game and of the mod.") from error
    return LuaRuntime(unpack_returned_tuples=True)


def plain(value):
    """A Lua table as lists and dictionaries."""
    if not hasattr(value, "items"):
        return value
    keys = list(value.keys())
    if keys and all(isinstance(key, int) for key in keys):
        return [plain(value[key]) for key in sorted(keys)]
    return {key: plain(child) for key, child in value.items()}


def read_locale(folder):
    """The texts of a locale folder: {section.key: words}."""
    texts, section = {}, ""
    for path in sorted(folder.glob("*.cfg")):
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.startswith("[") and line.endswith("]"):
                section = line[1:-1]
            elif "=" in line:
                key, words = line.split("=", 1)
                texts[f"{section}.{key}"] = words
    return texts


def channels(tint):
    """A colour of a prototype as four shares from 0 to 1."""
    if tint is None:
        return 1.0, 1.0, 1.0, 1.0
    parts = list(tint) if isinstance(tint, list) else [tint.get(key, 1 if key == "a" else 0) for key in "rgba"]
    parts += [255 if max(parts) > 1 else 1] * (4 - len(parts))
    return tuple(part / 255 for part in parts) if max(parts) > 1 else tuple(map(float, parts))


def pair(value, default=0.0):
    if value is None:
        return default, default
    return (value.get("x", default), value.get("y", default)) if isinstance(value, dict) else tuple(value[:2])


# One picture of an entity, ready to draw: the file, the part of it, the size of a pixel in tiles and the middle in tiles.
Sprite = namedtuple("Sprite", "file part pixel shift tint overlay shadow additive")


def pictures(node, direction=0, frame=0):
    """The sprites of an animation or a picture for a direction (0 to 1 of a turn, from north) and a frame."""
    if isinstance(node, list):
        return [sprite for child in node for sprite in pictures(child, direction, frame)]
    if node is None:
        return []
    for key in ("layers", "sheets"):
        if key in node:
            return [sprite for child in node[key] for sprite in pictures(child, direction, frame)]
    if "sheet" in node:
        return pictures(node["sheet"], direction, frame)
    if "north" in node:
        side = ("north", "east", "south", "west")[round(direction * 4) % 4]
        return pictures(node.get(side) or node["north"], 0, frame)
    if node.get("stripes"):
        # One file after the other holds the next directions; a row is a direction, a column a frame.
        row = round(direction * node["direction_count"]) % node["direction_count"]
        for stripe in node["stripes"]:
            if row < stripe["height_in_frames"]:
                return pictures(node | {"stripes": None, "filename": stripe["filename"], "direction_count": 1,
                                        "y": row * node["height"], "line_length": stripe["width_in_frames"]}, 0, frame)
            row -= stripe["height_in_frames"]
    names = [node["filename"]] if "filename" in node else node.get("filenames")
    if not names:
        return []
    width, height = (node["width"], node["height"]) if "width" in node else (
        (node["size"],) * 2 if not isinstance(node["size"], list) else node["size"])
    frames, turns = node.get("frame_count", 1), node.get("direction_count", 1)
    if "variation_count" in node or "frames" in node:
        turns = 1
    index = round(direction * turns) % turns * frames + (frame % frames if frames > 1 else 0)
    if "variation_count" in node:
        index = frame % node["variation_count"]
    elif "frames" in node:
        index = round(direction * node["frames"]) % node["frames"]
    line = node.get("line_length") or (frames if frames > 1 else turns * frames)
    if "variation_count" in node and not node.get("line_length"):
        line = node["variation_count"]
    if node.get("repeat_count") and "variation_count" not in node:
        index %= max(1, frames * turns)
    row, column = divmod(index, line)
    lines = node.get("lines_per_file") or 0
    file, row = divmod(row, lines) if len(names) > 1 else (0, row)
    left, top = node.get("position") or (node.get("x", 0), node.get("y", 0))
    left, top = left + column * width, top + row * height
    return [Sprite(names[file], (left, top, left + width, top + height), node.get("scale", 1) / TILE, pair(node.get("shift")),
                   "force" if node.get("apply_runtime_tint") else channels(node.get("tint")), bool(node.get("tint_as_overlay")),
                   bool(node.get("draw_as_shadow")), str(node.get("blend_mode", "normal")).startswith("additive"))]


class Game:
    # The orange of a player's force on turrets, machines and lamps.
    FORCE = (0.869, 0.5, 0.130, 0.5)

    def __init__(self, folder):
        self.folder = Path(folder)
        if not (self.folder / "base/data.lua").is_file():
            raise SystemExit(f"--game-dir must point to the data folder of a Factorio installation, not to {folder}")
        lua = runtime()
        read = lambda path: path.read_text(encoding="utf-8") if path.is_file() else None
        lua.globals().read_file = lambda path: read((ROOT if path.startswith("mod/") else self.folder) / path)
        lua.execute(STAGE)
        self.raw, self.roles = lua.globals().data.raw, lua.globals().roles
        # How far a scout makes out turrets and important buildings: farther than the vision of its prototype.
        self.far_sight = lua.globals().far_sight
        # The highest resistance in percent: {difficulty: [against one type of damage, two, three and more]}.
        self.highest = plain(lua.globals().highest)
        self.growth = lua.globals().growth
        self.locale = read_locale(ROOT / "mod/locale/en")

    def words(self, key, *values):
        """A text of the mod as the game puts it together."""
        text = re.sub(r"__plural_for_parameter__(\d)__\{1=(.*?)\|rest=(.*?)\}__",
                      lambda plural: plural[2] if values[int(plural[1]) - 1] == 1 else plural[3], self.locale[key])
        return re.sub(r"__(\d)__", lambda place: str(values[int(place[1]) - 1]), text)

    def setting(self, name):
        return next(self.prototype(kind, name) for kind in ("bool-setting", "int-setting", "string-setting") if self.raw[kind][name])

    def default(self, setting):
        return self.setting(setting)["default_value"]

    def allowed(self, setting):
        return self.setting(setting)["allowed_values"]

    @lru_cache(None)
    def prototype(self, kind, name):
        return plain(self.raw[kind][name])

    @lru_cache(None)
    def kind(self, name):
        """The type of an entity: turrets, units and machines have one each."""
        return next(kind for kind, rows in self.raw.items() if rows[name] and rows[name].collision_box)

    def entity(self, name):
        return self.prototype(self.kind(name), name)

    def path(self, name):
        mod, _, rest = name[2:].partition("__/")
        return self.folder / mod / rest

    @lru_cache(64)
    def sheet(self, name):
        image = Image.open(self.path(name))
        image.load()
        return image.convert("RGBA")

    @lru_cache(None)
    def font(self, size, weight="Regular"):
        return ImageFont.truetype(str(self.folder / f"core/fonts/TitilliumWeb-{weight}.ttf"), size)

    @lru_cache(None)
    def blended(self, sprite, scale):
        """The sprite as light and cover, at scale pixels to a tile: the formulas of core/graphics/shaders/sprite.frag.

        The game's colours are premultiplied, so a tint whose alpha is below 1 lets the ground through and still adds its
        light. Returns the light (RGB), the cover (L) and the size of a half in pixels."""
        image = self.sheet(sprite.file).crop(sprite.part)
        tint = self.FORCE if sprite.tint == "force" else sprite.tint
        alpha = tint[3]
        if sprite.overlay:
            curve = lambda s, t: 2 * s * t if s < .5 else alpha - 2 * (1 - s) * (alpha - t)
        else:
            curve = lambda s, t: s * t
        if tint != (1, 1, 1, 1):
            table = [min(255, max(0, round(255 * curve(s / 255, t)))) for t in tint[:3] for s in range(256)]
            image = image.point(table + list(range(256)))
        size = tuple(max(1, round(side * sprite.pixel * scale)) for side in image.size)
        image = image.convert("RGBa").resize(size, Image.Resampling.BICUBIC)
        *light, cover = image.split()
        if alpha < 1:
            cover = cover.point([round(value * alpha) for value in range(256)])
        return Image.merge("RGB", light), cover


def lay(canvas, light, cover, corner, additive=False):
    """Puts a blended sprite on an opaque picture."""
    x, y = corner
    left, top = max(0, x), max(0, y)
    right, bottom = min(canvas.width, x + light.width), min(canvas.height, y + light.height)
    if left >= right or top >= bottom:
        return
    if (left, top, right, bottom) != (x, y, x + light.width, y + light.height):
        part = (left - x, top - y, right - x, bottom - y)
        light, cover = light.crop(part), cover.crop(part)
    ground = canvas.crop((left, top, right, bottom))
    if not additive:
        ground = ImageChops.multiply(ground, Image.merge("RGB", (ImageChops.invert(cover),) * 3))
    canvas.paste(ImageChops.add(ground, light), (left, top))
