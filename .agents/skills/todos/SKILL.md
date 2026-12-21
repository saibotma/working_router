---
name: todos
description: Use this skill when adding, updating, or deleting todos.
---

- Always create an issue for new todos in the repository's issue tracker,
  following `issues`, and link the issue in the todo.

## Upstream Workarounds

A workaround is code or dependency configuration that avoids a bug or gap in a
dependency, or that builds functionality a dependency already provides or
arguably should provide, and that you intend to remove or replace later because
keeping it carries real maintenance cost, upgrade risk, or a meaningful
limitation. A dependency is anything the repository builds on: a language,
framework, library, package, platform, tool, or external service that it uses.
Every dependency override is a workaround too, and so are git dependencies,
version pins, and patched or vendored copies of a dependency that serve such a
purpose.

The following are not workarounds—explain why in an ordinary comment when
helpful, and do not open an issue, draft an upstream issue, or add a todo marker
for them:

- Defense-in-depth or hardening that stays sensible or costs nothing to keep
  even if upstream changes, such as stripping unused headers at a reverse proxy.
- Normal integration or operational code within a dependency's documented
  design, such as restarting a service when non-reloadable settings change.
- Trivial, zero-maintenance glue that would not justify a follow-up PR on its
  own just to remove it.
- Functionality that only a library or other option the repository does not use
  provides, or arguably should. Before building it yourself, check whether an
  established option provides it. When one does, propose adopting it; adopting a
  library or technology the repository does not use yet is a decision for a
  human, as `change-risk` describes.

Workarounds tend to stay long after upstream fixed the cause, so route them to
an upstream fix, or to the dependency's capability once it exists. Before
committing a workaround:

1. Check whether an existing capability of a dependency, also in a newer
   version, makes the custom code unnecessary. When one does, use it instead of
   the workaround. Keep the workaround only when moving to the capability would
   materially expand the requested work, and continue with step 4. Otherwise,
   check whether fixing it upstream, or in a fork the repository already
   maintains, would be better than the workaround.
2. Search the dependency's issue tracker and pull requests for an issue, pull
   request, or feature request that covers the problem.
3. When none exists, draft one only if filing it upstream is worth a human's
   time: a concrete bug or meaningful missing capability—not intentional
   upstream design or a marginal edge case—where an upstream fix would remove
   real maintenance burden, upgrade risk, or a real limitation, and the
   dependency accepts public reports. Follow the `github-issue-writing` skill
   and attach the draft as a Markdown file to the workaround's issue. When the
   tracker cannot hold Markdown files, put the draft in a collapsed section at
   the end of the issue's description instead. Do not post it; a human posts it,
   because public issues are outward-facing. Posting it is not a merge
   condition; the PR description lists it under **To-dos**, as the
   `pr-description` skill describes. When filing upstream is not warranted, skip
   the draft and do not add a PR to-do to post one.
4. Mark the workaround with a todo in the comment syntax of its file, including
   dependency manifests. While upstream has yet to fix or release the cause,
   use:

   ```text
   TODO(<person who requested the change>): Remove once <upstream issue or PR URL> is fixed or released. <issue URL>
   ```

   When a released version of a dependency already provides the replacement,
   use:

   ```text
   TODO(<person who requested the change>): Replace with <capability> from <dependency> <version>. <issue URL>
   ```

   When no upstream issue exists and filing one is not warranted (for example, a
   temporary pin or workaround for intentional upstream behavior or a service
   without a public tracker), state the removal condition directly instead of an
   upstream URL:

   ```text
   TODO(<person who requested the change>): Remove once <removal condition>. <issue URL>
   ```

   The issue follows the rule above; for the second form, it tracks moving to
   the capability. When an upstream issue is warranted and none exists yet,
   write "upstream issue pending" instead of the upstream URL; the issue then
   holds the draft. When the file's format has no comments, such as JSON, put
   the todo in the closest file that can hold one, such as a README next to it,
   and name the workaround's file and entry in it.

The `review` skill's `upstream_reviewer` checks this work.
