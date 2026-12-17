"""Portable contract checks for packaging. Apple tools are simulated on Linux."""
import os
import pathlib
import plistlib
import subprocess
import sys
import tempfile
import unittest

PROJECT = pathlib.Path(__file__).resolve().parents[1]
SCRIPT = PROJECT / "Tools/package-shared.sh"
MOCK = r'''
import os, pathlib, plistlib, shutil, sys
tool = pathlib.Path(sys.argv[0]).name
a = sys.argv[1:]
if tool == "uname":
    assert a == ["-s"]
    print(os.environ.get("TEST_OS", "Darwin"))
elif tool == "plutil":
    print(plistlib.loads(pathlib.Path(a[-1]).read_bytes())[a[1]])
elif tool == "codesign":
    assert a[:3] == ["--verify", "--strict", "--verbose"]
    assert pathlib.Path(a[-1], "Contents", "signed").read_text() == "good"
elif tool == "ditto":
    shutil.copytree(*a, symlinks=True)
elif tool == "pkgbuild":
    flags = dict(zip(a[:-1:2], a[1:-1:2]))
    assert len(a) == 13
    assert {k: flags[k] for k in ("--identifier", "--version", "--ownership", "--install-location")} == {
        "--identifier": "app.mxcontrol.personal.pkg", "--version": "13",
        "--ownership": "recommended", "--install-location": "/Applications",
    }
    assert set(flags) == {"--root", "--component-plist", "--identifier", "--version",
                          "--ownership", "--install-location"}
    assert plistlib.loads(pathlib.Path(flags["--component-plist"]).read_bytes()) == [{
        "RootRelativeBundlePath": "MXControl.app", "BundleIsRelocatable": False,
        "BundleHasStrictIdentifier": True, "BundleIsVersionChecked": True,
        "BundleOverwriteAction": "upgrade",
    }]
    root = pathlib.Path(flags["--root"])
    assert [p.name for p in root.iterdir()] == ["MXControl.app"]
    assert (root / "MXControl.app/Contents/signed").read_text() == "good"
    pathlib.Path(a[-1]).write_text("mock package")
    sys.exit(7 if os.environ.get("PKGBUILD_FAIL") else 0)
elif tool == "ln":
    assert a[0] == "-h"
    os.link(a[1], a[2], follow_symlinks=False)
else:
    raise AssertionError(tool)
'''


class PackageTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = pathlib.Path(temp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        for tool in ("uname", "plutil", "codesign", "ditto", "pkgbuild", "ln"):
            entry = self.bin / tool
            entry.write_text("#!" + sys.executable + "\n" + MOCK)
            entry.chmod(0o755)
        self.app = self.root / "input stage" / "MXControl.app"
        self.contents = self.app / "Contents"
        self.contents.mkdir(parents=True)
        self.info = self.contents / "Info.plist"
        self.info.write_bytes(plistlib.dumps({"CFBundleIdentifier": "app.mxcontrol.personal",
                                              "CFBundleVersion": "13"}))
        (self.contents / "signed").write_text("good")
        self.output = self.root / "MX Control All Users.pkg"

    def run_package(self, **env):
        return subprocess.run(["sh", str(SCRIPT), str(self.app), str(self.output)],
                              env={**os.environ, "PATH": f"{self.bin}:{os.environ['PATH']}", **env},
                              text=True, capture_output=True)

    def test_exact_shared_target_and_payload(self):
        r = self.run_package()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.output.read_text(), "mock package")
        self.assertFalse(list(self.root.glob(".mxcontrol-pkg.*")))

    def test_never_overwrites(self):
        self.output.write_text("previous")
        self.assertNotEqual(self.run_package().returncode, 0)
        self.assertEqual(self.output.read_text(), "previous")

    def test_failed_build_leaves_no_package(self):
        self.assertNotEqual(self.run_package(PKGBUILD_FAIL="1").returncode, 0)
        self.assertFalse(self.output.exists())
        self.assertFalse(list(self.root.glob(".mxcontrol-pkg.*")))

    def test_invalid_signature_rejected(self):
        (self.contents / "signed").write_text("bad")
        self.assertNotEqual(self.run_package().returncode, 0)
        self.assertFalse(self.output.exists())

    def test_wrong_bundle_rejected(self):
        self.info.write_bytes(plistlib.dumps({"CFBundleIdentifier": "other.app", "CFBundleVersion": "13"}))
        self.assertNotEqual(self.run_package().returncode, 0)
        self.assertFalse(self.output.exists())

    def test_linux_declines_native_packaging(self):
        r = self.run_package(TEST_OS="Linux")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("requires macOS", r.stderr)


if __name__ == "__main__":
    unittest.main()
