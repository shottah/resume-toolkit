#!/usr/bin/env bash
# Check a generated .tex file's claims against source/ with career-ops's fact
# checker (vendor/career-ops/verify-cv-facts.mjs).
#
#   scripts/facts.sh <file.tex>
#
# It flags numbers that are not in source/, bullets that open with a stronger
# verb than their source bullet ("Designed" turned into "Architected"), and
# phrases you have forbidden. Each problem is one line on stderr starting with
# "warning: ", the same shape scripts/check.sh uses.
# These are warnings only: the exit code is 0 unless the usage is wrong.
#
# Claude never runs this. It has no shell; this script runs after Claude is
# done, so text from a job posting cannot reach a command line.
#
# Needs node, python3 with PyYAML, and the career-ops submodule
# (git submodule update --init). When one is missing it says so once and skips.

set -uo pipefail

TEX="${1:-}"
[ -n "$TEX" ] && [ -f "$TEX" ] || { echo "Usage: $(basename "$0") <file.tex>" >&2; exit 2; }
HERE="$(cd "$(dirname "$0")" && pwd)"
CAREER_OPS="${CAREER_OPS_DIR:-$HERE/../vendor/career-ops}"
NODE="${NODE:-node}"
PYTHON="${PYTHON:-python3}"

skip() { echo "==> fact check skipped: $*" >&2; exit 0; }

[ -d source ] || exit 0
[ -f "$CAREER_OPS/verify-cv-facts.mjs" ] || skip "career-ops is not checked out (run: git submodule update --init)"
command -v "$NODE" >/dev/null 2>&1 || skip "node is not installed"
command -v "$PYTHON" >/dev/null 2>&1 || skip "python3 is not installed"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/facts.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

"$PYTHON" "$HERE/career-ops-data.py" source "$tmp/data" 2>"$tmp/err"
rc=$?
[ "$rc" -eq 3 ] && skip "python3 has no PyYAML (pip install pyyaml)"
[ "$rc" -eq 0 ] || skip "could not read source/: $(head -1 "$tmp/err")"

# Exit 1 means "claims not backed"; the report is still on stdout.
CAREER_OPS_DATA_DIR="$tmp/data" "$NODE" "$CAREER_OPS/verify-cv-facts.mjs" "$TEX" \
  --source "$tmp/data/cv.md" --config "$tmp/data/config/cv-facts.json" --json \
  >"$tmp/report.json" 2>"$tmp/err"

TEX="$TEX" SOURCE_CV="$tmp/data/cv.md" "$PYTHON" - "$tmp/report.json" <<'PY' || skip "career-ops returned no report: $(head -1 "$tmp/err")"
import json, os, re, sys

try:
    report = json.load(open(sys.argv[1], encoding="utf-8"))
except (OSError, ValueError):
    sys.exit(1)

tex = os.environ["TEX"]


def short(value, limit=110):
    value = " ".join(str(value).split())
    return value if len(value) <= limit else value[: limit - 1].rstrip() + "…"


def warn(message):
    print(f"warning: {tex}: fact check: {message}", file=sys.stderr)


# career-ops reads its own LaTeX template loosely and reports layout settings
# ("leftmargin=0.15in", "label", "-7pt") and half-bracketed words ("cloudwatch)")
# as tools that are not in source/. Neither is a claim, so both are dropped. A
# tool is only dropped as half-bracketed when the word itself is in source/.
try:
    source_text = open(os.environ.get("SOURCE_CV", ""), encoding="utf-8").read().lower()
except OSError:
    source_text = ""
LAYOUT = re.compile(r"=|(^|\s)-?\d+(\.\d+)?(pt|in|em|ex|cm|mm)\b|^(label|leftmargin|itemsep|topsep)$")
# A month name in a role's date line is a date, not a tool.
MONTHS = {"january", "february", "march", "april", "may", "june", "july", "august",
          "september", "october", "november", "december"}


def is_noise(fact):
    if fact.get("kind") != "tool":
        return False
    value = " ".join(str(fact.get("value", "")).lower().split())
    if LAYOUT.search(value) or value in MONTHS:
        return True
    if value.count("(") != value.count(")"):
        bare = value.replace("(", "").replace(")", "").strip()
        return bool(bare) and bare in source_text
    return False


for claim in report.get("invented") or []:
    warn(f'"{short(claim)}" is not in source/')
for fact in (report.get("unsupportedFacts") or []) + (report.get("advisoryFacts") or []):
    if not isinstance(fact, dict):
        warn(f'"{short(fact)}" is not in source/')
    elif is_noise(fact):
        continue
    elif fact.get("kind") == "drift":
        added = ", ".join(f'"{word}"' for word in fact.get("added") or []) or "a new verb"
        warn(f'opens with {added}, which the source bullet does not say: "{short(fact.get("sourceLine", ""))}"')
    else:
        warn(f'{fact.get("kind", "claim")} "{short(fact.get("value", ""))}" is not in source/')
for phrase in report.get("forbidden") or []:
    warn(f'forbidden phrase "{short(phrase)}"')
for note in report.get("warnings") or []:
    warn(short(note if isinstance(note, str) else json.dumps(note)))
PY

exit 0
