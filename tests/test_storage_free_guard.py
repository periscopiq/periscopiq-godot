import tempfile
import unittest
from pathlib import Path

from scripts.check_storage_free import scan_tree


class StorageFreeGuardTests(unittest.TestCase):
    def test_detects_storage_device_id_and_ip_apis(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            source = Path(temporary_directory) / "unsafe.gd"
            source.write_text(
                "var cache = FileAccess.open('user://state', FileAccess.WRITE)\n"
                "var device_id = OS.get_unique_id()\n"
                "var address = IP.get_ip_address()\n"
                "var preferences = SharedPreferences.getString('id')\n"
                "var web_store = localStorage.getItem('value')\n",
                encoding="utf-8",
            )

            violations = scan_tree(Path(temporary_directory))

        self.assertEqual(len(violations), 5)

    def test_passes_storage_free_sources(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            source = Path(temporary_directory) / "safe.gd"
            source.write_text("var events: Array[Dictionary] = []\n", encoding="utf-8")

            self.assertEqual(scan_tree(Path(temporary_directory)), [])


if __name__ == "__main__":
    unittest.main()
