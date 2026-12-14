# Verification on Jenkins

Run every suite on Jenkins on `spark-e004`. Follow the
[operator guide](../deployment/deploy.md) for the jobs, resource limits and
required evidence. Keep the [release process](../deployment/release.md)
separate from the main webhook.

| Scope | Jenkins entry point |
| --- | --- |
| Django, migrations, API fixtures, CLI and promotion guards | `deployment/jenkins/scripts/test_backend.sh` |
| Shared Flutter, three apps, analysis and browser storage | `deployment/jenkins/scripts/test_frontends.sh` |
| Release web builds, docs, mobile and desktop Chromium | `deployment/jenkins/scripts/package_pages.sh` |
| Deployed UI and compiled versions | `deployment/jenkins/scripts/probe_web.sh --base <site-root>` |

Record the build and exact SHA, errors, screenshot findings and any
manual checks still pending. Use an isolated test database. Keep credentials
out of snapshots, output and public downloads. Do not run tests on a
workstation, on GitHub Actions or against real user data.

## Local test identity (CI / big-host contexts only)

`python manage.py seed_agent_user` (guarded by `DEBUG=True` or
`ALLOW_AGENT_SEED=1`) creates the `agent-tester` user and prints a
fresh key as a greppable `NOTECHONDRIA_API_KEY=...` last line. Never
set `ALLOW_AGENT_SEED` on a production deployment.

## Port map (historical, small dev host)

Compose defaults 8080 (gateway) / 9060 (backend nginx) / 9032 (db)
were verified free on 2026-07-07; the host also runs frps
(6000–6099, 7000, 7500, 10080, 10443), portainer (8000, 9443), and
openresty (80/443). Verify with `ss -tlnp` before any assignment on
any machine.
