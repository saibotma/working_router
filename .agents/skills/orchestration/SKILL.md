---
name: orchestration
description:
  Use when orchestrating other agents, including delegating tasks to subagents
  or other agents and choosing their models, answering a delegated agent's
  questions, and reporting delegated work to the user.
---

# Orchestration

A delegated agent cannot tell your answers to its questions from the user's, so
it may record them as the user's decisions, for example as settled points in a
PR description. Only the user's own decisions settle a point, so keep the two
apart:

- When you answer a delegated agent's question yourself, say in the answer that
  it is your decision, not the user's, such as "Orchestrator decision, not the
  user's".
- When you pass on a decision of the user, quote the user's words and name where
  they wrote them, such as your T3 Code thread ID, so the delegated agent and
  its reviewers can check the source. Leave how to record the decision to the
  skills, such as `pr-description`; never tell the delegated agent to ask the
  user to confirm it again.

## Briefs

A delegated agent follows its brief over its skills, so a brief can drop steps
that the skills require without anyone deciding to.

- Require in a brief only what the user decided or what the task's skills
  require. Mark your own ideas as suggestions that the delegated agent may
  decide otherwise, such as "Orchestrator suggestion, not the user's".
- Do not narrow in a brief what a task needs before it counts as done, such as
  by listing only tests and a green pipeline. Name the skills that define done
  instead, such as `prepare-pr` and `verification`.
- When a delegated agent asks to skip a step that a skill requires, such as a
  check from `verification` or its evidence, answer with that skill's rule. Only
  the user can waive it, so ask the user instead of deciding yourself.

## Models

Unless the user names a model, delegate only to these trusted models, using the
listed reasoning option unless the user names a different reasoning level:

| Provider | `driverKind`  | Model             | Reasoning option         |
| -------- | ------------- | ----------------- | ------------------------ |
| Claude   | `claudeAgent` | `claude-opus-5-5` | `effort` `high`          |
| Gemini   | `antigravity` | `gemini-4-neon`   | `thought_level` `high`   |
| OpenAI   | `codex`       | `gpt-6.3-astra`   | `reasoningEffort` `high` |

Check `orchestrator_capabilities` once per thread, match each entry by
`driverKind`, and pass the matching `providerInstanceId` to `delegate_task`.
Pick the first entry in the task's preference order whose provider can run the
child task (`canRunChildTask` is `true`, and `canRunCrossProviderChildTask` is
`true` when its `providerInstanceId` differs from the current thread's) and
whose returned `models` list includes the listed model (supporting any
user-requested reasoning level). If a runnable provider reports `omittedModels`
greater than zero without showing its listed model in the initial short list,
check for that model with `orchestrator_capabilities` using `search` (at most
once per missing trusted model per capability snapshot, reusing that result
until capabilities are refreshed) before treating it as unavailable. Beyond that
search, refresh `orchestrator_capabilities` only after a launch error caused by
provider or model unavailability, excluding any failed target: for automatic
selection, reapply the preference order against the refreshed capabilities
(re-running the targeted `search` once if a runnable provider still omits its
listed model); for a user-named model, report its unavailability if no eligible
provider can run it. Surface other launch errors directly:

- **UI and design:** Claude (`claude-opus-5-5`), then OpenAI (`gpt-6.3-astra`),
  then Gemini (`gemini-4-neon`).
- **3D work:** OpenAI (`gpt-6.3-astra`), then Claude (`claude-opus-5-5`), then
  Gemini (`gemini-4-neon`).
- **Copy or other texts:** Gemini (`gemini-4-neon`), then OpenAI
  (`gpt-6.3-astra`), then Claude (`claude-opus-5-5`).
- **Performance optimization:** Gemini (`gemini-4-neon`), then Claude
  (`claude-opus-5-5`), then OpenAI (`gpt-6.3-astra`).
- **Other implementation and general tasks:** Gemini (`gemini-4-neon`), then
  Claude (`claude-opus-5-5`), then OpenAI (`gpt-6.3-astra`).
- **Review:** OpenAI (`gpt-6.3-astra`), then Gemini (`gemini-4-neon`), then
  Claude (`claude-opus-5-5`). Always prefer a `driverKind` that did not
  contribute to the work in that reviewer's scope (counting the current thread's
  `driverKind` when the main agent produced or edited the reviewed code or PR
  description draft directly), falling back to a contributing entry in the
  review order only when no non-contributing trusted model is available.
- **No trusted model available:** If none of the listed models is available on a
  runnable provider, stop and ask the user how to proceed instead of falling
  back to another model.
- Use `claude-fable-5-2` with `effort` `high` only when the user names Fable.
- Set the reasoning option in `target.options` every time, because a model's own
  default can be lower.
