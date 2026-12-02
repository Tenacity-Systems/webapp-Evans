# Tenacity — Security Design

This document explains what Tenacity protects, which threats each control addresses, how each control was tested, and which risks were knowingly accepted. All file paths refer to this repository.

**Scope:** the CI/CD pipelines, container images, the Kubernetes deployment (namespace `tenacity`), secrets handling, and the Terraform that manages AWS resources.
**Environment:** minikube for Kubernetes, AWS `us-east-2` for secrets and Terraform state, Docker Hub for images.
**Last reviewed:** December 2026

---

## 1. What we're protecting

| Asset | Why it matters |
|---|---|
| Container images in Docker Hub | Whatever is in them runs in the cluster |
| The path from commit to cluster | If an attacker can change it, they don't need to touch the cluster at all |
| MongoDB credentials | They grant full access to the enquiry data |
| AWS account (SSM parameters, IAM, Terraform state) | Holds the secrets and the IAM that controls everything else |
| Enquiry data (names, emails, messages) | Personal data that users submit |

## 2. Threat model

| # | Threat | Control | Where |
|---|---|---|---|
| T1 | A known-vulnerable package ships to production | Trivy gate fails CI on fixable HIGH/CRITICAL CVEs **before push** | `build-and-push.yml` |
| T2 | Someone pushes a tampered or hand-built image to Docker Hub and it gets deployed | Keyless Cosign signature bound to *this* workflow on `main`; Kyverno denies anything else | `build-and-push.yml`, `policies/kyverno/tenacity-verify-images.yaml` |
| T3 | No one can answer "are we affected by CVE-X?" for a running image | Signed CycloneDX SBOM attached to every image digest; Kyverno requires it | same |
| T4 | Web-layer weaknesses (missing headers, clickjacking, info leaks) | OWASP ZAP baseline against the built images in CI; hardened Nginx headers | `build-and-push.yml`, `frontend/nginx.conf` |
| T5 | A compromised container escalates to the node | Non-root, no privilege escalation, drop ALL capabilities, read-only root FS, seccomp `RuntimeDefault`, no service-account token. Kyverno enforces these settings | `charts/tenacity/templates/*`, `policies/kyverno/tenacity-pod-security.yaml` |
| T6 | Someone changes the cluster by hand (drift) | Argo CD auto-sync with `selfHeal` for both the app and the policies | Argo CD, `argocd/kyverno-policies.yaml` |
| T7 | Database credentials leak through Git, images or CI logs | Credentials live only in SSM Parameter Store; External Secrets Operator syncs them into a Kubernetes Secret; Terraform uses write-only `value_wo` so the password never lands in state | `terraform/aws-secrets/` |
| T8 | Long-lived AWS keys in GitHub get stolen | No AWS keys in GitHub at all. GitHub OIDC → short-lived STS credentials, trust pinned to the repo's numeric owner/repo IDs | `terraform/github-oidc/`, `terraform.yml` |
| T9 | A malicious or careless PR changes real infrastructure | PRs get a read-only plan role; apply only runs on `main` inside the `terraform-prod` environment, which needs manual approval | `terraform.yml`, `roles.tf` |
| T10 | Insecure IaC (open buckets, over-broad IAM) gets merged | Checkov scans `terraform/` on every PR and push; any skip needs a written reason inline | `terraform.yml` |
| T11 | Pipeline credentials are broader than they need to be | Workflow default `contents: read`; `id-token: write` granted only to the jobs that sign or log in to AWS | all workflows |

## 3. Controls in detail

### 3.1 Build-time: scanning and DAST

- **Trivy image gate.** A pinned Trivy version (`0.76.2`) scans each image with `--severity HIGH,CRITICAL --ignore-unfixed --exit-code 1`. It runs between `docker build` and `docker push`, so a failing image never reaches the registry.
- **Base image hygiene.** The API image runs `apt-get upgrade` on `python:3.12-slim`. The frontend uses `nginx-unprivileged:1.30-alpine` and upgrades vulnerable Alpine packages, then drops back to UID 101. `pymongo` was bumped 4.15.1 → 4.18.3 to clear findings.
- **Time-boxed exceptions.** `frontend/.trivyignore` accepts six Nginx CVEs that are fixed upstream in 1.30.7, which hadn't been published as an unprivileged image yet. Each entry carries `exp:2026-12-06`, so the gate starts failing again on its own if nobody comes back to it. The ignore file is passed **only** to the frontend scan.
- **DAST.** The scanned images are retagged for Compose, started with `--no-build --wait`, and scanned by `zap-baseline.py`. Warnings don't fail the build (`-I`); FAIL-level alerts and ZAP errors do. The HTML report is uploaded as the `zap-baseline-report` artifact on every run.
- **Fixes driven by ZAP:** `server_tokens off`, a strict `Content-Security-Policy` (`default-src 'self'`, `frame-ancestors 'none'`, `form-action 'self'`), `X-Frame-Options DENY`, `nosniff`, `Permissions-Policy`, COOP/COEP/CORP, `Referrer-Policy`, and the contact form changed to `POST`.

