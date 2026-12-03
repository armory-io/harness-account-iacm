# Run by hand (and again after a pipeline file changes) in the account that hosts IaCM (production).
# Creates one IaCM workspace per managed account, registers the two pipelines and the merge trigger.
# Each workspace points at accounts/<env>/ in this repo and carries the TARGET account's id and API key
# (a Harness secret identifier, never a literal).
terraform {
  required_providers {
    harness = {
      source  = "harness/harness"
      version = "~> 0.38"
    }
  }
}

provider "harness" {}

variable "org_id" {
  type    = string
  default = "InternalOps"
}
variable "project_id" {
  type    = string
  default = "Template_Promotion_Management"
}
variable "repository" {
  type    = string
  default = "harness-account-iacm"
}
variable "repository_connector" {
  type    = string
  default = "account.HarnessArmoryIoGithubConnector"
}
variable "targets" {
  description = "env => { account_id, api_key_secret }"
  type = map(object({
    account_id     = string
    api_key_secret = string
  }))
}

resource "harness_platform_workspace" "this" {
  for_each                = var.targets
  identifier              = "account_${each.key}"
  name                    = "account-${each.key}"
  org_id                  = var.org_id
  project_id              = var.project_id
  provisioner_type        = "terraform"
  provisioner_version     = "1.5.7"
  repository              = var.repository
  repository_branch       = "main"
  repository_path         = "accounts/${each.key}"
  repository_connector    = var.repository_connector
  cost_estimation_enabled = false

  terraform_variable {
    key        = "account_id"
    value      = each.value.account_id
    value_type = "string"
  }
  environment_variable {
    key        = "HARNESS_ACCOUNT_ID"
    value      = each.value.account_id
    value_type = "string"
  }
  environment_variable {
    key        = "HARNESS_PLATFORM_API_KEY"
    value      = each.value.api_key_secret
    value_type = "secret"
  }
}

# ---- pipelines and the merge trigger ---------------------------------------------------------------------
# The pipelines are registered from .harness/pipelines so what runs is what is reviewed. Re-run bootstrap after changing
# a pipeline file. If a pipeline already exists in the project, `tofu import` it first.
locals {
  pipeline_files = {
    iacm_plan    = "iacm-plan.yaml"
    iacm_promote = "iacm-promote.yaml"
  }
  pipelines = { for k, f in local.pipeline_files : k => yamldecode(file("${path.module}/../.harness/pipelines/${f}")).pipeline }
}

resource "harness_platform_pipeline" "this" {
  for_each   = local.pipeline_files
  identifier = local.pipelines[each.key].identifier
  name       = local.pipelines[each.key].name
  org_id     = var.org_id
  project_id = var.project_id
  yaml       = file("${path.module}/../.harness/pipelines/${each.value}")
  depends_on = [harness_platform_workspace.this]
}

# Merge to main of this repo -> iacm-promote. SKIP_CANARY=true until the canary runner exists (it fails closed);
# SKIP_APPROVAL stays false: a human in Harness_Account_Admins signs off before production is applied.
# Needs the webhook on GitHub (Harness registers it through the connector's GitHub App; otherwise add webhook_url by hand).
resource "harness_platform_triggers" "promote_on_merge" {
  identifier = "iacm_promote_on_merge"
  name       = "iacm promote on merge"
  org_id     = var.org_id
  project_id = var.project_id
  target_id  = harness_platform_pipeline.this["iacm_promote"].identifier
  yaml       = <<-YAML
    trigger:
      name: iacm promote on merge
      identifier: iacm_promote_on_merge
      enabled: true
      orgIdentifier: ${var.org_id}
      projectIdentifier: ${var.project_id}
      pipelineIdentifier: ${harness_platform_pipeline.this["iacm_promote"].identifier}
      source:
        type: Webhook
        spec:
          type: Github
          spec:
            type: Push
            spec:
              connectorRef: ${var.repository_connector}
              autoAbortPreviousExecutions: false
              payloadConditions:
                - key: targetBranch
                  operator: Equals
                  value: main
              headerConditions: []
              repoName: ${var.repository}
              actions: []
      inputYaml: |
        pipeline:
          identifier: ${harness_platform_pipeline.this["iacm_promote"].identifier}
          variables:
            - name: SKIP_CANARY
              type: String
              value: "true"
            - name: SKIP_APPROVAL
              type: String
              value: "false"
  YAML
}
