From 15cd096d604f4826e4010da9f907405e597e3768 Mon Sep 17 00:00:00 2001
From: x <x@x>
Date: Wed, 2 Dec 2026 08:36:34 -0600
Subject: [PATCH] Add portfolio README and security write-up; move assignment
 brief to docs/

---
 README.md          | 714 ++++++++++-----------------------------------
 docs/ASSIGNMENT.md | 590 +++++++++++++++++++++++++++++++++++++
 docs/security.md   | 143 +++++++++
 3 files changed, 892 insertions(+), 555 deletions(-)
 create mode 100644 docs/ASSIGNMENT.md
 create mode 100644 docs/security.md

diff --git a/README.md b/README.md
index a59f63e..456de5b 100644
--- a/README.md
+++ b/README.md
@@ -1,590 +1,194 @@
-# 🚀 DevOps Assignment — Tenacity Systems
+# Tenacity — a DevSecOps pipeline, built end to end
 
-> **Build it. Automate it. Deploy it. Verify it.**
+Tenacity is a three-tier web app (Nginx frontend, Flask API, MongoDB). The app is small on purpose. The point of this repo is everything around it: **how code gets from a `git push` to a hardened Kubernetes pod, and what has to be true before it's allowed to run.**
 
----
-
-## 📋 Assignment Overview
-
-Welcome to your next DevOps challenge!
-
-You have been given a **three-tier web application** for a fictional technology company called **Tenacity Systems**.
-
-Your task is to take this application and build a complete **CI/CD pipeline using GitHub Actions**.
-
-The pipeline should automatically:
-
-
-Test
-  ↓
-Build
-  ↓
-Push
-  ↓
-Deploy
-  ↓
-Verify
+It started as a Docker Compose → EC2 CI/CD assignment ([original brief](docs/ASSIGNMENT.md)). I kept building on it until it became a GitOps, policy-enforced, signed-supply-chain platform.
 
-You will use **Docker, Docker Compose, GitHub Actions and Docker Hub**.
-
-> ⚠️ **Kubernetes is NOT required for this assignment.**
+> **Status:** production-grade build, running on a local Kubernetes cluster (minikube). No live traffic, but every control below is real, in this repo, and tested.
 >
