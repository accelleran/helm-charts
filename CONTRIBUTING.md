# Contributing

See the [README](README.md) for the chart lifecycle, releases and repository scripts.

## Commits and versions

Commit messages follow [Conventional Commits](https://www.conventionalcommits.org/), scoped to the chart (`feat(firecell-du): ...`).
The repository only allows rebase merging, so every commit lands on `main` as written; the PR title is linted but never reaches `main`.
CI lints every commit and the PR title with commitlint's default rules ([`@commitlint/config-conventional`](https://github.com/conventional-changelog/commitlint/tree/master/@commitlint/config-conventional)), the ones most often missed:

- every line of the header, body and footer is at most 100 characters: wrap the body, do not write it as one long line
- the type is one of `build`, `chore`, `ci`, `docs`, `feat`, `fix`, `perf`, `refactor`, `revert`, `style` or `test`
- the subject does not start with a capital letter and does not end with a period

Run the same check on your branch before pushing:

```sh
npx --yes -p @commitlint/cli -p @commitlint/config-conventional -- \
  commitlint --extends @commitlint/config-conventional --from origin/main --to HEAD
```

release-please derives the chart version from the commits:

| Commit | Example | Below 1.0.0 | From 1.0.0 |
| --- | --- | --- | --- |
| `fix(<chart>): ...` | bug fix, Renovate image bump | patch | patch |
| `feat(<chart>): ...` | new value or feature | patch | minor |
| `!` after the type: `feat(<chart>)!: ...` | drops support for older images, removes or renames a value, changes behavior on upgrade | minor | major |

Mark the commit that makes the breaking change; marking only the PR title changes nothing.
When there are upgrade steps, also give that commit a `BREAKING CHANGE:` footer that states them: with `!` alone, the changelog only shows the subject.
Do not change `version` in `Chart.yaml` by hand; release-please does that (see [Releases](README.md#releases) for the release candidate exception).

## Chart changes that need a newer image

Some chart changes only work with a newer image than the chart's default, for example new values that set environment variables, mounts or flags an older image ignores.
The image always moves first, and the chart follows:

1. The feature merges in the image's repository and is published as a released tag.
2. Renovate opens a PR that bumps the chart's default image to that tag (or a later one), and it merges.
   Renovate automerges patch bumps, and minor bumps from 1.0 on, so such an image must still work with the current chart.
   Before 1.0 a minor bump waits for review, and so does any major bump.
   If the image needs chart changes, see [When an image bump needs chart changes](#when-an-image-bump-needs-chart-changes).
3. The chart PR stays in draft until that bump is on `main`.
   Then rebase it, mark it ready, and merge it.
4. release-please picks up the commits and opens the release PR.

A chart release must work with its own default image.
Do not merge a chart PR on a condition such as "merge only with or after X": once it is on `main`, the next release ships it.

If Renovate does not track the image, bump the default image in the chart PR itself, to the first released tag that has the feature.

While the image change is still in review, test the chart against the image built from its PR by overriding the image (for example `--set global.image=docker.io/accelleran/ran:pr-123-abc1234`).
Do not commit that override.

### In the chart

- Do not check image tags in templates to allow or refuse a feature.
  A tag is only a name: digests, mirrors and retagged images get past such a check, and a list of known tags goes stale.
- Write the minimum image in the `values.yaml` comment of each new value, so it also reaches the chart README.
- New values default to unset or off, so an existing install renders the same until someone opts in.
  If the default render changes anyway (for example a new environment variable, which restarts the pods), say so in the PR description.

### When an image bump needs chart changes

Sometimes a new image does not work with the current chart, for example because it needs a new setting or renames an option.
Release such an image as a major version, or as a minor version before 1.0, so that Renovate does not automerge its bump.
Then either push the chart change onto the Renovate branch or replace the Renovate PR with one PR that bumps the image and changes the chart together.
If existing values stop working, mark the chart commit as breaking (see [Commits and versions](#commits-and-versions)).

If such an image went out under a version Renovate automerges, fix the image release, not the chart.
For example, if `0.2.1`, a patch on `0.2.0`, is the image that needs chart changes, release `0.2.2` with the change reverted, then `0.3.0` with the change again.
From 1.0 the same applies to a minor: if `2.4.0`, a minor on `2.3.x`, needs chart changes, release `2.4.1` with the change reverted, then `3.0.0` with the change again.

### Upgrade and rollback notes

The PR description of a chart change that needs a newer image states:

- what changes on upgrade, and whether the pods restart (plan a maintenance window if so)
- what happens on a chart rollback (`helm rollback`) while the newer image stays
- what happens if the image is rolled back to one without the feature, and what to set before doing so
