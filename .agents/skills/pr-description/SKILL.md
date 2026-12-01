---
name: pr-description
description:
  Use whenever creating, updating, or reviewing a PR/MR title or description,
  and after pushing changes to a branch with an open PR/MR.
---

# PR Description

Check the existing title and description against the resulting net diff. Update
stale or incomplete metadata; leave already accurate metadata unchanged. Write
the title, description, and risk label to the PR only after the
[review loop](#review-loop) passes.

The reviewer agreed to the plan but may return to the PR days later. When the PR
implements an issue, the issue is the spec: the reviewer agreed to it, and the
`review` skill's intent reviewer has checked the changes against it. Beyond a
short TL;DR that brings the reviewer back into context, never restate the spec.
Write only what the author knows and the reviewer cannot get from the issue: the
merge risk, what needs a human, and evidence that the critical behavior works.
Keep every section and item as short as its content allows, so a human can read
and reason about it quickly.

Preserve manually authored context and useful existing structure. Add or update
equivalent sections instead of replacing the whole description. Remove stale
claims.

## Net Result

Describe the net result of comparing the source branch's current `HEAD` with the
PR's current target branch. Treat the title and description as a snapshot of the
changes that would be merged now, not as a chronology of commits, review cycles,
or agent actions. Re-evaluate that comparison after every change and rewrite
existing claims instead of appending progress updates.

Describe remaining behavior directly; never present branch-local actions such as
"fixed," "reverted," "restored," or "changed again" as PR changes. If the branch
introduced a change and later fully reverted it, omit it. If it was only partly
reverted, describe only the resulting behavior. Mention a discarded approach
only when it materially explains the final implementation or a remaining risk,
and clearly identify it as discarded.

## Structure

Give each visible section a `###` heading with its name, in this order. Omit a
section when it would be empty. Do not write `None` placeholders.

### Visible part

- **TL;DR:** two or three plain sentences on what changes for whom, written for
  a reviewer who has forgotten the plan, not as a summary of the diff. Without
  an issue, also say why, and add a short before/after table only when concrete
  cases explain the change better than prose.
- **Spec:** a link to the issue the PR implements, such as
  `[APL-123](<issue URL>)`. Omit it without an issue.
- **Demo:** for a change that users can see or use, a few captioned screenshots
  or one short recording from `verification`, in its default UI setup, that show
  what changed as a user experiences it, so the reviewer gets a feel for it
  without running the branch, even when nothing about it needs a human. For
  changed existing UI and for bug fixes, show before and after side by side in a
  table. Leave out captures that a 🟡 Look item shows.
- **Risk:** the main reason for the [risk class](#risk-class) in one line. Then:
  - `#### Reach`: who and what the change affects in production, such as every
    customer, a background integration, or only new endpoints that nothing calls
    yet, in one line or one short bullet per area. Name only areas whose
    behavior changes and how far the change reaches there, not what changes in
    detail; never add a bullet for what stays unchanged, such as everyone else,
    or for shared code whose new behavior only listed areas use;
  - `#### What could go wrong`: the key ways the change could fail in production
    even after the human checks, most likely first, one bullet each with the
    failure as a short bold label and how someone would notice it, such as an
    error report or a support request, or that it stays silent, such as wrong
    data;
  - `#### Revert`: whether reverting the PR fully undoes it, for whatever reason
    it is reverted. Write `A revert undoes everything.` when it does. Otherwise,
    list what a revert leaves behind, such as migrated or written data, sent
    messages, released app versions, or consumers that adopted a contract, and
    what to do about each.

  The class itself is the PR's [risk label](#risk-label).

- **Needs your attention:** every item that needs a human, phrased so they can
  confirm or reject it, as a task list item, `- [ ]`, under `#### 🟡 Decide`, as
  a question the description alone answers, `#### 🟡 Look`, with the captures to
  judge and the question about them, `#### 🟡 Try`, with what to try, where, and
  why the agent could not, `#### 🔴 Review`, with the files to read and what to
  check there, and `#### 🔴 Code owner review`, as
  [Code Owner Review](#code-owner-review) describes. Every item keeps its
  checkbox, and only a human's tick marks it done; never mark an item as decided
  in its text. Under 🟡 Decide, list the open decisions first, then the
  decisions an orchestrating agent made under `##### Orchestrator decided`, each
  naming where it decided, such as a T3 Code thread ID, or quoting the decision
  when no such reference exists. Under 🔴 Review, group the items under `#####`
  headings that say why they need review, in this order, and omit empty groups:
  `Agent decided`, `Not testable`, and `Open finding`; [Sorting](#sorting) gives
  each item's group. Each item is one decision or check and names a concrete
  failure; never group several under one item, and use plain sub-bullets only
  for an item's file links and its [proof line](#item-proof). Renames, comments,
  and deleted dead code are not items. For a deviation or decision, state what
  was specified or open, what the PR does, the rejected alternative, and why;
  when it changes how components or systems interact, add a Mermaid diagram.
  Omit the section when nothing needs a human.

  Link only the files where the decision or risk lives, not code that implements
  it under a targeted test. Link each to its place in the PR's diff, as the
  forge skill's `Diff Links` describes, named by its file name, followed by only
  the changed lines that matter in the new file, such as
  `[DeleteCourse.kt](<diff link>) lines 42–58`.

- **To-dos:** actions outside the repository that the agent must leave to a
  human, such as setting, renaming, or deleting an environment variable or
  secret, configuring an external service, applying an infrastructure change by
  hand, or posting an upstream issue drafted under the `todos` skill. Write each
  as a task list item, `- [ ]`, with what to do, where, and a link to the draft
  or setting when one exists. Start a to-do the merged change fails or
  misbehaves without, such as a required production secret, with
  `**Before merging:**`, and one that must wait for the deployment, such as
  deleting a replaced variable, with `**After merging:**`. Keep existing ticks.
  A to-do before merging makes the [risk class](#risk-class) at least 🟡 Yellow;
  other to-dos do not change it.

Beyond the TL;DR, do not add a change summary, a file-by-file review guide, a
before/after table of planned behavior, or an implementation walkthrough. The
issue covers the plan, the reviewer reads only the files named under 🔴 Review
and 🔴 Code owner review, and an agent can explain the code on demand.

### Collapsed part

Put the remaining sections inside one `<details>` block with
`<summary>Details</summary>`. Leave a blank line after the summary so the forge
renders the Markdown inside. Omit the block when all its sections are empty.

- **Decided:** the 🟡 Decide items the user accepted by ticking them, and the
  points the user decided in their own words during the PR's work, such as by
  approving an agent's proposal, one line each with the decision, so later
  readers still see what was decided and why. For a decision in words, quote the
  user and name where they wrote it, such as a T3 Code thread ID. Write them as
  plain list items without a checkbox, because nothing is left to tick.
- **Agent decisions:** the material decisions the agent made that
  [Sorting](#sorting) gives no item, one line each with the decision, the
  rejected alternative, and why, as plain list items without a checkbox. A
  reader who disagrees can still raise one, but nobody has to confirm them.
- **Proof:** evidence the reviewer cannot get from the diff or the pipeline that
  the changed behavior works, beyond the items' [proof lines](#item-proof), so a
  reader can check why the points without an item need no human:
  - the checks from `verification`, one line each with its result, what it
    covered, and where it ran, such as
    `Passed: a teacher archives a course and it leaves the list (web, phone width)`,
    with the captures that the Demo or an item does not already show, and the
    captures of the narrow setup with large text in one `<details>` block; an
    inconclusive check says what could not be observed and has a 🟡 Try item;
  - targeted tests for the critical case and the risks they prove, including a
    test for each rule of a settled point, mutation checks, manual or device
    checks, benchmarks, and production queries;
  - for a changed interface contract, how compatibility with its deployed
    consumers was established;
  - behavior that was not verified, with any substitute coverage.

  Omit routine checks that CI enforces or every PR passes, such as formatting,
  linting, static analysis, compilation, test-suite runs, agent review passes,
  and pipeline status. Cite a command only when it is needed to reproduce a
  non-obvious check. When there is nothing beyond routine checks, omit the
  section.

- **Problems encountered:** only material problems actually encountered during
  implementation, validation, or integration that revealed a defect or risk,
  forced a substantive change to the resulting implementation, or left an
  unresolved consequence. Include the diagnosis, resolution or workaround, and
  remaining impact. Do not include the pre-existing problem that motivated the
  PR or operational events such as target synchronization, branch management,
  instruction reloads, or routine tool or CI handling.
- **Limitations and follow-up:** known gaps, deferred work, and migration or
  rollout concerns. Repeat a limitation in **Needs your attention** only when
  the reviewer has to judge it before merging.

## Risk Class

The class says what a human has to do before merging and follows from **Needs
your attention** and the **To-dos**: a 🔴 Review item or a code owner entry
makes it 🔴 Red, 🟡 Decide, Look, or Try items or a to-do before merging alone
make it 🟡 Yellow, and otherwise it is 🟢 Green. A risk label on the issue is
only a planning hint; do not mention it in the description.

### Sorting

Sort every change, deviation, and decision by the first rule that applies. Judge
the concrete diff, because two changes of the same kind can carry very different
risk.

1. **Updates of installed skills:** no item and no
   [code owner entry](#code-owner-review), even when rule 5 would apply. The
   project trusts a skill's source once it installs from it: `agent-stack`
   reviews its changes itself, and the project accepted a third-party source
   when it installed it. This covers the installed copies that
   `.agents/skills.lock` records. Name the update in the TL;DR. The later rules
   still sort what the project decides itself, such as installing or removing a
   skill, a skill from a source the project did not use before, a deviation from
   the update procedure in the `agent-tooling` skill, and changes to the
   project's own files, such as skill extensions or `AGENTS.md`.
2. **Visible changes:** verified as the `verification` skill describes, then
   sorted by what remains for a human. Visible changes are UI, texts and
   translations, the content and look of messages to customers such as emails
   and notifications, the look of the website or documentation site, a client
   showing, hiding, or locking controls by permissions that the server enforces,
   and a consumer adopting an already deployed interface contract.
   - **Verified behavior,** such as a control that shows for one role and not
     another, or a text that appears where it should: no item; its check goes
     under **Proof**.
   - **How it looks or reads,** for new or changed UI, texts, and messages: 🟡
     Look, always, with the captures to judge it, because neither tests nor the
     agent can judge taste. Add the capture of the narrow setup with large text
     only where the agent chose a layout for that setup, such as wrapping or
     truncating a title.
   - **What the agent could not verify,** such as an inconclusive check, or how
     a gesture or animation feels: 🟡 Try, with what to try, where, and why the
     agent could not. The reason names a blocker that `verification` accepts in
     its `Judging` section. A check that the agent could run but did not is no
     Try item: run it, then sort its result.

   Behavior that a test can prove exactly, such as who receives a message, when,
   or whether it is sent, is not a visible change; the later rules sort it.

3. **Settled or unchanged, and proven:** no item, even when rule 5 would apply,
   such as permission and ownership checks the issue specifies or an API field
   the user named and typed. A point is settled when a human specified or
   decided it: the approved issue specifies it, or the user decided it
   explicitly, in a PR, an issue comment, or the conversation, or by ticking a
   🟡 Decide item. It is settled only as precisely as the human stated it: when
   the user asked for a due date field, its name, type, and nullability are
   still the agent's choice. Notes the agent adds to the issue itself settle
   nothing, and neither do an orchestrating agent's decisions: in a delegated
   task, the answers to your questions come from the delegating agent, not the
   user, unless they quote the user's words. It is proven when a targeted test
   proves each settled rule; name the tests under **Proof**. Behavior the PR
   keeps unchanged, such as code moved into a shared use case, is proven when
   existing tests that the PR does not weaken cover it; name them under
   **Proof** as well. When a settled rule lacks a test, write one. Only when a
   test is not reasonably possible, such as for delivery by an external system
   or platform behavior the test setup cannot reach, add a 🔴 Review item under
   `Not testable` for that rule, saying why. Changed agent instructions never
   get a `Not testable` item, because neither a test nor a human can show what
   agents will do with them. A settled rule that they state needs no item; name
   where it was settled under **Proof**. Write tests for the scripts and other
   tooling that skills ship with like for any other code.
4. **Open product decisions the description answers:** 🟡 Decide, such as
   leaving out a push notification the issue does not mention; under
   `Orchestrator decided` when an orchestrating agent made the decision.
5. **Unsettled decisions in risky areas:** 🔴 Review under `Agent decided`, for
   decisions in the `Contracts`, `Dependencies`, and `Sensitive changes` areas
   of the `change-risk` skill, such as the shape of an API that the agent chose.

   Ask only about the decision that puts the change into that area, not about
   every choice the agent made along the way. For changed agent instructions,
   ask whether the rule is right, such as whether its conditions are enough
   before an agent pushes, never whether agents will follow it. Add no item for:
   - details of an approach that a human settled, such as the syntax or error
     handling of a format the user approved;
   - choices whose wrong outcome is loud, such as an error or a failing test or
     pipeline, and that a follow-up PR fixes;
   - development tooling and CI internals, unless they handle secrets or weaken
     a check that guards merges or production.

   When unsure, add no item if a follow-up PR would fix a wrong choice at little
   cost before it does harm. List the material decisions that get no item under
   **Agent decisions** in the collapsed part.

   Before adding an item, prove what a test can prove, such as that a check
   agrees with the code it guards, and name the tests in the item's
   [proof line](#item-proof). The item then asks only what a human can judge
   from the description and the linked lines: whether the decision is right and
   whether the remaining risk is acceptable. Never ask the reviewer to verify by
   reading code what a test could show.

6. **Everything else:** no item, for example refactorings, test-only changes,
   documentation text, internal tooling, CI that only builds, tests, or checks
   the code, logging and metrics, and backend bug fixes that restore specified
   behavior under a regression test.

A `review` finding the author leaves unfixed becomes an item with its reason,
such as `Deferred to APL-123, accept?`, under 🟡 Decide when the description is
enough to judge it and under 🔴 Review in `Open finding` otherwise. A defect
that already exists on `main` and that the PR does not worsen gets one line
under **Risk** or **Limitations and follow-up** instead.

### Code Owner Review

List every change in the `Contracts` and `Dependencies` areas of the
`change-risk` skill under `#### 🔴 Code owner review`, whoever decided it and
even when [Sorting](#sorting) gives it no item. A revert does not undo a
contract change, and a dependency brings in code nobody in the project wrote, so
the code owner reviews their files even when a colleague settled the point,
because that decision can still be wrong.

Write one task list item, `- [ ]`, per change, starting with its kind as a short
bold label, such as `**Migration:**`, `**Contract:**`, `**Billing:**`, or
`**Dependency:**`, followed by its file links, as for items, and what it does in
one line, without a question:

- for a database schema change or migration, what happens to existing data and
  whether a revert undoes it;
- for an interface contract, what its consumers see change;
- for billing, what changes for whom;
- for a dependency, its name and `old → new`, `added`, or `removed`, a link to
  the release notes or changelog for exactly that version range, and its
  breaking or notable changes; for vendored code, what differs from upstream and
  why.

An item about the same change, such as an `Agent decided` one, asks its question
without repeating the entry's facts.

Also list every file the merge risk script reports, under the kind of change its
category backs up, and a changed `.merge-risk` itself. Fetch the PR's target
branch and run
`pnpm exec node .agents/skills/pr-description/scripts/merge-risk.mjs --base origin/<target branch>`
from the root of the PR's checkout, so stacked PRs are judged against their own
target. It reports the files that the project's optional `.merge-risk` lists, as
[Merge risk rules](references/merge-risk.md) describes, and a changed
`.merge-risk` itself. The file only backs up these areas for paths whose every
change belongs to one; a project without it relies on the areas alone.

### Ticks

A tick on a 🟡 Look, 🟡 Try, or 🔴 Review item or on a code owner entry records
only what a human has looked at, and a tick on a to-do only that a human did it;
neither changes the class. A tick on a 🟡 Decide item is the user's decision: it
settles the point, so move the item to **Decided** in the collapsed part,
without its checkbox, and the class follows from the remaining items. When the
user decides an item's point in their own words instead, such as by accepting it
or choosing another approach in the conversation, treat that like a tick and
record the decision under **Decided**. Never add or keep a 🟡 Decide item that
asks the user to confirm a point they already decided.

Read the live description right before writing it. Keep each unchanged Look,
Try, and Review item and code owner entry verbatim with its tick, write an item
unticked when its content other than its [proof line](#item-proof) or the files
behind it changed after it was ticked, and drop items that no longer apply. To
find those changes, end **Needs your attention** with
`<!-- checklist-revision: <sha> -->`, the source `HEAD` the checklist describes.

### Item Proof

Give each item whose question a test or a check answers in part one sub-bullet,
after its file links, with the strongest evidence for it, so the human sees it
next to the question:

- `Tested:` for tests and `Verified:` for checks from `verification`;
- what it covers in a few words, without counts, commands, or output;
- the test file, linked to its place in the PR's diff when the PR changes it,
  such as
  `Tested: upgrade and revert, in [lesson_adapter_test.dart](<diff link>)`, and
  otherwise to the file at the PR's head commit.

Keep it to one line, and put any further evidence under **Proof** in the
collapsed part. Write no line when nothing was tested or verified; a gap that a
human has to cover is its own 🟡 Try or 🔴 `Not testable` item.

When you test or verify more of an item's point later, such as after the user
asks whether it was tested, update its proof line in the live description in the
same turn instead of only answering in the conversation.

### Risk Label

Set exactly one label matching the class, `risk: green`, `risk: yellow`, or
`risk: red`, and remove the others, as the forge skill's `Labels` describes.
Update it whenever the class changes.

## Content Rules

- Write for a human who scans:
  - lead each section and item with its conclusion;
  - use a bulleted list for two or more parallel points instead of a paragraph;
  - keep one point per bullet, and start an item with a short bold label;
  - use short sentences and plain words, and name internal identifiers only when
    the reader needs them to find something.
- State every claim once, in the section where the reviewer needs it.
- Put each screenshot or recording next to the claim or item it supports, such
  as a 🟡 Decide option or a 🔴 Review risk, with a caption that says what it
  shows, and upload it as the forge skill's `Uploads` describes. Put more than a
  few captures for one area into a `<details>` block.
- Record concise conclusions, evidence, and rationale, not private scratch
  reasoning.
- When the PR implements an issue, take deviations and implementation-time
  decisions from the list declared during `review`, which the intent reviewer
  checked against the issue. Without an issue, take the material decisions. Sort
  each one the user did not settle like any other change, as
  [Risk Class](#risk-class) describes; a declared decision is not an item by
  itself.
- Update the description when a material decision is made, a meaningful problem
  is resolved or left open, validation changes, or scope changes.

## Review Loop

Every time you apply this skill, including when the metadata stays unchanged,
have `pr_description_reviewer` review the draft title, description, and risk
label before writing them to the PR. Run it like any reviewer, as the `review`
skill's Running Reviewers section describes. Pass it:

- the draft, and the PR's URL once the PR exists;
- the source and target branches with the exact head and base of the net diff;
- the issue's identifier, title, and current description, copied verbatim, when
  the PR implements one;
- the declared deviations and decisions and the findings left unfixed, from
  `review`;
- the evidence behind **Demo**, the items' proof lines, and **Proof**, such as
  test names and the verification record from `verification`;
- where the user or an orchestrating agent decided: references the reviewer can
  read itself, such as the T3 Code thread IDs of every conversation about this
  work, including the one that started or delegated it. Quote the user's
  decisions only when no such reference exists.

Do not pass arguments for why the draft is right. Treat findings as hypotheses:
check each against the diff and the user's decisions, fix the verified ones, and
return the evidence for a rejected one to a new task of the reviewer. If
disagreement remains, ask the user.

Review the draft again after every change until the reviewer returns `PASS`,
each round in a new task. Tell the reviewer whether the round is a full or a
scoped review:

- **Full review:** the first round, and every round after the net diff's head or
  base changed. The reviewer checks the whole draft and reports findings of
  every severity.
- **Scoped review:** a round after only the draft changed. Also pass the
  previous draft, the reviewer's earlier findings, and how each was resolved.
  The reviewer judges only the changed text and reports only P0 and P1 findings.

When neither the net diff nor the draft changed since the reviewer last returned
`PASS`, reuse that result instead of starting a round.
