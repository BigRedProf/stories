#!/usr/bin/env bash
# Routing tests for the Wake CJ step. They run that step with curl stubbed, so
# nothing is sent and no real secret is required. A fixed stand-in is used only
# when a case should post, and the test fails if that stand-in shows up in the
# logs or the payload.
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
workflow="${root}/.github/workflows/cj-wake.yml"
step="$(mktemp)"
trap 'rm -f "$step"' EXIT

awk '
	/^        run: \|$/ { capture = 1; next }
	capture && /^$/ { print ""; next }
	capture && /^          / { sub(/^          /, ""); print; next }
	capture { exit }
' "$workflow" > "$step"

if [ ! -s "$step" ]; then
	echo "FAIL  could not extract the Wake CJ step from ${workflow}" >&2
	exit 1
fi

# The secret may be written to a 0600 header file. It must not be echoed.
# shellcheck disable=SC2016 # the pattern is a grep regex, not a shell expansion
if grep -n -E 'echo .*\$\{?CJ_WAKE_SECRET|cat .*\$header_file' "$step" >/dev/null; then
	echo "FAIL  the Wake CJ step echoes the secret" >&2
	exit 1
fi

passed=0
failed=0
secret_stand_in='cj-wake-test-stand-in'

marker() {
	local code_status="$1"
	local security_status="${2:-null}"
	printf '<!-- codex-review-state:v1 {"code_review":{"commit_sha":"abc","has_any_findings":false,"has_unresolved_findings":false,"status":"%s"},"security_review":{"commit_sha":null,"has_any_findings":null,"has_unresolved_findings":null,"status":%s}} -->' \
		"$code_status" "$security_status"
}

# Runs the step. Prints "status<TAB>payloads-json" to stdout.
# Payload documents are slurped into one array. Skip cases produce [].
run_step() {
	local log payloads status
	log="$(mktemp)"
	payloads="$(mktemp)"
	set +e
	(
		set -euo pipefail
		# Invoked by the sourced step. Shellcheck cannot see that call.
		# shellcheck disable=SC2317
		curl() {
			cat >> "$payloads"
			printf '\n' >> "$payloads"
		}
		# shellcheck source=/dev/null
		source "$step"
	) >"$log" 2>&1
	status=$?
	set -e
	if grep -F "$secret_stand_in" "$log" "$payloads" >/dev/null 2>&1; then
		echo "secret stand-in was written to the log or payload" >&2
		status=97
	fi
	local body='[]'
	if [ -s "$payloads" ]; then
		body="$(jq -s '.' "$payloads")"
	fi
	printf '%s\t%s\n' "$status" "$body"
	rm -f "$log" "$payloads"
}

check() {
	local description="$1"
	local expect_status="$2"
	local expect_jq="$3"
	local result status body
	result="$(run_step)"
	status="${result%%$'\t'*}"
	body="${result#*$'\t'}"
	if [ "$status" = "$expect_status" ] && jq -e "$expect_jq" >/dev/null <<<"$body"; then
		passed=$((passed + 1))
		printf '  PASS  %s\n' "$description"
	else
		failed=$((failed + 1))
		printf '  FAIL  %s (status %s, body %s)\n' "$description" "$status" "$body" >&2
	fi
	unset EVENT_NAME EVENT_ACTION IS_PULL_REQUEST COMMENTER COMMENT_BODY PREVIOUS_BODY \
		WORKFLOW_EVENT WORKFLOW_PATH WORKFLOW_CONCLUSION PULL_REQUESTS ISSUE_NUMBER \
		CJ_WAKE_SECRET LABEL COMMENT_URL
}

export REPO='BigRedProf/stories'
export ACTOR='BigRedProf'
export LABEL=''
export COMMENT_URL=''

running="$(marker running)"
completed="$(marker completed)"
reordered='<!-- codex-review-state:v1 {"code_review":{"status": "completed","commit_sha":"def"},"security_review":{"status": null}} -->'
security_only='<!-- codex-review-state:v1 {"code_review":{"commit_sha":"abc","status":"running"},"security_review":{"commit_sha":"abc","status":"completed"}} -->'

echo '[test:wake] Codex edit'

export EVENT_NAME='issue_comment' EVENT_ACTION='edited' IS_PULL_REQUEST='true'
export COMMENTER='chatgpt-codex-connector[bot]' ISSUE_NUMBER='35'
export PREVIOUS_BODY="$running" COMMENT_BODY="$completed" CJ_WAKE_SECRET="$secret_stand_in"
check 'running to completed wakes with event codex' 0 \
	'length == 1 and .[0].event == "codex" and .[0].issue_number == 35 and .[0].is_pull_request == true and .[0].label == null and .[0].comment_url == null'

