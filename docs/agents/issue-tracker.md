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

Put the closing keyword in the PR body. For a normal PR into `main`, write one exact, standalone line per issue, outside lists, quotations, code blocks and HTML comments:

```text
Closes #123
Closes #456
```

Do not write `Closes #123, #456`: [GitHub requires the full closing expression for each issue](https://docs.github.com/en/issues/tracking-your-work-with-issues/using-issues/linking-a-pull-request-to-an-issue#linking-a-pull-request-to-an-issue-using-a-keyword). GitHub closes linked issues when the PR merges into the default branch (`main`). It also supports other keywords and manual sidebar links, but those do not replace the repository’s required PR-body format. Check the linked issue in the PR if in doubt. Release PRs do not require an issue. Do not manually close issues that a PR is about to close.

Until `develop` is retired, its legacy workflow still closes issues on merge and accepts the old list syntax; use the standalone format for new PRs so they work with either target. A merge into non-default `develop` does not natively close issues; the legacy job may not be able to close issues for forks with a read-only GitHub token.

## Frontier

An issue is ready to grab when it is open, labelled `ready-for-agent`, and every issue in its `Blocked by` section is closed. Lowest number first.

## `.scratch/`

`.scratch/` holds the pre-migration markdown issues (`zouzou-v1`, `zouzou-v3`) and design research. Treat it as read-only history. New work does not go there.
