# Contributing to project-bo4-linux

Thanks for your interest in contributing to this project!

## Reporting Bugs
Before opening a GitHub Issue, please run repair and diagnostics once:

```bash
./scripts/Setup.sh --repair
./scripts/Setup.sh --diagnostics
```

If the problem still occurs, follow the instructions and log checklist in [bug-report.md](.github/ISSUE_TEMPLATE/bug-report.md) when creating your issue.

## Suggesting Enhancements
Feel free to open a GitHub Issue to suggest new features, Proton workarounds, or script improvements.

## Submitting Pull Requests
1. Fork the repository and create a new branch for your changes.
2. Test your changes locally with `umu-run` (or your Wine fallback) and Proton.
3. Keep changes focused and explain clearly what you changed and why.
4. Open a pull request.
