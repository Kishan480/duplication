#!/usr/bin/env bash
# CodeGuard scanner: runs whatever analyzers are installed, auto-detects languages,
# uploads SARIF to the server, and exits non-zero if the quality gate fails.
#
# Required env: CG_URL (e.g. http://10.0.1.50:8080), CG_API_TOKEN, CG_PROJECT
# Optional env: CG_BRANCH, CG_COMMIT (default: from git)
set -uo pipefail

: "${CG_URL:?set CG_URL}" "${CG_API_TOKEN:?set CG_API_TOKEN}" "${CG_PROJECT:?set CG_PROJECT}"
BRANCH="${CG_BRANCH:-$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo main)}"
COMMIT="${CG_COMMIT:-$(git rev-parse HEAD 2>/dev/null || echo "")}"
OUT="${CG_OUT:-.codeguard}"
mkdir -p "$OUT"; rm -f "$OUT"/*.sarif
have() { command -v "$1" >/dev/null 2>&1; }
has_files() { find . -path ./node_modules -prune -o -path ./.git -prune -o -name "$1" -print -quit 2>/dev/null | grep -q .; }
log() { echo "[codeguard] $*"; }

# 1. Multi-language SAST (Python, Java, C#, JS/TS, React ...)
if have semgrep; then
  log "semgrep"; semgrep scan --config p/default --sarif --output "$OUT/semgrep.sarif" --quiet --exclude node_modules || true
fi

# 2. Dependencies / IaC / Docker (npm, pip, NuGet, Maven, Gradle lockfiles)
if have trivy; then
  log "trivy"; trivy fs --scanners vuln,misconfig --severity MEDIUM,HIGH,CRITICAL --format sarif --output "$OUT/trivy.sarif" --quiet . || true
fi

# 3. Secrets
if have gitleaks; then
  log "gitleaks"; gitleaks detect --source . --report-format sarif --report-path "$OUT/gitleaks.sarif" --redact --exit-code 0 --no-banner || true
fi

# 4. Python
if have ruff && has_files '*.py'; then
  log "ruff"; ruff check . --select E,F,B,S,C90 --output-format sarif --output-file "$OUT/ruff.sarif" || true
fi

# 5. JS / TS / React: every folder with package.json + an eslint config
#    (run `npm install` first; needs @microsoft/eslint-formatter-sarif as a devDependency)
if have npx; then
  while IFS= read -r pj; do
    d=$(dirname "$pj")
    if { compgen -G "$d/eslint.config.*" || compgen -G "$d/.eslintrc*"; } >/dev/null && [ -d "$d/node_modules" ]; then
      log "eslint in $d"
      (cd "$d" && npx --no-install eslint . -f @microsoft/eslint-formatter-sarif -o "$OLDPWD/$OUT/eslint-$(basename "$(pwd)").sarif") || true
    fi
  done < <(find . -name node_modules -prune -o -name package.json -print)
fi

# 6. .NET: Roslyn compiler + analyzers emit SARIF natively (solution if present, else projects)
if have dotnet; then
  TARGETS=$(find . -maxdepth 3 \( -name '*.sln' -o -name '*.slnx' \) | head -3)
  [ -z "$TARGETS" ] && TARGETS=$(find . -maxdepth 3 -name '*.csproj' | head -5)
  for t in $TARGETS; do
    log "dotnet build $t"
    dotnet build "$t" -p:ErrorLog="$PWD/$OUT/dotnet-$(basename "$t").sarif%2Cversion=2.1" \
      -p:EnableNETAnalyzers=true -p:AnalysisLevel=latest-recommended -v q || true
  done
fi

# 7. Java: PMD (SARIF output)
if have pmd && has_files '*.java'; then
  log "pmd"; pmd check -d . -R rulesets/java/quickstart.xml -f sarif -r "$OUT/pmd.sarif" || true
fi

# 8. Optional: CNES report from a SonarQube server (needs SONAR_URL, SONAR_TOKEN, SONAR_PROJECT, CNES_JAR)
EXTRA=()
if [ -n "${CNES_JAR:-}" ] && [ -n "${SONAR_URL:-}" ] && [ -f "$CNES_JAR" ] && have java; then
  log "cnes report"
  mkdir -p "$OUT/cnes"
  java -jar "$CNES_JAR" -s "$SONAR_URL" -t "${SONAR_TOKEN:-}" -p "${SONAR_PROJECT:-$CG_PROJECT}" -o "$OUT/cnes" || true
  for f in "$OUT"/cnes/*; do [ -f "$f" ] && EXTRA+=(-F "artifact=@$f"); done
fi

# 9. Extra SCA / IaC scanners (each is optional and only runs if installed)
if have osv-scanner; then
  log "osv-scanner"; osv-scanner scan source -r --format sarif --output "$OUT/osv.sarif" . || true
fi
if have grype; then
  log "grype"; grype dir:. -o sarif --file "$OUT/grype.sarif" || true
fi
if have checkov; then
  log "checkov"; checkov -d . -o sarif --output-file-path "$OUT/checkov-out" --quiet || true
  [ -f "$OUT/checkov-out/results_sarif.sarif" ] && mv "$OUT/checkov-out/results_sarif.sarif" "$OUT/checkov.sarif"
fi

# 10. Optional: Black Duck (commercial SCA). Needs BLACKDUCK_URL + BLACKDUCK_TOKEN.
#     Detect runs the scan on the Black Duck server and we attach its risk report to CodeGuard.
if [ -n "${BLACKDUCK_URL:-}" ] && [ -n "${BLACKDUCK_TOKEN:-}" ] && have java; then
  log "black duck detect"
  mkdir -p "$OUT/blackduck"
  [ -f "${DETECT_JAR:-}" ] || { curl -sSL -o "$OUT/detect.sh" https://detect.blackduck.com/detect10.sh && DETECT_SH="$OUT/detect.sh"; }
  bash "${DETECT_SH:-/dev/null}" --blackduck.url="$BLACKDUCK_URL" --blackduck.api.token="$BLACKDUCK_TOKEN" \
    --detect.project.name="$CG_PROJECT" --detect.project.version.name="$BRANCH" \
    --detect.risk.report.pdf=true --detect.risk.report.pdf.path="$OUT/blackduck" \
    --detect.tools.excluded=SIGNATURE_SCAN || true
  for f in "$OUT"/blackduck/*; do [ -f "$f" ] && EXTRA+=(-F "artifact=@$f"); done
fi

# 11. Code duplication (jscpd: npm install -g jscpd)
DUPARGS=()
if have jscpd; then
  log "jscpd (duplication)"
  jscpd . --reporters json --output "$OUT/jscpd" --silent --min-lines 5 --min-tokens 50 \
    --format "python,javascript,jsx,typescript,tsx,java,csharp,go,php,ruby,kotlin,c,cpp,rust,scala,swift" \
    --ignore "**/node_modules/**,**/.git/**,**/bin/**,**/obj/**,**/dist/**,**/build/**,**/.codeguard/**,**/*.min.js,**/package-lock.json,**/*.sarif" || true
  [ -f "$OUT/jscpd/jscpd-report.json" ] && DUPARGS=(-F "duplication=@$OUT/jscpd/jscpd-report.json")
fi

shopt -s nullglob
FILES=("$OUT"/*.sarif)
if [ ${#FILES[@]} -eq 0 ]; then
  if [ ${#DUPARGS[@]} -gt 0 ]; then   # duplication-only scan: upload an empty issue list
    echo '{"version":"2.1.0","runs":[]}' > "$OUT/empty.sarif"; FILES=("$OUT/empty.sarif")
  else
    log "no SARIF produced; install at least one scanner"; exit 2
  fi
fi

# Code context (+-10 lines around each issue) and git blame (who last changed that line)
log "collecting code context and git blame"
python3 - "$OUT" "$PWD" <<'PYCTX'
import glob, json, os, re, subprocess, sys, time
out, root = sys.argv[1], sys.argv[2]

def norm(f):
    f = re.sub(r"^file:/+", "/", f or "")
    r = root.rstrip("/")
    if r and f.startswith(r + "/"):
        f = f[len(r) + 1:]
    return f[2:] if f.startswith("./") else f

keys = {}
for sf in glob.glob(os.path.join(out, "*.sarif")):
    try:
        doc = json.load(open(sf))
    except Exception:
        continue
    for run in doc.get("runs", []):
        for res in run.get("results", []):
            loc = (res.get("locations") or [{}])[0].get("physicalLocation", {})
            f = norm(loc.get("artifactLocation", {}).get("uri", ""))
            ln = loc.get("region", {}).get("startLine", 0) or 0
            if f and ln > 0:
                keys[(f, ln)] = None
cache, ctx, deadline, nblame = {}, {}, time.time() + 150, 0
for (f, ln) in list(keys)[:4000]:
    path = os.path.join(root, f)
    if not os.path.isfile(path):
        continue
    if f not in cache:
        try:
            cache[f] = open(path, encoding="utf-8", errors="replace").read().splitlines() if os.path.getsize(path) < 2_000_000 else []
        except OSError:
            cache[f] = []
    lines = cache[f]
    if not lines:
        continue
    start, end = max(1, ln - 10), min(len(lines), ln + 10)
    entry = {"start": start, "lines": [l[:400] for l in lines[start - 1:end]]}
    if nblame < 1500 and time.time() < deadline:
        try:
            r = subprocess.run(["git", "blame", "-L", f"{ln},{ln}", "--porcelain", "--", f], cwd=root,
                               capture_output=True, text=True, timeout=10)
            nblame += 1
            if r.returncode == 0 and r.stdout:
                first = r.stdout.splitlines()[0].split()
                sha = first[0]
                info = dict(l.split(" ", 1) for l in r.stdout.splitlines() if " " in l and not l.startswith("\t"))
                entry["sha"] = sha
                if set(sha) == {"0"}:
                    entry["author"], entry["msg"] = "Not committed yet", ""
                else:
                    entry["author"] = info.get("author", "")
                    entry["msg"] = info.get("summary", "")
                    if info.get("author-time", "").isdigit():
                        entry["date"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(int(info["author-time"])))
        except Exception:
            pass
    ctx[f"{f}:{ln}"] = entry
json.dump(ctx, open(os.path.join(out, "context.json"), "w"))
print(f"[codeguard] context for {len(ctx)} issue locations")
PYCTX

# Commit details (who / when / message) of the commit being scanned
C_AUTHOR="${CG_COMMIT_AUTHOR:-$(git log -1 --format=%an "${COMMIT:-HEAD}" 2>/dev/null || true)}"
C_DATE="${CG_COMMIT_DATE:-$(git log -1 --format=%aI "${COMMIT:-HEAD}" 2>/dev/null || true)}"
C_MSG="${CG_COMMIT_MESSAGE:-$(git log -1 --format=%s "${COMMIT:-HEAD}" 2>/dev/null || true)}"

ARGS=("${EXTRA[@]}" "${DUPARGS[@]}"); for f in "${FILES[@]}"; do ARGS+=(-F "sarif=@$f"); done
[ -f "$OUT/context.json" ] && ARGS+=(-F "context=@$OUT/context.json")

log "uploading ${#FILES[@]} report(s) as $CG_PROJECT @ $BRANCH"
RESP=$(curl -sS --fail-with-body -X POST "$CG_URL/api/ingest" \
  -H "Authorization: Bearer $CG_API_TOKEN" \
  --form-string "project=$CG_PROJECT" --form-string "branch=$BRANCH" --form-string "commit=$COMMIT" --form-string "root=$PWD" \
  --form-string "commit_author=$C_AUTHOR" --form-string "commit_date=$C_DATE" --form-string "commit_message=$C_MSG" \
  "${ARGS[@]}") || { log "upload failed: $RESP"; exit 3; }
echo "$RESP"
python3 - "$RESP" <<'PY'
import json,sys
r=json.loads(sys.argv[1]); print(f"\n[codeguard] {r['issues']} issues, {r['new_issues']} new")
for g in r["gate"]: print(f"  {'OK  ' if g['ok'] else 'FAIL'} {g['metric']}: {g['value']} (limit {g['limit']})")
sys.exit(0 if r["gate_passed"] else 1)
PY
