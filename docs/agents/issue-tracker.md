# Issue tracker: GitHub Issues

Issues, specs, and tickets for this repo live in GitHub Issues on `fansanqiu/ZouZou`. Use the `gh` CLI.

## Conventions

- Specs are issues with the triage label `ready-for-agent`.
- Tickets are issues whose body has a `## Parent` section pointing at the spec issue.
- Blocking relationships use a `Blocked by` section listing the blocking issue numbers. The repo has no native issue dependencies, so this stays prose.
- Triage state is a label, not a line of text (see `triage-labels.md`).
- Comments and progress go on the issue itself, not in local files.

## When a skill says "publish to the issue tracker"

Create an issue:

```bash
gh issue create --title "<title>" --body-file <file> --label <label>
```

Write the body to a temp file first; `--body` with a long markdown string breaks on quoting.

## When a skill says "fetch the relevant ticket"

```bash
gh issue view <number> --json number,title,body,labels,state
gh issue view <number> --comments
```

The user will normally pass the issue number or URL.

## Closing work

A PR into `develop` closes its issues when its body contains a line that starts with `Closes #N`; several at once work as `Closes #1, #2`. The keyword must be the first thing on its line (a leading `-` or `*` is fine) — mid-sentence mentions are ignored, so quoting the syntax inside prose or a code span is safe. GitHub's native auto-close only fires on merges into the default branch, so the `close-linked-issues` job in `on-pr-merge.yml` does it for `develop`. Never close an issue by hand if a PR is about to land — let the PR do it.

Link the issue **in the PR body**. Linking it from the sidebar does not count: `closingIssuesReferences` returns nothing for PRs targeting `develop`, because that field encodes the default-branch-only rule. The policy check parses the body text for the same reason.

## Frontier

An issue is ready to grab when it is open, labelled `ready-for-agent`, and every issue in its `Blocked by` section is closed. Lowest number first.

## `.scratch/`

`.scratch/` holds the pre-migration markdown issues (`zouzou-v1`, `zouzou-v3`) and design research. Treat it as read-only history. New work does not go there.
