variable "node_image" {
  description = "Kind node image for the single Kubernetes control-plane node."
  type        = string
  default     = "kindest/node:v1.34.0"
}

variable "prometheus_chart_version" {
  description = "Chart version for prometheus-community/prometheus."
  type        = string
  default     = "27.0.0"
}

variable "grafana_chart_version" {
  description = "Chart version for grafana/grafana."
  type        = string
  default     = "9.0.0"
}
