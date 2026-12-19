"""Finder layout for dmgbuild. Only the public app and Applications are visible."""

import os

stage = defines["stage"]
app = os.path.join(stage, "Game Layers.app")
format = "UDZO"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents", "Resources", "GameLayers.icns")
background = os.path.join(stage, "background.png")
window_rect = ((220, 160), (580, 340))
icon_size = 104
text_size = 14
icon_locations = {"Game Layers.app": (144, 184), "Applications": (436, 184)}
