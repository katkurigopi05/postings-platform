# Postings Platform

Postings Platform is a workstation project for learning how to run and monitor
an HTTP service on Kubernetes. The FastAPI service reads 40 fictional job
postings from a JSON file. It needs no database, cloud account, or image push.
The initial setup may download public tools, charts, dependencies, and base
images. The app image is built on the workstation and loaded directly into kind.

```mermaid
flowchart LR
    User["Browser or curl"] -->|"127.0.0.1:8090 port-forward"| API
    Ansible["Ansible"] --> Tools["Workstation tools"]
    Terraform["Terraform"] --> Kind
    Jenkins["Jenkins on 127.0.0.1:8081"] -->|"Mac agent builds and loads the image"| Kind
    Jenkins --> Helm["Helm"]
    Terraform --> Helm

    subgraph Kind["Single kind node"]
        subgraph Platform["platform namespace"]
            API["postings-api"]
            Prometheus["Prometheus"]
            Grafana["Grafana"]
        end
    end

    Helm --> API
    Helm --> Prometheus
    Helm --> Grafana
    Prometheus -->|"Scrapes /metrics"| API
    Grafana -->|"Queries metrics"| Prometheus
```

## Prerequisites

- An Apple silicon Mac, Docker Desktop running with the Docker CLI on your
  PATH, and enough free disk space for a node image and several service images.
- Homebrew, Ansible with `ansible-galaxy`, GNU Make, and Python 3.12 for a
  local environment matching the app container and GitHub Actions.
- A terminal at the repository root. All workstation-facing endpoints use
  `127.0.0.1`.

The single node and small monitoring charts are intended to fit in about 3 GB
of RAM. Allocate about 3 GB to Docker Desktop for the cluster exercise.
Jenkins runs separately and can use up to another 1 GB. Prometheus sets a
one-day retention period and a 256 MB size target for stored blocks. Both
monitoring pods use temporary storage.

## Run it in 5 commands

```sh
make setup
cp .env.example .env
${EDITOR:-vi} .env
. ./.env && make up
make port-forward
```

Enter a password in `.env` before the fourth command. `make up` builds
`postings-api:dev`, applies the kind portion of Terraform first, and then
loads the image and creates the Grafana Secret. The full Terraform apply can
then install all three Helm releases into `platform`. Review and approve both
Terraform plans when prompted.

Keep the port-forward terminal open. From another terminal, try the API:

```sh
curl -fsS http://127.0.0.1:8090/healthz
curl -fsS 'http://127.0.0.1:8090/postings?skill=Python'
curl -fsS 'http://127.0.0.1:8090/skills/top?n=3'
curl -fsS http://127.0.0.1:8090/metrics
```

The skill filter matches a whole skill name, ignoring case and surrounding
spaces. The top skills endpoint defaults to 10 results, accepts 1–100, and
breaks frequency ties alphabetically. Terraform also maps the app's NodePort
directly to `http://127.0.0.1:18090`.

To work on the API without a cluster:

```sh
python3.12 -m venv .venv
. .venv/bin/activate
python -m pip install -r app/requirements.txt
make test
```

## Look at monitoring

Run these in separate terminals from the repository root:

```sh
kubectl --kubeconfig terraform/kubeconfig -n platform port-forward --address 127.0.0.1 service/prometheus-server 9090:80
kubectl --kubeconfig terraform/kubeconfig -n platform port-forward --address 127.0.0.1 service/grafana 3003:80
```

Open Prometheus on `http://127.0.0.1:9090/targets`. Open Grafana on
`http://127.0.0.1:3003`, sign in as `admin` using the password exported for
`make up`, and open the **Postings API** dashboard. Send several API requests,
then allow at least two Prometheus scrapes for the rate panels.

The Grafana chart reads the admin password from a Kubernetes Secret created
from `GRAFANA_ADMIN_PASSWORD`. Terraform stores the Secret's name in Helm
values. The dashboard JSON, Prometheus data source, and latency rule are
provisioned at deploy time. Inspect the latency rule on Prometheus's **Alerts**
page.

## Redeploy

