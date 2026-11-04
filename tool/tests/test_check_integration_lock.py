"""Exercise the pubspec.lock against integration-lock.json checksum check."""
import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import check_integration_lock

SHA = "a" * 64
LOCK = f'''packages:
  ratex:
    dependency: transitive
    description:
      name: ratex
      sha256: "{SHA}"
      url: "https://pub.dev"
    source: hosted
    version: "0.0.1"
'''


class CheckIntegrationLockTests(unittest.TestCase):
    def run_check(self, lock_text, sha):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "tool").mkdir()
            (root / "pubspec.lock").write_text(lock_text)
            manifest = {"dependencies": {"ratex": {"source": "hosted", "version": "0.0.1", "sha256": sha}}}
            (root / "tool/integration-lock.json").write_text(json.dumps(manifest))
            return check_integration_lock.check(root)

    def test_matching_checksum_passes(self):
        self.assertEqual(self.run_check(LOCK, SHA), [])

    def test_changed_checksum_fails(self):
        self.assertEqual(len(self.run_check(LOCK, "b" * 64)), 1)

    def test_missing_entry_fails(self):
        self.assertEqual(len(self.run_check("packages:\n", SHA)), 1)


if __name__ == "__main__":
    unittest.main()
