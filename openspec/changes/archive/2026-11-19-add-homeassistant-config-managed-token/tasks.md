# Tasks

## 1. Record-preserving Vault write (`vault-put.sh`)
- [x] 1.1 Rework `helm/scripts/vault-put.sh` to GET the current KV v2 record, set `data.value` to `GL_NEW_TOKEN` via `jq`, and PUT the merged record; on GET 404 fall back to writing `{"value": ...}`. Verify: shell test locally with a stubbed Vault HTTP endpoint (busybox wget against a local server) — sibling field `user` survives, `value` is replaced, 404 path writes `value`-only.
- [x] 1.2 Add `jq` to the runtime image in `gitlab-token-updater/Dockerfile` and `Dockerfile.arm64` (`apk --no-cache add jq`). Verify: `docker build` succeeds and `jq --version` runs inside the built image.
- [x] 1.3 Confirm no other hook or chart file embeds a `value`-only Vault payload that needs the same treatment. Verify: `grep -rn 'data.*value' helm/ gitlab-token-updater/` shows no remaining `value`-only KV writer.

## 2. Manifest entry
- [x] 2.1 Add the `type: repository` entry for `infrastructure/homeassistant-config` / token `homeassistant-config-gitops` with the `vault-put.sh` hook (`KV_PATH: gitlab/tokens/homeassistant-config`) to `helm/values.turingpi.yaml` `manifest.config.manage_tokens`, per design D3. Verify: `helm template` renders the ConfigMap and the entry parses as valid YAML in the rendered `config.yml`.
- [x] 2.2 Verify manifest validation passes for the new entry (type `repository` accepted, hook args complete). Verify: run the rotator binary in dry-run mode against the rendered config and confirm `homeassistant-config-gitops` resolves in GitLab with no validation errors.

## 3. GitLab / Vault prerequisites
- [x] 3.1 Verify the token's exact name, scopes (`read_repository` + `write_repository`), and role (Maintainer) in Project `infrastructure/homeassistant-config` → Settings → Access tokens. Verify: name matches the manifest entry from 2.1; correct the manifest if it differs.
- [x] 3.2 Verify the rotator credential (`gitlab/tokens/rotator-pat-a`/`-b`) has `api` scope and Maintainer/Owner role on `infrastructure/homeassistant-config`, so `RotateRepoToken` is authorized. Verify: a manual API call `GET /projects/infrastructure%2Fhomeassistant-config/access_tokens` with the rotator token succeeds.
- [x] 3.3 Confirm the Vault record `gitlab/tokens/homeassistant-config` carries both fields (`user` bot username + `value` token) as seeded. Verify: `vault kv get -format=json gitlab/tokens/homeassistant-config` shows both fields; the ExternalSecret `homeassistant-config-git` reports `SecretSynced`.

## 4. First-rotation validation
- [x] 4.1 Wait for the next scheduled run (or trigger the CronJob manually) and verify the run rotates the token and the hook succeeds: run log shows the `homeassistant-config-gitops` rotation + vault-put success, and the Vault record now has the new `value` with `user` unchanged. Verify: `vault kv get` field comparison before/after.
- [x] 4.2 Verify propagation: ExternalSecret `homeassistant-config-git` refreshes within 24h (`kubectl get externalsecret homeassistant-config-git -n homeassistant -o jsonpath='{.status}'` → `SecretSynced`, `refreshTime` advanced), and Secret `homeassistant-config-git` holds the new token. Verify: kubectl output; optionally `kubectl rollout restart statefulset/homeassistant-turingpi-home-assistant -n homeassistant` for immediate pickup.
- [x] 4.3 Verify end-to-end push with the new credential: from the `code-server` container run `make commit MSG="token rotation check"` in `/config`, or observe the next autosave log line `[config-gitops] autosave commit pushed` after a pod restart. Verify: commit lands in `infrastructure/homeassistant-config` on GitLab.

## Workflow follow-up
- Archive the change after the project's review requirements are satisfied.
