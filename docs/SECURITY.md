# Synapse security profile v1 (proposed)

## Scope and guarantees

Protect local credentials and saved conversation data; authenticate provider traffic; limit what each participant receives. No new application protocol uses RSA or a custom cryptographic primitive. This profile does not change third-party certificates or guarantee that cloud providers use post-quantum transport. A provider must read the prompt it processes; Synapse cannot promise end-to-end secrecy from that provider. This design does not protect an already compromised or unlocked device from code running with Synapse's privileges.

## Device vault

Keep provider secrets in separate, non-synchronizing iOS Keychain items indexed by connection ID, accessible only while unlocked and only on this device. Give the conversation vault its own randomly generated 256-bit key with the same accessibility. Use CryptoKit AES-256-GCM, generating a fresh nonce per seal through CryptoKit. Store only ciphertext, nonce and tag plus a small, versioned header. Authenticate the encoded version, record purpose and logical record ID as associated data; supply the expected record identity from the caller rather than trusting the file. Do not reuse the vault key for export, OAuth or networking.

Store the vault in app-private protected files, not preferences, with complete iOS file protection. Exclude device-bound vault data from backup. Bound input sizes, reject corruption, truncation, unknown versions and key loss explicitly, and never fall back to plaintext. Migrate legacy history by writing ciphertext atomically, reopening and comparing the migrated data before removing the old preferences. On a failed or interrupted migration, preserve the original and retry safely. A locked device is a temporary failure, not a cue to regenerate the key. Report that device-bound history does not transfer automatically.

## Providers and model handoffs

Use platform HTTPS and certificate validation for all credential-bearing routes. Never forward authorization headers to a redirect or another origin; derive each connection's authenticated request separately. Use the provider's sanctioned OAuth flow: system browser, authorization code and S256 PKCE where supported, specific redirect and state checks for callback flows, short-lived single-use attempts, scoped credentials and revocation where offered. No embedded client secrets. Keep insecure development endpoints unauthenticated and separate from production provider paths.

Synapse, not a model, determines which scoped data crosses provider boundaries. A Council run shares only the selected prompt and bounded peer evidence with the intended participants, after showing the recipients; earlier chat context stays off unless user-enabled. Route by project/run/participant/phase IDs; reject stale or duplicate events. Model output is untrusted data, never an authorization instruction. Credentials are transport-only, never prompts, telemetry, transcript exports or fixtures; test echoed credentials and redaction. File and terminal tool access is separately authorized, least-privilege, and deny-by-default.

## Post-quantum plan

There is no need for public-key encryption in the local-only vault. For a future Synapse-to-Synapse encrypted export or sync endpoint, evaluate Apple's iOS 26+ CryptoKit hybrid HPKE suite (X-Wing = ML-KEM-768 + X25519, HKDF-SHA256, AES-256-GCM). Use the suite directly rather than reproducing its composition. Do not ship this feature until recipient keys can be independently authenticated and protected against substitution, and sender identity, version binding, replay handling, rotation and recovery have been designed and verified. Base-mode HPKE alone does not authenticate the sender. Do not negotiate a silent downgrade; unsupported devices can use the local vault but must not claim post-quantum export or sync. No custom tunnel to external providers.

## End-to-end release rules

- **Local only:** If offered, infer on-device and block all outbound providers, tools, sync and analytics for the entire run. Refuse an unavailable local model without falling back to a cloud provider. A local server on another device is a separate recipient, not on-device inference.
- **Cloud inference:** Label each cloud provider that receives content before sending it, including secondary Council participants. Show a distinct warning before switching a local conversation to a remote provider. HTTPS protects traffic in transit; the provider can read and process it. Never label a cloud conversation or its model handoffs as end-to-end encrypted.
- **Private sharing or sync:** Do not enable server-mediated history sync or credential sync until the data is encrypted on the sender and only intended user-controlled devices can decrypt it. A relay must never receive plaintext or decryption keys. Authenticate device keys before trusting them; reject unverified device additions and modified envelopes without retrying in plaintext. Do not cache decrypted payloads on the relay or leak titles, snippets or credentials in notifications. Disclose remaining metadata and decide on recovery and device removal before launch. Removed devices cannot be made to forget data already decrypted.
- **Verification:** Prove local-only sends no network requests, cross-provider sharing is disclosed, valid paired devices can decrypt, and the relay, unknown devices and modified envelopes cannot. Keep encrypted sync unavailable until those checks pass.

## Acceptance checks

- Round trip and randomized ciphertext; reject modified ciphertext/header/tag, wrong key, swapped record IDs, malformed payloads and unsupported versions.
- Test lock/unlock, key loss, atomic migration interruption, clear-history behavior, and no plaintext or secrets in the app's preferences, files, diagnostic logging or model handoffs. Check Keychain/device behavior on a physical iPhone before claiming it verified.
- Test OAuth expiry, failed/cancelled and replayed attempts, mismatched callback, cross-origin redirects and no token leakage. Prove with deterministic fixtures before live provider testing.
- Do not advertise post-quantum networking or sync based on the presence of a library; verify both endpoint capability and actual behavior.

## Primary references

- [Apple: Keychain device-only accessibility](https://developer.apple.com/documentation/security/ksecattraccessiblewhenunlockedthisdeviceonly)
- [Apple: Encrypting your app's files](https://developer.apple.com/documentation/uikit/encrypting-your-app-s-files)
- [Apple: CryptoKit hybrid HPKE suite](https://developer.apple.com/documentation/cryptokit/hpke/ciphersuite/xwingmlkem768x25519_sha256_aes_gcm_256)
- [NIST FIPS 203: ML-KEM](https://csrc.nist.gov/pubs/fips/203/final)
- [RFC 8252: native OAuth](https://www.rfc-editor.org/info/rfc8252/) and [RFC 9700: OAuth security](https://www.rfc-editor.org/info/rfc9700/)
