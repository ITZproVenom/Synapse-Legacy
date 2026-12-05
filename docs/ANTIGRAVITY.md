# Google Antigravity in Synapse

Synapse distinguishes three ways to use Antigravity. They do not share credentials, billing, or sessions.

| Route | Signs in where? | What Synapse can do today |
| --- | --- | --- |
| **Open official Antigravity** | On Google's own website in your browser. | The link opens the official web app. It does not sign Synapse in or add an agent to your Synapse team. |
| **Private Antigravity bridge** | The official `agy` runtime on a host you control completes Google's sign-in. | The bridge preset can be configured with a separately issued bridge token. An authenticated, sandboxed host running the official runtime has not been deployed or verified for Synapse. |
| **Managed Antigravity Agent** | A separate Gemini API project authenticates with its API key. | This is a supported Google API option, documented here for future implementation. It is not wired into Synapse and does not use your personal Antigravity plan. |

## Open the official web app

Choose **Open official Antigravity** in the provider setup, or open [Google Antigravity](https://antigravity.google.com) in Safari. Google handles the entire login. Synapse does not receive the account password, browser session, OAuth token, or an authorization code. Google's [Remote Control](https://antigravity.google/docs/remote-control/) can operate an eligible running host session; [Remote Agents](https://antigravity.google/docs/remote-agents/) is a distinct hosted feature with Google's own plan and rollout requirements.

## Private bridge: supported design, not an active connection

Google permits a third-party UI to use its unmodified Antigravity runtime through documented interfaces, including Agent Client Protocol (ACP). It does not permit exporting consumer credentials, repurposing that runtime as a raw model proxy, or pooling personal entitlements. See the [Antigravity FAQ](https://antigravity.google/docs/faq/), official [authentication guide](https://antigravity.google/docs/install/), and [ACP guide](https://antigravity.google/docs/cli/acp/).

A future deployment should:

1. Install and authenticate the official `agy` CLI on a private, single-user, supported host. Complete Google's browser-based flow from the CLI; no Google credentials enter Synapse.
2. Keep `agy acp` on local stdio behind a narrow authenticated gateway. Expose only bounded agent-session operations, not ACP itself, and not a raw inference relay. Access should require TLS and a unique, revocable token kept in the iPhone Keychain.
3. Constrain the agent to an isolated scratch workspace under a dedicated account. Permit only the minimal tools needed; deny shell and terminal requests, filesystem access outside the scratch workspace, and external side effects by default. Never expose shell, unrestricted file APIs, environment variables, or internal host services through gateway routes. If the client cannot enforce a requested policy, do not run the session.
4. Verify using harmless prompts and test rejected authentication, denied tool requests, timeouts, cancellation, and cross-session isolation before allowing the iOS preset to be called operational. Keep cloud billing and provider message sharing visible and opt-in. Never enable the bridge implicitly in team runs.

The existing **Multigravity** project describes a paired mobile companion to an official Antigravity host. Its pairing protocol is not Synapse's bridge API. Synapse does not change the existing Render gateway, and that gateway's actual Google sign-in and pairing are unverified. Do not use its terminal URL, password, pairing credentials, or Google session as a Synapse inference endpoint. See the [Multigravity CLI guide](https://github.com/GHSaiMo/antigravity-mobile/blob/main/docs/agy_cli_guide_en.md).

## Managed Antigravity: a separate provider option

Google offers the [managed Antigravity Agent](https://aistudio.google.com/docs/antigravity-agent) via the Gemini Interactions API. This is the official programmatic hosted agent, not the consumer app's sign-in flow; any future Synapse implementation should have a distinct label and credential configuration. Google controls service availability and billing.

Do not initialize the managed agent automatically when a user selects a Gemini model or starts a team. The managed agent currently enables tools by default, including code execution, and an empty tool list does not disable those defaults. Before adding this integration, implement an explicit opt-in, verify a minimal allowed tool set and safe defaults without a remote filesystem or shell, and use a mock for API shape and leakage tests. Enable live tests only when an authorized project and cost bounds are in place.

A native [Google Sign-In for iOS](https://developers.google.com/identity/sign-in/ios/api-access) integration could instead authorize Gemini requests through a separately configured Google Cloud project with the required scopes and IAM permissions. That would be a **Gemini on Google Cloud (Vertex)** provider, not Antigravity personal sign-in, and does not belong under the Antigravity bridge preset.
