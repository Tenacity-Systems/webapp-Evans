# Tenacity — a DevSecOps pipeline, built end to end

Tenacity is a three-tier web app (Nginx frontend, Flask API, MongoDB). The app is small on purpose. The point of this repo is everything around it: **how code gets from a `git push` to a hardened Kubernetes pod, and what has to be true before it's allowed to run.**

It started as a Docker Compose → EC2 CI/CD assignment ([original brief](docs/ASSIGNMENT.md)). I kept building on it until it became a GitOps, policy-enforced, signed-supply-chain platform.

> **Status:** production-grade build, running on a local Kubernetes cluster (minikube). No live traffic, but every control below is real, in this repo, and tested.
>
> 📄 **Security design, threat model and accepted risks → [docs/security.md](docs/security.md)**

---

## What happens on every push to `main`

```mermaid
flowchart LR
    A[git push] --> B[pytest]
    B --> C[docker build]
    C --> D{Trivy scan<br/>HIGH/CRITICAL}
    D -- fail --> X[❌ stop]
    D -- pass --> E[Run images<br/>with Compose]
    E --> F{OWASP ZAP<br/>baseline}
    F -- fail --> X
    F -- pass --> G[Push to Docker Hub<br/>tag = commit SHA]
    G --> H[Cosign sign<br/>by digest, keyless]
    H --> I[SBOM attestation<br/>CycloneDX]
    I --> J[CD bot commits new tag<br/>to values.yaml]
    J --> K[Argo CD syncs]
    K --> L{Kyverno admission}
    L -- unsigned / root / no SBOM --> X
    L -- pass --> M[✅ Pods running]
```

1. **Test** — `pytest` on the API. Pull requests stop here; nothing is built or deployed from a PR.
2. **Build + scan** — both images are built, then **Trivy** fails the job on any fixable HIGH or CRITICAL CVE, *before* anything is pushed.
3. **DAST** — the exact images that were just scanned are started with Docker Compose and attacked with an **OWASP ZAP** baseline scan. The HTML report is kept as a build artifact.
4. **Push** — images go to Docker Hub tagged with the full commit SHA.
5. **Sign + attest** — **Cosign** signs each image *by digest* using GitHub's OIDC identity (no keys stored anywhere), then attaches a signed **CycloneDX SBOM**.
6. **GitOps deploy** — a separate CD workflow writes the new SHA into `charts/tenacity/values.yaml` and commits it. **Argo CD** sees the commit and rolls it out. The pipeline never touches the cluster directly.
7. **Admission** — **Kyverno** rejects any Tenacity pod whose image isn't signed by *this* workflow on `main`, has no SBOM, or doesn't meet the pod-hardening rules.

Infrastructure has its own pipeline: **Checkov → `terraform plan` on PR → `terraform apply` on `main` behind a manual approval**, with AWS access through short-lived OIDC credentials.

---

## Architecture

```mermaid
flowchart TB
    subgraph GH[GitHub]
        CI[Tenacity CI<br/>build-and-push.yml]
        CD[Tenacity CD<br/>deploy-and-verify.yml]
        TF[terraform.yml]
        REPO[(webapp-Evans repo)]
    end

    subgraph AWS[AWS us-east-2]
        SSM[(SSM Parameter Store<br/>/tenacity/mongo/*)]
        S3[(S3 Terraform state)]
        OIDC[IAM OIDC provider<br/>plan + apply roles]
    end

    HUB[(Docker Hub<br/>signed images + SBOMs)]

    subgraph K8S[Kubernetes — namespace tenacity]
        ARGO[Argo CD]
        KYV[Kyverno]
        ESO[External Secrets Operator]
        FE[frontend x3<br/>nginx-unprivileged]
        API[api x3<br/>Flask]
        DB[(mongo + PVC)]
    end

    CI -- push / sign --> HUB
    CD -- commit tag --> REPO
    REPO -- watched by --> ARGO
    ARGO -- deploys --> FE & API & DB
    KYV -. verifies .-> HUB
    TF -- OIDC --> OIDC
    TF --> S3
    TF --> SSM
    ESO -- reads --> SSM
    ESO -- creates Secret mongo-auth --> API
    FE -- /api/ --> API --> DB
```

| Layer | Tooling |
|---|---|
| App | Nginx (frontend + reverse proxy), Python 3.12 / Flask, MongoDB 8.0 |
| CI | GitHub Actions, Docker, pytest |
| Supply chain | Trivy (scan + SBOM), Cosign keyless signing, CycloneDX attestations |
| DAST | OWASP ZAP baseline |
| CD / GitOps | Helm chart, Argo CD (auto-sync, self-heal) |
| Policy | Kyverno `ValidatingPolicy` + `ImageValidatingPolicy` (CEL), Policy Reporter |
| Secrets | AWS SSM Parameter Store → External Secrets Operator → Kubernetes Secret |
| IaC | Terraform (S3 backend with native locking), Checkov, GitHub OIDC → IAM roles |
| Observability | Prometheus + Grafana (installed separately, not in this repo) |

