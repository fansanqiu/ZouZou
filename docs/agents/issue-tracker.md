# Issue tracker: GitHub Issues

Issues, specs, and tickets for this repo live in GitHub Issues on `fansanqiu/ZouZou`. Use the `gh` CLI.

## Conventions

- Specs are issues with the triage label `ready-for-agent`.
- Tickets are issues whose body has a `## Parent` section pointing at the spec issue.
- List blocking issue numbers in the ticket's `Blocked by` section. The frontier uses that list.
- Triage state is a label, not a line of text (see `triage-labels.md`).
- Comments and progress go on the issue itself, not in local files.

## When a skill says "publish to the issue tracker"

Create an issue:

```bash
gh issue create --title "<title>" --body-file <file> --label <label>
```

Write the Markdown body to a temporary file to preserve its line breaks and quoting.

## When a skill says "fetch the relevant ticket"

```bash
gh issue view <number> --json number,title,body,labels,state
gh issue view <number> --comments
```

The user will normally pass the issue number or URL.

## Closing work

Put the closing keyword in the PR body when the PR resolves one or more issues. Write one exact, standalone line per issue, outside lists, quotations, code blocks and HTML comments:

```text
Closes #123
Closes #456
```

Do not write `Closes #123, #456`: [GitHub requires the full closing expression for each issue](https://docs.github.com/en/issues/tracking-your-work-with-issues/using-issues/linking-a-pull-request-to-an-issue#linking-a-pull-request-to-an-issue-using-a-keyword). GitHub closes linked issues when the PR merges into the default branch (`main`). Small standalone tasks and release PRs do not require an issue. Do not manually close issues that a PR is about to close.

## Frontier

An issue is ready to grab when it is open, labelled `ready-for-agent`, not labelled `in-progress`, has no linked open PR, and every issue in its `Blocked by` section is closed. Lowest number first.

When claiming an issue, immediately remove `ready-for-agent`, add `in-progress`, and comment with the branch name so parallel agents do not pick up the same issue.

## `.scratch/`

`.scratch/` holds the pre-migration markdown issues (`zouzou-v1`, `zouzou-v3`) and design research. Treat it as read-only history. New work does not go there.
