#!/usr/bin/env bash
# Routing tests for the Wake Devon step. They run that step with curl stubbed,
# so nothing is sent and no real secret is required. A fixed stand-in is used
# only when a case should post. The test fails if that stand-in shows up in
# the logs, the JSON body, or curl's arguments. The bearer value belongs only
# in the mode-600 header file.
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
workflow="${root}/.github/workflows/devon-wake.yml"
step="$(mktemp)"
trap 'rm -f "$step"' EXIT

awk '
	/^        run: \|$/ { capture = 1; next }
	capture && /^$/ { print ""; next }
	capture && /^          / { sub(/^          /, ""); print; next }
	capture { exit }
' "$workflow" > "$step"

if [ ! -s "$step" ]; then
	echo "FAIL  could not extract the Wake Devon step from ${workflow}" >&2
	exit 1
fi

# The secret may be written to a 0600 header file. It must not be echoed.
# shellcheck disable=SC2016 # the pattern is a grep regex, not a shell expansion
if grep -n -E 'echo .*\$\{?DEVON_WAKE_SECRET|cat .*\$header_file' "$step" >/dev/null; then
	echo "FAIL  the Wake Devon step echoes the secret" >&2
	exit 1
fi

if grep -n -E 'X-Hub-Signature|python3|hmac' "$step" >/dev/null; then
	echo "FAIL  the Wake Devon step still signs with HMAC" >&2
	exit 1
fi

if ! grep -q 'Authorization: Bearer' "$step"; then
	echo "FAIL  the Wake Devon step does not send a bearer header" >&2
	exit 1
fi

passed=0
failed=0
secret_stand_in='devon-wake-test-stand-in'
bearer_header="$(printf 'Authorization: Bearer %s\n' "$secret_stand_in")"
last_log=''

