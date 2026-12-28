# pick-runner

A GitHub Action that runs CI on your own self-hosted runners and uses a GitHub-hosted runner only
when no self-hosted runner of the chain is online. A busy runner is waited for: GitHub-hosted
minutes are the last resort.

## Usage

```yaml
jobs:
  pick:
    runs-on: ubuntu-latest
    outputs:
      runner: ${{ steps.p.outputs.runner }}
    steps:
      - id: p
        uses: orange-orbi/pick-runner@<sha> # v1.0.0
        with:
          token: ${{ secrets.RUNNER_PICKER_TOKEN }}
          chain: rnn            # comma-separated labels, in order of preference
          fallback: ubuntu-latest

  test:
    needs: pick
    runs-on: ${{ fromJSON(needs.pick.outputs.runner) }}
    steps:
      - uses: actions/checkout@v4
      # ...
```

Pin the action by the commit SHA of a release tag, with the tag in a comment. A change reaches
your CI only when your own repository bumps the SHA.

Every job, even a few seconds' one, is billed as a whole minute on a GitHub-hosted runner. Once
`pick` has chosen, every other job of the run should use its choice, so a run bills only the
`pick` job itself.

## Inputs

| Input | Default | What it does |
| --- | --- | --- |
| `token` | (required) | Token that can list the organization's self-hosted runners. |
| `chain` | (required) | Runner labels, comma-separated, in order of preference, e.g. `rnn, studio`. |
| `fallback` | `ubuntu-latest` | GitHub-hosted runner for when no runner of the chain is online. |
| `when-busy` | `queue` | `queue` picks a label whose online runners are all busy, and the jobs wait. `fallback` skips it. |
| `slack-token` | `''` | Slack bot token (`chat:write`) for the outage alert. |
| `slack-channel` | `''` | Slack channel ID (`C0...`) for that alert. Empty posts nothing. |

## Outputs

| Output | What it is |
| --- | --- |
| `runner` | JSON for `runs-on`, e.g. `["self-hosted","rnn"]` or `"ubuntu-latest"`. Use with `fromJSON()`. |
| `where` | The choice in words: a label, or the fallback. |

## Waiting instead of paying: `when-busy`

`queue` (the default) chooses a label with at least one **online** runner even when every one is
busy, and the jobs wait in its queue; the fallback is only for when the label has no runner
online. `when-busy: fallback` skips a busy label, for a job that must start at once.

The trade: a run can wait behind another instead of starting at once. A runner that is online
but stuck holds the queue until it is fixed or taken offline.

## When no runner is online: the alert

A run that falls back because **no runner of the chain is online** (the runner list was read, and
none of the chain's runners is online) writes a warning annotation and a line in the job summary.
With `slack-token` and `slack-channel`, it also posts to Slack, once per outage: the post is
skipped when the previous run of the same workflow in which the `pick` job ran fell back for the
same reason. A fallback because the runners could not be listed is a token error, not an outage,
and raises no alert.

```yaml
  pick:
    runs-on: ubuntu-latest          # the Slack token never goes to a self-hosted runner
    permissions:
      actions: read                 # the previous run and its jobs
      checks: read                  # the previous pick job's annotations
    steps:
      - id: p
        uses: orange-orbi/pick-runner@<sha> # v1.0.0
        with:
          token: ${{ secrets.RUNNER_PICKER_TOKEN }}
          chain: rnn
          slack-token: ${{ secrets.SLACK_BOT_TOKEN }}
          slack-channel: ${{ vars.CI_ALERTS_SLACK_CHANNEL }}
```

## Setup (once per organization)

Organization secret `RUNNER_PICKER_TOKEN`: a fine-grained token whose resource owner is **your**
organization, with the organization permission **Self-hosted runners: Read-only**. The action
lists the runners of the organization that owns the repository it runs in.

## Security

Never run this repository's own CI, or any public repository's, on a self-hosted runner: a pull
request from a fork would run its code on your machine.
