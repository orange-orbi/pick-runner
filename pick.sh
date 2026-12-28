#!/usr/bin/env bash
# Prints runner choice to $GITHUB_OUTPUT. Never fails the workflow: any error means fallback.
set -uo pipefail

api() { curl -fsS -H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json" \
          -H "X-GitHub-Api-Version: 2022-11-28" "https://api.github.com/$1"; }

# The chain's runners are the organization's. org_listed=0 when its list could
# not be read: a fallback then is an error of the token, not an outage, and
# raises no alert. The repository's list needs admin and usually fails.
org_listed=0 repo_listed=0 org_runners="" repo_runners=""
if org_runners=$(api "orgs/$ORG/actions/runners?per_page=100" 2>/dev/null); then org_listed=1; fi
if repo_runners=$(api "repos/$REPO/actions/runners?per_page=100" 2>/dev/null); then repo_listed=1; fi
runners=$( { printf '%s' "$org_runners" | jq -c '.runners[]?';
             printf '%s' "$repo_runners" | jq -c '.runners[]?'; } 2>/dev/null)

if [ "$org_listed" -eq 0 ] && [ "$repo_listed" -eq 0 ]; then
  echo "::warning::Could not list self-hosted runners (token or permission?); using $FALLBACK"
fi

# Our runners first, always: a busy one is waited for (queue, the default); the
# GitHub-hosted fallback is for when none is online.
WHEN_BUSY="${WHEN_BUSY:-queue}"
case "$WHEN_BUSY" in
  fallback|queue) ;;
  *) echo "::warning::when-busy must be queue or fallback, not \"$WHEN_BUSY\"; using queue"
     WHEN_BUSY=queue ;;
esac

choice="" where="$FALLBACK" any_online=0
IFS=',' read -ra labels <<< "$CHAIN"
for raw in "${labels[@]}"; do
  label=$(echo "$raw" | xargs)
  [ -z "$label" ] && continue
  total=$(printf '%s\n' "$runners" | jq -s --arg l "$label" '[.[] | select(any(.labels[]; .name == $l))] | length')
  online=$(printf '%s\n' "$runners" | jq -s --arg l "$label" \
    '[.[] | select(any(.labels[]; .name == $l)) | select(.status == "online")] | length')
  idle=$(printf '%s\n' "$runners" | jq -s --arg l "$label" \
    '[.[] | select(any(.labels[]; .name == $l)) | select(.status == "online" and .busy == false)] | length')
  echo "$label: $idle idle, ${online:-0} online, of ${total:-0}"
  [ "${online:-0}" -gt 0 ] && any_online=1
  if [ "${idle:-0}" -gt 0 ]; then
    choice=$(jq -cn --arg l "$label" '["self-hosted", $l]')
    where=$label
    break
  fi
  # Online but all busy: wait for one rather than pay for a GitHub-hosted runner.
  if [ "$WHEN_BUSY" = queue ] && [ "${online:-0}" -gt 0 ]; then
    choice=$(jq -cn --arg l "$label" '["self-hosted", $l]')
    where="$label (queued: all ${online} online runners busy)"
    break
  fi
done

fell_back=0
if [ -z "$choice" ]; then
  fell_back=1
  choice=$(jq -cn --arg f "$FALLBACK" '$f')
fi

echo "runner=$choice" >> "$GITHUB_OUTPUT"
echo "where=$where" >> "$GITHUB_OUTPUT"
echo "### Runner: \`$where\`" >> "$GITHUB_STEP_SUMMARY"
echo "Picked: $where ($choice)"

# No runner of the chain online, with the runners listed: an outage, not a
# token error. Warn, and tell Slack once per outage (alert.sh never fails).
if [ "$fell_back" -eq 1 ] && [ "$org_listed" -eq 1 ] && [ "$any_online" -eq 0 ]; then
  CHAIN="$CHAIN" FALLBACK="$FALLBACK" bash "$(dirname "$0")/alert.sh" || true
fi
