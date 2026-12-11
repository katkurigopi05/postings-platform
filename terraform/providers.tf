provider "kind" {}

provider "helm" {
  # Make creates the cluster first so this file exists before Helm is planned.
  kubernetes = {
    config_path = local.kubeconfig_path
  }
}
