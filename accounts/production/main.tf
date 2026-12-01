# Root module for the production account. Loads the BASE and applies this account's overrides.
# Auth comes from the IaCM workspace environment (HARNESS_ACCOUNT_ID, HARNESS_PLATFORM_API_KEY);
# the key belongs to the TARGET account's admin service account, not the account running IaCM.
provider "harness" {}

variable "account_id" {
  type = string
}

locals {
  base      = yamldecode(file("${path.module}/../../base/account_variables.yaml")).variables
  overrides = try(yamldecode(file("${path.module}/overrides.yaml")).overrides, {})
}

# Teams: one entry = the org the team owns and its org-admin group. Templates reach the shared account org only by PR
# (see harness-templates-prod teams.yaml, kept in step by scripts/check_contract.py). Groups come from SCIM.
locals {
  teams       = try(yamldecode(file("${path.module}/teams.yaml")).teams, {})
  team_orgs   = { for k, t in local.teams : k => t if try(t.create_org, true) }
  team_admins = { for k, t in local.teams : k => t if try(t.admin_group, "") != "" }
}

resource "harness_platform_organization" "team" {
  for_each    = local.team_orgs
  identifier  = each.value.org
  name        = each.value.org
  description = "Owned by team ${each.key}. Promotes templates to the shared account org by PR."
}

# Overrides may only change values of identifiers the base defines (identifier parity).
resource "terraform_data" "overrides_are_subset_of_base" {
  lifecycle {
    precondition {
      condition     = length(setsubtract(keys(local.overrides), keys(local.base))) == 0
      error_message = "overrides.yaml contains identifiers that are not in base/account_variables.yaml"
    }
  }
}

module "account" {
  source     = "../../base"
  account_id = var.account_id
  variables = {
    for k, v in local.base : k => {
      description = v.description
      value       = lookup(local.overrides, k, v.value)
    }
  }
  role_assignments = try(yamldecode(file("${path.module}/role_assignments.yaml")), {})
  group_bindings = concat(
    try(yamldecode(file("${path.module}/group_bindings.yaml")).bindings, []),
    [for k, t in local.team_admins : {
      group = t.admin_group, role = "_organization_admin", resource_group = "_all_resources_including_child_scopes", org = t.org
    }]
  )
  depends_on = [terraform_data.overrides_are_subset_of_base, harness_platform_organization.team]
}

output "variable_identifiers" {
  value = module.account.variable_identifiers
}
