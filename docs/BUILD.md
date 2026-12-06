# Build Synapse for iOS

## From GitHub, without a Mac

Create a feature branch and open a pull request against `main`. The **iOS CI / Test and build Synapse** check runs the Swift package tests, compiles and launches the iOS app on an iPhone simulator, then compiles for a physical iPhone and packages an unsigned IPA. It doesn't need signing certificates, provider API keys, or a paid service.

Only successful pushes to `main` and manual runs on `main` upload the **Synapse-iOS** development artifact. Pull request checks still test, build, and verify packaging, but don’t upload a downloadable IPA. Open a successful `main` run to download the artifact during its seven-day retention. The ZIP contains:

- `Synapse-unsigned.ipa` for physical iPhones, not the simulator.
- `Synapse-unsigned.ipa.sha256` for verifying the IPA after extraction.
- `Appearance/light/` and `Appearance/dark/` with simulator captures from the seeded Council journey.

The unsigned IPA is **not** ready to install directly: it needs valid iOS signing and provisioning. CI verifies compilation, Swift package tests, automated iPhone simulator flows, and the packaged app’s structure and arm64 architecture. It does not verify live services, behavior on physical devices, or distribution signing. The workflow does not publish a GitHub Release, submit to TestFlight, or install on a device.

GitHub-hosted macOS jobs are free for public repositories and draw from the owner's included Actions minutes for private repositories. For private repositories, keep paid overage disabled in GitHub billing if you require a zero-dollar cap. CI won't enable billing. Builds can queue or stop when hosted capacity or included usage runs out.

## Before publishing an IPA

1. Check the build run is green for the exact release commit, including packaging and checksum. An Actions artifact is a development preview, not a release.
2. Install a correctly signed copy on a physical iPhone. Check onboarding, dark and light appearance, a Solo request and cancellation, a Council exchange, and clearing local history after relaunch. Use a small non-sensitive prompt and test credentials, not real private conversations. Note any provider charge and do not assume an offline simulator verifies a live account.
3. Test a real provider sign-in only if that provider is advertised as supported in this release. Do not count terminal setup or browser policy previews as working SSH, LAN controls, or live browsing. Keep unfinished features out of release notes.
4. Once ready, the maintainer tags the verified commit and runs **Draft iOS release** with the matching **iOS CI** run ID. It checks provenance and checksum again and stages the IPA and checksum as draft assets. Inspect both assets and the signing disclaimer before publishing separately. This workflow never publishes the draft automatically.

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
