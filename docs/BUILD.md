# Build Synapse for iOS

## From GitHub, without a Mac

Create a feature branch and open a pull request against `main`. The **iOS CI / Test and build Synapse** check runs the Swift package tests, compiles and launches the iOS app on an iPhone simulator, then compiles for a physical iPhone and packages an unsigned IPA. It doesn't need signing certificates, provider API keys, or a paid service.

Only successful pushes to `main` and manual runs on `main` upload the **Synapse-iOS** development artifact. Pull request checks still test, build, and verify packaging, but don’t upload a downloadable IPA. Open a successful `main` run to download the artifact during its seven-day retention. The ZIP contains:

- `Synapse-unsigned.ipa` for physical iPhones, not the simulator.
- `Synapse-unsigned.ipa.sha256` for verifying the IPA after extraction.
- `Appearance/light/` and `Appearance/dark/` with simulator captures from the seeded Council journey.

The unsigned IPA is **not** ready to install directly: it needs valid iOS signing and provisioning. CI verifies compilation, Swift package tests, automated iPhone simulator flows, and the packaged app’s structure and arm64 architecture. It does not verify live services, behavior on physical devices, or distribution signing. The workflow does not publish a GitHub Release, submit to TestFlight, or install on a device.

GitHub-hosted macOS jobs are free for public repositories and draw from the owner's included Actions minutes for private repositories. For private repositories, keep paid overage disabled in GitHub billing if you require a zero-dollar cap. CI won't enable billing. Builds can queue or stop when hosted capacity or included usage runs out.

## On macOS

Install Xcode (including an iOS Simulator runtime for the smoke test) and XcodeGen. From the project root:

```sh
swift test
xcodegen generate --spec project.yml
xcodebuild -project Synapse.xcodeproj -scheme Synapse \
  -configuration Debug -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Synapse.xcodeproj -scheme Synapse \
  -configuration Release -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO build
```

The iOS deployment target is 17.0. The generated Xcode project is not the source of truth; edit `project.yml` and regenerate. For device signing, use a separately provisioned build that you control.
