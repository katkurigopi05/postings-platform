# Learning guide

Run exercises from the repository root. Start with the plain Kubernetes
exercise on a fresh cluster, then follow the README to install the full stack.
For cluster exercises, run `export KUBECONFIG="$PWD/terraform/kubeconfig"` in
each terminal that will use kubectl or Helm. This keeps those commands pointed
at the project cluster.

## Kubernetes

Kubernetes keeps the API pod running and gives it a stable Service address.
Kind runs the single control-plane node inside a Docker container on the Mac.

**Read in order**  
`terraform/main.tf` (the kind resource) → `k8s/namespace.yaml` →
`k8s/deployment.yaml` → `k8s/service.yaml`.

**Exercises**

1. On a fresh setup after `make setup`, run `make cluster`, build with
   `docker build -t postings-api:dev app`, and run
   `kind load docker-image postings-api:dev --name postings`. Apply the plain
   manifests in order with `kubectl apply -f k8s/namespace.yaml` and
   `kubectl apply -f k8s/deployment.yaml -f k8s/service.yaml`. Use
   `make port-forward` and curl `http://127.0.0.1:8090/healthz`.
2. Compare the pod labels from `kubectl -n platform get pods --show-labels`
   with the selector in `kubectl -n platform describe service postings-api`.
   Inspect the Service's endpoints with
   `kubectl -n platform get endpointslice -l kubernetes.io/service-name=postings-api`.
3. Delete the app pod with
   `kubectl -n platform delete pod -l app.kubernetes.io/name=postings-api`.
   Watch its replacement reach Ready with `kubectl -n platform get pods -w`
   and restart your port-forward if it stopped with the old pod.
4. Stop the forward and run
   `kubectl delete -f k8s/service.yaml -f k8s/deployment.yaml`. Then run
   `make up` with the Grafana password set. Compare
   `kubectl -n platform describe service postings-api` with the plain Service.
   Terraform's Helm release enables the NodePort used by the kind host mapping.

**Interview questions**

1. **Why use a Deployment?** Its controller maintains a replica and rolls out
   updates to the pod template.
2. **How does the Service find the API?** Its selector matches the name and
   release-instance labels on the pod.
3. **What is the difference between the probes?** Readiness controls traffic
   eligibility. Repeated liveness failures cause a container restart.
4. **What do requests and limits do?** The scheduler uses requests for
   placement. The runtime enforces limits, including CPU throttling and possible
   termination when the container exceeds its memory limit.
5. **Why load the image into kind?** The node uses its own container image
   store. The Deployment uses `Never` so it expects the tag in that store.

## Helm

Helm renders the API's Kubernetes objects from a chart and records the release
and its revisions. Terraform also uses Helm to install Prometheus and Grafana.

**Read in order**  
`charts/postings-api/Chart.yaml` → `values.yaml` in that chart →
`templates/configmap.yaml` → `templates/deployment.yaml` →
`templates/service.yaml` → `templates/NOTES.txt` → the app release in
`terraform/main.tf`.

**Exercises**

1. Run `helm lint charts/postings-api`, then render it with
   `helm template postings-api charts/postings-api -n platform`. Find where
   the release name, image tag, and resource values appear.
2. Render again with `--set-string image.tag=preview`. Check that the
   pod template changes while the Service selector stays the same.
3. Run `helm -n platform get values postings-api` after `make up`. Trace
   the NodePort override and the data path from the values to the live objects.
4. Run `make deploy IMAGE_TAG=helm-exercise`. Use
   `helm -n platform history postings-api` to identify the previous revision,
   then run `helm -n platform rollback postings-api REVISION --wait` with
   that revision number. Check the Deployment image and curl `/healthz`.

**Interview questions**

1. **What are a chart and a release?** A chart is the package of templates and
   defaults. A release is an installation of that package in a namespace.
2. **How are Terraform's overrides applied?** The Helm provider passes a YAML
   values document that merges with the chart defaults.
3. **Why hash the ConfigMap in a pod annotation?** A change to the data path
   changes the pod template. New pods then read the new environment variable.
