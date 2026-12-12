# CertifiedData Certify — GitHub Action

## Direction: open adoption and conformance

This action helps developers attach independently verifiable evidence to artifacts in their existing CI workflows. Roadmap: make inputs, outputs, verification pointers and example workflows discoverable by developer tools and agents, with reproducible conformance tests and clear issuer/claim limitations. No new paid workflow is implied.


[![Available on GitHub Marketplace](https://img.shields.io/badge/GitHub%20Marketplace-CertifiedData%20Certify-blue?logo=github)](https://github.com/marketplace/actions/certifieddata-certify)

Notarize a file in CI and get a signed certificate with a public verify URL.
[CertifiedData](https://certifieddata.io) issues an Ed25519-signed certificate bound to the SHA-256 of your file, and anyone can check it at the [public verifier](https://certifieddata.io/verify) without an account. The certificate is cryptographic evidence of what existed and when; it is not a regulatory certification or legal advice.

```yaml
- uses: certifieddata/certifieddata-manifest-examples@v1
  id: certify
  with:
    file: manifest.json
    api-key: ${{ secrets.CERTIFIEDDATA_API_KEY }}
- run: echo "Verify at ${{ steps.certify.outputs.verify-url }}"
```

### Get an API key (free)

1. Create an account at [certifieddata.io](https://certifieddata.io) and verify your email.
2. Open [Dashboard → API Keys](https://certifieddata.io/dashboard/cdp/api-keys) and create a key.
3. In your repository, go to **Settings → Secrets and variables → Actions → New repository secret**, name it `CERTIFIEDDATA_API_KEY`, and paste the key.

A verified free account includes 3 notarizations. Without a key, calls are anonymous and limited to a few per network per month. GitHub-hosted runners share networks, so anonymous CI runs hit that limit quickly.

## Inputs

| Input | Required | Default | Description |
|---|---|---|---|
| `file` | yes | | Path to a UTF-8 text file, up to 5 MB. A JSON manifest of your build or dataset works well. |
| `api-key` | recommended | | Account API key, sent as `Authorization: Bearer`. Use `${{ secrets.CERTIFIEDDATA_API_KEY }}`. A verified free account gets 3 free notarizations. |
| `api-url` | no | `https://certifieddata.io` | Override for testing only. |
| `filename` | no | the file's name | Artifact name recorded on the certificate. |
| `fail-on-paywall` | no | `true` | When the free notarizations are used up, fail the step. Set `false` to emit a warning and continue. |

## Outputs

| Output | Description |
|---|---|
| `certificate-id` | ID of the issued certificate (empty if none was issued). |
| `verify-url` | Public verify page, `https://certifieddata.io/verify/<id>`. |
| `artifact-hash` | `sha256:<hex>` of the certified content, as returned by the service. |
| `status` | `certified`, `paywall` or `error`. |

## What the Action does

It runs `POST https://certifieddata.io/api/notary/certify` with your file's text as JSON (`content`, `filename`) using `curl` and `jq`, and sends your `GITHUB_REPOSITORY` as `X-CertifiedData-Repo` so the service can apply per-repository limits. It uses no third-party actions.

Failures are explicit:

* **Free notarizations used up (HTTP 402):** a clear error, or a warning with `fail-on-paywall: 'false'`, linking to [certifieddata.io/pricing](https://certifieddata.io/pricing). For anonymous calls, the message explains how to add an API key.
* **Bad or revoked API key (HTTP 401), unverified email (HTTP 403), rate limits (HTTP 429):** the step fails with what to fix.
* **Same file again:** certifying identical content within 24 hours returns the existing certificate and uses no quota.
* **File over 5 MB, empty, missing or not valid UTF-8:** rejected before anything is sent. For binaries, certify a manifest that lists their SHA-256 hashes (see `examples/`).
* **Network or server errors:** the step fails with the HTTP status and message. Only failed connections are retried, so a retry never issues a second certificate.

## Pricing and quota

Current public pricing is on [certifieddata.io/pricing](https://certifieddata.io/pricing):

| Plan | Price |
|---|---|
| Free | First dataset certificate, public verification, 3 notarizations, Evidence Gap Check |
| Certificate | $99 per additional certificate |
| Notarization | $5 each, 5 for $15 |
| [Evidence Pack](https://certifieddata.io/evidence-pack) | $2,500 fixed fee (10 business days, one AI decision workflow) |
| Implementation Sprint | $12,500 fixed fee (about 30 days, one workflow) |
| Evidence Ledger | $499 per month |

Quota belongs to your account, not to a cookie or a key: 3 free notarizations per verified account, then paid credits. Anonymous calls (no key) are limited to 3 per network per 30 days, plus a small global daily cap. Requests are also rate limited per network, per account and per repository (10 per minute each).

## Example workflow

[`.github/workflows/certify-on-push.yml`](./.github/workflows/certify-on-push.yml) writes a manifest for a release (manual run; a tag trigger is included as a comment) and certifies it with the Action. [`.github/workflows/self-test.yml`](./.github/workflows/self-test.yml) tests the Action on pull requests with a local mock of the API plus one live call.

## Verify a certificate

* In a browser: open the `verify-url`.
* Offline, with no trust in CertifiedData servers: `npx --package @certifieddata/verify cd-verify <certificate-id>` ([`certifieddata-public`](https://github.com/certifieddata/certifieddata-public)).

## Manifest examples

A manifest is a JSON document that describes artifacts by hash, sources and lineage. Certifying the manifest file binds those claims to a signed certificate.

```
.
├── action.yml                 # the composite Action
├── scripts/certify.sh         # what the Action runs (also usable locally)
├── scripts/submit.sh          # certify any text file from your terminal
├── scripts/validate.mjs       # validate a manifest against the schema
├── schema/manifest.schema.json
├── examples/                  # single-dataset, batch-artifacts, pipeline-output
├── tests/                     # mock API + offline tests + fixtures
└── .github/workflows/         # certify-on-push, self-test, security-scan
```

```bash
node scripts/validate.mjs examples/single-dataset.json   # validate a manifest
./scripts/submit.sh examples/single-dataset.json         # certify it (uses one free notarization)
```

A manifest has `manifest_version`, `issued_at` and `artifacts[]`; each artifact has an `artifact_type`, a `content_hash` (SHA-256 hex computed client-side) and optional `source_references`, `generation_metadata`, `lineage`, `policy_context` and `issuance_notes`. See [`schema/manifest.schema.json`](./schema/manifest.schema.json).

## More from CertifiedData

* [Public verifier and toolkit](https://github.com/certifieddata/certifieddata-public): offline Ed25519 verification, SDK, PII scan CLI
* [EU AI Act mapping](https://github.com/certifieddata/certifieddata-eu-ai-act-mapping): articles mapped to CertifiedData primitives
* [Evidence Pack](https://certifieddata.io/evidence-pack) and [pricing](https://certifieddata.io/pricing)
* Coverage of AI governance: [Synthetic Data News](https://syntheticdatanews.com), including the [EU AI Act guide](https://syntheticdatanews.com/ai-governance/eu-ai-act)

## License

MIT — see [LICENSE](./LICENSE).
