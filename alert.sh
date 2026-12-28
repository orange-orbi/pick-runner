#!/usr/bin/env bash
# Called by pick.sh when the choice fell back because no runner of the chain is
# online. Warns in the run, and posts to Slack once per outage. Never fails.
#
# Once per outage: the post is skipped when the previous run of the same
# workflow whose pick job ran also fell back for this reason. That run carries
# the annotation titled below; reading it needs `actions: read` and
# `checks: read` on the job's GITHUB_TOKEN. Any error reading it posts.
set -uo pipefail

MARK="No runner online (pick-runner)"
RUN_URL="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"

echo "::warning title=$MARK::No runner of \"$CHAIN\" is online: this run's jobs go to $FALLBACK, billed by GitHub."
{
  echo ""
  echo "> [!WARNING]"
  echo "> No runner of \`$CHAIN\` is online, so this run's jobs go to \`$FALLBACK\` (billed minutes)."
} >> "$GITHUB_STEP_SUMMARY"

if [ -z "${SLACK_TOKEN:-}" ]; then
  exit 0
fi
if [ -z "${SLACK_CHANNEL:-}" ]; then
  echo "::warning::slack-token given but slack-channel is empty: nothing posted to Slack."
  echo "> No Slack channel configured (\`slack-channel\` empty): nothing posted." >> "$GITHUB_STEP_SUMMARY"
  exit 0
fi

gh_api() { curl -fsS -H "Authorization: Bearer $RUN_TOKEN" -H "Accept: application/vnd.github+json" \
             -H "X-GitHub-Api-Version: 2022-11-28" "https://api.github.com/$1"; }

# Prints "yes" when the previous run's pick also fell back with no runner
# online, "no" when it did not, nothing when it cannot tell.
previous_fell_back() {
  local me workflow prev_runs prev job_id annotations
  # This job's name: the one running on this runner.
  me=$(gh_api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/jobs?per_page=100" |
       jq -r --arg r "${RUNNER_NAME:-}" '.jobs[] | select(.runner_name == $r) | .name' | head -n1) || return
  [ -n "$me" ] || return
  workflow=$(gh_api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID" | jq -r '.workflow_id') || return
  prev_runs=$(gh_api "repos/$GITHUB_REPOSITORY/actions/workflows/$workflow/runs?per_page=100" |
              jq -r --argjson id "$GITHUB_RUN_ID" '.workflow_runs[] | select(.id < $id) | .id') || return
  # The latest earlier run in which this job ran (an ordinary PR skips pick).
  for prev in $prev_runs; do
    job_id=$(gh_api "repos/$GITHUB_REPOSITORY/actions/runs/$prev/jobs?per_page=100" |
             jq -r --arg n "$me" '.jobs[] | select(.name == $n and .conclusion != "skipped" and .conclusion != null) | .id' |
             head -n1) || return
    [ -n "$job_id" ] || continue
    annotations=$(gh_api "repos/$GITHUB_REPOSITORY/check-runs/$job_id/annotations?per_page=100") || return
    if printf '%s' "$annotations" | jq -e --arg m "$MARK" 'any(.[]; .title == $m)' >/dev/null; then
      echo yes
    else
      echo no
    fi
    return
  done
}

if [ "$(previous_fell_back)" = yes ]; then
  echo "The previous run already fell back for this reason: not posting to Slack again."
  echo "> Same outage as the previous run: Slack already told." >> "$GITHUB_STEP_SUMMARY"
  exit 0
fi

text=":warning: Nenhum runner \`$CHAIN\` está online: os jobs de *$GITHUB_REPOSITORY* ($GITHUB_WORKFLOW) foram para \`$FALLBACK\`, com minutos cobrados. <$RUN_URL|Ver o run>"
body=$(jq -cn --arg c "$SLACK_CHANNEL" --arg t "$text" '{channel: $c, text: $t, unfurl_links: false}')
response=$(curl -sS -X POST https://slack.com/api/chat.postMessage \
             -H "Authorization: Bearer $SLACK_TOKEN" \
             -H "Content-Type: application/json; charset=utf-8" \
             --data "$body" 2>&1)
if printf '%s' "$response" | jq -e '.ok == true' >/dev/null 2>&1; then
  echo "Posted to Slack."
else
  error=$(printf '%s' "$response" | jq -r '.error // "no answer"' 2>/dev/null || echo "no answer")
  echo "::warning::Could not post to Slack: $error"
fi
exit 0