export EVENT_NAME='issue_comment' EVENT_ACTION='edited' IS_PULL_REQUEST='true'
export COMMENTER='chatgpt-codex-connector[bot]' ISSUE_NUMBER='35'
export PREVIOUS_BODY="$running" COMMENT_BODY="$reordered" CJ_WAKE_SECRET="$secret_stand_in"
check 'parsed code_review.status wakes when the marker is reordered or spaced' 0 \
	'length == 1 and .[0].event == "codex" and .[0].issue_number == 35'

export EVENT_NAME='issue_comment' EVENT_ACTION='edited' IS_PULL_REQUEST='true'
export COMMENTER='chatgpt-codex-connector[bot]' ISSUE_NUMBER='35'
export PREVIOUS_BODY="$completed" COMMENT_BODY="${completed} still done"
check 'already completed does not wake' 0 'length == 0'

export EVENT_NAME='issue_comment' EVENT_ACTION='edited' IS_PULL_REQUEST='true'
export COMMENTER='chatgpt-codex-connector[bot]' ISSUE_NUMBER='35'
export PREVIOUS_BODY="$running" COMMENT_BODY="$running"
check 'a non-completed status does not wake' 0 'length == 0'

export EVENT_NAME='issue_comment' EVENT_ACTION='edited' IS_PULL_REQUEST='true'
export COMMENTER='chatgpt-codex-connector[bot]' ISSUE_NUMBER='35'
export PREVIOUS_BODY="$running" COMMENT_BODY="$security_only"
check 'security_review completed while code_review is running does not wake' 0 'length == 0'

export EVENT_NAME='issue_comment' EVENT_ACTION='edited' IS_PULL_REQUEST='true'
export COMMENTER='BigRedProf' ISSUE_NUMBER='35'
export PREVIOUS_BODY="$running" COMMENT_BODY="$completed"
check 'a non-Codex edit does not wake' 0 'length == 0'

export EVENT_NAME='issue_comment' EVENT_ACTION='edited' IS_PULL_REQUEST='true'
export COMMENTER='chatgpt-codex-connector[bot]' ISSUE_NUMBER='35'
export PREVIOUS_BODY='review started' COMMENT_BODY='Codex finished, no marker'
check 'an edit without the codex-review-state:v1 marker does not wake' 0 'length == 0'

echo '[test:wake] CI workflow_run'

export EVENT_NAME='workflow_run' EVENT_ACTION='completed' IS_PULL_REQUEST='true'
export WORKFLOW_EVENT='pull_request' WORKFLOW_PATH='.github/workflows/dotnet.yml'
export WORKFLOW_CONCLUSION='success' PULL_REQUESTS='[{"number":35}]'
export ISSUE_NUMBER='35' CJ_WAKE_SECRET="$secret_stand_in"
check 'a successful pull-request run wakes with event ci' 0 \
	'length == 1 and .[0].event == "ci" and .[0].issue_number == 35 and .[0].is_pull_request == true and .[0].label == null and .[0].comment_url == null'

export EVENT_NAME='workflow_run' EVENT_ACTION='completed' IS_PULL_REQUEST='true'
export WORKFLOW_EVENT='pull_request' WORKFLOW_PATH='.github/workflows/dotnet.yml'
export WORKFLOW_CONCLUSION='failure' PULL_REQUESTS='[{"number":11},{"number":12}]'
export CJ_WAKE_SECRET="$secret_stand_in"
check 'a failed run wakes once per pull request number' 0 \
	'length == 2 and .[0].event == "ci" and .[0].issue_number == 11 and .[1].issue_number == 12 and .[1].is_pull_request == true'

export EVENT_NAME='workflow_run' EVENT_ACTION='completed' IS_PULL_REQUEST='true'
export WORKFLOW_EVENT='pull_request' WORKFLOW_PATH='.github/workflows/dotnet.yml'
export WORKFLOW_CONCLUSION='success' PULL_REQUESTS='[]'
check 'a workflow_run with no pull_requests does not wake' 0 'length == 0'

export EVENT_NAME='workflow_run' EVENT_ACTION='completed' IS_PULL_REQUEST='true'
export WORKFLOW_EVENT='pull_request' WORKFLOW_PATH='.github/workflows/dotnet.yml'
export WORKFLOW_CONCLUSION='success' PULL_REQUESTS='null'
check 'a workflow_run with a null pull_requests array does not wake' 0 'length == 0'

export EVENT_NAME='workflow_run' EVENT_ACTION='completed' IS_PULL_REQUEST='true'
export WORKFLOW_EVENT='push' WORKFLOW_PATH='.github/workflows/dotnet.yml'
export WORKFLOW_CONCLUSION='success' PULL_REQUESTS='[{"number":35}]'
check 'a non-pull_request workflow_run does not wake' 0 'length == 0'

echo
if [ "$failed" -gt 0 ]; then
	printf '[test:wake] FAILED: %s passed, %s failed.\n' "$passed" "$failed" >&2
	exit 1
fi
printf '[test:wake] OK: %s checks passed.\n' "$passed"