4. **What does `--atomic` do?** Helm waits for readiness, then reverts a failed
   upgrade or removes a failed fresh installation.
5. **When can rollback fail here?** If the old revision references a tag no
   longer available inside kind, the replacement pods cannot start.

## Terraform

Terraform manages the lifecycle of the kind cluster and Helm releases. It
records those resources in local state and builds plans from the configuration
and the managed infrastructure.

**Read in order**  
`terraform/versions.tf` → `terraform/providers.tf` →
`terraform/variables.tf` and `terraform/terraform.tfvars.example` →
`terraform/main.tf` → `terraform/outputs.tf` → the `cluster`, `up`, and
`down` targets in `Makefile`.

**Exercises**

1. Inspect the two phases in `make up` and review the plan at each prompt.
   Identify which resources can be created before Kubernetes is reachable.
2. After installation, run `terraform -chdir=terraform output` and
   `terraform -chdir=terraform state list`. Match each address to its resource
   block and locate the generated kubeconfig.
3. Change only the Prometheus retention in `terraform/main.tf`, run
   `terraform -chdir=terraform plan`, and restore the original value without
   applying. Check which release the plan proposes changing.
4. At the end of the exercises, run `make down` and verify the `postings`
   cluster is gone with `kind get clusters`.

**Interview questions**

1. **What does Terraform state track?** It maps configuration addresses to
   created resources, including the kind cluster and its Helm releases.
2. **Why bootstrap the cluster first?** The Helm provider needs a reachable
   Kubernetes endpoint and kubeconfig, and the app needs its image loaded
   before Helm waits for readiness.
3. **How does Terraform know what to destroy first?** It follows the reverse
   of the dependency graph, so Helm releases are removed before the cluster.
4. **What can change when Terraform and Jenkins share a release?** Jenkins
   can upgrade the image tag, and a later Terraform apply can reconcile values
   back to the Terraform configuration.
5. **Why keep state out of Git?** State can include cluster credentials and
   detailed infrastructure metadata.

## Prometheus

Prometheus scrapes the app's HTTP counter and latency histogram. It evaluates
a latency alert by route and displays alert state in its own UI.

**Read in order**  
`app/main.py` (metrics middleware) → the pod annotations in
`charts/postings-api/templates/deployment.yaml` → the Prometheus release in
`terraform/main.tf` → `monitoring/prometheus-rules.yaml`.

**Exercises**

1. Open the Prometheus **Targets** page via the README's port-forward and
   confirm the app's annotated pod is up. Compare the target with
   `kubectl -n platform get pods -o wide`.
2. Through the app port-forward, send several requests to
   `/postings?skill=Python` and `/skills/top?n=0`. In Prometheus, query
   `postings_http_requests_total` and inspect the route and status labels.
3. After at least two scrapes, run
   `sum by (route) (rate(postings_http_requests_total[5m]))`. Compare the
   result with the raw counter.
4. Temporarily lower the alert threshold and shorten `for` to one minute in
   the rule file. Apply with `make up`, send repeated app requests, and watch
   the alert become pending and then firing. Restore the rule and apply again.

**Interview questions**

1. **How does Prometheus discover the app?** The chart's Kubernetes pod
   scrape job discovers the pod and uses its scrape, port, and path annotations.
2. **Why use a counter for requests?** Requests accumulate. The counter's rate
   estimates requests per second and can account for counter resets.
3. **Why use a histogram for p95?** Bucket counts can be aggregated across pods.
   `histogram_quantile` estimates the percentile from those counts.
4. **What do `[5m]` and `for: 5m` each mean?** The query uses a five-minute
   sample window. The alert requires the result to stay above 500 ms for five
   minutes.
5. **Why use the route template as a label?** It bounds the number of time
   series. Unmatched paths collapse into a single label value.

## Grafana

Grafana queries Prometheus and turns the same metric series into a dashboard.
Terraform provisions the dashboard and data source through chart values.

**Read in order**  
The Grafana release in `terraform/main.tf` → `monitoring/grafana-dashboard.json`
→ the Secret creation in `Makefile`.

**Exercises**

1. Log in with the password used for `make up` and open **Postings API**.
   In the Prometheus data source settings, find the server URL and UID.
