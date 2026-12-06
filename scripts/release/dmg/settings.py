# dmgbuild settings for the OriginLens disk image, used by package-dmg.sh:
#   dmgbuild -s settings.py -D app=<OriginLens.app> -D background=<background.png> -D icon=<AppIcon.icns> …
#
# The window shows the app, a link to Applications and a background (background.swift) that says where to drag
# the app and what macOS does the first time it opens. The icon positions match the background's drawing.
import os.path

application = defines["app"]  # noqa: F821 — dmgbuild provides `defines`
app_name = os.path.basename(application)

format = "UDZO"
compression_level = 9
filesystem = "HFS+"

files = [application]
symlinks = {"Applications": "/Applications"}
icon = defines["icon"]  # noqa: F821
background = defines["background"]  # noqa: F821

# Finder's window: no toolbar, sidebar or status bar. The bounds include the title bar. The background is 520 points
# tall, more than the window shows, so no bare strip appears below it whatever the title bar's height.
window_rect = ((200, 200), (640, 528))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
show_icon_preview = False
include_icon_view_settings = True
include_list_view_settings = False
arrange_by = None
label_pos = "bottom"
text_size = 13
icon_size = 128
icon_locations = {
    app_name: (160, 176),
    "Applications": (480, 176),
}
