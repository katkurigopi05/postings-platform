output "cluster_name" {
  value = kind_cluster.local.name
}

output "kubeconfig_path" {
  value = local.kubeconfig_path
}

output "namespace" {
  value = local.namespace
}

output "api_node_port_url" {
  value = "http://127.0.0.1:${local.app_host_port}"
}
