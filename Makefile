.DEFAULT_GOAL := test

PYTHON ?= python3
IMAGE_TAG ?= dev
IMAGE := postings-api:$(IMAGE_TAG)
KUBECONFIG := $(CURDIR)/terraform/kubeconfig
TF := KUBECONFIG="$(KUBECONFIG)" terraform -chdir=terraform
KUBECTL := kubectl --kubeconfig "$(KUBECONFIG)"
HELM := helm --kubeconfig "$(KUBECONFIG)"

.PHONY: setup cluster up deploy test port-forward down clean

setup:
	ansible-galaxy collection install -r ansible/requirements.yml
	ansible-playbook -i ansible/inventory.ini ansible/site.yml

cluster:
	$(TF) init
	$(TF) apply -target=kind_cluster.local

up:
	@test -n "$$GRAFANA_ADMIN_PASSWORD" || { echo "Export GRAFANA_ADMIN_PASSWORD before running make up."; exit 1; }
	docker build -t postings-api:dev app
	$(MAKE) cluster
	kind load docker-image postings-api:dev --name postings
	$(KUBECTL) apply -f k8s/namespace.yaml
	@printf '%s' "$$GRAFANA_ADMIN_PASSWORD" | \
		$(KUBECTL) -n platform create secret generic grafana-admin \
			--from-literal=admin-user=admin --from-file=admin-password=/dev/stdin --dry-run=client -o yaml | \
		$(KUBECTL) apply --server-side -f -
	$(TF) apply
	# Reload the pod after rebuilding the same local tag on a later make up.
	$(KUBECTL) -n platform rollout restart deployment/postings-api
	$(KUBECTL) -n platform rollout status deployment/postings-api --timeout=120s

deploy:
	docker build -t "$(IMAGE)" app
	kind load docker-image "$(IMAGE)" --name postings
	$(HELM) upgrade --install postings-api charts/postings-api -n platform --reset-then-reuse-values \
		--set-string image.tag="$(IMAGE_TAG)" --atomic
	$(KUBECTL) -n platform rollout restart deployment/postings-api
	$(KUBECTL) -n platform rollout status deployment/postings-api --timeout=120s

test:
	$(PYTHON) -m pytest

port-forward:
	$(KUBECTL) -n platform port-forward --address 127.0.0.1 service/postings-api 8090:8080

down:
	$(TF) destroy

clean:
	rm -rf .pytest_cache app/__pycache__ tests/__pycache__ test-results.xml