### 3.2 Supply chain: signing and SBOMs

- **Keyless signing.** `cosign sign` runs on the image **digest** (not a tag), using the job's GitHub OIDC token. The signature is recorded in the public Rekor transparency log. No signing key exists to leak.
- **Identity, not just "signed".** Kyverno only accepts signatures whose certificate subject is exactly `https://github.com/Tenacity-Systems/webapp-Evans/.github/workflows/build-and-push.yml@refs/heads/main` with issuer `https://token.actions.githubusercontent.com`. An image signed from a fork, another branch or another workflow is rejected.
- **SBOM attestation.** Trivy generates a CycloneDX SBOM per image and `cosign attest --type cyclonedx` attaches it, signed with the same identity. Kyverno requires both the signature and the attestation.
- **Pinned installer.** `sigstore/cosign-installer` is pinned to a commit SHA, with the Cosign release pinned to `v3.1.6`.
- **Scope.** The image policy matches `docker.io/raspino47/tenacity-*` only. Third-party images (Mongo) are deliberately out of scope; see accepted risks.

### 3.3 Deploy-time: GitOps and admission control

- **GitOps.** The CD workflow never calls `kubectl` or `helm`. It validates that the tag is a 40-character SHA, writes it to `values.yaml` with `yq`, runs `helm lint` and `helm template`, and commits. Argo CD deploys from Git, so every deploy is a reviewable commit and rollback is a `git revert`.
- **Pod hardening (every workload):**

  | Setting | api | frontend | mongo |
  |---|---|---|---|
  | `runAsNonRoot` / UID | ✅ 10001 | ✅ 101 | ✅ 999 |
  | `allowPrivilegeEscalation: false` | ✅ | ✅ | ✅ |
  | `capabilities.drop: [ALL]` | ✅ | ✅ | ✅ |
  | `readOnlyRootFilesystem` | ✅ (+`/tmp` emptyDir) | ✅ | ✅ (+configdb, `/tmp` emptyDir) |
  | `seccompProfile: RuntimeDefault` | ✅ | ✅ | ✅ |
  | `automountServiceAccountToken: false` | ✅ | ✅ | ✅ |
  | CPU/memory limits | ✅ | ✅ | ✅ |

- **Kyverno in Enforce mode.** `tenacity-pod-security` (a CEL `ValidatingPolicy`) denies any pod in `tenacity` that breaks the rules above. `tenacity-verify-images` denies unsigned or SBOM-less Tenacity images, with `failurePolicy: Fail` so a Kyverno outage blocks deploys instead of silently allowing them.
- **Policies are GitOps too.** The Argo CD app `kyverno-policies` syncs `policies/kyverno/` with `selfHeal: true`, so a policy deleted or edited by hand is restored. (This was tested.)
- **Visibility.** Policy Reporter shows Kyverno PolicyReports in a dashboard.

### 3.4 Secrets

```text
GitHub env secret MONGO_PASSWORD (terraform-prod only)
      │  value_wo (never written to state)
      ▼
AWS SSM Parameter Store  /tenacity/mongo/{username,password,uri}  (SecureString)
      │  ESO reads with IAM user eso-tenacity → policy eso-tenacity-read
      │  (ssm:GetParameter(s) on /tenacity/mongo/* only)
      ▼
Kubernetes Secret mongo-auth  →  env var MONGO_URI in the api pods
```

- The password Terraform variable is `sensitive` and `ephemeral`, and the parameters use `value_wo`, so the value never lands in `terraform.tfstate`.
- Docker Hub access uses a token stored as a GitHub secret. The username is a repo variable, not a secret.

### 3.5 Infrastructure pipeline

- **Bootstrap stack** (`terraform/github-oidc`, applied once by hand) creates the GitHub OIDC provider and two roles:
  - `github-tenacity-tf-plan`, which only a `pull_request` token from this repo can assume. It gets read-only access.
  - `github-tenacity-tf-apply`, which only a token from the `terraform-prod` environment can assume.
- **Trust is pinned to numeric IDs.** The `sub` claim is `repo:Tenacity-Systems@327612867/webapp-Evans@1364643765:...`, so a deleted-and-recreated repo with the same name can't inherit the trust.
- **Approval gate.** `terraform-prod` has a required reviewer, is limited to `main`, and doesn't allow admin bypass. Apply runs the plan it just showed (`-out=tfplan` → `apply tfplan`).
- **State.** S3 backend with native lockfile (`use_lockfile`). The bucket and backend config are passed at `init` time, not committed. A `concurrency` group stops two Terraform runs from racing on the same state.
- **Checkov** runs before both plan and apply. The five skips are written inline with reasons (see below).

