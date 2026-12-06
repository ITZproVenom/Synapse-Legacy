# Synapse

Many minds. One direction.

Synapse is a native iOS 17+ workspace for bringing your own AI providers and letting several selected models work on one task, without a Synapse server in the middle.

## Try it

1. Open **Providers**. Choose a provider and save its API key, or use **Sign in with OpenRouter** for provider-authorized browser sign-in.
2. Add or select the models in **Collective**. The first model leads the team.
3. Open the workspace and choose **Solo**, **Parallel**, **Council**, or **Autonomous**. The last mode lets a model plan a bounded round of text work, not run commands or take external actions.

Keys stay in the iPhone Keychain. Model prompts, and peer answers when a mode uses them, go to the selected provider endpoints. Check the destinations before sending sensitive material; providers may charge per request. Unencrypted HTTP is limited to keyless loopback on this device. Other model servers, including those on your Wi-Fi network, require HTTPS. Live provider access depends on your account and models.

- [How models work together](docs/COLLECTIVE.md)
- [Provider coverage and supported authentication](docs/PROVIDERS.md)
- [OpenRouter sign-in and key removal](docs/OAUTH.md)
- [Antigravity runtime options and what is not connected](docs/ANTIGRAVITY.md)
- [Build and test](docs/BUILD.md)

## Development

Use a feature branch and pull request for every code change. GitHub Actions tests the Swift package, launches the app in an iPhone simulator, and produces an **unsigned** iPhone IPA when the build passes. A passing simulator check is not a real-device or live-provider test. Do not commit credentials, device data, signing assets, or generated build output.