---

## Repository map

```text
.github/workflows/
  build-and-push.yml      CI: test → build → Trivy → ZAP → push → sign → SBOM attest
  deploy-and-verify.yml   CD: writes the new image SHA into values.yaml (GitOps)
  terraform.yml           IaC: Checkov → plan (PR) → approved apply (main)
api/                      Flask API, tests, Dockerfile
frontend/                 Static site, nginx.conf (security headers), Dockerfile
charts/tenacity/          Helm chart deployed by Argo CD
policies/kyverno/         Pod-hardening and image-verification policies
argocd/                   Argo CD Application that syncs the Kyverno policies
tests/kyverno/            Pods used to prove the policies allow/deny correctly
terraform/github-oidc/    Bootstrap: GitHub OIDC provider + plan/apply roles
terraform/aws-secrets/    SSM parameters + least-privilege IAM for External Secrets
docker-compose.yml        Local dev, and the stack ZAP scans in CI
k8s/                      Original raw manifests (superseded by the Helm chart)
docs/                     Security write-up and the original assignment brief
```

---

## Run it

### Locally with Docker Compose

```bash
docker compose up -d --build
curl http://localhost:8080/api/health
# {"database":"ok","service":"pki-api","status":"ok"}
```

Open <http://localhost:8080>. Compose is for local development only. It runs Mongo **without** authentication (see [accepted risks](docs/security.md#4-accepted-risks-and-known-gaps)).

### On Kubernetes

The cluster path assumes Argo CD, Kyverno and External Secrets Operator are already installed.

```bash
# 1. Create the AWS side (SSM parameters + ESO IAM user) — normally done by the Terraform pipeline
cd terraform/aws-secrets && terraform init -backend-config=... && terraform apply

# 2. Point Argo CD at the chart and the policies
kubectl apply -f argocd/kyverno-policies.yaml
#    (plus an Argo CD Application for charts/tenacity in namespace tenacity)

# 3. Check
kubectl -n tenacity get pods
kubectl -n tenacity port-forward svc/frontend 8080:80
```

### Prove the controls work

```bash
# Signed pipeline image → allowed. Unsigned image → denied. Mongo (third-party) → allowed.
kubectl apply --dry-run=server -f tests/kyverno/signed-pod.yml
kubectl apply --dry-run=server -f tests/kyverno/unsigned-pod.yml   # expect: denied
kubectl apply --dry-run=server -f tests/kyverno/mongo-pod.yml

# Verify a published image yourself
cosign verify docker.io/raspino47/tenacity-api:<sha> \
  --certificate-identity "https://github.com/Tenacity-Systems/webapp-Evans/.github/workflows/build-and-push.yml@refs/heads/main" \
  --certificate-oidc-issuer "https://token.actions.githubusercontent.com"
```

---

## How it got here

| Stage | What was added |
|---|---|
| 1 | Docker Compose app, GitHub Actions test → build → push, SHA-tagged images |
| 2 | CD to EC2 via a self-hosted runner, health-check verification |
| 3 | Kubernetes (Terraform-provisioned), then Helm chart deployed with Argo CD |
| 4 | Pipeline switched to GitOps: CD commits the tag, Argo CD deploys |
| 5 | Secrets moved to SSM Parameter Store + External Secrets Operator, Mongo auth on |
| 6 | Pod hardening + Kyverno in Enforce mode, managed by Argo CD, Policy Reporter |
| 7 | Trivy gate, Cosign keyless signing, signed SBOM attestations, Kyverno image verification |
| 8 | OWASP ZAP DAST in CI + Nginx security headers |
| 9 | Terraform pipeline: OIDC, Checkov, PR plan, approval-gated apply |

Along the way I ran a break-fix "gauntlet" on this repo (Docker, GitHub Actions and CD rounds) where bugs were planted and I diagnosed them blind. Some of the more useful real-world fixes are written up in [docs/security.md](docs/security.md#6-lessons-from-building-it).

## What's next

- Run DAST against the real Helm chart in a `kind` cluster instead of Compose
- Replace the ESO IAM user with IRSA once on EKS; customer-managed KMS key for SSM
- Kubernetes NetworkPolicies (default-deny in `tenacity`)
- Falco runtime detection on a dedicated home-lab cluster
- Pin all third-party GitHub Actions to commit SHAs

---

**Evans Ayimadu** — DevSecOps Engineer · [LinkedIn](https://linkedin.com/in/evansayimadu)
