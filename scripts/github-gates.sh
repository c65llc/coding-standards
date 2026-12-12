#!/usr/bin/env bash
# Audit shared default-branch gates; explicit --apply only creates missing rulesets.
set -euo pipefail
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
POLICY="$SCRIPT_DIR/../templates/github-pr-gates.ruleset.json"
ORGANIZATION=''
SHOULD_APPLY=false
while [ "$#" -gt 0 ]; do
    case "$1" in
        --org) ORGANIZATION=${2:-}; shift; [ "$#" -gt 0 ] || break ;;
        --apply) SHOULD_APPLY=true ;;
        --check) SHOULD_APPLY=false ;;
        *) echo "Unknown argument $1; use --org NAME [--check|--apply]." >&2; exit 2 ;;
    esac
    shift
done
if [[ ! "$ORGANIZATION" =~ ^[A-Za-z0-9][A-Za-z0-9-]*$ ]]; then
    echo 'Name a GitHub organization with --org NAME, then retry.' >&2
    exit 2
fi
TASK_TEMP=$(mktemp -d)
trap 'rm -rf "$TASK_TEMP"' EXIT
if ! gh repo list "$ORGANIZATION" --limit 1000 --json name,isArchived,squashMergeAllowed > "$TASK_TEMP/repositories.json"; then
    echo 'Could not list repositories; check gh authentication and organization access, then retry.' >&2
    exit 1
fi
python3 - "$TASK_TEMP/repositories.json" > "$TASK_TEMP/repositories.tsv" <<'PY'
import json,sys
for repository in json.load(open(sys.argv[1])):
    print(repository['name'],str(repository['isArchived']).lower(),str(repository['squashMergeAllowed']).lower(),sep='\t')
PY
verify_policy() {
    python3 - "$POLICY" "$1" <<'PY'
import json,sys
expected=json.load(open(sys.argv[1]));actual=json.load(open(sys.argv[2]))
def matches(expected,actual):
    if type(expected) is not type(actual):return False
    if isinstance(expected,dict):return all(key in actual and matches(value,actual[key]) for key,value in expected.items())
    if isinstance(expected,list):
        if len(expected)!=len(actual):return False
        if expected and all(isinstance(item,dict) and 'type' in item for item in expected):
            return all(any(matches(item,found) for found in actual) for item in expected)
        return all(matches(left,right) for left,right in zip(expected,actual))
    return expected==actual
sys.exit(0 if matches(expected,actual) else 1)
PY
}
HAS_FAILURE=false
while IFS=$'\t' read -r REPOSITORY IS_ARCHIVED ALLOWS_SQUASH; do
    FULL_NAME="$ORGANIZATION/$REPOSITORY"
    if [ "$IS_ARCHIVED" = true ]; then
        echo "ARCHIVED $FULL_NAME: read-only; keep frozen and configure gates before reactivation."
        continue
    fi
    if [ "$ALLOWS_SQUASH" != true ]; then
        echo "ERROR $FULL_NAME: Enable squash merging in repository settings, then retry; no rules were created." >&2
        HAS_FAILURE=true
        continue
    fi
    ENDPOINT="repos/$FULL_NAME/rulesets"
    if ! gh api "$ENDPOINT?per_page=100" --paginate --slurp > "$TASK_TEMP/list.json"; then
        echo "ERROR $FULL_NAME: could not read rulesets; check repository admin access and retry." >&2
        HAS_FAILURE=true
        continue
    fi
    if ! RULESET_ID=$(python3 - "$TASK_TEMP/list.json" <<'PY'
import json,sys
pages=json.load(open(sys.argv[1]))
rules=[rule for page in pages for rule in (page if isinstance(page,list) else [page])]
found=[rule['id'] for rule in rules if rule['name']=='Shared PR approval and CI gates']
if len(found)>1:sys.exit('Multiple managed rulesets found; inspect duplicates before retrying.')
if found:print(found[0])
PY
    ); then
        HAS_FAILURE=true
        continue
    fi
    if [ -z "$RULESET_ID" ]; then
        if [ "$SHOULD_APPLY" = false ]; then
            echo "MISSING $FULL_NAME: preview the policy, then use --apply to create its managed gates."
            HAS_FAILURE=true
            continue
        fi
        if ! gh api "$ENDPOINT" --method POST --input "$POLICY" > "$TASK_TEMP/actual.json"; then
            echo "ERROR $FULL_NAME: could not create gates; check repository admin access and retry." >&2
            HAS_FAILURE=true
            continue
        fi
    else
        if [[ ! "$RULESET_ID" =~ ^[0-9]+$ ]]; then
            echo "ERROR $FULL_NAME: invalid ruleset id; inspect the API result and retry." >&2
            HAS_FAILURE=true
            continue
        fi
        if ! gh api "$ENDPOINT/$RULESET_ID" > "$TASK_TEMP/actual.json"; then
            echo "ERROR $FULL_NAME: could not verify gates; check repository access and retry." >&2
            HAS_FAILURE=true
            continue
        fi
    fi
    if verify_policy "$TASK_TEMP/actual.json"; then
        echo "PASS $FULL_NAME: shared gates verified (archived=$IS_ARCHIVED; archive state unchanged)."
    else
        echo "DRIFT $FULL_NAME: managed rules differ; review them manually before retrying. Nothing was overwritten." >&2
        HAS_FAILURE=true
    fi
done < "$TASK_TEMP/repositories.tsv"
[ "$HAS_FAILURE" = false ]
