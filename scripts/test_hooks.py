"""Exercise lifecycle behavior with synthetic input and a disposable project."""
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / ".codex/hooks/guard.py"
spec = importlib.util.spec_from_file_location("guard", SCRIPT)
guard = importlib.util.module_from_spec(spec)
spec.loader.exec_module(guard)


class HookTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.source = self.root / "Package.swift"
        self.source.write_text("before")

    def send(self, event, **extra):
        return guard.handle(dict(session_id="../private-value", hook_event_name=event, **extra), self.root)

    def test_denies_specific_risks_without_echoing_input(self):
        for command in ["git clean -fdx", "git reset --hard", "git push --force",
                        "git add -f history.sqlite-wal", "git add mac-unplugged-intervals.csv",
                        'rm "$HOME/Library/Application Support/Battery Session/history.sqlite"',
                        r"mv ~/Library/Application\ Support/mac-unplugged /tmp/private-value"]:
            output = self.send("PreToolUse", tool_name="Bash", tool_input={"command": command})
            self.assertEqual(output["hookSpecificOutput"]["permissionDecision"], "deny")
            self.assertNotIn("private-value", json.dumps(output))
        self.assertTrue(self.send("PreToolUse", tool_name="apply_patch",
                                  tool_input={"command": "*** Delete File: history.sqlite"}))

    def test_private_artifacts_and_overrides(self):
        for name in ("scratch.db", "data.db-wal", "data.db-shm", "data.db-journal", "backup.sqlite3",
                     "debug.log", "sample.trace/index", ".env.local", "history.sqlite-shm"):
            self.assertTrue(guard.unsafe("Bash", f'git add "{name}"'), name)
        for command in ('rm "$MAC_UNPLUGGED_DB"', 'truncate -s0 "$BATTERY_SESSION_DB"', 'rm history.sqlite'):
            self.assertTrue(guard.unsafe("Bash", command))

    def test_forced_staging(self):
        for command in ("git add -f .", "git add --force -A", "git -C . add -Af"):
            self.assertTrue(guard.unsafe("Bash", command))

    def test_index_and_executable_permissions_invalidate_evidence(self):
        digest = guard.fingerprint(self.root, index=b"before")
        self.assertNotEqual(digest, guard.fingerprint(self.root, index=b"after"))
        self.source.chmod(0o700)
        self.assertNotEqual(digest, guard.fingerprint(self.root, index=b"before"))

    def test_project_definitions_invalidate_success(self):
        self.send("SessionStart")
        for filename in (".codex/config.toml", ".codex/hooks.json", ".codex/agents/qa-engineer.toml",
                         ".codex/environments/environment.toml", ".agents/skills/example/SKILL.md"):
            path = self.root / filename
            path.parent.mkdir(parents=True, exist_ok=True)
            guard.save(guard.state_dir(self.root) / "passed", guard.fingerprint(self.root))
            path.write_text("changed")
            self.assertIn("systemMessage", self.send("Stop"), filename)

    def test_benign_calls(self):
        for command in ["swift test", "git add fixtures/intervals.csv", "cat docs/testing.md"]:
            self.assertEqual(self.send("PreToolUse", tool_name="Bash", tool_input={"command": command}), {})
        self.assertFalse(self.send("PreToolUse", tool_name="apply_patch",
                                   tool_input={"command": "*** Update File: README.md\n+history.sqlite"}))

    def test_once_per_change_and_no_raw_state(self):
        self.send("SessionStart")
        (self.root / "README.md").write_text("private-value")
        self.assertFalse(self.send("Stop"))
        self.source.write_text("private-value")
        self.assertFalse(self.send("Stop", stop_hook_active=True))
        self.assertIn("systemMessage", self.send("Stop"))
        self.assertFalse(self.send("Stop"))
        for path in guard.state_dir(self.root).iterdir():
            self.assertNotIn("private-value", path.name + path.read_text())

    def test_missing_failed_and_successful_evidence(self):
        self.assertIn("systemMessage", self.send("Stop"))
        self.source.write_text("changed")
        proof = guard.state_dir(self.root) / "passed"
        guard.save(proof, "")
        self.assertIn("systemMessage", self.send("Stop"))
        self.source.write_text("fixed")
        guard.save(proof, guard.fingerprint(self.root))
        self.assertFalse(self.send("Stop"))
        self.source.write_text("changed again")
        self.assertIn("systemMessage", self.send("Stop"))


if __name__ == "__main__":
    unittest.main()
