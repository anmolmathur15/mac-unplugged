"""Offline project checks. Codex discovery and hook trust require a local client."""
import json
from pathlib import Path
import re
import runpy
import subprocess
import tomllib

import yaml

ROOT = Path(__file__).resolve().parents[1]
ASTRA = "gpt-6.3-astra"
SOL = "gpt-6.2-sol"
ROLES = {
    "product-researcher": (ASTRA, "high"),
    "macos-architect": (ASTRA, "high"),
    "battery-engineer": (ASTRA, "high"),
    "swiftui-designer": (ASTRA, "medium"),
    "database-engineer": (ASTRA, "high"),
    "qa-engineer": (SOL, "high"),
    "performance-engineer": (ASTRA, "high"),
    "independent-reviewer": (ASTRA, "high"),
    "release-engineer": (SOL, "medium"),
    "documentation-specialist": ("gpt-6-luna", "high"),
}


def require(condition, label):
    if not condition:
        raise SystemExit(f"Invalid setup: {label}")


def check_model(path, model, effort):
    config = tomllib.loads(path.read_text())
    require((config["model"], config["model_reasoning_effort"]) == (model, effort), path)
    return config


config = check_model(ROOT / ".codex/config.toml", ASTRA, "high")
require(set(config) == {"model", "model_reasoning_effort", "agents"}, "review new project settings")
require(config["agents"] == {"max_concurrent_threads_per_session": 3}, "concurrency")
agents = ROOT / ".codex/agents"
require({p.stem for p in agents.glob("*.toml")} == set(ROLES), "unexpected or missing role")
for name, allocation in ROLES.items():
    role = check_model(agents / f"{name}.toml", *allocation)
    require(role["name"] == name and role["description"] and role["developer_instructions"], name)
    if name in {"independent-reviewer", "product-researcher"}:
        for key in ("shell_tool", "apps", "plugins", "memories", "request_permissions_tool"):
            require(role["features"][key] is False, f"{name} {key}")

skills = list((ROOT / ".agents/skills").glob("*/SKILL.md"))
required = {"battery-metric-validation", "battery-performance-audit", "battery-session-testing",
            "feature-parity-audit", "mac-unplugged-release", "mac-unplugged-ui-review"}
require(required <= {p.parent.name for p in skills}, "missing project skills")
for path in skills:
    start, header, body = path.read_text().split("---", 2)
    meta = yaml.safe_load(header)
    require(not start and meta["name"] == path.parent.name and meta["description"] and body.strip(), path)

hooks = json.loads((ROOT / ".codex/hooks.json").read_text())["hooks"]
require(set(hooks) == {"SessionStart", "PreToolUse", "Stop"}, "hook events")
for event, groups in hooks.items():
    require(len(groups) == 1 and len(groups[0]["hooks"]) == 1, event)
    matcher = "^(Bash|apply_patch)$" if event == "PreToolUse" else None
    require(groups[0].get("matcher") == matcher, event)
    hook = groups[0]["hooks"][0]
    command = 'root=$(git rev-parse --show-toplevel) && python3 -I "$root/.codex/hooks/guard.py"'
    require(hook == {"command": command, "type": "command", "timeout": 5}, event)
    subprocess.run(["/bin/sh", "-n", "-c", command], check=True)

env = tomllib.loads((ROOT / ".codex/environments/environment.toml").read_text())
require(env["setup"]["script"] == "" and env["actions"] == [
    {"name": "Run", "icon": "run", "command": "./scripts/run-demo.sh"}], "demo action")
for path in ROOT.glob("scripts/*.sh"):
    require(path.stat().st_mode & 0o111, f"not executable: {path.name}")
    subprocess.run(["/bin/bash", "-n", str(path)], check=True)
require((ROOT / "scripts/run-demo.sh").is_file(), "demo command")
workflow = yaml.safe_load((ROOT / ".github/workflows/macos.yml").read_text())
require(workflow["permissions"] == {"contents": "read"}, "CI token permissions")
for step in workflow["jobs"]["verify"]["steps"]:
    if "uses" in step:
        require(re.fullmatch(r"actions/[\w-]+@[0-9a-f]{40}", step["uses"]), "pin official Actions")

# Check names only. Do not read any staged personal data.
tracked = subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT).decode().split("\0")
private = runpy.run_path(str(ROOT / ".codex/hooks/guard.py"))["PRIVATE"]
require(not any(private.search(path) for path in tracked), "possible private file in the index")

for path in [ROOT / "AGENTS.md", *ROOT.glob("docs/**/*.md")]:
    for link in re.findall(r"\]\(([^)#\s]+)", path.read_text()):
        if "://" not in link:
            require((path.parent / link).exists(), f"broken local link in {path.name}: {link}")
print(f"Checked {len(ROLES)} agents, {len(skills)} skills, hooks, action, workflow, index and documentation.")
