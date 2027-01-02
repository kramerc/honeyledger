---
name: sweep-pr
description: Run the bounded review sweep on a pull request — gates, one concurrent Copilot + Codex round, adjudicate every finding in the ledger comment, fix in one batch, verify the delta locally, stop by rule. Use when asked to sweep a PR, or when a brief or handoff calls for a review sweep; not for every PR that is opened or pushed.
# The keys below are read by Claude Code and ignored by other agents.
argument-hint: <pr-number>
allowed-tools: Bash(bin/sweep-pr:*) Bash(gh pr:*) Bash(gh api:*) Bash(git:*) Bash(bin/rails test:*) Bash(bin/rubocop:*) Bash(bin/brakeman:*) Bash(bin/bundler-audit:*) Bash(bin/importmap:*) Read Edit Write Agent
---

# Review sweep for one pull request

This skill takes one optional argument, the pull request number, written as `N` below. Without it, `bin/sweep-pr` uses the pull request for the branch checked out where the script lives, so drop `N` from every command below and sweep that PR. It is the same procedure for every agent (Claude Code, Codex, Copilot): the canonical copy lives at `.agents/skills/sweep-pr/SKILL.md` and the copies under `.claude/skills/` and `.github/skills/` are links to it.

Bot reviews are nondeterministic: Copilot keeps finding new things and Codex may say "clean" on the same commit. This procedure bounds the loop. The rules live in `AGENTS.md` under "Review sweep"; `bin/sweep-pr` does the GitHub side deterministically. The only state is the PR's single ledger comment (starts with `<!-- sweep-ledger -->`), so rerunning this procedure after a partial sweep resumes where it stopped.

Every `bin/sweep-pr` subcommand is safe to rerun. Only `request` and `ledger --write` post to GitHub, and neither ever duplicates a request or a comment.

## 1. Resume

```
bin/sweep-pr status N
bin/sweep-pr ledger N
```

Work in a checkout of the PR branch at the PR head with a clean tree — `status` warns when a worktree is behind, ahead, or dirty. If the base branch is not `main`, this is a stacked child: run the gates, then check the parent with `bin/sweep-pr status <parent>` and continue only once the parent reports its stop conditions met. When every PR in the stack is met it can be merged as one unit from GitHub's stack view; merging the parent alone is also fine, in which case retarget the child to `main` first (see "Stacked PRs" in `AGENTS.md`).

## 2. Gates

While the PR is a draft, run all six and fix until they pass. Commit and plain-push fixes; never amend.

```
bin/rails test
bin/rails test:system
bin/rubocop
bin/brakeman --no-pager
bin/bundler-audit check --update
bin/importmap audit
```

