#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
python3 - "$ROOT/templates/github-pr-gates.ruleset.json" <<'PYTHON'
import json,sys
policy=json.load(open(sys.argv[1]))
review=next(rule['parameters'] for rule in policy['rules'] if rule['type']=='pull_request')
assert review['required_approving_review_count']==0
assert review['require_last_push_approval'] is False
assert review['require_code_owner_review'] is False
PYTHON
TASK_TEMP=$(mktemp -d)
trap 'rm -rf "$TASK_TEMP"' EXIT
mkdir "$TASK_TEMP/bin" "$TASK_TEMP/state"
export GATE_TEST_STATE="$TASK_TEMP/state" GATE_TEST_POLICY="$ROOT/templates/github-pr-gates.ruleset.json"
cat > "$TASK_TEMP/bin/gh" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$GATE_TEST_STATE/calls"
if [ "$1" = repo ]; then
 if [ "${GATE_TEST_NO_SQUASH:-0}" = 1 ]; then allowed=false; else allowed=true; fi
 printf '%s\n' "[{\"name\":\"alpha\",\"isArchived\":false,\"squashMergeAllowed\":$allowed},{\"name\":\"frozen\",\"isArchived\":true,\"squashMergeAllowed\":false}]"
 exit 0
fi
if [ "${GATE_TEST_FAIL:-0}" = 1 ]; then echo 'fixture API denied' >&2; exit 1; fi
endpoint=${2%%\?*}
name=$(printf '%s' "$endpoint" | cut -d/ -f3)
if [[ "$*" == *'--method POST'* ]]; then
 python3 - "$GATE_TEST_POLICY" "$GATE_TEST_STATE/$name.json" <<'PY'
import json,sys
value=json.load(open(sys.argv[1]));value['id']=123
with open(sys.argv[2],'w') as target:json.dump(value,target)
print(json.dumps(value))
PY
elif [[ "$endpoint" == */123 ]]; then
 cat "$GATE_TEST_STATE/$name.json"
elif [ "${GATE_TEST_LATER_PAGE:-0}" = 1 ]; then
 if [[ "$*" == *'--paginate'* && "$*" == *'--slurp'* ]]; then
  printf '%s\n' '[[{"id":999,"name":"Unrelated release rule"}],[{"id":123,"name":"Shared PR approval and CI gates"}]]'
 else
  printf '%s\n' '[{"id":999,"name":"Unrelated release rule"}]'
 fi
elif [ -f "$GATE_TEST_STATE/$name.json" ]; then
 printf '%s\n' '[{"id":999,"name":"Unrelated release rule"},{"id":123,"name":"Shared PR approval and CI gates"}]'
else
 printf '%s\n' '[{"id":999,"name":"Unrelated release rule"}]'
fi
MOCK
chmod +x "$TASK_TEMP/bin/gh"
export PATH="$TASK_TEMP/bin:$PATH"
if bash "$ROOT/scripts/github-gates.sh" --org example > "$TASK_TEMP/audit.log" 2>&1; then
 echo 'FAIL: missing gates must fail the audit' >&2; exit 1
fi
grep -q 'MISSING example/alpha' "$TASK_TEMP/audit.log"
if grep -q -- '--method' "$GATE_TEST_STATE/calls"; then exit 1; fi
bash "$ROOT/scripts/github-gates.sh" --org example --apply > "$TASK_TEMP/apply.log"
test "$(grep -c -- '--method POST' "$GATE_TEST_STATE/calls")" -eq 1
if grep -qE 'unarchive|archived|/999|repos/example/frozen' "$GATE_TEST_STATE/calls"; then exit 1; fi
bash "$ROOT/scripts/github-gates.sh" --org example --apply > "$TASK_TEMP/idempotent.log"
test "$(grep -c -- '--method POST' "$GATE_TEST_STATE/calls")" -eq 1
GATE_TEST_LATER_PAGE=1 bash "$ROOT/scripts/github-gates.sh" --org example --apply > "$TASK_TEMP/pagination.log"
test "$(grep -c -- '--method POST' "$GATE_TEST_STATE/calls")" -eq 1
if GATE_TEST_NO_SQUASH=1 bash "$ROOT/scripts/github-gates.sh" --org example --apply > "$TASK_TEMP/squash.log" 2>&1; then
 echo 'FAIL: incompatible squash setting must block activation' >&2; exit 1
fi
grep -q 'Enable squash merging' "$TASK_TEMP/squash.log"
test "$(grep -c -- '--method POST' "$GATE_TEST_STATE/calls")" -eq 1
python3 - "$GATE_TEST_STATE/alpha.json" <<'PY'
import json,sys
path=sys.argv[1];value=json.load(open(path));value['bypass_actors']=[{'actor_id':5,'actor_type':'RepositoryRole','bypass_mode':'always'}]
with open(path,'w') as target:json.dump(value,target)
PY
if bash "$ROOT/scripts/github-gates.sh" --org example --apply > "$TASK_TEMP/drift.log" 2>&1; then
 echo 'FAIL: bypass drift must never be overwritten silently' >&2; exit 1
fi
grep -q 'DRIFT example/alpha' "$TASK_TEMP/drift.log"
if grep -q -- '--method PUT' "$GATE_TEST_STATE/calls"; then exit 1; fi
if GATE_TEST_FAIL=1 bash "$ROOT/scripts/github-gates.sh" --org example > "$TASK_TEMP/failure.log" 2>&1; then exit 1; fi
grep -q 'fixture API denied' "$TASK_TEMP/failure.log"
grep -q 'retry' "$TASK_TEMP/failure.log"
if bash "$ROOT/scripts/github-gates.sh" --org '../invalid' > "$TASK_TEMP/invalid.log" 2>&1; then exit 1; fi
echo 'PASS: repository gate audit, explicit apply, idempotence, drift and API regressions'
