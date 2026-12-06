# Human-operated terminal: design and gates

The **Terminal** tab starts with a local format check. Enroll a host you manage using an independently verified OpenSSH SHA-256 fingerprint, then choose **Open terminal**. The app contacts the host only after you tap **Connect**. Enrolling a fingerprint does not prove the server has that key; verification happens during each connection.

## Host trust

The operator gets the OpenSSH SHA-256 fingerprint through an independent, trusted channel. A pin binds to one normalized host and port, and the prospective transport compares it with the digest of the actual SSH host public-key blob. Never accept a first-seen key, a fingerprint supplied by the connection itself, or a model-provided key. Unknown or changed host keys must fail before reading credentials or starting user authentication. A verified key rotation requires an explicit local update; no automatic replacement.

## Initial product boundary

- A human opens and closes a session to an authorized host they control. No model terminal access, auto-run, forwarding, outbound listeners, port scanning, or public relay.
- The trusted host record stays in device-only Keychain. The SSH password is entered anew and is not saved. The connection offers it only after the enrolled host key matches. Terminal output is never attached to model prompts.
- Render bounded terminal output in a native view. Do not allow remote clipboard access, URL opening, or notifications. Do not persist transcripts or expose them to models by default.
- Cancel on disconnect and prove there is no automatic retry after a pin failure. Use a disposable local SSH fixture first, with independently generated known and changed keys. Verify that auth is never attempted for a mismatch, then test interactive behavior on an iPhone.

The terminal uses [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) for rendering and [SwiftNIO SSH](https://github.com/apple/swift-nio-ssh) for transport. Leaving the terminal, switching tabs, or backgrounding the app disconnects the session. Real-device SSH and network permission handling still require verification before release.

## Separate device actions (design only)

Model actions and the interactive terminal have different permissions. Add devices by name and address yourself; the app, not the model, chooses the previously approved destination. The model gets only named operations the device actually supports, such as reading its status. Changing settings requires a user-visible confirmation that names the device and exact effect. If the action, device identity, or available permission changes, the old approval does not carry over. Model output cannot supply endpoints, raw network requests, shell commands, or credentials for this path. Neither device actions nor a model-facing LAN interface are enabled yet.

## First transport acceptance test

Use a disposable host under the operator’s control with a known Ed25519 host key. The [SwiftNIO SSH public-key representation](https://github.com/apple/swift-nio-ssh/blob/main/Sources/NIOSSH/Keys%20And%20Signatures/NIOSSHPublicKey.swift) exposes the OpenSSH key encoding, whose Base64 field must decode to the binary blob used by the pin checker. Test that unknown, changed and malformed keys close the connection without invoking the authentication delegate or opening a session. The accepted pin is scoped to that connection attempt and port; a reconnect starts over. Only a verified connection may request a single interactive session, and the app must distinguish a refused PTY or shell from a usable terminal. On iPhone, test the [local network permission](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy), a denied permission, disconnect, and cancel. Simulator or static checks alone are not evidence that LAN access works on a device.