## 4. Accepted risks and known gaps

I'd rather list these myself than have a reviewer find them.

| Risk / gap | Why it's accepted (for now) | Fix |
|---|---|---|
| ESO authenticates with a long-lived IAM user access key (Checkov `CKV_AWS_273`, `CKV_AWS_40` skipped) | minikube runs outside AWS, so IRSA isn't available. The user can only read `/tenacity/mongo/*` | IRSA / EKS Pod Identity on EKS |
| SSM uses the AWS-managed `aws/ssm` key (`CKV_AWS_337` skipped) | Cost, for a lab | Customer-managed KMS key with a scoped key policy |
| Plan role can decrypt the SecureStrings | The AWS provider refreshes SecureStrings with decryption, so a deny broke `plan`. Only PRs from this exact repo can assume the role | Move secret parameters into a stack the plan role doesn't refresh, or use a data-source-free design |
| One reviewer on `terraform-prod`, and it's me | Solo project, so the gate is a deliberate pause rather than separation of duties | Second reviewer in a team setting |
| ZAP scans the Compose stack, not the Helm deployment, and warnings don't fail | Fast and simple. Remaining warnings (cacheable content, "modern web app", anti-CSRF on a public no-login form) were reviewed | Run ZAP against the chart in a `kind` cluster; add a rules file |
| Compose runs Mongo without auth | Local development only; never used in the cluster | Optional: mirror cluster auth in Compose |
| `latest` tag is still pushed next to the SHA tag | Left over from the original assignment. The cluster only deploys by SHA and verifies by digest | Stop pushing `latest` |
| Most third-party Actions pinned to a version tag, not a SHA | Only `cosign-installer` (the one in the signing path) is SHA-pinned so far | Pin all of them; let Dependabot update them |
| `mongo:8.0.4` pulled by tag and not signature-verified | Third-party image, out of scope for the signing policy | Pin by digest; add a separate policy for trusted third-party images |
| CD workflow has `contents: write` for the whole workflow | It needs it to commit the tag. Its only trigger is a successful CI run from this repo | Use a GitHub App token scoped to that one path |
| No NetworkPolicies | Not built yet | Default-deny in `tenacity`, then allow frontend→api→mongo only |
| Pod-security policy checks `containers` only | No init or ephemeral containers in the chart today | Extend the CEL rules to `initContainers` and `ephemeralContainers` |
| Enquiry endpoint has no rate limiting | Demo app, no live traffic | Rate limiting at Nginx / ingress |
| Six Nginx CVEs ignored in the frontend scan | Fix not yet available as an unprivileged image | Auto-expires 2026-12-06; bump to 1.30.7 and delete `.trivyignore` |
| No runtime detection | Falco postponed until a home-lab cluster (not running it on minikube) | Falco with alerts |

## 5. How each control was verified

| Control | Test |
|---|---|
| Trivy gate | Gate failed on real frontend findings; fixed base image/packages until green |
| Cosign identity | `cosign verify` passed with the correct identity and **failed** with a wrong one |
| Kyverno image policy | Server-side dry runs in `tests/kyverno/`: signed → allowed, unsigned → denied, mongo → allowed |
| Kyverno pod policy | A root pod was applied by hand and blocked |
| Policy self-heal | A policy was changed by hand; Argo CD restored it |
| Hardening | Checked inside the API pods: running as UID 10001, root filesystem read-only, `/tmp` writable. Frontend and Mongo pods confirmed running with their hardened settings |
| Mongo auth | Authentication enabled and verified; API connects using the ESO-provided `MONGO_URI` |
| OIDC trust | `aws sts get-caller-identity` step in every Terraform job shows the expected role |
| Approval gate | Apply paused for review, approval email received, then ran |
| DAST | ZAP findings reduced to three reviewed warnings; report attached to every CI run |

## 6. Lessons from building it

- **The OIDC `sub` claim wasn't what the docs example showed.** The plan role failed with `AccessDenied`. CloudTrail showed GitHub was sending the owner and repo **IDs** in `sub`, so the trust condition was updated to match. Takeaway: when an assume-role fails, read the real claim in CloudTrail instead of guessing.
- **An approval gate isn't on until you've watched it pause.** The first apply ran with no approval because the required-reviewer setting hadn't saved; only the branch rule had. I fixed it, disabled admin bypass, and re-ran to confirm it paused.
- **Signing the wrong digest.** After retagging images for the ZAP step, `RepoDigests[0]` pointed at the `pki-api` tag, and signing failed. The fix was to select the digest by repository name (`grep "^${IMAGE}@"`), which is also more correct in general.
- **Least privilege meets provider behaviour.** A deliberate `kms:Decrypt` deny on the plan role broke `terraform plan`. I documented the trade-off as an accepted risk rather than quietly widening the policy.
- **Exceptions need an expiry date.** Every Trivy ignore has `exp:`, so it can't become permanent by accident.