-> Use **Docker and Docker Compose** for the deployment.
-
----
-
-# 🏗️ Application Architecture
-
-The application consists of three main components:
-
-| Component | Technology                    |
-| --------- | ----------------------------- |
-| Frontend  | HTML, CSS, JavaScript + Nginx |
-| API       | Python + Flask                |
-| Database  | MongoDB                       |
-
-The application follows this basic architecture:
-
-
-                    ┌───────────────┐
-                    │    Browser    │
-                    └───────┬───────┘
-                            │
-                            ▼
-                  ┌───────────────────┐
-                  │     Frontend      │
-                  │      Nginx        │
-                  └─────────┬─────────┘
-                            │
-                            ▼
-                  ┌───────────────────┐
-                  │    Flask API      │
-                  └─────────┬─────────┘
-                            │
-                            ▼
-                  ┌───────────────────┐
-                  │     MongoDB       │
-                  └───────────────────┘
-
-
-The application has already been provided for you.
-
-### 🎨 Application Customisation
-
-You **may redesign or improve the application** if you wish.
-
-For example, you could improve:
-
-* The frontend design
-* Colours
-* Content
-* Layout
-* Additional functionality
-
-However, the main focus of this assignment is **DevOps and CI/CD**, not frontend development.
-
----
-
-# 🎯 Your Mission
-
-Your goal is to create an automated process that takes code from GitHub and ends with a running application deployed using Docker.
-
-By the end of the assignment, you should be able to demonstrate:
-
-```text
-Developer
-    │
-    │ git push
-    ▼
- GitHub
-    │
-    ▼
-GitHub Actions
-    │
-    ├── Test
-    │
-    ├── Build Docker Images
-    │
-    ├── Push to Docker Hub
-    │
-    ├── Deploy with Docker Compose
-    │
-    └── Verify Application
-    │
-    ▼
-Running Application
-```
-
----
-
-# 1️⃣ Create a GitHub Repository
-
-Create a GitHub repository for your project.
-
-Push the supplied application code into the repository.
-
-Your repository should contain:
-
-* Frontend application
-* API application
-* Dockerfiles
-* Docker Compose configuration
-* GitHub Actions workflow
-
-Your GitHub Actions workflow should be located inside:
+> 📄 **Security design, threat model and accepted risks → [docs/security.md](docs/security.md)**
+
+---
+
+## What happens on every push to `main`
+
+```mermaid
+flowchart LR
+    A[git push] --> B[pytest]
+    B --> C[docker build]
+    C --> D{Trivy scan<br/>HIGH/CRITICAL}
+    D -- fail --> X[❌ stop]
+    D -- pass --> E[Run images<br/>with Compose]
+    E --> F{OWASP ZAP<br/>baseline}
+    F -- fail --> X
+    F -- pass --> G[Push to Docker Hub<br/>tag = commit SHA]
+    G --> H[Cosign sign<br/>by digest, keyless]
+    H --> I[SBOM attestation<br/>CycloneDX]
+    I --> J[CD bot commits new tag<br/>to values.yaml]
+    J --> K[Argo CD syncs]
+    K --> L{Kyverno admission}
+    L -- unsigned / root / no SBOM --> X
+    L -- pass --> M[✅ Pods running]
+```
+
+1. **Test** — `pytest` on the API. Pull requests stop here; nothing is built or deployed from a PR.
+2. **Build + scan** — both images are built, then **Trivy** fails the job on any fixable HIGH or CRITICAL CVE, *before* anything is pushed.
+3. **DAST** — the exact images that were just scanned are started with Docker Compose and attacked with an **OWASP ZAP** baseline scan. The HTML report is kept as a build artifact.
+4. **Push** — images go to Docker Hub tagged with the full commit SHA.
+5. **Sign + attest** — **Cosign** signs each image *by digest* using GitHub's OIDC identity (no keys stored anywhere), then attaches a signed **CycloneDX SBOM**.
+6. **GitOps deploy** — a separate CD workflow writes the new SHA into `charts/tenacity/values.yaml` and commits it. **Argo CD** sees the commit and rolls it out. The pipeline never touches the cluster directly.
+7. **Admission** — **Kyverno** rejects any Tenacity pod whose image isn't signed by *this* workflow on `main`, has no SBOM, or doesn't meet the pod-hardening rules.
+
+Infrastructure has its own pipeline: **Checkov → `terraform plan` on PR → `terraform apply` on `main` behind a manual approval**, with AWS access through short-lived OIDC credentials.
+
+---
+
+## Architecture
+
+```mermaid
+flowchart TB
+    subgraph GH[GitHub]
+        CI[Tenacity CI<br/>build-and-push.yml]
+        CD[Tenacity CD<br/>deploy-and-verify.yml]
+        TF[terraform.yml]
+        REPO[(webapp-Evans repo)]
+    end
+
+    subgraph AWS[AWS us-east-2]
+        SSM[(SSM Parameter Store<br/>/tenacity/mongo/*)]
+        S3[(S3 Terraform state)]
+        OIDC[IAM OIDC provider<br/>plan + apply roles]
+    end
+
+    HUB[(Docker Hub<br/>signed images + SBOMs)]
+
+    subgraph K8S[Kubernetes — namespace tenacity]
+        ARGO[Argo CD]
+        KYV[Kyverno]
+        ESO[External Secrets Operator]
+        FE[frontend x3<br/>nginx-unprivileged]
+        API[api x3<br/>Flask]
+        DB[(mongo + PVC)]
+    end
+
+    CI -- push / sign --> HUB
+    CD -- commit tag --> REPO
+    REPO -- watched by --> ARGO
+    ARGO -- deploys --> FE & API & DB
+    KYV -. verifies .-> HUB
+    TF -- OIDC --> OIDC
+    TF --> S3
+    TF --> SSM
+    ESO -- reads --> SSM
+    ESO -- creates Secret mongo-auth --> API
+    FE -- /api/ --> API --> DB
+```
+
+| Layer | Tooling |
+|---|---|
+| App | Nginx (frontend + reverse proxy), Python 3.12 / Flask, MongoDB 8.0 |
+| CI | GitHub Actions, Docker, pytest |
+| Supply chain | Trivy (scan + SBOM), Cosign keyless signing, CycloneDX attestations |
+| DAST | OWASP ZAP baseline |
+| CD / GitOps | Helm chart, Argo CD (auto-sync, self-heal) |
+| Policy | Kyverno `ValidatingPolicy` + `ImageValidatingPolicy` (CEL), Policy Reporter |
+| Secrets | AWS SSM Parameter Store → External Secrets Operator → Kubernetes Secret |
+| IaC | Terraform (S3 backend with native locking), Checkov, GitHub OIDC → IAM roles |
+| Observability | Prometheus + Grafana (installed separately, not in this repo) |
+
+---
+
+## Repository map
 
 ```text
 .github/workflows/
+  build-and-push.yml      CI: test → build → Trivy → ZAP → push → sign → SBOM attest
+  deploy-and-verify.yml   CD: writes the new image SHA into values.yaml (GitOps)
+  terraform.yml           IaC: Checkov → plan (PR) → approved apply (main)
+api/                      Flask API, tests, Dockerfile
+frontend/                 Static site, nginx.conf (security headers), Dockerfile
+charts/tenacity/          Helm chart deployed by Argo CD
+policies/kyverno/         Pod-hardening and image-verification policies
+argocd/                   Argo CD Application that syncs the Kyverno policies
+tests/kyverno/            Pods used to prove the policies allow/deny correctly
+terraform/github-oidc/    Bootstrap: GitHub OIDC provider + plan/apply roles
+terraform/aws-secrets/    SSM parameters + least-privilege IAM for External Secrets
+docker-compose.yml        Local dev, and the stack ZAP scans in CI
+k8s/                      Original raw manifests (superseded by the Helm chart)
+docs/                     Security write-up and the original assignment brief
 ```
 
 ---
 
