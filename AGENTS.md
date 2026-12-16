# Agent instructions

Read [CONTRIBUTING.md](CONTRIBUTING.md) and the [README](README.md) before changing a chart. The rules most often missed:

- Commit messages are Conventional Commits scoped to the chart (`feat(firecell-du): ...`). Do not change `version` in `Chart.yaml`; release-please does that.
- Commit lines (header, body, footer) are at most 100 characters; wrap the body. Run the commitlint command in CONTRIBUTING.md before pushing.
- Do not check image tags in templates to allow or refuse a feature. Write the minimum image in the `values.yaml` comment instead.
- A chart change that needs a newer image stays a draft PR until that image is the chart's default on `main` (Renovate bumps it). Do not merge it on a "merge with or after X" condition.
- New values default to unset or off, so an existing install renders the same.