2. Send requests through the app port-forward and compare the request rate
   and p95 panels between routes. Change the dashboard time range and observe
   which points appear.
3. Open **Explore**, pick Prometheus, and run the request-rate query without
   its route aggregation. Compare the labels with those in the dashboard.
4. Change a panel title in `monitoring/grafana-dashboard.json` and run
   `make up`. Reload the dashboard to see the provisioned title, then restore
   the file and apply again.

**Interview questions**

1. **Where are metric samples stored?** Prometheus stores them. Grafana
   queries Prometheus for panels.
2. **Why does the dashboard refer to a data source UID?** The fixed UID
   `prometheus` connects the dashboard to the provisioned data source.
3. **What does the error panel count as an error?** It divides the rate of
   HTTP 5xx responses by the rate of all measured requests.
4. **Where does the admin password come from?** A Make recipe reads an
   environment variable to create a Secret. The Grafana chart uses that
   Secret through `admin.existingSecret`.
5. **Why keep the dashboard as JSON?** It can be reviewed as code and
   provisioned again when the temporary Grafana pod is replaced.

## Ansible

Ansible checks the local Docker engine, installs workstation tools with
Homebrew, and reports the tool versions.

**Read in order**  
`ansible/inventory.ini` → `ansible/requirements.yml` →
`ansible/site.yml` → the Makefile's `setup` target.

**Exercises**

1. Run `ansible-inventory -i ansible/inventory.ini --list` and identify the
   group and how Ansible connects to its only host.
2. Run `make setup` with Docker Desktop running. Note which tasks report
   changes and record the resulting kubectl and Terraform versions.
3. Run `make setup` again and compare the playbook recap. Find the
   declarations that make the Homebrew and version-check tasks repeatable.
4. Once the cluster and Jenkins are down, quit Docker Desktop and run
   `ansible-playbook -i ansible/inventory.ini ansible/site.yml`. Read the
   assertion failure and restart Docker Desktop when finished.

**Interview questions**

1. **Why set `ansible_connection=local`?** The tasks run on the same Mac as
   the Ansible command and require no SSH server.
2. **Why check Docker before installing tools?** The setup reports early if
   the running engine required by kind is unavailable.
3. **Where do the Homebrew modules come from?** They are in the
   `community.general` collection declared in `requirements.yml`.
4. **Why use `state: present`?** It installs missing tools and leaves
   installed tools in place when setup is repeated.
5. **Why set `changed_when: false` for version commands?** They report
   information and do not change the workstation.

## Jenkins

Jenkins uses a Mac agent to check out the local source, run pytest, load the
built image into kind, upgrade the Helm release, and check the deployed API.

**Read in order**  
`jenkins/docker-compose.yml` → the Jenkins setup in `README.md` →
`Jenkinsfile` → `.github/workflows/ci.yml` for the separate CI workflow.

**Exercises**

1. Start the Compose controller and connect the native Mac agent as described
   in the README. Verify the job runs on the `local-mac` agent.
2. Build with `SOURCE_REPO` pointing to a reviewed and committed local
   checkout. Follow the console output and open the published test results.
3. Inspect the app image with
   `kubectl -n platform get deployment postings-api -o jsonpath='{.spec.template.spec.containers[0].image}'`.
   Match the tag to the Jenkins build number and check the health stage in the log.
4. If your job exposes **Replay**, replay a build with
   `-k nothing_matches` appended to the pytest command. Check that pytest's
   nonzero exit stops deployment and the job still archives its XML report.

**Interview questions**

1. **Why use a native Mac agent?** It can reach the Docker CLI and the
   workstation loopback kind API used by the local deployment.
2. **Why test before building the image?** Test failures stop the pipeline
   before it builds or deploys the artifact.
3. **Why tag images with the build number?** A Deployment revision identifies
   the build it is running, and changing the tag triggers a rollout.
4. **What does the smoke test prove?** The deployed Service can route an HTTP
   request to a ready pod that returns success from `/healthz`.
5. **How are results kept after failures?** The pipeline's `post` block runs
   after a failed stage and publishes or archives the pytest XML when present.