-# 2️⃣ Run the Application Locally
-
-Before creating your CI/CD pipeline, make sure the application works locally.
-
-Use Docker Compose to start the application.
-
-The application should be accessible on:
-
-```text
-http://localhost:8080
-```
-
-Confirm that:
-
-* The frontend loads correctly.
-* The API is working.
-* The application can communicate with MongoDB.
-* The contact/enquiry functionality works.
-
-You should understand the application before automating its deployment.
-
----
-
-# 3️⃣ 🐳 Docker Hub
-
-Create **two Docker Hub repositories** for your application.
-
-Use:
-
-```text
-tenacity-frontend
-tenacity-api
-```
-
-Your images should look similar to:
-
-```text
-YOUR_USERNAME/tenacity-frontend
-YOUR_USERNAME/tenacity-api
-```
-
-For example:
-
-```text
-student123/tenacity-frontend
-student123/tenacity-api
-```
-
-MongoDB does **not** need to be built by you.
-
-Use the MongoDB image provided in the Docker Compose configuration.
-
----
-
-# 4️⃣ 🔐 GitHub Secrets
-
-Your GitHub Actions pipeline needs to authenticate with Docker Hub.
-
-Create the following GitHub repository secrets:
-
-```text
-DOCKERHUB_USERNAME
-DOCKERHUB_TOKEN
-```
-
-Use a **Docker Hub access token**.
-
-### ⚠️ Security Requirement
-
-Do **not**:
-
-* Hard-code your Docker Hub password.
-* Hard-code your Docker Hub token.
-* Commit credentials to Git.
-* Expose credentials in workflow logs.
-
-Credentials must be handled securely using **GitHub Secrets**.
-
----
-
-# 5️⃣ ⚙️ Build the GitHub Actions Pipeline
-
-Create a GitHub Actions workflow that follows this process:
-
-```text
-┌─────────┐
-│  TEST   │
-└────┬────┘
-     │
-     ▼
-┌─────────┐
-│  BUILD  │
-└────┬────┘
-     │
-     ▼
-┌─────────┐
-│  PUSH   │
-└────┬────┘
-     │
-     ▼
-┌─────────┐
-│ DEPLOY  │
-└────┬────┘
-     │
-     ▼
-┌─────────┐
-│ VERIFY  │
-└─────────┘
-```
-
-Your workflow should contain the following stages.
-
----
-
-## 🧪 Stage 1 — Test
-
-Create a GitHub Actions job that:
-
-* Checks out the repository.
-* Sets up Python.
-* Installs the API requirements.
-* Runs the API tests using `pytest`.
-
-The pipeline must fail if the tests fail.
-
-Testing must happen **before deployment**.
-
----
-
-# 🐳 Stage 2 — Build
-
-Build the two application Docker images:
-
-```text
-tenacity-frontend
-tenacity-api
-```
-
-Use the Dockerfiles supplied with the project.
-
-You do **not** need to build the MongoDB image.
-
----
-
-# 📦 Stage 3 — Push
-
-Authenticate to Docker Hub using your GitHub Secrets.
-
-Push both application images to Docker Hub.
-
-Each image must have at least **two tags**:
-
-```text
-latest
-```
-
-and:
-
-```text
-Git commit SHA
-```
-
-For example:
-
-```text
-yourusername/tenacity-api:latest
-```
-
-and:
-
-```text
-yourusername/tenacity-api:<commit-sha>
-```
-
-Do the same for the frontend image.
-
----
-
-# 🚀 Stage 4 — Deploy
-
-Deploy the application using:
-
-```text
-Docker Compose
-```
-
-The deployment should run on a:
-
-* Docker-enabled server
-* GitHub Actions self-hosted runner
-
-Your deployment should:
-
-1. Pull the application images from Docker Hub.
-2. Start the application using Docker Compose.
-3. Keep MongoDB data persistent.
-4. Make the frontend available on port:
-
-```text
-8080
-```
-
-### Important
-
-The application images should **not be manually built on the deployment server**.
-
-The expected flow is:
-
-```text
-GitHub Actions
-      │
-      │ Build
-      ▼
-Docker Images
-      │
-      │ Push
-      ▼
-Docker Hub
-      │
-      │ Pull
-      ▼
-Deployment Server
-      │
-      ▼
-Docker Compose
-```
-
----
-
-# ❤️ Stage 5 — Verify
-
-After deployment, your pipeline must verify that the application is working.
-
-Use the API health endpoint:
-
-```text
-http://localhost:8080/api/health
-```
-
-The workflow should fail if the application is not healthy.
-
-A successful deployment should show that the API and database are available.
-
----
-
-# 🔀 Pull Requests vs Main Branch
-
-Your workflow should handle pull requests and the `main` branch appropriately.
-
-### Pull Request
-
-When a pull request is created, your workflow should at least:
-
-```text
-Run Tests
-```
-
-A pull request should **not deploy the application**.
-
-### Main Branch
-
-When changes are pushed or merged into `main`, the pipeline should perform the complete process:
-
-```text
-Test
-  ↓
-Build
-  ↓
-Push
-  ↓
-Deploy
-  ↓
-Verify
-```
-
----
-
-# 📁 Expected Project Structure
+## Run it
 
-Your project should contain the application and CI/CD configuration.
+### Locally with Docker Compose
 
-At minimum, you should have:
-
-```text
-project/
-│
-├── api/
-│   └── Dockerfile
-│
-├── frontend/
-│   └── Dockerfile
-│
-├── docker-compose.yml
-│
-└── .github/
-    └── workflows/
-        └── deploy.yml
+```bash
+docker compose up -d --build
+curl http://localhost:8080/api/health
+# {"database":"ok","service":"pki-api","status":"ok"}
 ```
 
----
+Open <http://localhost:8080>. Compose is for local development only. It runs Mongo **without** authentication (see [accepted risks](docs/security.md#4-accepted-risks-and-known-gaps)).
 
-# 📤 Required Deliverables
+### On Kubernetes
 
-At the end of the assignment, submit the following.
+The cluster path assumes Argo CD, Kyverno and External Secrets Operator are already installed.
 
-## 1. GitHub Repository
+```bash
+# 1. Create the AWS side (SSM parameters + ESO IAM user) — normally done by the Terraform pipeline
+cd terraform/aws-secrets && terraform init -backend-config=... && terraform apply
 
-Provide the URL of your GitHub repository.
+# 2. Point Argo CD at the chart and the policies
+kubectl apply -f argocd/kyverno-policies.yaml
+#    (plus an Argo CD Application for charts/tenacity in namespace tenacity)
 
-```text
-https://github.com/YOUR_USERNAME/YOUR_REPOSITORY
+# 3. Check
+kubectl -n tenacity get pods
+kubectl -n tenacity port-forward svc/frontend 8080:80
 ```
 
----
-
-## 2. GitHub Actions Workflow
+### Prove the controls work
 
