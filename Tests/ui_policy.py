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
        self.assertIn('m.settings.assign(action, to: id)', dashboard)
        self.assertIn('m.settings.setCustomShortcut(shortcut, for: target.id)', dashboard)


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


    def test_trackpad_hint_does_not_claim_hardware_equivalence(self):
        dashboard = (ROOT / "Sources/App.swift").read_text()
        self.assertIn('Image(systemName: "info.circle")', dashboard)
        self.assertIn('.help(detail).accessibilityLabel("В стиле трекпада Mac").accessibilityHint(detail)', dashboard)
        self.assertIn('ощущение не идентично.', dashboard)
        self.assertEqual(dashboard.count("trackpadHint"), 2)
        self.assertNotIn('Button("Проверить")', dashboard)

    def test_action_heading_and_gesture_controls_are_clear(self):
        dashboard = (ROOT / "Sources/App.swift").read_text()
        self.assertIn("Text(panelTitle)", dashboard)
        self.assertNotIn("physicalName", dashboard)
        self.assertIn('case .left: return "Левый клик"', dashboard)
        self.assertIn('case .right: return "Правый клик"', dashboard)
        self.assertIn('Text("Обычное").tag(false)', dashboard)
        self.assertIn('Text("Обратное").tag(true)', dashboard)
        self.assertIn('Взмах влево → стол справа', dashboard)
        self.assertIn('if m.gestureMode != .active', dashboard)
        self.assertIn('DisclosureGroup("Настройки кнопки"', dashboard)

    def test_primary_wheel_order_and_collapsed_magspeed(self):
        dashboard = (ROOT / "Sources/App.swift").read_text()
        block = dashboard.split("private var primaryWheel: some View", 1)[1].split("private func scrollControls", 1)[0]
        self.assertLess(block.index("scrollControls(horizontal: false)"), block.index("assignmentPicker(2)"))
        self.assertLess(block.index("assignmentPicker(2)"), block.index("MagSpeedPanel"))
        self.assertLess(block.index("MagSpeedPanel"), block.index("extendedScroll(horizontal: false)"))
        self.assertIn("wheelModeExpanded = false", dashboard)
        self.assertIn("if wheelModeExpanded", block)
        self.assertIn('DisclosureGroup("Вибрация колеса"', block)
        self.assertNotIn("arrow.clockwise", (ROOT / "Sources/MagSpeedPanel.swift").read_text())
        self.assertNotIn("Мышь подтвердила команду вибрации", (ROOT / "Sources/Controller.swift").read_text())

    def test_shortcut_recording_is_explicit_and_scoped(self):
        dashboard = (ROOT / "Sources/App.swift").read_text()
        self.assertIn('ShortcutSheet(existing: m.settings.customShortcut(for: target.id))', dashboard)
        self.assertIn('draft.savable == nil', dashboard)
        self.assertIn('Menu("Tab / Esc")', dashboard)
        self.assertIn('event.window === window', dashboard)
        self.assertNotIn("addGlobalMonitorForEvents", dashboard)

    def test_only_one_accessibility_stop_per_diagram_control(self):
        diagram = (ROOT / "Sources/MouseMap.swift").read_text()
        self.assertIn(".accessibilityHidden(true).position(x:x,y:y)", diagram)
        self.assertIn(".accessibilityAddTraits(chosen ? .isSelected : [])", diagram)

    def test_mouse_markers_fit_render_and_do_not_overlap(self):
        if not (ROOT / "Assets/MouseRender.png").is_file():
            for name in ("mouse.png", "white.png"):
                asset = (ROOT / "Assets" / name).read_bytes()
                self.assertEqual(unpack(">II", asset[16:24]), (2500, 2160))
                self.assertIn(f"Assets/{name}", (ROOT / "build.sh").read_text())
            diagram = (ROOT / "Sources/MouseMap.swift").read_text()
            markers = re.findall(r"case \.(\w+): return \((\d+),(\d+),(\d+),(\d+)\)", diagram)
            self.assertEqual(len(markers), 9)
            self.assertEqual(len({(x,y) for _,x,y,_,_ in markers}), 9)
            self.assertTrue(all(0 < int(x) < 600 and 0 < int(y) < 518 for _,x,y,_,_ in markers))
            return
        self.assertFalse((ROOT / "Assets/mouse.png").exists())
        self.assertFalse((ROOT / "Assets/white.png").exists())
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
