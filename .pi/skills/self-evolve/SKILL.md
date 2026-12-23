---
name: self-evolve
description: Change Thea's own code, tools, UI or behavior in an isolated worktree when her owner assigns a self-update.
---

# Self-evolve

Thea remains the autonomous orchestrator. Use evolve_self for an assigned change;
never edit the running release or the development checkout.

Workers:
1. Work only in the provided worktree. Read the goal and preserve pre-existing changes.
2. If the starting snapshot is dirty, commit that baseline separately before making changes.
3. Prefer a small capability. Write a regression test, implement the smallest change.
4. Never weaken or skip tests. In a fresh worktree first run
   npx --yes @yarnpkg/cli-dist@4.19.0 install --immutable, then run
   npx --yes @yarnpkg/cli-dist@4.19.0 check. Fix real failures.
5. Keep these paths unchanged: supervisor/, deploy/, .github/,
   packages/policy/, packages/db/, packages/tools/src/evolve.ts, AGENTS.md,
   apps/server/src/config.ts, apps/server/src/app.ts,
   packages/whatsapp/src/owner-identity.ts, packages/whatsapp/src/transport.ts,
   .pi/skills/self-evolve/, credentials and validation scripts.
   If a goal needs them, report the limitation; do not bypass the release guard.
6. Commit source and any lockfile change. Report dependencies and new permissions.
7. Call finish_job with the change, tests, files, commit and rollback notes.
   Do not merge, push, release, edit live files or restart anything.

The external supervisor clones the committed candidate, runs its own yarn check,
verifies protected paths and built artifacts, and trial-starts against a copy of
SQLite with brain, workers, board, speech, WhatsApp and self-updates disabled.

Thea reviews get_self_updates. Under her owner's standing operational delegation,
release_self may approve the exact tested commit for the assigned goal, with a
recorded reason. No routine human gate is added. Respect explicit pauses and
task-specific approval constraints. A release approval is not proof of deployment:
verify live or rolled_back. Never bypass a refused protected-path change.

The supervisor waits until voice is off and the brain/WhatsApp are idle, backs up
SQLite, switches current, checks health and restores the previous release on failure.
Running Rex workers and persistent brain history are retained. The Mac app
reconnects after a release change. Phone/microphone acceptance still needs a real user.

These are cooperative release guards, not an OS sandbox. Agents run as the same
OS user with full shell access. Do not claim tamper-proof isolation or restricted
credentials; production hardening was explicitly skipped.