-Your workflow must be included in:
+```bash
+# Signed pipeline image → allowed. Unsigned image → denied. Mongo (third-party) → allowed.
+kubectl apply --dry-run=server -f tests/kyverno/signed-pod.yml
+kubectl apply --dry-run=server -f tests/kyverno/unsigned-pod.yml   # expect: denied
+kubectl apply --dry-run=server -f tests/kyverno/mongo-pod.yml
 
-```text
-.github/workflows/
-```
-
----
-
-## 3. Dockerfiles
-
-Include:
-
-```text
-frontend/Dockerfile
-api/Dockerfile
+# Verify a published image yourself
+cosign verify docker.io/raspino47/tenacity-api:<sha> \
+  --certificate-identity "https://github.com/Tenacity-Systems/webapp-Evans/.github/workflows/build-and-push.yml@refs/heads/main" \
+  --certificate-oidc-issuer "https://token.actions.githubusercontent.com"
 ```
 
 ---
 
-## 4. Docker Compose
-
-Include:
-
-```text
-docker-compose.yml
-```
-
----
-
-## 5. Successful GitHub Actions Run
-
-Provide a screenshot showing your GitHub Actions pipeline completing successfully.
-
-The screenshot should clearly show the required stages completing successfully.
-
----
-
-## 6. Running Application
-
-Provide a screenshot showing the **Tenacity Systems website running through Docker**.
-
-The application should be accessed through the Docker deployment, for example:
+## How it got here
 
-```text
-http://<server-ip>:8080
-```
-
-Do not submit a screenshot of a locally opened HTML file such as:
-
-```text
-file:///...
-```
+| Stage | What was added |
+|---|---|
+| 1 | Docker Compose app, GitHub Actions test → build → push, SHA-tagged images |
+| 2 | CD to EC2 via a self-hosted runner, health-check verification |
+| 3 | Kubernetes (Terraform-provisioned), then Helm chart deployed with Argo CD |
+| 4 | Pipeline switched to GitOps: CD commits the tag, Argo CD deploys |
+| 5 | Secrets moved to SSM Parameter Store + External Secrets Operator, Mongo auth on |
+| 6 | Pod hardening + Kyverno in Enforce mode, managed by Argo CD, Policy Reporter |
+| 7 | Trivy gate, Cosign keyless signing, signed SBOM attestations, Kyverno image verification |
+| 8 | OWASP ZAP DAST in CI + Nginx security headers |
+| 9 | Terraform pipeline: OIDC, Checkov, PR plan, approval-gated apply |
 
----
+Along the way I ran a break-fix "gauntlet" on this repo (Docker, GitHub Actions and CD rounds) where bugs were planted and I diagnosed them blind. Some of the more useful real-world fixes are written up in [docs/security.md](docs/security.md#6-lessons-from-building-it).
 
-## 7. Health Check
+## What's next
 
-Provide a screenshot showing the API health endpoint working:
-
-```text
-/api/health
-```
+- Run DAST against the real Helm chart in a `kind` cluster instead of Compose
+- Replace the ESO IAM user with IRSA once on EKS; customer-managed KMS key for SSM
+- Kubernetes NetworkPolicies (default-deny in `tenacity`)
+- Falco runtime detection on a dedicated home-lab cluster
+- Pin all third-party GitHub Actions to commit SHAs
 
 ---
 
-## 8. Docker Hub
-
-Provide evidence that both application images have been successfully pushed to Docker Hub.
-
-You should be able to show:
-
-```text
-tenacity-frontend
-```
-
-and:
-
-```text
-tenacity-api
-```
-
-Your completed pipeline should achieve:
-
-```text
-                 ┌──────────────┐
-                 │    GitHub    │
-                 └──────┬───────┘
-                        │
-                        ▼
-                 ┌──────────────┐
-                 │     TEST     │
-                 └──────┬───────┘
-                        │
-                        ▼
-                 ┌──────────────┐
-                 │     BUILD    │
-                 │    DOCKER    │
-                 └──────┬───────┘
-                        │
-                        ▼
-                 ┌──────────────┐
-                 │     PUSH     │
-                 │  DOCKER HUB  │
-                 └──────┬───────┘
-                        │
-                        ▼
-                 ┌──────────────┐
-                 │    DEPLOY    │
-                 │    COMPOSE   │
-                 └──────┬───────┘
-                        │
-                        ▼
-                 ┌──────────────┐
-                 │    VERIFY    │
-                 │   HEALTH     │
-                 └──────┬───────┘
-                        │
-                        ▼
-                 ┌──────────────┐
-                 │   SUCCESS!   │
-                 │ APPLICATION  │
-                 │    RUNNING   │
-                 └──────────────┘
-```
-
-## 🏆 Good luck!
-
-**Build something reliable. Automate everything you can. And remember — if it works once manually, the real DevOps challenge is making it work automatically every time.**
-
-```
-```
-
+**Evans Ayimadu** — DevSecOps Engineer · [LinkedIn](https://linkedin.com/in/evansayimadu)
diff --git a/docs/ASSIGNMENT.md b/docs/ASSIGNMENT.md
new file mode 100644
index 0000000..a59f63e
--- /dev/null
+++ b/docs/ASSIGNMENT.md
@@ -0,0 +1,590 @@
+# 🚀 DevOps Assignment — Tenacity Systems
+
+> **Build it. Automate it. Deploy it. Verify it.**
+
+---
+
+## 📋 Assignment Overview
+
+Welcome to your next DevOps challenge!
+
+You have been given a **three-tier web application** for a fictional technology company called **Tenacity Systems**.
+
+Your task is to take this application and build a complete **CI/CD pipeline using GitHub Actions**.
+
+The pipeline should automatically:
+
+
+Test
+  ↓
+Build
+  ↓
+Push
+  ↓
+Deploy
+  ↓
+Verify
+
+You will use **Docker, Docker Compose, GitHub Actions and Docker Hub**.
+
+> ⚠️ **Kubernetes is NOT required for this assignment.**
+>
+> Use **Docker and Docker Compose** for the deployment.
+
+---
+
+# 🏗️ Application Architecture
+
+The application consists of three main components:
+
+| Component | Technology                    |
+| --------- | ----------------------------- |
+| Frontend  | HTML, CSS, JavaScript + Nginx |
+| API       | Python + Flask                |
+| Database  | MongoDB                       |
+
+The application follows this basic architecture:
+
+
+                    ┌───────────────┐
+                    │    Browser    │
+                    └───────┬───────┘
+                            │
+                            ▼
+                  ┌───────────────────┐
+                  │     Frontend      │
+                  │      Nginx        │
+                  └─────────┬─────────┘
+                            │
+                            ▼
+                  ┌───────────────────┐
+                  │    Flask API      │
+                  └─────────┬─────────┘
+                            │
+                            ▼
+                  ┌───────────────────┐
+                  │     MongoDB       │
+                  └───────────────────┘
+
+
+The application has already been provided for you.
+
+### 🎨 Application Customisation
+
+You **may redesign or improve the application** if you wish.
+
+For example, you could improve:
+
+* The frontend design
+* Colours
+* Content
+* Layout
+* Additional functionality
+
+However, the main focus of this assignment is **DevOps and CI/CD**, not frontend development.
+
+---
+
+# 🎯 Your Mission
+
+Your goal is to create an automated process that takes code from GitHub and ends with a running application deployed using Docker.
+
+By the end of the assignment, you should be able to demonstrate:
+
+```text
+Developer
+    │
+    │ git push
+    ▼
+ GitHub
+    │
+    ▼
+GitHub Actions
+    │
+    ├── Test
+    │
+    ├── Build Docker Images
+    │
+    ├── Push to Docker Hub
+    │
+    ├── Deploy with Docker Compose
+    │
+    └── Verify Application
+    │
+    ▼
+Running Application
+```
+
+---
+
+# 1️⃣ Create a GitHub Repository
+
+Create a GitHub repository for your project.
+
+Push the supplied application code into the repository.
+
+Your repository should contain:
+
+* Frontend application
+* API application
+* Dockerfiles
+* Docker Compose configuration
+* GitHub Actions workflow
+
+Your GitHub Actions workflow should be located inside:
+
+```text
+.github/workflows/
+```
+
+---
+
+# 2️⃣ Run the Application Locally
+
+Before creating your CI/CD pipeline, make sure the application works locally.
+
+Use Docker Compose to start the application.
+
+The application should be accessible on:
+
+```text
+http://localhost:8080
+```
+
+Confirm that:
+
+* The frontend loads correctly.
+* The API is working.
+* The application can communicate with MongoDB.
+* The contact/enquiry functionality works.
+
+You should understand the application before automating its deployment.
+
+---
+
+# 3️⃣ 🐳 Docker Hub
+
+Create **two Docker Hub repositories** for your application.
+
+Use:
+
+```text
+tenacity-frontend
+tenacity-api
+```
+
+Your images should look similar to:
+
+```text
+YOUR_USERNAME/tenacity-frontend
+YOUR_USERNAME/tenacity-api
+```
+
+For example:
+
+```text
+student123/tenacity-frontend
+student123/tenacity-api
+```
+
+MongoDB does **not** need to be built by you.
+
+Use the MongoDB image provided in the Docker Compose configuration.
+
+---
+
+# 4️⃣ 🔐 GitHub Secrets
+
+Your GitHub Actions pipeline needs to authenticate with Docker Hub.
+
+Create the following GitHub repository secrets:
+
+```text
+DOCKERHUB_USERNAME
+DOCKERHUB_TOKEN
+```
+
+Use a **Docker Hub access token**.
+
+### ⚠️ Security Requirement
+
+Do **not**:
+
+* Hard-code your Docker Hub password.
+* Hard-code your Docker Hub token.
+* Commit credentials to Git.
+* Expose credentials in workflow logs.
+
+Credentials must be handled securely using **GitHub Secrets**.
+
+---
+
+# 5️⃣ ⚙️ Build the GitHub Actions Pipeline
+
+Create a GitHub Actions workflow that follows this process:
+
+```text
+┌─────────┐
+│  TEST   │
+└────┬────┘
+     │
+     ▼
+┌─────────┐
+│  BUILD  │
+└────┬────┘
+     │
+     ▼
+┌─────────┐
+│  PUSH   │
+└────┬────┘
+     │
+     ▼
+┌─────────┐
+│ DEPLOY  │
+└────┬────┘
+     │
+     ▼
+┌─────────┐
+│ VERIFY  │
+└─────────┘
+```
+
+Your workflow should contain the following stages.
+
+---
+
+## 🧪 Stage 1 — Test
+
+Create a GitHub Actions job that:
+
+* Checks out the repository.
+* Sets up Python.
+* Installs the API requirements.
+* Runs the API tests using `pytest`.
+
+The pipeline must fail if the tests fail.
+
+Testing must happen **before deployment**.
+
+---
+
+# 🐳 Stage 2 — Build
+
+Build the two application Docker images:
+
+```text
+tenacity-frontend
+tenacity-api
+```
+
+Use the Dockerfiles supplied with the project.
+
+You do **not** need to build the MongoDB image.
+
+---
+
+# 📦 Stage 3 — Push
+
+Authenticate to Docker Hub using your GitHub Secrets.
+
+Push both application images to Docker Hub.
+
+Each image must have at least **two tags**:
+
+```text
+latest
+```
+
+and:
+
+```text
+Git commit SHA
+```
+
+For example:
+
+```text
+yourusername/tenacity-api:latest
+```
+
+and:
+
+```text
+yourusername/tenacity-api:<commit-sha>
+```
+
+Do the same for the frontend image.
+
+---
+
+# 🚀 Stage 4 — Deploy
+
+Deploy the application using:
+
+```text
+Docker Compose
+```
+
+The deployment should run on a:
+
+* Docker-enabled server
+* GitHub Actions self-hosted runner
+
+Your deployment should:
+
+1. Pull the application images from Docker Hub.
+2. Start the application using Docker Compose.
+3. Keep MongoDB data persistent.
+4. Make the frontend available on port:
+
+```text
+8080
+```
+
+### Important
+
+The application images should **not be manually built on the deployment server**.
+
+The expected flow is:
+
+```text
+GitHub Actions
+      │
+      │ Build
+      ▼
+Docker Images
+      │
+      │ Push
+      ▼
+Docker Hub
+      │
+      │ Pull
+      ▼
+Deployment Server
+      │
+      ▼
+Docker Compose
+```
+
+---
+
+# ❤️ Stage 5 — Verify
+
+After deployment, your pipeline must verify that the application is working.
+
+Use the API health endpoint:
+
+```text
+http://localhost:8080/api/health
+```
+
+The workflow should fail if the application is not healthy.
+
+A successful deployment should show that the API and database are available.
+
+---
+
+# 🔀 Pull Requests vs Main Branch
+
+Your workflow should handle pull requests and the `main` branch appropriately.
+
+### Pull Request
+
+When a pull request is created, your workflow should at least:
+
+```text
+Run Tests
+```
+
+A pull request should **not deploy the application**.
+
+### Main Branch
+
+When changes are pushed or merged into `main`, the pipeline should perform the complete process:
+
+```text
+Test
+  ↓
+Build
+  ↓
+Push
+  ↓
+Deploy
+  ↓
+Verify
+```
+
+---
+
+# 📁 Expected Project Structure
+
+Your project should contain the application and CI/CD configuration.
+
+At minimum, you should have:
+
+```text
+project/
+│
+├── api/
+│   └── Dockerfile
+│
+├── frontend/
+│   └── Dockerfile
+│
+├── docker-compose.yml
+│
+└── .github/
+    └── workflows/
+        └── deploy.yml
+```
+
+---
+
+# 📤 Required Deliverables
+
+At the end of the assignment, submit the following.
+
+## 1. GitHub Repository
+
+Provide the URL of your GitHub repository.
+
+```text
+https://github.com/YOUR_USERNAME/YOUR_REPOSITORY
+```
+
+---
+
+## 2. GitHub Actions Workflow
+
+Your workflow must be included in:
+
+```text
+.github/workflows/
+```
+
+---
+
+## 3. Dockerfiles
+
+Include:
+
+```text
+frontend/Dockerfile
+api/Dockerfile
+```
+
+---
+
+## 4. Docker Compose
+
+Include:
+
+```text
+docker-compose.yml
+```
+
+---
+
+## 5. Successful GitHub Actions Run
+
+Provide a screenshot showing your GitHub Actions pipeline completing successfully.
+
+The screenshot should clearly show the required stages completing successfully.
+
+---
+
+## 6. Running Application
+
+Provide a screenshot showing the **Tenacity Systems website running through Docker**.
+
+The application should be accessed through the Docker deployment, for example:
+
+```text
+http://<server-ip>:8080
+```
+
+Do not submit a screenshot of a locally opened HTML file such as:
+
+```text
+file:///...
+```
+
+---
+
+## 7. Health Check
+
+Provide a screenshot showing the API health endpoint working:
+
+```text
+/api/health
+```
+
+---
+
+## 8. Docker Hub
+
+Provide evidence that both application images have been successfully pushed to Docker Hub.
+
+You should be able to show:
+
+```text
+tenacity-frontend
+```
+
+and:
+
+```text
+tenacity-api
+```
+
+Your completed pipeline should achieve:
+
+```text
+                 ┌──────────────┐
+                 │    GitHub    │
+                 └──────┬───────┘
+                        │
+                        ▼
+                 ┌──────────────┐
+                 │     TEST     │
+                 └──────┬───────┘
+                        │
+                        ▼
+                 ┌──────────────┐
+                 │     BUILD    │
+                 │    DOCKER    │
+                 └──────┬───────┘
+                        │
+                        ▼
+                 ┌──────────────┐
+                 │     PUSH     │
+                 │  DOCKER HUB  │
+                 └──────┬───────┘
+                        │
+                        ▼
+                 ┌──────────────┐
+                 │    DEPLOY    │
+                 │    COMPOSE   │
+                 └──────┬───────┘
+                        │
+                        ▼
+                 ┌──────────────┐
+                 │    VERIFY    │
+                 │   HEALTH     │
+                 └──────┬───────┘
+                        │
+                        ▼
+                 ┌──────────────┐
+                 │   SUCCESS!   │
+                 │ APPLICATION  │
+                 │    RUNNING   │
+                 └──────────────┘
+```
+
+## 🏆 Good luck!
+
+**Build something reliable. Automate everything you can. And remember — if it works once manually, the real DevOps challenge is making it work automatically every time.**
+
+```
+```
+
diff --git a/docs/security.md b/docs/security.md
new file mode 100644
index 0000000..0eeff29
--- /dev/null
+++ b/docs/security.md
@@ -0,0 +1,143 @@
+# Tenacity — Security Design
+
+This document explains what Tenacity protects, which threats each control addresses, how each control was tested, and which risks were knowingly accepted. All file paths refer to this repository.
+
+**Scope:** the CI/CD pipelines, container images, the Kubernetes deployment (namespace `tenacity`), secrets handling, and the Terraform that manages AWS resources.
+**Environment:** minikube for Kubernetes, AWS `us-east-2` for secrets and Terraform state, Docker Hub for images.
+**Last reviewed:** December 2026
+
+---
+
+## 1. What we're protecting
+
+| Asset | Why it matters |
+|---|---|
+| Container images in Docker Hub | Whatever is in them runs in the cluster |
+| The path from commit to cluster | If an attacker can change it, they don't need to touch the cluster at all |
+| MongoDB credentials | They grant full access to the enquiry data |
+| AWS account (SSM parameters, IAM, Terraform state) | Holds the secrets and the IAM that controls everything else |
+| Enquiry data (names, emails, messages) | Personal data that users submit |
+
+## 2. Threat model
+
+| # | Threat | Control | Where |
+|---|---|---|---|
+| T1 | A known-vulnerable package ships to production | Trivy gate fails CI on fixable HIGH/CRITICAL CVEs **before push** | `build-and-push.yml` |
+| T2 | Someone pushes a tampered or hand-built image to Docker Hub and it gets deployed | Keyless Cosign signature bound to *this* workflow on `main`; Kyverno denies anything else | `build-and-push.yml`, `policies/kyverno/tenacity-verify-images.yaml` |
+| T3 | No one can answer "are we affected by CVE-X?" for a running image | Signed CycloneDX SBOM attached to every image digest; Kyverno requires it | same |
+| T4 | Web-layer weaknesses (missing headers, clickjacking, info leaks) | OWASP ZAP baseline against the built images in CI; hardened Nginx headers | `build-and-push.yml`, `frontend/nginx.conf` |
+| T5 | A compromised container escalates to the node | Non-root, no privilege escalation, drop ALL capabilities, read-only root FS, seccomp `RuntimeDefault`, no service-account token. Kyverno enforces these settings | `charts/tenacity/templates/*`, `policies/kyverno/tenacity-pod-security.yaml` |
+| T6 | Someone changes the cluster by hand (drift) | Argo CD auto-sync with `selfHeal` for both the app and the policies | Argo CD, `argocd/kyverno-policies.yaml` |
+| T7 | Database credentials leak through Git, images or CI logs | Credentials live only in SSM Parameter Store; External Secrets Operator syncs them into a Kubernetes Secret; Terraform uses write-only `value_wo` so the password never lands in state | `terraform/aws-secrets/` |
+| T8 | Long-lived AWS keys in GitHub get stolen | No AWS keys in GitHub at all. GitHub OIDC → short-lived STS credentials, trust pinned to the repo's numeric owner/repo IDs | `terraform/github-oidc/`, `terraform.yml` |
+| T9 | A malicious or careless PR changes real infrastructure | PRs get a read-only plan role; apply only runs on `main` inside the `terraform-prod` environment, which needs manual approval | `terraform.yml`, `roles.tf` |
+| T10 | Insecure IaC (open buckets, over-broad IAM) gets merged | Checkov scans `terraform/` on every PR and push; any skip needs a written reason inline | `terraform.yml` |
+| T11 | Pipeline credentials are broader than they need to be | Workflow default `contents: read`; `id-token: write` granted only to the jobs that sign or log in to AWS | all workflows |
+
+## 3. Controls in detail
+
+### 3.1 Build-time: scanning and DAST
+
+- **Trivy image gate.** A pinned Trivy version (`0.76.2`) scans each image with `--severity HIGH,CRITICAL --ignore-unfixed --exit-code 1`. It runs between `docker build` and `docker push`, so a failing image never reaches the registry.
+- **Base image hygiene.** The API image runs `apt-get upgrade` on `python:3.12-slim`. The frontend uses `nginx-unprivileged:1.30-alpine` and upgrades vulnerable Alpine packages, then drops back to UID 101. `pymongo` was bumped 4.15.1 → 4.18.3 to clear findings.
+- **Time-boxed exceptions.** `frontend/.trivyignore` accepts six Nginx CVEs that are fixed upstream in 1.30.7, which hadn't been published as an unprivileged image yet. Each entry carries `exp:2026-12-06`, so the gate starts failing again on its own if nobody comes back to it. The ignore file is passed **only** to the frontend scan.
+- **DAST.** The scanned images are retagged for Compose, started with `--no-build --wait`, and scanned by `zap-baseline.py`. Warnings don't fail the build (`-I`); FAIL-level alerts and ZAP errors do. The HTML report is uploaded as the `zap-baseline-report` artifact on every run.
+- **Fixes driven by ZAP:** `server_tokens off`, a strict `Content-Security-Policy` (`default-src 'self'`, `frame-ancestors 'none'`, `form-action 'self'`), `X-Frame-Options DENY`, `nosniff`, `Permissions-Policy`, COOP/COEP/CORP, `Referrer-Policy`, and the contact form changed to `POST`.
+
+### 3.2 Supply chain: signing and SBOMs
+
+- **Keyless signing.** `cosign sign` runs on the image **digest** (not a tag), using the job's GitHub OIDC token. The signature is recorded in the public Rekor transparency log. No signing key exists to leak.
+- **Identity, not just "signed".** Kyverno only accepts signatures whose certificate subject is exactly `https://github.com/Tenacity-Systems/webapp-Evans/.github/workflows/build-and-push.yml@refs/heads/main` with issuer `https://token.actions.githubusercontent.com`. An image signed from a fork, another branch or another workflow is rejected.
+- **SBOM attestation.** Trivy generates a CycloneDX SBOM per image and `cosign attest --type cyclonedx` attaches it, signed with the same identity. Kyverno requires both the signature and the attestation.
+- **Pinned installer.** `sigstore/cosign-installer` is pinned to a commit SHA, with the Cosign release pinned to `v3.1.6`.
+- **Scope.** The image policy matches `docker.io/raspino47/tenacity-*` only. Third-party images (Mongo) are deliberately out of scope; see accepted risks.
+
+### 3.3 Deploy-time: GitOps and admission control
+
+- **GitOps.** The CD workflow never calls `kubectl` or `helm`. It validates that the tag is a 40-character SHA, writes it to `values.yaml` with `yq`, runs `helm lint` and `helm template`, and commits. Argo CD deploys from Git, so every deploy is a reviewable commit and rollback is a `git revert`.
+- **Pod hardening (every workload):**
+
+  | Setting | api | frontend | mongo |
+  |---|---|---|---|
+  | `runAsNonRoot` / UID | ✅ 10001 | ✅ 101 | ✅ 999 |
+  | `allowPrivilegeEscalation: false` | ✅ | ✅ | ✅ |
+  | `capabilities.drop: [ALL]` | ✅ | ✅ | ✅ |
+  | `readOnlyRootFilesystem` | ✅ (+`/tmp` emptyDir) | ✅ | ✅ (+configdb, `/tmp` emptyDir) |
+  | `seccompProfile: RuntimeDefault` | ✅ | ✅ | ✅ |
+  | `automountServiceAccountToken: false` | ✅ | ✅ | ✅ |
+  | CPU/memory limits | ✅ | ✅ | ✅ |
+
+- **Kyverno in Enforce mode.** `tenacity-pod-security` (a CEL `ValidatingPolicy`) denies any pod in `tenacity` that breaks the rules above. `tenacity-verify-images` denies unsigned or SBOM-less Tenacity images, with `failurePolicy: Fail` so a Kyverno outage blocks deploys instead of silently allowing them.
+- **Policies are GitOps too.** The Argo CD app `kyverno-policies` syncs `policies/kyverno/` with `selfHeal: true`, so a policy deleted or edited by hand is restored. (This was tested.)
+- **Visibility.** Policy Reporter shows Kyverno PolicyReports in a dashboard.
+
+### 3.4 Secrets
+
+```text
+GitHub env secret MONGO_PASSWORD (terraform-prod only)
+      │  value_wo (never written to state)
+      ▼
+AWS SSM Parameter Store  /tenacity/mongo/{username,password,uri}  (SecureString)
+      │  ESO reads with IAM user eso-tenacity → policy eso-tenacity-read
+      │  (ssm:GetParameter(s) on /tenacity/mongo/* only)
+      ▼
+Kubernetes Secret mongo-auth  →  env var MONGO_URI in the api pods
+```
+
+- The password Terraform variable is `sensitive` and `ephemeral`, and the parameters use `value_wo`, so the value never lands in `terraform.tfstate`.
+- Docker Hub access uses a token stored as a GitHub secret. The username is a repo variable, not a secret.
+
+### 3.5 Infrastructure pipeline
+
+- **Bootstrap stack** (`terraform/github-oidc`, applied once by hand) creates the GitHub OIDC provider and two roles:
+  - `github-tenacity-tf-plan`, which only a `pull_request` token from this repo can assume. It gets read-only access.
+  - `github-tenacity-tf-apply`, which only a token from the `terraform-prod` environment can assume.
+- **Trust is pinned to numeric IDs.** The `sub` claim is `repo:Tenacity-Systems@327612867/webapp-Evans@1364643765:...`, so a deleted-and-recreated repo with the same name can't inherit the trust.
+- **Approval gate.** `terraform-prod` has a required reviewer, is limited to `main`, and doesn't allow admin bypass. Apply runs the plan it just showed (`-out=tfplan` → `apply tfplan`).
+- **State.** S3 backend with native lockfile (`use_lockfile`). The bucket and backend config are passed at `init` time, not committed. A `concurrency` group stops two Terraform runs from racing on the same state.
+- **Checkov** runs before both plan and apply. The five skips are written inline with reasons (see below).
+
+## 4. Accepted risks and known gaps
+
+I'd rather list these myself than have a reviewer find them.
+
+| Risk / gap | Why it's accepted (for now) | Fix |
+|---|---|---|
+| ESO authenticates with a long-lived IAM user access key (Checkov `CKV_AWS_273`, `CKV_AWS_40` skipped) | minikube runs outside AWS, so IRSA isn't available. The user can only read `/tenacity/mongo/*` | IRSA / EKS Pod Identity on EKS |
+| SSM uses the AWS-managed `aws/ssm` key (`CKV_AWS_337` skipped) | Cost, for a lab | Customer-managed KMS key with a scoped key policy |
+| Plan role can decrypt the SecureStrings | The AWS provider refreshes SecureStrings with decryption, so a deny broke `plan`. Only PRs from this exact repo can assume the role | Move secret parameters into a stack the plan role doesn't refresh, or use a data-source-free design |
+| One reviewer on `terraform-prod`, and it's me | Solo project, so the gate is a deliberate pause rather than separation of duties | Second reviewer in a team setting |
+| ZAP scans the Compose stack, not the Helm deployment, and warnings don't fail | Fast and simple. Remaining warnings (cacheable content, "modern web app", anti-CSRF on a public no-login form) were reviewed | Run ZAP against the chart in a `kind` cluster; add a rules file |
+| Compose runs Mongo without auth | Local development only; never used in the cluster | Optional: mirror cluster auth in Compose |
+| `latest` tag is still pushed next to the SHA tag | Left over from the original assignment. The cluster only deploys by SHA and verifies by digest | Stop pushing `latest` |
+| Most third-party Actions pinned to a version tag, not a SHA | Only `cosign-installer` (the one in the signing path) is SHA-pinned so far | Pin all of them; let Dependabot update them |
+| `mongo:8.0.4` pulled by tag and not signature-verified | Third-party image, out of scope for the signing policy | Pin by digest; add a separate policy for trusted third-party images |
+| CD workflow has `contents: write` for the whole workflow | It needs it to commit the tag. Its only trigger is a successful CI run from this repo | Use a GitHub App token scoped to that one path |
+| No NetworkPolicies | Not built yet | Default-deny in `tenacity`, then allow frontend→api→mongo only |
+| Pod-security policy checks `containers` only | No init or ephemeral containers in the chart today | Extend the CEL rules to `initContainers` and `ephemeralContainers` |
+| Enquiry endpoint has no rate limiting | Demo app, no live traffic | Rate limiting at Nginx / ingress |
+| Six Nginx CVEs ignored in the frontend scan | Fix not yet available as an unprivileged image | Auto-expires 2026-12-06; bump to 1.30.7 and delete `.trivyignore` |
+| No runtime detection | Falco postponed until a home-lab cluster (not running it on minikube) | Falco with alerts |
+
+## 5. How each control was verified
+
+| Control | Test |
+|---|---|
+| Trivy gate | Gate failed on real frontend findings; fixed base image/packages until green |
+| Cosign identity | `cosign verify` passed with the correct identity and **failed** with a wrong one |
+| Kyverno image policy | Server-side dry runs in `tests/kyverno/`: signed → allowed, unsigned → denied, mongo → allowed |
+| Kyverno pod policy | A root pod was applied by hand and blocked |
+| Policy self-heal | A policy was changed by hand; Argo CD restored it |
+| Hardening | Checked inside the API pods: running as UID 10001, root filesystem read-only, `/tmp` writable. Frontend and Mongo pods confirmed running with their hardened settings |
+| Mongo auth | Authentication enabled and verified; API connects using the ESO-provided `MONGO_URI` |
+| OIDC trust | `aws sts get-caller-identity` step in every Terraform job shows the expected role |
+| Approval gate | Apply paused for review, approval email received, then ran |
+| DAST | ZAP findings reduced to three reviewed warnings; report attached to every CI run |
+
+## 6. Lessons from building it
+
+- **The OIDC `sub` claim wasn't what the docs example showed.** The plan role failed with `AccessDenied`. CloudTrail showed GitHub was sending the owner and repo **IDs** in `sub`, so the trust condition was updated to match. Takeaway: when an assume-role fails, read the real claim in CloudTrail instead of guessing.
+- **An approval gate isn't on until you've watched it pause.** The first apply ran with no approval because the required-reviewer setting hadn't saved; only the branch rule had. I fixed it, disabled admin bypass, and re-ran to confirm it paused.
+- **Signing the wrong digest.** After retagging images for the ZAP step, `RepoDigests[0]` pointed at the `pki-api` tag, and signing failed. The fix was to select the digest by repository name (`grep "^${IMAGE}@"`), which is also more correct in general.
+- **Least privilege meets provider behaviour.** A deliberate `kms:Decrypt` deny on the plan role broke `terraform plan`. I documented the trade-off as an accepted risk rather than quietly widening the policy.
+- **Exceptions need an expiry date.** Every Trivy ignore has `exp:`, so it can't become permanent by accident.
-- 
2.43.0

