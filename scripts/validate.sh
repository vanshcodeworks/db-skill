#!/usr/bin/env bash
# Validates every skill: Agent Skills spec (via `agentskills` from the skills-ref package),
# SKILL.md <= 500 lines, referenced files exist, evals are valid JSON for an existing skill.
# Usage: pip install skills-ref && bash scripts/validate.sh
set -u
cd "$(dirname "$0")/.."
fail=0

for d in skills/*/; do
  d=${d%/}
  agentskills validate "$d" >/dev/null 2>&1 || { echo "FAIL spec: $d"; agentskills validate "$d"; fail=1; }
  n=$(wc -l < "$d/SKILL.md")
  [ "$n" -le 500 ] || { echo "FAIL $d/SKILL.md has $n lines (max 500)"; fail=1; }
  for r in $(grep -ho 'references/[a-z0-9-]*\.md' "$d/SKILL.md" | sort -u); do
    [ -f "$d/$r" ] || { echo "FAIL $d/SKILL.md links missing $r"; fail=1; }
  done
  for r in "$d"/references/*.md; do
    [ -e "$r" ] || continue
    grep -q "references/$(basename "$r")" "$d/SKILL.md" || { echo "FAIL $r is never linked from SKILL.md"; fail=1; }
  done
done

# evals/<skill>/evals.json (skill-creator schema) and triggers.json ([{query, should_trigger}])
python - <<'PY' || fail=1
import json, pathlib, sys
bad = False
for d in sorted(pathlib.Path("evals").glob("*/")):
    s = d.name
    def err(msg):
        global bad; bad = True; print(f"FAIL evals/{s}: {msg}")
    if not pathlib.Path("skills", s).is_dir(): err("no matching skills/ dir")
    try:
        ev = json.loads((d / "evals.json").read_text(encoding="utf-8"))
        if ev.get("skill_name") != s: err("evals.json skill_name mismatch")
        if not all(e.get("prompt") and e.get("expectations") for e in ev["evals"]): err("eval missing prompt/expectations")
        tr = json.loads((d / "triggers.json").read_text(encoding="utf-8"))
        if not all(isinstance(t.get("should_trigger"), bool) and t.get("query") for t in tr): err("bad triggers.json entry")
    except (OSError, ValueError, KeyError) as e:
        err(repr(e))
sys.exit(bad)
PY
for d in skills/*/; do
  s=$(basename "$d")
  [ -f "evals/$s/evals.json" ] || { echo "FAIL skills/$s has no evals/$s/evals.json"; fail=1; }
done

[ "$fail" -eq 0 ] && echo "OK: $(ls -d skills/*/ | wc -l) skills valid"
exit "$fail"