# Runs the step. Prints "status<TAB>body-json<TAB>header<TAB>mode".
# Skip cases produce an empty header and mode. The body is a JSON array.
run_step() {
	local log body header mode args status
	log="$(mktemp)"
	body="$(mktemp)"
	header="$(mktemp)"
	mode="$(mktemp)"
	args="$(mktemp)"
	set +e
	(
		set -euo pipefail
		# Invoked by the sourced step. Shellcheck cannot see that call.
		# shellcheck disable=SC2317
		curl() {
			local arg
			printf '%s\n' "$@" >> "$args"
			while [ $# -gt 0 ]; do
				arg="$1"
				shift
				if [ "$arg" = "-H" ] && [ -n "${1:-}" ]; then
					if [ "${1#@}" != "$1" ] && [ -f "${1#@}" ]; then
						cp "${1#@}" "$header"
						stat -c %a "${1#@}" > "$mode"
					fi
				fi
			done
			cat > "$body"
		}
		# shellcheck source=/dev/null
		source "$step"
	) >"$log" 2>&1
	status=$?
	set -e
	if grep -F "$secret_stand_in" "$log" "$body" "$args" >/dev/null 2>&1; then
		echo "secret stand-in was written to the log, body, or curl arguments" >&2
		status=97
	fi
	local payload='[]'
	if [ -s "$body" ]; then
		payload="$(jq -s '.' "$body")"
	fi
	local header_text='' mode_text=''
	if [ -s "$header" ]; then
		header_text="$(cat "$header")"
		mode_text="$(tr -d '[:space:]' < "$mode")"
	fi
	cp "$log" "$last_log_file"
	printf '%s\t%s\t%s\t%s\n' "$status" "$payload" "$header_text" "$mode_text"
	rm -f "$log" "$body" "$header" "$mode" "$args"
}

check() {
	local description="$1"
	local expect_status="$2"
	local expect_jq="$3"
	local expect_header="$4"
	local expect_mode="$5"
	local expect_log="${6:-}"
	local result status payload header mode
	last_log_file="$(mktemp)"
	result="$(run_step)"
	last_log="$(cat "$last_log_file")"
	rm -f "$last_log_file"
	status="${result%%$'\t'*}"
	result="${result#*$'\t'}"
	payload="${result%%$'\t'*}"
	result="${result#*$'\t'}"
	header="${result%%$'\t'*}"
	mode="${result#*$'\t'}"
	if [ "$status" = "$expect_status" ] \
		&& jq -e "$expect_jq" >/dev/null <<<"$payload" \
		&& [ "$header" = "$expect_header" ] \
		&& [ "$mode" = "$expect_mode" ] \
		&& { [ -z "$expect_log" ] || grep -F "$expect_log" >/dev/null <<<"$last_log"; }; then
		passed=$((passed + 1))
		printf '  PASS  %s\n' "$description"
	else
		failed=$((failed + 1))
		printf '  FAIL  %s (status %s, mode %s, header %s, body %s, log %s)\n' \
			"$description" "$status" "$mode" "$header" "$payload" "$last_log" >&2
	fi
	unset EVENT_NAME EVENT_ACTION IS_PULL_REQUEST COMMENT_BODY LABEL LABEL_EVENT_ID \
		ISSUE_UPDATED_AT ISSUE_URL COMMENT_ID COMMENT_URL ISSUE_NUMBER DEVON_WAKE_SECRET
}

export REPO='BigRedProf/stories'
export ACTOR='BigRedProf'

issue_url='https://github.com/BigRedProf/stories/issues/41'
comment_url='https://github.com/BigRedProf/stories/issues/41#issuecomment-7641648773'
handoff_body='Next owner: owner:devon
—CJ'
signed_body='Next owner: owner:devon
—Devon'

echo '[test:wake] Devon label'

export EVENT_NAME='issues' EVENT_ACTION='labeled' IS_PULL_REQUEST='false'
export LABEL='owner:devon' LABEL_EVENT_ID='' ISSUE_NUMBER='41'
export ISSUE_UPDATED_AT='2026-12-12T06:18:00Z' ISSUE_URL="$issue_url"
export DEVON_WAKE_SECRET="$secret_stand_in"
check 'an owner:devon label wakes with the bearer header' 0 \
	'length == 1 and .[0].repo == "BigRedProf/stories" and .[0].issue == 41 and .[0].event == "labeled" and .[0].handoff_id == "owner:devon 2026-12-12T06:18:00Z" and .[0].handoff_url == "https://github.com/BigRedProf/stories/issues/41" and .[0].actor == "BigRedProf" and .[0].label == "owner:devon"' \
	"$bearer_header" '600'

export EVENT_NAME='issues' EVENT_ACTION='labeled' IS_PULL_REQUEST='false'
export LABEL='owner:devon' LABEL_EVENT_ID='evt-99' ISSUE_NUMBER='41'
export ISSUE_UPDATED_AT='2026-12-12T06:18:00Z' ISSUE_URL="$issue_url"
export DEVON_WAKE_SECRET="$secret_stand_in"
check 'a label event id is the handoff id when the payload has one' 0 \
	'length == 1 and .[0].event == "labeled" and .[0].handoff_id == "evt-99" and .[0].issue == 41' \
	"$bearer_header" '600'

echo '[test:wake] Devon comment'

export EVENT_NAME='issue_comment' EVENT_ACTION='created' IS_PULL_REQUEST='false'
export LABEL='' COMMENT_ID='7641648773' COMMENT_URL="$comment_url"
export COMMENT_BODY="$handoff_body" ISSUE_NUMBER='41'
export DEVON_WAKE_SECRET="$secret_stand_in"
check 'a handoff comment wakes with event comment' 0 \
	'length == 1 and .[0].event == "comment" and .[0].issue == 41 and .[0].handoff_id == "7641648773" and .[0].handoff_url == "https://github.com/BigRedProf/stories/issues/41#issuecomment-7641648773" and .[0].label == null and .[0].actor == "BigRedProf"' \
	"$bearer_header" '600'

export EVENT_NAME='issue_comment' EVENT_ACTION='created' IS_PULL_REQUEST='false'
export LABEL='' COMMENT_ID='7641648773' COMMENT_URL="$comment_url"
export COMMENT_BODY="$signed_body" ISSUE_NUMBER='41'
export DEVON_WAKE_SECRET="$secret_stand_in"
check 'a comment signed —Devon does not wake' 0 'length == 0' '' ''

export EVENT_NAME='issue_comment' EVENT_ACTION='created' IS_PULL_REQUEST='true'
export LABEL='' COMMENT_ID='7641648773' COMMENT_URL="$comment_url"
export COMMENT_BODY="$handoff_body" ISSUE_NUMBER='41'
export DEVON_WAKE_SECRET="$secret_stand_in"
check 'a pull-request comment does not wake' 0 'length == 0' '' ''

echo '[test:wake] Devon secret'

export EVENT_NAME='issues' EVENT_ACTION='labeled' IS_PULL_REQUEST='false'
export LABEL='owner:devon' LABEL_EVENT_ID='' ISSUE_NUMBER='41'
export ISSUE_UPDATED_AT='2026-12-12T06:18:00Z' ISSUE_URL="$issue_url"
export DEVON_WAKE_SECRET=''
check 'a missing secret exits 0 and does not post' 0 'length == 0' '' '' \
	'DEVON_WAKE_SECRET is not set; not waking.'

echo
if [ "$failed" -gt 0 ]; then
	printf '[test:wake] FAILED: %s passed, %s failed.\n' "$passed" "$failed" >&2
	exit 1
fi
printf '[test:wake] OK: %s checks passed.\n' "$passed"
