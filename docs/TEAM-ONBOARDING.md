# Onboarding a team

Each team owns an org and one templates repo. It authors and tests freely in its org, then promotes to the shared
account org by PR. Teams get **no write access at account scope**: the promotion PR is the only way in, and the
account admins are the release gate. Every other org consumes the account-level templates.

```
 team repo (org TeamA)          shared account repo (org InternalOps)            consumers
 author, test, canary  ──PR──►  promote/<team>: prefix + owner checks  ──merge──►  every org: template_consumer (view,
 team-owned CODEOWNERS          account admins approve (release gate)             access, copy), app_team in its own org
```

## One new team = these steps
| # | Where | Change |
|---|---|---|
| 1 | Identity provider (SCIM) | Groups exist: the team's admins, and any limited-team user groups. Nothing in this repo creates groups. |
| 2 | `harness-account-iacm` `accounts/production/teams.yaml` | Add `<key>: { org, prefix, admin_group }`. Creates the org and binds `admin_group` as org admin there. |
| 3 | `harness-account-iacm` `accounts/production/group_bindings.yaml` | One line per limited team that should work in that org (`role: app_team`). |
| 4 | `harness-templates-prod` `teams.yaml` | Same `<key>`, `org`, `prefix` (checked by `scripts/check_contract.py`), plus `source_repo`. |
| 5 | New repo | Stamp from `harness-templates-sandbox` (GitHub template repo). Edit only `team.yaml` (`team`, `org`, `prefix`, `target_org`) and `CODEOWNERS`. Remove the sample templates. |
| 6 | GitHub | Install the promotion GitHub App on the new repo. Branch protection on `main`: required checks, code-owner review, no direct pushes. |
| 7 | Harness (team org) | GitX connector and webhook for the repo, `publish` and `promote` pipelines from the repo's `.harness/pipelines`. |

Steps 2 to 4 land as three PRs, all approved by account admins (CODEOWNERS in both repos).

## Rules the checks enforce
- **Prefix.** Account template identifiers share one namespace. A team's identifiers must start with its `prefix`
  (`team_a_run_scan`). The account admins' own entry has an empty prefix and may not use another team's prefix.
  Checked in the team repo (`lint`), before the PR is opened (promote pipeline) and in the account repo
  (`check_templates.py promotion`, from the `promote/<team>` branch name).
- **Account scope only.** Templates may reference only account-scope objects (`lint` rejects `org.` and `project.`).
  Connectors, secrets and variables a template needs must exist at account level: add them as a
  `resource_sets/<key>.yaml` in this repo (account admins approve).
- **One purpose per PR.** A promotion PR changes only that team's templates. `stable.yaml` moves are separate PRs
  owned by account admins, because stable is a fleet-wide release.
- **Rollback** is a revert of the promotion PR (`revert-<n>-promote/<team>` passes the same ownership check).

## Prefix: org to account vs. sandbox to production
There are two different promotions in this design, and the prefix only matters for one of them.

| | Team org to shared account org | Sandbox account to production account |
|---|---|---|
| Authors | Many teams | One (account admins) |
| Where ids must be unique | Org scope: inside one org. Account scope: across **all** teams | Inside each account, and equal in both (identifier parity) |
| Collision risk | Yes: two teams can each have a `scan` template in their own org, and both land in one account namespace | No: same author, same ids on both sides |
| `prefix` | Required, e.g. `team_a_` | `""` (the standard templates keep plain names such as `standard_cd`) |
| Enforced by | `lint` in the team repo, the promote pipeline before the PR, `promotion` check in the account repo | Nothing needed |

Rules for the prefix:
- **Set it from the first commit.** It is never added during promotion. Renaming a template changes its identity and
  breaks every pin and reference, so a team that starts unprefixed and renames later is migrating, not promoting.
- **Same value in three places:** the team repo's `team.yaml`, the account repo's `teams.yaml`, and IaCM's
  `accounts/production/teams.yaml`. `check_contract.py` fails if they differ.
- **The empty prefix belongs to the account admins' own team.** It is allowed to use unprefixed ids but not ids that
  start with another team's prefix, so an unprefixed name can never shadow a team's template.
- **It covers the whole repo,** including templates that stay local to the team's org. That keeps promotion a plain
  copy with no renaming; a team that wants an unprefixed local-only template keeps it in a separate repo.

## Option: one shared authoring repo
Instead of a repo per team, all teams could author in one repo with a directory per org (`.harness/orgs/<Org>/...`)
and CODEOWNERS per directory. Less to provision, but one permission boundary and one CI for every team; teams cannot
set their own branch rules or reviewers. The promote pipeline would take the org as an input instead of reading
`team.yaml`. Not built; the per-team repo is the supported path.

## Not verified here
No Harness account: the promote and publish pipelines, per-org GitX registration, the promotion plugin, built-in
role and resource-group ids, and account-scope bindings have not run. The `check_templates.py` checks and the
contract check were run locally against fixtures, positive and negative.
