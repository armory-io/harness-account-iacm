#!/usr/bin/env python3
"""Contract between this repo and the templates repos.

  - every account variable a templates repo needs (variables/required.yaml) exists in base
  - every override only touches identifiers that exist in base
  - production overrides are empty or explicitly justified (warn)
  - every team in a templates repo's teams.yaml (the shared account repo) is in accounts/production/teams.yaml with the
    same org and prefix
usage: check_contract.py <templates-repo-dir>...
"""
import sys
from pathlib import Path

import yaml

root = Path(__file__).resolve().parent.parent
base = set(yaml.safe_load((root / "base/account_variables.yaml").read_text())["variables"])
bad = []

for d in sys.argv[1:]:
    req = set(yaml.safe_load((Path(d) / "variables/required.yaml").read_text())["account_variables"])
    for name in sorted(req - base):
        bad.append(f"{d}: requires account variable {name!r} which base/account_variables.yaml does not define")

mine = (yaml.safe_load((root / "accounts/production/teams.yaml").read_text()) or {}).get("teams") or {}
for d in sys.argv[1:]:
    f = Path(d) / "teams.yaml"
    if not f.exists():
        continue
    theirs = (yaml.safe_load(f.read_text()) or {}).get("teams") or {}
    for key, t in sorted(theirs.items()):
        m = mine.get(key)
        if m is None:
            bad.append(f"{d}/teams.yaml: team {key!r} is not in accounts/production/teams.yaml (no org, no admin binding)")
            continue
        for field in ("org", "prefix"):
            if m.get(field, "") != t.get(field, ""):
                bad.append(f"team {key!r}: {field} differs ({m.get(field, '')!r} here, {t.get(field, '')!r} in {d})")
    for key in sorted(set(mine) - set(theirs)):
        bad.append(f"accounts/production/teams.yaml: team {key!r} is not registered in {d}/teams.yaml (it could not promote)")

for env in ("sandbox", "production"):
    ov = (yaml.safe_load((root / f"accounts/{env}/overrides.yaml").read_text()) or {}).get("overrides") or {}
    for name in sorted(set(ov) - base):
        bad.append(f"accounts/{env}/overrides.yaml: {name!r} is not defined in base")
    if env == "production" and ov:
        print(f"warn: production has overrides {sorted(ov)}; production should equal base")

if bad:
    print("\n".join(f"FAIL {b}" for b in bad), file=sys.stderr)
    sys.exit(1)
print("contract: ok")