**Markdown-only changes skip the gates.** When every file the PR changes is Markdown (`git diff --name-only --no-renames origin/main...HEAD` lists nothing but `*.md`; `--no-renames` keeps a file renamed to `.md` from hiding its old, non-Markdown path), the tests and scans cannot be affected, so go straight to `gh pr ready N`. Any other file in the diff (views, stylesheets, Ruby, JavaScript, config, a skill's script) means running all six. GitHub CI still runs on the PR either way.

When green and the PR is still a draft: `gh pr ready N`. That alone triggers Copilot and Codex, so it *is* round one — do not also request.

**A failing `scan_ruby`** (Brakeman or bundler-audit, locally or on GitHub, at any step of the sweep) follows "Failing scan_ruby" in `AGENTS.md`: unless this PR caused it, start the fix in its own PR now and carry on with the sweep. It does not hold up `gh pr ready N` or the review rounds, only the final stop condition.

## 3. One concurrent request

```
bin/sweep-pr request N
```

It skips any bot that has already reviewed the head or has a request pending, and refuses to start a third round without `--force`. Then poll `bin/sweep-pr status N` about every two minutes for up to fifteen minutes until both bots are done for the head. If `status` reports the Codex request as dropped, run `request` once more. Never hand-post `@codex review` or the Copilot request.

## 4. Collect

```
bin/sweep-pr findings N > tmp/sweep-N.json
```

`tmp/` is gitignored. Each finding carries its `ledger_status` and any existing `replies`, so already-adjudicated and already-answered items are visible. Copilot's suppressed comments (low confidence, review-body only) are included — they have no thread and the ledger is their only record.

## 5. Adjudicate every open finding

Decide each one, in a ledger file (`tmp/sweep-N-ledger.json`, the shape `bin/sweep-pr ledger N` prints — start from that output so no existing entry is dropped):

- **rejected** with a `note`: a Known Design Decision from `AGENTS.md` (name it), or a trade-off deliberately declined — state cost versus cost.
- **duplicate** with `duplicate_of`: the same underlying issue already in the ledger under another id (earliest id wins).
- **deferred** with a `note`: valid but outside this PR; name the issue number in the note as "issue 123" (never a bare `#`) or say one should be filed.
- **accepted**: everything else. Suppressed findings are judged on merit; low confidence is not low severity.

Write the ledger *before* touching code so partial progress survives a crash:

```
bin/sweep-pr ledger N --write tmp/sweep-N-ledger.json
```

Findings you leave out are added as `open`; entries that do not justify their status, or that drop an entry the ledger already holds, are refused.

## 6. Fix accepted findings in one batch

One commit, or a few cohesive ones, with a regression test for each fix where one is possible. Plain push. Then update the ledger: `accepted` → `fixed` with `fixed_in` set to the bare commit SHA.

## 7. Tests

Targeted test files first, then all six gates from step 2. If the fix commits change only Markdown, skip this step: run the step 2 check over the fix range, `git diff --name-only --no-renames <reviewed-head>..HEAD`, keeping `--no-renames`.

## 8. Verify the fix delta locally

Skip this step when no commit has landed since the head the bots reviewed (no findings, or every one rejected, deferred, or duplicate): there is no delta, and `status` reports the verification as not needed. Do not record a self-referential verification.

Otherwise, review only the diff from the head the bots reviewed (shown by `status`) to the new head, in a fresh context that has not seen the fix being written: a subagent where the tool offers one, otherwise a new session given only that diff. Ask for regressions and half-done fixes. Fold anything it finds back through step 5 and one small follow-up commit; if it needs more than that, treat it as a new round or hand it to the user. Record the result in the ledger as `verification: { base, head, result, note }` (the result must be `clean` for the sweep to finish) and write it. Do not request a bot for the delta.

## 9. Replies

For each **inline** finding whose `replies` has no maintainer entry, reply in its thread once, one-way, following the `AGENTS.md` GitHub Interaction rules: fixed → `Fixed in <sha>. <what changed, which test covers it>`; rejected, deferred, or duplicate → open with the attribution line ("Written by <your agent name>, the agent that authored this PR."), give the cost-versus-cost, and offer to implement the alternative.

```
gh api -X POST repos/{owner}/{repo}/pulls/N/comments/<comment_id>/replies -F body=@tmp/reply.md
```

Suppressed findings have no thread; the ledger row is their adjudication. Never post a second summary comment.

## 10. Close out

Final `bin/sweep-pr ledger N --write …`, then `bin/sweep-pr status N`.

- **Stop** when it reports the stop conditions met: every finding terminal, CI green on the head, delta verified clean at the head, or no delta because the head is the one the bots reviewed.
- **Only `scan_ruby` is failing, and not because of this PR**: do not start round two for it. Report the PR that carries the fix. Once that is merged, run `git fetch origin main`, merge `origin/main` into this branch, push, verify the delta (step 8), and run `status` again.
- **Round two, once**: if not met, fewer than two rounds have run, and round one produced at least one accepted finding, go back to step 3. Never a third round.
- **Otherwise** list what remains for the user to adjudicate and stop. Anything a bot surfaces after the limit — a manual re-review, a late comment — is handled the same way: adjudicate in the ledger with the user, do not restart the loop.

A bot's "clean" is evidence, not certification. Copilot is the primary defect finder for Rails changes and Codex is independent coverage; they do not have to agree.

Report to the user: counts by status, the deferred list, the verification result, and anything that needs their call.
