# dmg を開いたときの見た目。dmgbuild が読む。アイコンの位置は background.swift の矢印と揃える。
import os.path

app = defines["app"]  # noqa: F821 (dmgbuild が渡す)
applications = "アプリケーション"

files = [app]
symlinks = {applications: "/Applications"}
icon = os.path.join(app, "Contents/Resources/AppIcon.icns")
background = defines["background"]  # noqa: F821

window_rect = ((200, 140), (640, 440))
icon_size = 128
text_size = 14
icon_locations = {
    os.path.basename(app): (170, 210),
    applications: (470, 210),
}
