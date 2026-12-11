locals {
  cluster_name    = "postings"
  namespace       = "platform"
  kubeconfig_path = abspath("${path.module}/kubeconfig")
  app_node_port   = 30090
  app_host_port   = 18090
}

resource "kind_cluster" "local" {
  name            = local.cluster_name
  node_image      = var.node_image
  wait_for_ready  = true
  kubeconfig_path = local.kubeconfig_path

  kind_config {
    kind        = "Cluster"
    api_version = "kind.x-k8s.io/v1alpha4"

    networking {
      api_server_address = "127.0.0.1"
    }

    node {
      role = "control-plane"

      # Kind forwards to the node, where the Service listens on this NodePort.
      extra_port_mappings {
        container_port = local.app_node_port
        host_port      = local.app_host_port
        listen_address = "127.0.0.1"
        protocol       = "TCP"
      }
    }
  }
}

resource "helm_release" "postings_api" {
  name             = "postings-api"
  chart            = "${path.module}/../charts/postings-api"
  namespace        = local.namespace
  create_namespace = true
  atomic           = true

  values = [yamlencode({
    service = {
      type     = "NodePort"
      nodePort = local.app_node_port
    }
  })]

  depends_on = [kind_cluster.local]
}

resource "helm_release" "prometheus" {
  name       = "prometheus"
  repository = "https://prometheus-community.github.io/helm-charts"
  chart      = "prometheus"
  version    = var.prometheus_chart_version
  namespace  = local.namespace
  atomic     = true

  values = [yamlencode({
    alertmanager             = { enabled = false }
    kube-state-metrics       = { enabled = false }
    prometheus-node-exporter = { enabled = false }
    prometheus-pushgateway   = { enabled = false }
    server = {
      retention        = "1d"
      retentionSize    = "256MB"
      persistentVolume = { enabled = false }
      resources = {
        requests = { cpu = "100m", memory = "192Mi" }
        limits   = { cpu = "500m", memory = "512Mi" }
      }
    }
    configmapReload = {
      prometheus = {
        resources = {
          requests = { cpu = "10m", memory = "16Mi" }
          limits   = { cpu = "50m", memory = "48Mi" }
        }
      }
    }
    serverFiles = {
      "alerting_rules.yml" = yamldecode(file("${path.module}/../monitoring/prometheus-rules.yaml"))
    }
  })]

  depends_on = [helm_release.postings_api]
}

resource "helm_release" "grafana" {
  name       = "grafana"
  repository = "https://grafana.github.io/helm-charts"
  chart      = "grafana"
  version    = var.grafana_chart_version
  namespace  = local.namespace
  atomic     = true

  values = [yamlencode({
    admin = {
      existingSecret = "grafana-admin"
      userKey        = "admin-user"
      passwordKey    = "admin-password"
    }
    persistence   = { enabled = false }
    testFramework = { enabled = false }
    resources = {
      requests = { cpu = "50m", memory = "128Mi" }
      limits   = { cpu = "300m", memory = "384Mi" }
    }
    downloadDashboards = {
      resources = {
        requests = { cpu = "10m", memory = "32Mi" }
        limits   = { cpu = "100m", memory = "96Mi" }
      }
    }
    datasources = {
      "datasources.yaml" = {
        apiVersion = 1
        datasources = [{
          name      = "Prometheus"
          uid       = "prometheus"
          type      = "prometheus"
          access    = "proxy"
          url       = "http://prometheus-server.${local.namespace}.svc:80"
          isDefault = true
        }]
      }
    }
    dashboardProviders = {
      "dashboardproviders.yaml" = {
        apiVersion = 1
        providers = [{
          name    = "default"
          type    = "file"
          options = { path = "/var/lib/grafana/dashboards/default" }
        }]
      }
    }
    dashboards = {
      default = {
        postings = { json = file("${path.module}/../monitoring/grafana-dashboard.json") }
      }
    }
  })]

  depends_on = [helm_release.prometheus]
}
