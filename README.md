# Matter Simulation

A native macOS SwiftUI application for running independent software Matter devices. `Swift-Matter` contains the device-side protocol implementation in Swift. Devices share the Mac's network interfaces and use separate UDP ports, commissioning parameters, fabrics, and state files. No virtual machine, Linux image, Docker service, or network bridge is used by the application.

The existing NavigationSplitView, device list, creation sheet, and detail layout are retained. Create a device with a name and category; a UUID, setup PIN, discriminator, and free application port are generated. The detail view shows device controls, host addresses, a real QR code, the manual pairing code, commissioning-window status, fabrics, and a bounded activity log.

## Build

Open `Matter Simulation/Matter Simulation.xcodeproj` in Xcode 27.1 or newer and select the macOS target. The application currently targets macOS 27. The reusable package targets macOS 14 and newer. Swift Package Manager resolves SwiftECC and its Swift dependencies. No Homebrew cryptography installation is required. The only C target is a small adapter to public macOS CommonCrypto AES-block and PBKDF2 primitives; Matter encoding, exchanges, security state machines, and the data model are implemented in Swift.

```sh
swift test --package-path Swift-Matter
xcodebuild -project 'Matter Simulation/Matter Simulation.xcodeproj' -scheme 'Matter Simulation' -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

Allow local-network access when macOS requests it. The runtime listens exclusively on IPv4 UDP and the GUI lists active non-loopback IPv4 host addresses. The selected UDP port and mDNS traffic must be reachable from the controller. Devices use on-network commissioning; no BLE or Wi-Fi credential transfer is needed because the Mac is already on the network.

IPv4-only transport is an experimental compatibility choice. Controllers that require IPv6 will not be able to connect. Bonjour service publication still uses the system-managed host name, whose resolution may also include IPv6 addresses; a controller must use an IPv4 address for this runtime.

## Package architecture

- `MatterTLV`, `MatterMessage`, and `MatterSetupPayload`: binary encoding, bounded decoding, message/exchange headers, Base38 QR payloads, and Verhoeff manual codes.
- `MatterCrypto` and `MatterCredentials`: AES-CCM, HKDF, SPAKE2+, P-256 signing/key agreement, PKCS#10 requests, operational certificate conversion and signature checks, and development attestation.
- `MatterDeviceNode`: actor-isolated runtime, UDP processing, PASE/CASE, replay windows, reliable delivery, commissioning windows, fail-safe rollback, and event streams.
- `MatterInteractionModel` and `MatterCommands`: attributes, commands, access checks, fabric filtering, chunked reports, timed requests, and subscriptions.
- `MatterDeviceStorage`: asynchronous persistence abstraction. `MatterFileStorage` stores per-device files atomically with directory mode 0700 and file mode 0600. Files contain private operational credentials and must be treated as secrets. Applications can supply another storage implementation, including Keychain-backed storage.

SwiftData stores application device definitions and cached display state. The runtime owns authoritative protocol state and fabric credentials. Existing VM-era SwiftData columns remain for lightweight migration; old JSON pairing flags are not converted into Matter fabrics. The legacy Linux guest, VM implementation, and JSON/UDP control protocol have been removed.

## Supported scope and interoperability

This is an experimental device-side implementation, not a certified or complete implementation of every Matter feature. The primary interoperability target is an independently commissioned On/Off Light or On/Off Plug-in Unit. Lock, thermostat, temperature sensor, and latching switch categories provide basic state models; their full optional features and device-type conformance remain outside this implementation.

The runtime implements on-network PASE, full CASE establishment, development attestation, operational credentials, basic and enhanced commissioning windows, fabric persistence, root commissioning clusters, attribute read/write, command invoke, subscriptions, bounded report chunking, message acknowledgement/retransmission, and per-session replay checks. Session resumption requests fall back to full CASE. Group-encrypted messages, group membership provisioning, OTA, BLE, Thread, TCP, ICD, CAT-based ACL matching, event reporting, and indexed attribute-list writes are not implemented. Unsupported operations return errors instead of claiming success.

Public SDK development attestation credentials are included for VID 0xFFF1 / PID 0x8000. They are deliberately public test keys. Custom VID/PID values require a matching `MatterAttestationIdentity`. Controllers may identify these as uncertified accessories. Passing the local test suite does not establish Apple Home interoperability or Matter certification; verify against an independent controller on the target LAN.

## Controller verification

With an independently built `chip-tool`, use the actual QR payload or manual code shown in the device detail:

```sh
chip-tool pairing code 1 '<setup-payload>'
chip-tool onoff on 1 1
chip-tool onoff read on-off 1 1
chip-tool onoff subscribe on-off 0 30 1 1
```

Verify that a GUI toggle produces an attribute report, a controller command updates the GUI, and restarting the app retains the fabric and device state. Repeat with a second device on another port and a different node ID. Factory Reset removes local fabrics and state; remove the previous accessory entry from controllers before pairing again.

The tests include official SPAKE2+, AES-CCM, and operational-certificate vectors, malformed input rejection, replay protection, private atomic storage, and an actual IPv4 loopback UDP commissioning/control exercise. Loopback tests are not a substitute for independent-controller and multicast discovery tests.

## Independent controller test

`Scripts/interop-controller.mjs` is a test-only Matter.js 0.16.5 controller. It is not part of the app or the Swift protocol framework. Run the standard Swift tests first, create a fresh directory, then start the optional test device in one terminal:

```sh
mkdir -p /tmp/swift-matter-interop
MATTER_INTEROP_DIRECTORY=/tmp/swift-matter-interop swift test --package-path Swift-Matter --filter independentControllerServer
```

After `ready.json` appears, run the controller in another terminal. The package prefix must be the repository root so Node can find its test dependencies; do not commit `node_modules`:

```sh
npm install --no-save --package-lock=false @project-chip/matter.js@0.16.5 @matter/nodejs@0.16.5
node Scripts/interop-controller.mjs /tmp/swift-matter-interop
```

The script supplies a known IPv4 loopback endpoint (`127.0.0.1`) in place of multicast discovery. It then independently performs PASE, attestation/CSR processing, certificate installation, CASE, commissioning completion, full attribute reads, OnOff commands, forced attribute reads, and a subscription report. It records the result in `result.json`; the Swift fixture records final device state and activity. The fixture closes when the controller writes `done`, or after two minutes. Use a new directory for each fresh commissioning run.

On 2026-10-29 this independent test passed over a known IPv4 loopback endpoint with `commissioned`, `on`, and `subscribed` all true. The macOS app Debug build and the 12 automated regression tests also passed, including rejection of a valid IPv6 commissioning request; the optional independent-controller fixture is skipped during the default regression run. LAN multicast discovery and Apple Home commissioning were not verified because multicast requests from the test controller returned `EHOSTUNREACH` in the execution environment.

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for reference sources, credentials, test vectors, and dependency licenses.
