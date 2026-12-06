# Human-operated terminal: design and gates

Synapse does not yet connect to SSH servers or offer terminal access. **Providers → SSH setup preview** checks the host, port, and fingerprint format locally. It doesn’t save a connection, contact the host, or verify its identity.

## Host trust

The operator gets the OpenSSH SHA-256 fingerprint through an independent, trusted channel. A pin binds to one normalized host and port, and the prospective transport compares it with the digest of the actual SSH host public-key blob. Never accept a first-seen key, a fingerprint supplied by the connection itself, or a model-provided key. Unknown or changed host keys must fail before reading credentials or starting user authentication. A verified key rotation requires an explicit local update; no automatic replacement.

## Initial product boundary

- A human opens and closes a session to an authorized host they control. No model terminal access, auto-run, forwarding, outbound listeners, port scanning, or public relay.
- User authentication credentials, when supported, stay in a terminal-specific, device-only Keychain item. Copying terminal content into a chat is a separate, deliberate user action.
- Render bounded terminal output in a native view. Do not allow remote clipboard access, URL opening, or notifications. Do not persist transcripts or expose them to models by default.
- Cancel on disconnect and prove there is no automatic retry after a pin failure. Use a disposable local SSH fixture first, with independently generated known and changed keys. Verify that auth is never attempted for a mismatch, then test interactive behavior on an iPhone.

Potential dependencies are [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) for terminal rendering and [SwiftNIO SSH](https://github.com/apple/swift-nio-ssh) for SSH transport. Neither is integrated. Any implementation must use a strict host-key delegate and review upstream examples and third-party notices before shipping. [OpenSSH fingerprint reference](https://github.com/openssh/openssh-portable/blob/master/ssh-keygen.1).
