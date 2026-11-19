# Design

## Context

The rotator (Go tool + Helm chart in this repo) already rotates PATs via `type: personal` manifest entries; the manifest also supports `type: repository` entries backed by `RotateRepoToken(path, tokenID, expiredAt)` in `gitlab-token-updater/pkg/gitlab/gitlab.go`, so project access tokens need no app-code changes. The `homeassistant-config` token already exists in Vault (`gitlab/tokens/homeassistant-config`, fields `user` + `value`) and reaches the cluster via ExternalSecret `homeassistant-config-git` (24h refresh). See proposal.md — Why for motivation and the spec delta for the tightened Vault fan-out requirement.

Constraint that drives the main design work: `helm/scripts/vault-put.sh` today replaces the whole KV record with `{"value": ...}`, which would wipe the `user` field that the ExternalSecret also syncs. The image (alpine + ca-certificates only) has no `jq`; the script deliberately relies on busybox wget only.

## Goals / Non-Goals

**Goals:**
- `homeassistant-config` is rotated zero-touch by the existing CronJob run, with the new value in Vault before the run reports success.
- Vault writes preserve sibling fields (`user`) of the target KV record.
- No changes to Kubernetes resources, ESO, the Home Assistant chart, or the config repo.

**Non-Goals:**
- Any change to the token's consumers (`config-gitops` init container, `code-server` helper) or their manifests.
- GitLab-side cleanup of unrelated pending manifest entries (inventory review is tracked separately).
- Fresh-name-per-generation token naming (rejected — see D1).

## Decisions

### D1: Fixed token name, rotate API (carried from proposal)
Rotate the existing project access token in place via `POST /projects/:id/access_tokens/:token_id/rotate` (`RotateRepoToken`), keeping the name `homeassistant-config-gitops` constant across generations. Alternative considered: create a fresh token per generation (handoff's `-2026`/`-2027` convention) — rejected per user decision; it would require name-change coordination in the manifest on every rotation and GitLab's rotate API already atomically invalidates the old value. Verify the exact token name in Project → Settings → Access tokens during apply before the first run.

### D2: Record-preserving Vault write via `jq` merge in `vault-put.sh`
Rework `vault-put.sh` to GET the current KV v2 record, set `data.value` to the new token, and PUT the merged record back. Use `jq` for the JSON merge and add `jq` to the runtime image (`apk add jq` in both Dockerfiles).

- *Why `jq` over shell string surgery*: `glpat-` values contain no quotes/backslashes today, but a sed-based merge breaks silently on any future field containing JSON metacharacters; `jq` is ~1 MB and keeps the busybox-wget transport (no Vault CLI, no new network path).
- *Fallback if GET returns 404* (record not yet seeded): write `{"value": ...}` as today — first-run bootstrap stays possible.
- *Compatibility*: records with only `value` keep working; records with sibling fields keep them byte-identical.
- *Alternative rejected*: pass extra fields through hook `env` (e.g. `EXTRA_FIELDS`) — duplicates the source of truth in the manifest and drifts from the human-seeded `user` value.

### D3: Manifest entry shape
Add to `helm/values.turingpi.yaml` `manifest.config.manage_tokens`:

```yaml
- type: repository
  path: infrastructure/homeassistant-config
  access_tokens:
    - name: homeassistant-config-gitops
      hooks:
        - type: exec_cmd
          args:
            path: /usr/local/bin/vault-put.sh
            env:
              KV_PATH: gitlab/tokens/homeassistant-config
              VAULT_ADDR: ${VAULT_ADDR}
              VAULT_TOKEN_FILE: ${VAULT_TOKEN_FILE}
```

Placement constraints (verified during apply against the actual chart/app):
- `path` sits at the managed-token level (Go `ManagedToken.Path`), not inside `access_tokens` — the app rejects `type: repository` entries without it (`ErrValidationManagedEmptyPath`).
- The entry must come **before** the existing personal entry: the manifest template appends the `selfRotation` block at the `access_tokens` indent of the last `manage_tokens` entry, so if the repository entry were last it would swallow `rotator-pat-a/b`, whose `use_token` hook is only valid in `type: personal` entries.

Defaults apply: `renew_before: 14d`, `expiry_after_rotate: 3M`. No CI/CD variable hook — consumers read the token only from Vault/ESO. Rotate API requires the rotator credential to have `api` scope and Maintainer/Owner role on `infrastructure/homeassistant-config` (verify during apply; the existing rotator PATs already use `api` for variable updates).

### D4: First-rotation cutover
The initial rotation is the riskiest moment (handoff runbook: never revoke-before-switch). The CronJob run order guarantees safety: rotate in GitLab → hook writes Vault → ESO propagates within 24h → old value is already dead at that point, but the new value is live in Vault before the run reports success. The init container tolerates failed pushes (`WARN`) and keeps the last materialized state, and the `code-server` helper reads the Secret per invocation, so a mid-propagation window degrades to degraded-push, not data loss. No rollout restart is wired: accept up to 24h propagation; operators may manually `kubectl rollout restart statefulset/homeassistant-turingpi-home-assistant -n homeassistant` to force immediate pickup.

## Risks / Trade-offs

- [Rotator credential lacks Maintainer on `infrastructure/homeassistant-config`] → Dry-run/first run surfaces it as a token-resolution or rotate error; fix is a one-time human grant, recorded in tasks.
- [Token name assumption wrong] → Name is verified in GitLab during apply (proposal Assumption); manifest edit is a one-line fix.
- [`jq` merge corrupts a hand-seeded record] → `vault kv rollback` on the KV v2 mount recovers the previous version; script exits non-zero on any wget/jq failure so the run is marked failed and the gap is visible.
- [24h ESO refresh delays credential pickup] → Consumers tolerate failed pushes (rescue-ref autosave, reflog recovery per handoff); manual rollout restart available for immediate cutover.
- [`value`-only records change shape after first merge] → None: `{"value": X}` merges to `{"value": Y}` — identical shape.

## Migration Plan

1. Land script + Dockerfile changes; rebuild/push image (existing chart flow).
2. Land the manifest entry; ArgoCD syncs the updated ConfigMap.
3. Confirm (or create, if still pending) the Vault record with `user` + `value`.
4. Wait for the next scheduled run (or trigger manually) and verify: run log shows rotation + hook success, Vault record has both fields updated, ExternalSecret shows `SecretSynced`.
5. Rollback: remove the manifest entry (entry is additive); revert the script to the previous ConfigMap/image tag. No state is destroyed by either.

## Open Questions

None — the token name/role checks (D1, D3) are verify-during-apply tasks, not design unknowns.
