# Helm Chart: gitlab-token-updater

## Purpose

Package and configure the `gitlab-token-updater` CronJob, ConfigMaps, and Vault integration script for deployment on Kubernetes.

## Ownership

Owns all Helm templates (`templates/`), values files (`values.yaml`, `values.turingpi.yaml`), scripts (`scripts/vault-put.sh`, `scripts/gitlab-instance-var-put.sh`), and chart metadata (`Chart.yaml`).

## Local Contracts

- Deployment target namespace: `gitlab-next`.
- Release managed primarily via ArgoCD (see root `ARGOCD-OWNED`).
- Environment-specific values must be defined in `values.<env>.yaml`.
- Rotation manifests live inline in values under `manifest.config` and `manifest.selfRotation` (rendered directly into `config.yml` in the manifest ConfigMap); `${VAR}` placeholders are resolved by the tool from container env, never by Helm.
- `manifest.selfRotation` is appended at the `access_tokens` indent of the LAST `manage_tokens` entry: keep a `type: personal` entry last (its `use_token` hook is personal-only); put `type: repository` entries before it, with `path` at the entry level (app requirement).
- `vault-put.sh` writes to Vault KV preserving sibling fields of the existing record (GET current record, jq-merge `data.value`, PUT back; 404 falls back to a value-only write). Requires `jq` in the rotator image; payload JSON is built with `jq`, not shell string interpolation.
- `*-registry-key` image pull secrets are NOT chart-owned: they are materialized by external-secrets-operator from Vault KV (`gitlab/tokens/registry-token`, see the `external-secret-operator` repo). The chart only references the secret name; do not recreate the secret in templates.
- `vault.tokenReviewer` (ServiceAccount + long-lived token Secret) provides Vault's `token_reviewer_jwt` when Vault runs outside the cluster; it carries no RBAC permissions.
- The scripts ConfigMap mounts over `/usr/local/bin` with `defaultMode: 493` (0755) — that is what makes hook scripts executable; one-off jobs reusing the CronJob podspec must replicate it or hooks fail with `fork/exec ... permission denied`.
- Cluster nodes are ARM64: the deployed image (`values.turingpi.yaml`) must be `linux/arm64` (Dockerfile.arm64); amd64 images fail with `exec format error` on pod start.
- `gitlab-instance-var-put.sh` supports optional `VAR_FORMAT=dockerconfigjson` (with `DOCKER_REGISTRY_HOST` and `DOCKER_REGISTRY_USER`) to store dockerconfigjson formatted credentials in instance variables, with optional `VAR_MASKED` and `VAR_TYPE`.
- Planned next feature: Move the Docker image packaging (specifically ARM64 version used in `values.turingpi.yaml`) to a dedicated repository and decouple its lifecycle from this chart.
- Helm chart version in `Chart.yaml` follows semantic versioning.

## Work Guidance

- Use `make template` or `helm template` to validate chart rendering before committing.
- Ensure any secret handling or token rotation logic in `scripts/vault-put.sh` and `scripts/gitlab-instance-var-put.sh` remains secure and POSIX-sh compatible.

## Verification

- `helm lint helm/`
- `make template`

## Child DOX Index

None.
