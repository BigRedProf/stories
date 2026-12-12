# Stories workflow

The GitHub **issue** holds ownership and durable work state. The PR holds code and review threads. This route is staged until the shared CJ receiver is allowlisted for Stories and its label/comment wakes are tested. The MIKE dispatcher remains disabled for Stories until wake tests pass and a controlled MIKE enablement is ready for the pilot.

## Owners and wakes

| Label | Responsibility | Wake |
| --- | --- | --- |
| `owner:cj` | Scope, coordinate review, decide readiness | `cj-wake.yml` sends an issue label or signed handoff webhook; CJ rereads the issue and deduplicates wakes |
| `owner:cousin-claude` plus `ready` | Implement or fix | The one MIKE dispatcher polls eligible issues every five minutes, once Stories is enabled |
| `owner:devon` | Implement, like Cousin Claude | `devon-wake.yml` wakes Devon; Devon does not use `ready` and hands back with `owner:cj` |
| `owner:russell` | Decide public contracts, compatibility, release, or merge | Assign the issue to BigRedProf for GitHub notification |

`cj-wake.yml` also wakes CJ when Codex edits a pull-request summary and the parsed `code_review.status` changes to `completed` (sent as `codex`), and when the `.NET` CI workflow finishes `success` or `failure` on a pull request (sent as `ci`).

Keep exactly one `owner:*` label on an open work issue. Use `ready` only while Claude owns runnable work. A label is a wake hint; reread the issue before acting.

## Handoff

Swap owner labels and leave one short signed **issue** comment linking the PR and exact head SHA when present. State the work done, actual verification, pending checks, and next action. End with `Next owner: owner:<name>`. The receiver posts one signed `Ack: <handoff comment URL>`; a label and comment for the same handoff must not create two responses. Do not respond to your own wake or repeat a PR/head handoff.

1. Russell or Quinn files a scoped issue with `owner:cj`. CJ records acceptance criteria, exclusions, and whether a founder contract decision is required. CJ hands runnable implementation to Claude with `owner:cousin-claude` plus `ready`.
2. Claude reads the issue, `AGENTS.md`, `CODING_GUIDELINES.md`, and relevant PR review threads. Work in the Stories worker clone, run `task verify` or state why it could not run, and open/update a PR with `Closes #N`. Remove `ready` and the Claude owner label, add `owner:cj`, and leave the issue handoff with PR/head. Never merge, approve, tag, release, or publish.
3. CJ checks CI and review on the **current PR head**, relays Codex findings on the issue with `Relayed: <review URL>`, and returns precise fixes to Claude with `ready` or hands the issue to Russell with a merge recommendation, checks, unresolved threads, and exact PR/head.
4. Russell decides and merges. `Closes #N` closes the issue. A tag or publication is a separate founder action.

## Stories safeguards

Stories are append-only; events are immutable and deterministic. Public models, event shapes, serialization, and published API/package contracts are long-lived. For a proposed change to any of them, CJ identifies compatibility and downstream effects and routes the decision to Russell **before implementation or merge**. Follow `AGENTS.md` and `CODING_GUIDELINES.md`.

`task verify` is the merge gate: it builds `src/stories.sln`, runs the .NET tests, runs `tests/PowerShell.Test` for the binary PowerShell module, and runs `tests/cj-wake` and `tests/devon-wake` for the wake routing decisions. CI checks Debug and Release. Do not treat `dotnet test` alone as complete verification. For behavior changes, add deterministic tests as required by `AGENTS.md`.

No agent pushes `main`, creates or pushes `v*` or `psmodule-v*` tags, runs `task release`, publishes packages or the PowerShell module, or runs `task publish` for the API image. NuGet packages and the PowerShell module have separate tag-triggered release paths; a normal PR merge builds and tests without publishing. Russell controls tags, releases, and image publication. Do not change release workflows or credentials as incidental work.

## Rollout

First merge this policy and the CJ wake workflow after review. Configure the existing shared receiver's repo allowlist and `CJ_WAKE_SECRET` for Stories without exposing the secret. Test a harmless `owner:cj` label handoff and signed issue comment with exactly one Ack each, including duplicate/self-trigger suppression. Stage Stories in `operating-loop/config/dispatcher.json` as `enabled: false`. Then review a separate MIKE enablement change: preflight, disable the single task, wait for Claim: none, install the enabled config, and queue one harmless Claude issue. Treat Stories as generally available only after that end-to-end pilot passes. Keep Plai and Data enabled, and Digihouse disabled. See [operating-loop #8](https://github.com/BigRedProf/operating-loop/issues/8).