Run `make deploy` after editing the app or seed. It builds and loads the image,
upgrades the app release, and waits for the Deployment to finish rolling out.
Use `make deploy IMAGE_TAG=experiment-1` to give an experiment a distinct local
tag. Terraform and the deploy commands manage the same app release. A later
`make up` can restore Terraform's chart values and its default image tag
`dev`.

## Run Jenkins locally

1. Run `make up` first to create the target cluster and namespace.
2. Start the controller with `docker compose -f jenkins/docker-compose.yml up -d`.
   Open `http://127.0.0.1:8081`. Use the setup wizard and install the Pipeline
   and JUnit plugins. Retrieve the initial unlock password with
   `docker compose -f jenkins/docker-compose.yml exec jenkins cat /var/jenkins_home/secrets/initialAdminPassword`.
3. Under **Manage Jenkins → Nodes**, create a permanent agent with label
   `local-mac` and launch method **Launch agent by connecting it to the
   controller**. Choose an agent working directory on the Mac. Run the
   agent command Jenkins shows with WebSocket enabled, using a compatible JDK
   and a PATH that includes Python, Git, Docker, kind, kubectl, Helm, and curl.
4. Create a **Pipeline** job and paste the `Jenkinsfile` into its script field.
   Set the `SOURCE_REPO` build parameter to the absolute path of this Git
   checkout. Checkout clones committed code from that local repository, so
   review and commit the project before running the job. The job tests the
   app, deploys a build-specific image, and archives the pytest XML.

### Mounting the Docker socket

To mount the socket into a container-based Jenkins agent, add
`/var/run/docker.sock:/var/run/docker.sock` to that container's volumes and
install a compatible Docker CLI. Any job with socket access can control the
Docker engine, inspect its containers, and use Docker to mount host paths
shared with Docker Desktop. A read-only bind mount of the socket still exposes
the Docker API. A container-based agent also needs a route to the kind API,
since the workstation's loopback endpoint is outside that container. The
documented Mac agent reaches the existing loopback endpoint directly and runs
with the host user's permissions. Run jobs from code you trust.

## Tear down

1. Stop any port-forwards with Ctrl-C and finish or stop active Jenkins jobs.
2. Run `make down` and approve Terraform's destroy plan. Terraform uninstalls
   the releases and deletes the node. Monitoring history stored in the pods and
   the node's loaded app images disappear with the cluster.
3. If Jenkins was started, stop the Mac agent and run
   `docker compose -f jenkins/docker-compose.yml down`. This keeps its named
   volume with the job configuration. Add `--volumes` only when you want to
   erase that configuration and archived results.
4. Use `make clean` to remove local Python test caches and results. Locally
   built Docker images can be removed individually if you need the disk space.
   Keep Terraform state while it still manages a cluster.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| Ansible cannot contact Docker | Start Docker Desktop. Run `docker info` from the same terminal and check the active Docker context. |
| Terraform or kubectl cannot find the cluster | Run from the repo root and use `terraform/kubeconfig`. If the cluster exists and that file was lost, recreate it with `(umask 077; kind get kubeconfig --name postings > terraform/kubeconfig)`. |
| Pod reports `ErrImageNeverPull` | Check the exact tag in the Deployment. Run `make deploy` to build and load it into the `postings` cluster. |
| kubectl reports a version skew | Compare client and server versions. Kubernetes supports kubectl within one minor version of the API server. Use a matching client or select a compatible kind node image in `terraform/terraform.tfvars` before creating the cluster. |
| A port is busy | Use `lsof -nP -iTCP:8090 -sTCP:LISTEN` for the app port or substitute the port you need. Stop the stale forward or select a free loopback port. |
| Grafana shows no data | Check the app target in Prometheus, send requests, and allow two or more scrapes before querying a rate. |
| Jenkins agent cannot find tools | Start the agent from a Mac shell with the Homebrew and Python binaries on its PATH. Git must be able to read the directory passed as `SOURCE_REPO`. |
| Helm reports resources already exist | If you applied the plain manifests, delete the plain Deployment and Service before using Helm. See the Kubernetes exercise in [LEARNING.md](LEARNING.md). |

See [LEARNING.md](LEARNING.md) for exercises and interview questions for each tool.
