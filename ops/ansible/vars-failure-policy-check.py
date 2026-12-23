#!/usr/bin/env python3
"""Assert-based check: split vars cover all old keys once; failed_when:false only annotated probes."""
import glob, yaml, re, sys
from pathlib import Path
R = Path(__file__).parent
keys = {}
for f in sorted((R/"vars").glob("*.yml")):
    assert f.name != "main.yml", "vars/main.yml must be deleted after split"
    for k in (yaml.safe_load(open(f)) or {}):
        assert k not in keys, f"duplicate var {k}: {keys[k]} and {f}"
        keys[k] = f.name
assert len(keys) == 138, f"expected 138 split keys (100 + 18 load-balancer + 17 ceph + 3 firewall), got {len(keys)}"
annotated = 0
for f in sorted((R).glob("*.yml")):
    doc = yaml.safe_load(open(f)) or []
    plays = doc if isinstance(doc, list) else [doc]
    for play in plays:
        if not isinstance(play, dict): continue
        for sec in ("pre_tasks","tasks","post_tasks"):
            for t in (play.get(sec) or []):
                if isinstance(t, dict) and t.get("failed_when") is False:
                    annotated += 1
                    # raw text must carry a probe/best-effort/recommendation reason on same line
                    txt = f.read_text()
                    assert re.search(r"failed_when:\s*false\s+# (probe|advisory|best-effort|recommendation|preflight|optional|read-only)", txt), f"{f.name}: {t.get('name')} suppresses failure without annotated reason"
assert 0 < annotated <= 27, f"expected few annotated suppressions, got {annotated}"
print(f"OK: {len(keys)} vars split once; {annotated} annotated failure suppressions")
