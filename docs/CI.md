# CI

CI runs on a **self-hosted runner on the maintainer's Mac** (no GitHub-hosted minutes are used).
Workflow: [`.github/workflows/ci.yml`](../.github/workflows/ci.yml) builds, runs the tests and bundles the app (signed ad hoc).

## Safety (public repo)

- Triggers are only `push` to `main`, `v*` tags and manual `workflow_dispatch`. There is **no `pull_request` trigger**, so code from forks never runs on the runner.
- Only GitHub-owned actions are allowed, the default `GITHUB_TOKEN` is read-only, and fork PR workflows need approval.
- The job is pinned to the `disk-mac` label and to this repository.

## Runner maintenance

The runner lives in `~/actions-runner/disk` and runs as a launchd agent under the user account.

```bash
cd ~/actions-runner/disk && ./svc.sh status
```

```bash
cd ~/actions-runner/disk && ./svc.sh stop && ./svc.sh start
```

To remove it: `./svc.sh uninstall`, then `./config.sh remove --token <token>` (get the token from *Settings › Actions › Runners*).
