# Proposal

## Why

The `homeassistant-config` GitLab project access token (bot user of project `infrastructure/homeassistant-config`, scopes `read_repository` + `write_repository`) was created manually and seeded into Vault at `gitlab/tokens/homeassistant-config` (fields `user` = bot username, `value` = the token itself). ExternalSecret `homeassistant-config-git` syncs it into namespace `homeassistant` (24h refresh), where it authenticates git read/write for the Home Assistant pod's `config-gitops` init container and the `code-server` commit helper. Nothing rotates this token today: when it expires, autosave pushes degrade to init-container `WARN` lines and config materialization stops updating. The rotator already rotates every other token zero-touch; this one must be brought under the same lifecycle before its first expiry.

## What Changes

- Add `homeassistant-config` as a managed token entry in the rotator manifest (`helm/values.turingpi.yaml`): a `type: repository` entry for path `infrastructure/homeassistant-config` listing the project access token, with a `vault-put.sh` hook targeting KV path `gitlab/tokens/homeassistant-config`. Fixed token name across generations; rotation via GitLab's project-access-token rotate API (per user decision — no fresh-name-per-generation scheme).
- Extend the `vault-put.sh` hook so a Vault write preserves the other fields of the existing KV record: the record carries a `user` field (bot username) that the ExternalSecret also syncs, and today's script replaces the whole record with `{"value": ...}`, which would wipe `user` on the first rotation.
- No Kubernetes or GitOps changes: ExternalSecret `homeassistant-config-git` (refreshInterval 24h, ClusterSecretStore `vault-gitlab-tokens`) already propagates Vault updates to Secret `homeassistant-config-git`; the init container picks up the new credential on its next pod start and the `code-server` helper reads the mounted Secret per invocation. <!-- pragma: allowlist secret -->

## Capabilities

### New Capabilities

- None.

### Modified Capabilities

- `token-rotation`: the Vault fan-out requirement is tightened — writing the rotated token value SHALL preserve the other existing fields of the target KV record, not replace the record with a `value`-only payload.

## Impact

- **Code**: `helm/scripts/vault-put.sh` gains record-preserving write behavior (affects all tokens using the hook — must stay compatible with `value`-only records); app code is unchanged.
- **Config**: `helm/values.turingpi.yaml` gains one `manage_tokens` entry (defaults `renew_before: 14d`, `expiry_after_rotate: 3M` apply unless overridden).
- **Systems**: rotating a project access token via the API requires the rotator credential to have `api` scope and an owner/maintainer role on `infrastructure/homeassistant-config` — to be verified during apply. Vault KV v2, ESO, and the Home Assistant pod are read-side only.
- **Assumption**: the token's GitLab name is `homeassistant-config-gitops` (per the handoff naming convention); apply tasks must verify the exact name in Project → Settings → Access tokens before the first run.
