"""Source-level checks of the settings menu; no UI automation required."""
from pathlib import Path
import re
from math import hypot
from struct import unpack
import unittest

ROOT = Path(__file__).resolve().parents[1]


class InterfacePolicy(unittest.TestCase):
    def test_reset_only_in_settings_and_confirmation(self):
        widgets = {
            file.name: re.findall(r'Button\("([^"]*[Сс]брос[^"]*)"[^\n]*', file.read_text())
            for file in (ROOT / "Sources").glob("*.swift")
        }
        self.assertEqual({name: rows for name, rows in widgets.items() if rows},
                         {"App.swift": ["Сбросить", "Сбросить все настройки…"]})
        dashboard = (ROOT / "Sources/App.swift").read_text()
        self.assertIn('set:{ m.settings.assign($0, to: id) }', dashboard)


    def test_project_link_in_settings_without_device_dependency(self):
        dashboard = (ROOT / "Sources/App.swift").read_text()
        menu = dashboard.split("    private var appOptions: some View {", 1)[1]
        menu = menu.split("    private func presentPermissions()", 1)[0]
        self.assertIn('if let projectURL = URL(string: "https://github.com/Cloncher-code/mx-control")', menu)
        self.assertIn('Button { openURL(projectURL) } label:', menu)
        self.assertIn('Label("Проект на GitHub"', menu)
        link = menu.split('if let projectURL', 1)[1].split('            Divider()', 1)[0]
        self.assertNotIn('.disabled(', link)
        self.assertNotIn('m.mouse', link)
        self.assertEqual(dashboard.count('https://github.com/Cloncher-code/mx-control'), 1)


    def test_mouse_markers_fit_render_and_do_not_overlap(self):
        image = (ROOT / "Assets/MouseRender.png").read_bytes()
        self.assertEqual(image[:8], b"\x89PNG\r\n\x1a\n")
        self.assertEqual(unpack(">II", image[16:24]), (1254, 1254))
        self.assertIn(image[25], (4, 6), "Render must contain an alpha channel")
        diagram = (ROOT / "Sources/MouseMap.swift").read_text()
        markers = re.findall(r"case \.(\w+):\s+coords = \((\d+),\s*(\d+),\s*(\d+),\s*(\d+)\)", diagram)
        bounds = {
            "left": (390, 285, 490, 365), "right": (700, 235, 795, 320),
            "main": (555, 190, 661, 278), "mode": (728, 412, 788, 478),
            "thumb": (524, 565, 647, 670), "gesture": (369, 448, 430, 537),
            "forward": (438, 567, 496, 642), "back": (514, 676, 575, 758),
            "panel": (300, 760, 455, 928),
        }
        self.assertEqual(len(markers), len(bounds))
        rendered = []
        for name, sx, sy, lx, ly in markers:
            x, y = int(sx), int(sy)
            x1, y1, x2, y2 = bounds[name]
            self.assertTrue(x1 <= x <= x2 and y1 <= y <= y2, name)
            self.assertTrue(91 <= int(lx) <= 509 and 16 <= int(ly) <= 502, name)
            rendered.append((x, y))
        self.assertEqual(len(set(rendered)), len(bounds))
        for i, (x, y) in enumerate(rendered):
            for xx, yy in rendered[:i]:
                self.assertGreater(hypot(x - xx, y - yy) * 408 / 1254, 35)
        self.assertIn("Assets/MouseRender.png", (ROOT / "build.sh").read_text())


if __name__ == "__main__":
    unittest.main()
