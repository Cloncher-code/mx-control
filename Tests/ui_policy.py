"""Source-level checks of the settings menu; no UI automation required."""
from pathlib import Path
import re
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


if __name__ == "__main__":
    unittest.main()
