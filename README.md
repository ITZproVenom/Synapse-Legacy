# Synapse

Many minds. One direction.

Synapse is a native iOS 17+ workspace for bringing your own AI providers and letting several selected models work on one task, without a Synapse server in the middle.

## Try it

1. Open **Providers**. Choose a provider and save its API key, or use **Sign in with OpenRouter** for provider-authorized browser sign-in.
2. Add or select the models in **Collective**. The first model leads the team.
3. Open the workspace and choose **Solo**, **Parallel**, **Council**, or **Planner**. The last mode lets a model plan a bounded round of text work, not run commands or take external actions.

Saved credentials stay in this iPhone’s Keychain, and saved conversation history is encrypted on the device. Open **Sending details** to see which model endpoints may receive your prompt or peer answers. Sharing recent history is off by default and applies to one task at a time. HTTPS protects traffic, but the receiving provider can read what you send and may charge per request. Unencrypted HTTP is limited to keyless loopback on this device. Other model servers, including those on your Wi-Fi network, require HTTPS. Live provider access depends on your account and models.

- [How models work together](docs/COLLECTIVE.md)
- [Provider coverage and supported authentication](docs/PROVIDERS.md)
- [OpenRouter sign-in and key removal](docs/OAUTH.md)
- [Antigravity runtime options and what is not connected](docs/ANTIGRAVITY.md)
- [Build and test](docs/BUILD.md)

## Development

For proposed contributions, open a pull request. GitHub Actions runs the Swift and iPhone simulator tests. Successful builds on `main` upload an **unsigned** development IPA and simulator screenshots as Actions artifacts, not releases. A passing simulator check is not a real-device or live-provider test. Do not commit credentials, device data, signing assets, or generated build output.

## Credits

- **Bestin Baiju** ([@ITZproVenom](https://github.com/ITZproVenom)): creator and maintainer.
- **Valeria** (OpenAI assistant): contributed implementation, UI design, testing, and documentation.
