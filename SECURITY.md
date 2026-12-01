# Security policy

## Supported version

Security fixes target the latest published GitHub release. Before reporting a
problem, run `sandbox --version` and include its version, build freshness, and
abbreviated source revision without attaching configuration, credentials, logs, or run-state
archives.

## Reporting a vulnerability

Report suspected vulnerabilities through
[GitHub private vulnerability reporting](https://github.com/hdosys/herdr-sandbox/security/advisories/new).
Do not open a public issue or publicly disclose vulnerability or exploit details
before coordinated disclosure is complete.

Include the affected version, Windows version, expected boundary, smallest safe
reproduction, and whether the problem crosses from guest to host. Never attach a
real `%APPDATA%`, `%USERPROFILE%\.ssh`, agent-authentication directory, cache,
Tailscale state, or `.agent` session directory.

## Trust model

### Direct Windows setup

The workstation installer runs selected software installation with the intended
Windows user's elevated authority. **It does not provide the Windows Sandbox
security boundary.** Use it on a trusted machine, review the selected software,
and do not treat it as recovery from a compromised operating system.

Native setup does not apply Sandbox Defender/SmartScreen/update-policy relaxation,
guest audio disabling, SSH/firewall bootstrap, or the Sandbox OpenCode allow-all
policy. Failed package integrity never activates that component; unrelated safe
steps still continue. Packages, compiler tools and applications retain their own
normal operating-system permissions and uninstall mechanisms.

Use the private EXE and its matching data ZIP from the trusted build together.
Normal setup does not pre-hash the entire ZIP or cryptographically bind every
archive byte to the EXE. It processes entries during extraction and retains safe
paths, entry error handling and the existing package checks before execution.
Build/test provenance is separate from this runtime contract.

The workstation build captures selected personal configuration **and supported
authentication inside its private installer** through the same allowlisted
exporters as normal Sandbox provisioning. Possession of the private artifact may
grant access to the selected accounts. Never upload the installer, snapshot,
credential archive or cache companions to releases, Git, logs or public storage.
Private temporary staging stays outside the checkout and is removed after use.
This does not authorize additional keyring scraping, SSH-private-key export,
project trees or Git history. No universal secret-scrubbing claim is made.
Capture runs on the source computer as the intended user. The target applies the
shared transformations locally, with destination and integrity validation; it
does not require a later SSH connection to receive settings or credentials.
Missing or nonportable authentication remains an explicit provider boundary,
not a claim that an account was successfully transferred.

Resumable control state below ProgramData is bound to the current Windows user and
uses protected administrator/System write access. Ordinary-user runtime caches and
toolchain homes are separate. Reports contain step outcomes and bounded diagnostics,
not copied configuration contents. A failed current report is never replaced by an
older successful report in the installer UI.

### Managed Sandbox

Herdr Sandbox treats coding agents, project scripts, package installers, and all
other guest processes as untrusted workloads with guest-administrator power. The
security boundary is Windows Sandbox plus the exact host resources deliberately
made available to it; it is not an application sandbox inside the guest.

The product protects these boundaries:

- The app-owned SSH private key remains on the host; only its public key enters
  the guest.
- Remote SSH private keys remain on their originating phones, tablets, or
  computers. Configuration and the active run input contain only canonical
  public keys (Ed25519, RSA of at least 2048 bits, or ECDSA nistp256/384/521);
  the optional QR contains only a connection URI.
- With Tailscale enabled, every `up` includes the app-owned host management public
  key in remote authorization, alongside at most seven configured additional keys.
  `remote` manages devices through explicit approved actions. Add and replace
  accept one pasted public key from stdin; there is no key-file importer,
  incoming-list discovery, private-key search/copy, or client-to-client SSH
  requirement. Existing configured keys remain valid, including unnamed keys.
  Optional fingerprint labels in `remoteSSHDeviceNames` share the existing host
  config and grant no authority independently of `remoteSSHAuthorizedKeys`.
  The explicit action and selected key authorize the change without a second prompt. Restricted
  authorized-key entries fail rather than silently losing their restrictions.
- Approved key changes use the pinned management SSH channel and existing lifecycle
  lock. The running tailnet listener keeps its host identity, firewall and sessions;
  new authentication reads the updated authorized-key file. An exact verified
  read-back precedes updating the active run snapshot. No other tailnet peer gains
  implicit trust, and existing SSH sessions are not revoked by a key-file update.
- Host edits are saved with an optimistic compare-and-swap check before automatic
  live application. A failed apply leaves the new host selection saved but not
  confirmed in the guest; previous access may remain active. Pending removals are
  shown explicitly. `remote apply` reapplies the saved selection after resolution.
  With no managed guest, changes are saved for the next `up` without starting one;
  incompatible guests are never silently replaced.
- The separate remote SSH server key is current-user DPAPI encrypted on the host.
  Its stable public fingerprint is displayed before connection and survives a
  fresh Sandbox without making the private key portable to another host user.
- Retained refresh verifies the live Tailscale public identity without stopping its
  service or copying live private state. Initial setup and explicit shutdown retain
  the protected recovery snapshot. An unexpected guest loss can therefore restore
  an older snapshot; expiry, revocation or changed identity still fail closed.
- Portable agent, Apify, GitHub CLI, and TradingView credentials default to no transfer.
  Each provider must be enabled independently through `credentialSync`; selected
  credentials are streamed only over the verified SSH channel and are not placed
  in host run mappings or logs. Turning a field off does not revoke a credential
  already present in a retained guest. Close the Sandbox to discard that copy.
- Apify's private `.usage-status.env` remains plain text on the host and in the
  disposable guest. Enable `credentialSync.apify` only when guest administrators
  may use that API token. Keep it out of Git, including repository history. The
  guest dialog masks input and adds local Git exclusions; it never writes back to
  the host. The next enabled host transfer replaces a guest-entered token.
- When the TradingView stack is selected and `credentialSync.tradingView` is
  true, only the `sessionid` and
  `sessionid_sign` cookie pair for `tradingview.com` subdomains is read from the
  exact installed MSIX package profile into bounded host memory and streamed over
  that verified SSH channel. The complete cookie database, broker cookies, and
  unrelated site state never enter run mappings or the transfer archive. Missing
  host login state is a no-op. Two fixed, non-secret guest preferences reject
  TradingView analytics and advertising cookies and record that privacy choice
  before first launch. They are generated locally and never widen host export.
- Whole home/AppData roots, app-owned private state, reparse-bearing paths, and
  known credential roots such as `.ssh`, `.gnupg`, cloud/Kubernetes/Docker auth
  directories, supported coding-agent auth roots, GitHub CLI state, and Windows
  credential stores are rejected as mappings, including parents or descendants.
- An explicitly selected shared model root is exposed only through one writable
  mapping at `C:\Models`. It is checked against every other mapped or recursively
  removable product root before launch.
- External diagnostics are memory-bounded and terminal-control characters are
  replaced before display.
- Destructive lifecycle and uninstall paths require exact app ownership and fail
  closed when identity changes.
- Before `down` mutates state, it warns about guest-only data loss and the fact
  that host edits are not rolled back, then executes the explicit command without another prompt.
  Overview, status, and remote listing are read-only and do not clean stale state.
- Repair, upgrade, and uninstall may force-terminate only peer processes whose
  queried full image path exactly equals the installed `sandbox.exe`. They retain
  each validated process handle through bounded exit confirmation, do not kill a
  process tree, and never target `WindowsSandbox.exe`.
- Remote SSH listens only on the verified Tailscale IPv4 at TCP 22 and accepts
  public-key authentication only. The management listener and its firewall rule
  bind separately to the management IPv4. The same host client key can authenticate
  to both, but the remote listener has its own durable server identity. Windows
  Firewall allows remote SSH from the Tailscale IPv4 range; existing tailnet policy
  must independently permit the intended peers. No policy is changed automatically,
  no pairing server is added, and tailnet membership alone never grants SSH login.
- Authorized remote users receive an ordinary guest-administrator shell and TCP
  forwarding, including access to destinations the guest can reach. Agent forwarding
  remains disabled and remote forwarded listeners default to loopback. Do not
  authorize a key whose owner should not have those capabilities. Other direct
  service ports require intentional service bindings and firewall rules.
- First Tailscale enrollment opens a validated browser authorization link through
  the Windows Shell, not a stored auth key or the host's device identity. The link
  remains visible and an opening failure is reported. Disabling device key expiry
  for unattended operation is an explicit owner choice in Tailscale, not an
  automatic policy change.

These are deliberate non-guarantees:

- A guest process can read every selected read-only mount and can modify every
  selected read/write workspace, mount, cache, worktree, and models directory. Do
  not map data the agent must not access or modify. The optional worktree root is
  trusted only at `C:/Worktrees/*` in guest Git, but that trust does not restrict
  guest file access.
- Enabling the shared model root lets every guest administrator process read,
  replace, and add model files and reference audio. Use a dedicated AI-model
  folder containing no unrelated private data.
- Networking is enabled. A credential deliberately copied into the guest can be
  used or exfiltrated by a compromised agent or project. Herdr Sandbox currently
  has no offline mode.
- The optional `audio` project stack runs AudioGridder Server and the selected
  VSTs inside Windows Sandbox. It opens exact guest firewall rules for server TCP
  55056 and workers 55088 through 56088, scoped to the current default host
  gateway and the pinned server executable. The separately installed host DAW
  client can therefore send plugin state, MIDI, audio, and control traffic into
  the guest. Project or user provisioning owns the VST binaries that process that
  data. Herdr Sandbox adds no authentication to AudioGridder's external protocol,
  so do not broaden the firewall source and do not select untrusted VST payloads.
- When `credentialSync.githubCLI` is true, imported GitHub CLI tokens are
  intentionally stored in the disposable guest's
  `hosts.yml`, not Windows Credential Manager, so noninteractive provisioning and
  Git HTTPS never open a credential dialog. Any guest administrator can read that
  file; closing the Sandbox is its cleanup boundary.
- An enabled coding-agent configuration root that is a physical Git repository
  contributes its tracked files, local repository config, refs, index, and object
  history to the guest. Hooks, reflogs, worktree pointers, active-operation state,
  and known credential/runtime paths are excluded or rejected, but remote URLs or
  historical objects may still contain secrets. Disable that agent's sync unless
  its complete configuration-repository history is safe for guest processes.
- Opt-in host configuration Git updates contact each explicitly registered
  configuration root's upstream before transfer and after a terminal `down`. They
  use existing host Git credential configuration without opening an interactive
  prompt. Treat each configured remote as trusted host configuration input, or
  explicitly enable `configurationSync.pullHostGitRepositoriesOnUp` or
  `configurationSync.pullHostGitRepositoriesOnDown`. The explicit
  `pull-host-config` command remains available regardless of those flags.
- OpenCode's guest-managed policy grants all permissions. Defender cloud/security
  features and SmartScreen are intentionally restricted in the disposable guest.
  This favors an unrestricted development environment, not hostile-code
  containment within that guest.
- Enabling the official Playwright Extension grants the selected guest agent
  debugger access to the existing guest Edge profile, including controlled tabs,
  cookies, and signed-in sessions. Its connection token belongs only in the
  disposable guest environment; anyone with that token and guest process access
  can bypass the extension's approval dialog until the token changes or the guest
  is discarded.
- Starting TradingView Desktop from its managed shortcut or through TVControl's
  direct upstream `launch` command passes `--remote-debugging-port=9222` and opens
  a local Chrome DevTools Protocol endpoint with powerful chart/UI access,
  exposing signed-in TradingView content to guest processes until Desktop exits.
  Selecting the stack registers TVControl in guest OpenCode as disabled by
  default; toggling it through `/mcps` exposes its tools, including launch, to that
  OpenCode session. TVControl and the guest agent run in the same interactive
  Session 1 context, so that upstream command directly spawns the visible Desktop
  from the already verified `TradingView.exe` on `PATH`. The stack applies only
  the whole-file-hash-verified input-setter correction described in
  [Architecture](ARCHITECTURE.md#tradingview-session-boundary) and verifies the official
  signed MSIX payload, but provisioning and configuration sync never launch
  Desktop, open the endpoint themselves, or perform an interactive authentication
  flow.
  Desktop is already guest-local, so TVControl does not need its protected-MSIX
  copy fallback; launch is non-destructive unless the user explicitly supplies
  `--kill-existing`. TradingView terms and market-data licenses
  may prohibit automation, scraping, non-display use, or redistribution regardless
  of local execution; the stack does not grant rights or bypass access controls.
- A transferred TradingView session is deliberately readable and usable by any
  guest administrator process. Close the Sandbox to discard that guest copy, and
  leave `credentialSync.tradingView` false when its account session must not be
  exposed to the guest workload. The stack and its non-secret privacy settings
  remain usable without transfer. Configuration sync refuses to replace selected
  cookies while guest TradingView Desktop is running rather than terminating the
  application; an unselected empty import preserves existing guest session rows.
- Clipboard sharing crosses the host/guest boundary by explicit user action.
- Tailscale supplies private routing, not login authorization. Anyone who gains an
  authorized remote private key and tailnet reachability can open a shell as the
  guest administrator user and access every resource available to that guest.
  Remove an additional device with `sandbox remote remove --device NAME` (or its
  fingerprint), then verify live application succeeded. Removal blocks new
  authentication only; existing SSH sessions are not terminated. If application
  is unconfirmed, prior access may remain and `sandbox remote` shows the pending
  removal. Resolve the reported problem and run `sandbox remote apply`. If ending
  all guest sessions is necessary, explicitly discard the guest with `sandbox down`
  after saving needed work. The automatically included managing-host identity
  cannot be edited or revoked through device management.

If the threat model forbids credential exfiltration, leave every `credentialSync`
and `codingAgentSync` choice false. Enable only configuration roots whose tracked
files and Git history are safe for guest administrators. Use read-only mounts
wherever possible, do not authenticate inside the guest, and enforce outbound-network
restrictions outside this product. Provisioning still needs network access for
uncached packages.

## Packages and releases

Omitted external program and package versions intentionally resolve the latest
available stable release during provisioning. Explicit `wingetPackages.versions`
entries and project toolchain versions remain exact. Each selected payload is
bound to the strongest publisher evidence available for that operation, including
published digests, package hashes, signatures, or the exact once-downloaded bytes.
Post-install version strings and duplicated package or executable metadata are
advisory and warn rather than fail after installation or command success. They do
not weaken digest, signature, publisher, safe-path, process-status, or required
capability checks. Pin every required selection when reproducibility is part of
the threat model, but do not treat a version read-back as provenance evidence.

OpenSSH is the narrow channel exception. Provisioning prefers the newest official
stable release that publishes one digest-backed Win64 server MSI. Only when no
such stable release exists may it accept an official tag matching the strict
`<version>p<number>-Preview` form. Other prerelease names are rejected. This keeps
the required server capability available on Windows 10 Sandbox, but it accepts
Preview-channel risk when Microsoft publishes no usable stable server MSI.

Opt-in model persistence also enables HyperFrames VoxCPM2 preparation from the latest stable
`hdosys/hyperframes-voxcpm2` GitHub release instead of a Sandbox-owned version
pin. The host accepts only HTTPS with normal certificate validation, refuses
non-HTTPS redirects, user curl configuration, inherited custom CA files, and TLS
key logging, and requires GitHub's asset
digest plus the exact release `.sha256` sidecar. It binds each downloaded model
and reference-audio file to the immutable revision, size, and SHA-256 before
publishing the writable guest input. The HyperFrames stack rehashes the selected
model files before activation. The admitted archive may contain only
the CPU runtime, and provisioning removes prior VoxCPM2 Vulkan selection state
before publishing the CPU server. This protects integrity for
the selected release channel, but GitHub and the named upstream repositories
remain trusted distribution authorities. Disable the setting when that dynamic
release policy or outbound download is outside the accepted threat model.

An explicit `ttsBundle` instead trusts the user-selected local ZIP and its adjacent
checksum sidecar. A sidecar verifies bytes, not publisher identity. The same bounded
archive/manifest validation applies and requires clean source provenance for local
builds. No public release is substituted after a local failure. Supertonic uses the
bundle's binary-only hash-locked Python dependencies and exact official archived
model revision. Provisioning revalidates all ONNX, style, configuration and license
files before activation, including cache hits. Supertonic's OpenRAIL-M license
requires disclosure of machine-generated speech and compliance with its use
restrictions. Built-in voice presets do not establish consent for voice cloning.

The upstream Windows `opensrc` executable provisioned by Base is unsigned. Base
resolves the current stable release and binds its official asset URL and SHA-256;
both cache hits and guest-local copies are revalidated before execution. That
digest comes from the same upstream GitHub release channel and supplies integrity
checking, not publisher signing.

The current installer is unsigned and may trigger SmartScreen. Compare its local
SHA-256 with the digest GitHub displays for that Release asset, understand that
this digest is delivered through the same GitHub release channel, and confirm
`sandbox --version` after installation. Do not treat stripping, digests, or Windows
Sandbox disposability as a substitute for publisher signing or trusted release
provenance.
