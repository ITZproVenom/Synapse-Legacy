# Provider sign-in

## OpenRouter: private sign-in on an iPhone

1. In the OpenRouter connection form, choose **Sign in with OpenRouter**.
2. Open the official OpenRouter page and review the key authorization before approving. Synapse suggests a $5 spending limit and a 90-day expiry; OpenRouter lets you change them.
3. When OpenRouter returns you to Synapse, wait for the authorization to finish. If the browser cannot return, cancel and use an OpenRouter API key instead.
4. Choose a model and connect. Manage or revoke keys in [OpenRouter settings](https://openrouter.ai/settings/keys). Deleting a Synapse connection removes its local credential, not the remote key.

The callback implementation uses [OpenRouter's authorization code flow](https://openrouter.ai/docs/guides/overview/auth/oauth) with S256 PKCE. A one-time state value ties the in-app return to the initiating session. The code exchange uses HTTPS and rejects redirects. Synapse does not ask you to paste passwords, cookies, or authorization codes. It saves the returned API key to the device Keychain when you save the connection. Live acceptance of the native callback is a release check; use an API key if sign-in cannot finish. If an attempt is canceled or fails after approval, check OpenRouter settings for unused keys and revoke them.

OpenRouter’s user-provided API key and this authorization are two ways to connect the same OpenRouter inference API. Other providers’ API keys or officially supported runtime bridges do not automatically share their website sign-ins, consumer subscriptions or entitlements.
