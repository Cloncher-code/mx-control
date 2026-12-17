"""A source-level guard for the single reset entry point; no UI automation required."""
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


if __name__ == "__main__":
    unittest.main()
