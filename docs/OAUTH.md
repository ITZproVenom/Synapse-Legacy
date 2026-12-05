# Provider sign-in

## OpenRouter: private sign-in on an iPhone

1. In the OpenRouter connection form, choose **Sign in with OpenRouter**.
2. Open the official OpenRouter page and review the key authorization before approving. Synapse suggests a $5 spending limit and a 90-day expiry; OpenRouter lets you change them.
3. Copy the displayed one-time authorization code, return to Synapse, and paste it. The attempt lasts up to ten minutes. Starting another authorization invalidates the previous attempt on this device.
4. Choose a model and connect. Manage or revoke keys in [OpenRouter settings](https://openrouter.ai/settings/keys). Deleting a Synapse connection removes its local credential, not the remote key.

Synapse uses [OpenRouter's headless/no-callback PKCE flow](https://openrouter.ai/docs/guides/overview/auth/oauth#headless-apps-ssh-servers-containers): 32 random bytes, a fresh S256 challenge, a verifier kept in app memory, and an ephemeral HTTPS exchange that refuses redirects. No developer client secret, callback domain, provider password, browser cookies or manually imported account token is required. The exchanged API key is the same kind of secret as an imported OpenRouter key; it belongs only in the iPhone Keychain, not in logs, browser storage or the repository. The only secret the user pastes back is the short-lived authorization code; do not paste it into chat. If canceling after authorization or uncertain network completion, check OpenRouter settings and revoke any unused key.

OpenRouter’s user-provided API key and this authorization are two ways to connect the same OpenRouter inference API. Other providers’ API keys or officially supported runtime bridges do not automatically share their website sign-ins, consumer subscriptions or entitlements.
