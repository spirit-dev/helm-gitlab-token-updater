# Spec Delta

## MODIFIED Requirements

### Requirement: Fan-out to Vault

For every rotated token, the system SHALL write the new token value to Vault KV under `gitlab/tokens/<token-name>` as part of the same run, before the run reports success. The write SHALL preserve every other field already present in the target KV record: the run SHALL replace only the token field, leaving sibling fields (such as a `user` bot-username field consumed by downstream secret sync) at their previous values.

#### Scenario: Token rotated, Vault reachable

- **WHEN** a token is rotated and the Vault write hook succeeds
- **THEN** the new value SHALL be readable at `gitlab/tokens/<token-name>` in Vault KV, the run SHALL continue, and every other field of that record SHALL retain its pre-rotation value

#### Scenario: Vault record with sibling fields

- **WHEN** a rotated token's Vault KV record carries fields other than the token value (for example `user` alongside `value`), as consumed by an external-secrets ExternalSecret that syncs multiple keys
- **THEN** after the rotation run those fields SHALL be unchanged and the external-secrets refresh SHALL continue to sync the record without losing keys

#### Scenario: Vault write fails

- **WHEN** a token is rotated but the Vault write hook fails after all retries
- **THEN** the run SHALL report a failure (job marked failed) so the gap is visible; GitLab-side fan-out for that token SHALL still be attempted
