from pathlib import Path

app = Path(defines["app"])
files = [str(app)]
symlinks = {"Applications": "/Applications"}
icon = str(app / "Contents/Resources/Upkeep.icns")
background = defines["background"]
window_rect = ((180, 160), (600, 360))
icon_locations = {"Upkeep.app": (152, 170), "Applications": (448, 170)}
icon_size = 112
text_size = 14
