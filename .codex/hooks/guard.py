"""Local reminders only. Never copy a hook payload, user history or process data to disk."""
import hashlib
import json
import re
import sys
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
WARNING = "Implementation changed without a matching full check. Run scripts/check-full.sh or report the missing evidence."


def fingerprint(root, index=None):
    digest = hashlib.sha256()
    if index is None and (root / ".git").exists():
        # Include index names, modes and staged object IDs. Persist only the combined digest.
        index = subprocess.check_output(
            ["git", "ls-files", "--stage", "-z"], cwd=root, stderr=subprocess.DEVNULL, timeout=2
        )
    digest.update(index or b"")
    files = [root / "Package.swift", root / "requirements-dev.txt", root / ".gitignore", root / "AGENTS.md"]
    for folder in ("Sources", "Tests", "analytics", "reporting", "fixtures", "scripts", ".github", ".codex", ".agents/skills"):
        base = root / folder
        if base.is_symlink():
            raise ValueError("unexpected link")
        for path in base.rglob("*"):
            if path.is_symlink() or {"__pycache__", "node_modules", ".venv"} & set(path.parts):
                continue
            if path.suffix in {".swift", ".c", ".h", ".modulemap", ".ts", ".mjs", ".py", ".sh",
                               ".plist", ".yml", ".yaml", ".sql", ".toml"} or path.name in {"hooks.json", "SKILL.md", "intervals.csv", "session-report.json"}:
                files.append(path)
    for path in sorted(files):
        if not path.is_symlink() and path.is_file():
            digest.update(str(path.relative_to(root)).encode() + b"\0")
            digest.update(bytes([path.stat().st_mode & 0o111]))
            digest.update(hashlib.sha256(path.read_bytes()).digest())
    return digest.hexdigest()


def state_dir(root):
    folder = root / ".build" / "codex-checks"
    if folder.resolve() != folder:
        raise ValueError("unexpected link")
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    return folder


def save(path, value):
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as out:
        out.write(value)
    Path(out.name).replace(path)


def read(path):
    if path.is_symlink() or not path.is_file() or path.stat().st_size != 64:
        return None
    return path.read_text()


# Match sensitive filenames without ever reading their contents.
PRIVATE = re.compile(
    r"(?:\.sqlite\w*(?:-[\w-]+)?|\.db(?:-(?:wal|shm|journal))?|\.log|\.trace|"
    r"\.env(?:\.[\w.-]+)?|(?:battery|mac-unplugged)-intervals[^/\n]*\.csv)(?=$|[\s/\"';&|])",
    re.IGNORECASE,
)


def unsafe(tool, command):
    cmd = command.lower().replace("\\ ", " ")
    if tool == "apply_patch":
        cmd = "\n".join(re.findall(r"^\*\*\* (?:add file|delete file|update file|move to): (.+)$", cmd, re.M))
    history = re.search(r"application support/(?:mac-unplugged|battery session)(?:/|\b)|\$\{?(?:mac_unplugged_db|battery_session_db)\b", cmd)
    private = PRIVATE.search(cmd)
    if tool == "apply_patch":
        return bool(history or private)
    if tool != "Bash":
        return False
    git = r"\bgit\s+(?:-\S+\s+\S+\s+)*"
    destructive = re.search(git + r"(?:reset\b[^;&\n]*--hard|clean\b[^;&\n]*-[a-z]*f|push\b[^;&\n]*(?:--force\b|-f\b))", cmd)
    mutation = re.search(r"\b(?:rm|mv|cp|truncate|tee|sqlite3|unlink|rsync|shred)\s|>{1,2}", cmd)
    stage = re.search(git + r"(?:add|commit)\b", cmd)
    forced = re.search(git + r"add\b[^;&\n]*\s(?:--force\b|-[a-z]*f[a-z]*\b)", cmd)
    history_path = history or re.search(r"\bhistory\.sqlite\b", cmd)
    return bool(destructive or forced or (history_path and mutation) or (private and stage))


def handle(data, root=ROOT):
    event = data.get("hook_event_name")
    if event == "PreToolUse":
        command = (data.get("tool_input") or {}).get("command", "")
        if isinstance(command, str) and unsafe(data.get("tool_name"), command):
            return {"hookSpecificOutput": {"hookEventName": event, "permissionDecision": "deny",
                    "permissionDecisionReason": "Possible history mutation, private staging or destructive Git action. Review scope and use synthetic data."}}
        return {}
    if event not in ("SessionStart", "Stop") or data.get("stop_hook_active"):
        return {}
    sid = data.get("session_id")
    if not isinstance(sid, str) or not sid:
        return {}
    folder = state_dir(root)
    baseline = folder / hashlib.sha256(sid.encode()).hexdigest()
    current = fingerprint(root)
    previous = read(baseline)
    if event == "SessionStart":
        if previous is None:
            save(baseline, current)
    elif previous != current:
        save(baseline, current)
        if current != read(folder / "passed"):
            return {"systemMessage": WARNING if previous else "Check baseline unavailable. Verify changes before claiming success."}
    return {}


def main():
    if len(sys.argv) > 1:
        folder = state_dir(ROOT)
        digest = fingerprint(ROOT)
        if sys.argv[1:] == ["begin"]:
            save(folder / "passed", "")
            print(digest)
        elif sys.argv[1:] == ["pass", digest]:
            save(folder / "passed", digest)
        else:
            sys.exit("Inputs changed during verification. Run the full check again.")
        return
    try:
        result = handle(json.load(sys.stdin))
    except (OSError, ValueError, TypeError, AttributeError, subprocess.SubprocessError):
        result = {"systemMessage": "Project hook unavailable. Check privacy and verification manually."}
    print(json.dumps(result))


if __name__ == "__main__":
    main()
