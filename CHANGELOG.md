# Changelog

Notable user-visible changes are recorded here. Only published
[GitHub Releases](https://github.com/hdosys/herdr-sandbox/releases) retain release
artifacts and exact publication times. Gaps between release identifiers may
represent failed tag attempts; this changelog does not recreate them.

## Unreleased

### Changed

- `sandbox up --stack all` provisions all generic stacks even with an existing
  project profile or ready guest. Explicit stack selections supplement the current
  run without overwriting existing profiles.
- Android provisioning resolves current stable command-line tools from Google's
  SDK repository and verifies its published checksum and size without depending
  on the download website's presentation or an unavailable checksum type.
- Oracle provisioning applies its verified patch with package-owned LF line endings,
  independently of Windows Git defaults or later user-configuration imports.
- HyperFrames provisioning accepts the package's complete Node.js version range
  through npm's strict engine validation instead of a major-only parser.
- Provisioning errors show the failed components and their causes. Status retains
  the last unsuccessful attempt across retries and later success, with its phase,
  timestamp and diagnostic file, without confusing it with the current result.
- Full in-place provisioning verification binds its result to the current installer
  and source revision and rejects unavailable optional features in the selected
  test scope instead of reporting complete acceptance.
- The primary CLI is now `up`, `refresh`, `remote`, `status`, and `down`.
  First startup guides project and tool selection; opening an initialized guest
  does not retry a failed later update. Explicit `refresh` reuses unchanged steps.
- Remote devices can be named, added by pasting a public key, renamed, rekeyed,
  or removed. Approved changes remain on the host and apply automatically to the
  current tailnet guest. Saved-but-unconfirmed access is reported explicitly.
- Bare invocation is read-only and help is command-specific. Explicit commands
  execute without a second confirmation, including `down` and remote access
  changes. Guest-data loss is still explained; host edits and saved keys remain.
- Interrupted setup retains its last working phase instead of losing the evidence
  needed to decide whether Tailscale identity capture is required before shutdown.
- `sandbox status` separates usability from incomplete setup, with full diagnostic
  details available through `--verbose`.
- Retained refresh verifies Tailscale without interrupting its service and avoids
  transferring credentials again after a successful early credential sync.
- Development provisioning can be checked directly inside the running Sandbox,
  using one generic stack selection or the complete canonical stack set, without
  replacing the guest or restarting SSH and Herdr.
- The optional Oracle research stack provides Oracle CLI/MCP, regular Google
  Chrome with a separate manual-login profile, and Pandoc/Typst for Markdown and
  PDF reports. Existing Edge profiles remain untouched.
- Oracle is pinned with an integrity-checked research-selection correction so an
  inactive menu option cannot masquerade as selected Deep Research. Submission
  stops if the research selection is lost before sending.
- Deep Research activation preserves an already-open tools menu after file
  upload. Upload timeouts retain bounded readiness state without file names or
  prompt content, while still stopping before submission.
- Oracle waits for the effort selector to become usable before opening it,
  avoiding a failed first Pro selection during composer startup without adding
  retries or extending the existing deadline.
- Tailscale joins an existing tailnet through one browser sign-in and reuses the
  protected Sandbox identity on later starts, without a manually created auth key
  or mandatory device tag.
- The host's managed SSH identity is included automatically and cannot be removed
  through device management. Existing public-key lists remain valid without migration.
- First Tailscale sign-in opens in the default browser. `sandbox remote` shows
  compact SSH and Herdr connection commands plus the host fingerprint; `--qr`
  adds the optional connection QR. Additional keys support Ed25519, RSA of at
  least 2048 bits, and ECDSA nistp256/384/521.

### Fixed

- Remote provisioning now activates the prepared Explorer restart only after its
  work has completed. Early restart failures retain their actual error message
  instead of being hidden by an invalid PID entry.
- Refresh now applies pending remote SSH key changes to the existing guest instead
  of incorrectly requiring a new Sandbox. The saved run snapshot advances only
  after the live update has been verified.
- Explorer restarts during in-place provisioning now leave the replacement desktop
  owned by Windows, so it survives the provisioning process cleanup.
- Large direct package downloads no longer stall behind Windows PowerShell 5.1's
  per-block progress rendering. Phase feedback and SHA-256 verification remain enabled.
- Oracle provisioning parses npm registry JSON separately from stderr notices,
  so npm update notifications no longer fail stable-version resolution.
- Both provisioning targets install GeistMono Nerd Fonts in the Windows Fonts
  directory with normal system-wide read access instead of registering private
  tool files. Rerunning updated provisioning repairs its exact old registrations
  while preserving private files and unrelated fonts.

- Workstation setup preserves protected Windows Feeds preferences and compatible
  newer Xaml frameworks. Captured TradingView logins no longer require an
  unselected Node/TVControl stack during configuration import.
- WinGet provisioning uses a contained hidden PowerShell launch on Windows hosts
  where direct packaged-app process creation is denied. Workstation setup leaves
  the protected Widgets policy unchanged while applying the other desktop settings.
- All printed manual attach commands, including status and noninteractive guidance,
  select server keybindings, matching `sandbox attach` and preserving guest custom
  shortcuts.
- Sandbox Java downloads use the selected package's verified HTTPS payload rather
  than Delivery Optimization, which could return an HTML page for its redirect.
- Android provisioning recognizes ADB's current pairing syntax with QR support
  instead of rejecting the available wireless pairing command.
- Supertonic uses an isolated compatible Python runtime, so newer project Python
  releases do not break installation of its hash-locked CPU dependencies.

- Workstation setup handles per-user Nushell and installed Python command paths,
  keeps Visual Studio layouts below its path limit, and preserves Nushell's
  target-generated terminal fragment instead of importing old machine paths.
- OpenCode stable 1.x uses verified official release assets after its old WinGet
  distribution became unavailable; OpenCode 2.x is not selected.
- The complete installer output is retained in private `setup.log`, including
  timestamped resumed attempts, alongside the summarized report.

- Workstation setup initializes and verifies the WinGet community source before
  installing packages, preventing missing-source failures across the selected tools.
- Personal installer tests display setup on the Sandbox desktop, with step status,
  live package output and failure details instead of an invisible silent install.

- Testing a personal workstation installer no longer fails merely because the
  host's normal Sandbox configuration selects a local TTS bundle. The test keeps
  using the exact installer and its embedded snapshot.

### Added

- Workstation setup applies Explorer, search and desktop suggestion preferences
  without changing audio, Defender, SmartScreen, UAC or Windows Update settings.

- Saved personal installations can be created, built and tested through
  `sandbox workstation create`, `build` and `test`, without a source checkout,
  Go build or release tag. The installed application includes the NSIS template.

- Personal workstation installers now embed the selected software and authored
  configuration snapshot, apply it without an external profile, and retain it
  securely for resume. These installers are private, not public release artifacts.

- An explicit installer-only Sandbox path runs the exact workstation candidate
  after transport-only bootstrap, transfers selected settings over SSH, and
  independently checks installed effects without normal provisioning repairs.
- Remote attachment selects server keybindings so transferred custom commands
  execute in the guest context.

- A separate direct Windows workstation setup candidate for physical PCs and VMs,
  with explicit private configuration export/import, per-step deadlines, complete
  failure reporting and targeted resume. Independent selected work continues after
  a failed step; failed prerequisites block only their dependants. The existing
  Sandbox setup remains available and unchanged as an installation target.

### Changed

- Supertonic readiness checks include the native audio-output library, so a
  missing SoundFile DLL is reported before TTS activation rather than at WAV export.
- Normal verification runs the isolated PowerShell continuation/profile checks
  and uses analyzers compatible with the current Go 1.27 compiler.

- After incomplete provisioning, `sandbox up` resumes unfinished or changed steps
  instead of repeating successful unchanged setup. `--refresh` requests a full
  refresh. An unavailable Supertonic CPU runtime leaves the Sandbox and HyperFrames
  rendering ready, reports TTS unavailable, and does not trigger package-cache
  retries. Integrity and required connection failures remain errors.

- Local packaging produces only the installer and its provenance sidecar.
  Verification no longer rebuilds the application, and explicit installed
  acceptance reuses the exact candidate instead of replacing it with a new build.

### Added

- Zed is provisioned by default and receives host settings, keybindings, tasks,
  snippets, and themes on `sandbox up`. Its runtime state and credential stores
  remain separate. Removing `ZedIndustries.Zed` from the Base package set disables
  both provisioning and configuration transfer.

## v0.0.27

### Fixed

- Audio provisioning accepts the official unsigned REAPER executable and uses
  WinGet's package identity and installer hash without redundant signature or
  URL-layout requirements. Audio acceptance treats unfamiliar file versions as
  diagnostics rather than setup failures.
- Incomplete development setup explicitly reports that the Sandbox is running,
  Herdr is ready through `sandbox attach`, and already provisioned tools remain
  usable while failed setup is repaired.
- Provisioning registers GeistMono Nerd Font for the guest desktop, so Windows
  Terminal can find it after SSH provisioning finishes. Retained provisioning
  repairs missing registration without replacing the existing font files.
- Retained Supertonic provisioning recreates its managed Python environment when
  the selected Python major/minor version changes, rather than reusing incompatible
  compiled dependencies.

### Changed

- Cached WinGet downloads no longer pass through a second manifest parser or
  duplicate download-file hash check. The executable copy and persistent cache
  remain bound to the resolved WinGet SHA-256.
- Package-cache reuse hashes only the completed guest-local copy. Publishing
  verifies the new cache copy once instead of rehashing it around the rename.
  Persistent redeployment caching and repair of corrupt entries remain intact.
- Detaching returns immediately without opening another SSH connection. Attachment
  avoids redundant SSH and provisioning-capability probes while retaining live
  host/guest identity checks.
- Lifecycle cleanup collects the Sandbox process census and owned-process identity
  together, reducing PowerShell launches while retaining both deletion-safety
  checkpoints.

- Independent development utilities and user/project scripts continue after a
  failed step. Once required connection and configuration checks pass, the
  Sandbox remains attachable for work and repairs while provisioning reports its
  failures and returns a nonzero exit status.

- Explicit `sandbox up` adopts transferable host Herdr settings through the
  dedicated provisioning overwrite permission. Ordinary attach and reconnects
  leave configuration unchanged. This requires a Herdr Extended build supporting
  `--provision --overwrite-config`; older binaries are rejected before launch.

## v0.0.26

### Changed

- Herdr now owns portable Herdr settings transfer during Sandbox provisioning.
  Sandbox preserves guest-local settings and applies only its shell and mapped
  worktree overrides. Custom `HERDR_CONFIG_PATH` selections are honored. This
  requires a Herdr Extended build that reports its configuration-provisioning
  outcome; agent configuration and credential transfers remain unchanged.
- Initial development provisioning and retries use the same verified SSH path.
  A failed project profile preserves the running Sandbox and installed tools;
  correct the profile and run `sandbox up` again. Initial workspace creation is
  repeatable without duplicating workspaces already created before a failure.
- `sandbox up` cancels its SSH-owned provisioning process tree before returning
  from an ordinary interruption. Uncertain interrupted transfer state is preserved
  and reported rather than overwritten by another attempt.
- Nushell is now mandatory Base tooling in every Sandbox, with verified command
  startup and the selected Starship prompt. No Nushell stack selection is needed.
  Remove existing `Install-NushellStack` calls from user and project profiles;
  Nushell versions are selected through `wingetPackages.versions` instead.

### Added

- Apify access has a masked token dialog in Start and the Sandbox taskbar.
  Enable `credentialSync.apify` to reuse the private host token after Sandbox
  replacement; guest entries are never copied back to the host.
- HyperFrames narration supports Supertonic 3 as its CPU-only default with ten
  built-in voices, 10 denoising steps and automatic 300-character chunking.
  VoxCPM2 remains explicitly selectable. Local engine bundles can be selected
  through `ttsBundle` without publishing a release.
- Local TTS bundles can also provide Qwen3 CustomVoice as an explicitly selected
  CPU option. Supertonic/M1 remains the standard voice.

### Fixed

- Guest Herdr overrides preserve valid TOML values, including quoted keys and
  inline tables, and reject malformed configuration before replacing a guest file.
- Nested SSH commands discard inherited OpenSSH descriptor metadata, preventing
  stalled input/output when invoked from an SSH-created environment.
- Old `Install-NushellStack` calls are rejected during profile planning with the
  file and line number, before starting lengthy provisioning.
- OpenCode configuration transfer validates the effective Sandbox permission
  policy in one inspection, without assuming built-in agent names or starting
  a separate inspection process per agent. Disabled and custom agents are supported.
- App-local `python` and `python3` now include their complete runtime, so they and
  their virtual environments start without another Python installation in `PATH`.

- Retained provisioning now streams its launcher script over SSH instead of
  embedding it in the Windows command line. Larger provisioning scripts no longer
  fail with the 30,000-character transport limit; the shared configuration-transfer
  path uses the same verified file-based launch.

## v0.0.25

### Fixed

- Host compatibility checks now recognize the current Herdr Extended (`herdr-ext`)
  distribution, allowing provisioning to proceed with compatible installed versions.
- Optional Playwright browser setup now has an independent paste dialog, available
  from the **Playwright browser access** taskbar and Start shortcut. Provisioning
  never waits for the dialog, and closing it does not stop startup. Saved tokens
  are picked up by agents started in new PowerShell terminal tabs.

### Added

- `sandbox status` now shows the ready guest's age and current free space on its
  `C:` logical volume without presenting it as host disk consumption.

## v0.0.24

### Changed

- Provisioning now refreshes omitted external tool selections to the latest stable
  release on each run while preserving explicit project and configuration pins.

### Fixed

- TradingView provisioning now preserves pre-existing TVControl indicator inputs
  that were not requested by the current project profile.
- Herdr client, remote-provisioning, and server status checks now accept additive
  fields from compatible Herdr-Win versions while preserving required identity,
  protocol, binary, and capability validation.

## v0.0.23

### Fixed

- Android provisioning now uses the verified Platform Tools archive directly and
  no longer executes the Android launcher that crashes inside Windows Sandbox.

## v0.0.22

### Changed

- Automatic host Git pulls now default off and require an explicit opt-in for each
  direction. Coding-agent configuration transfer remains enabled by default.
- `sandbox status` now returns success only for a ready guest, while still
  printing complete diagnostics and next actions for every non-ready state.
- Interactive stack selection now presents one readable entry per line.
- The release task now creates and pushes the tag from a clean pushed commit
  without rerunning tests, installation, or provisioning. GitHub packages and
  publishes that tag directly.

### Fixed

- Uninstall now rejects lexical and physical overlap between every recursive
  removal root and preserved workspaces, discovery, mounts, worktrees, or models.
- SSH configuration reads are bounded before atomic updates or uninstall cleanup.

## v0.0.21

### Added

- Credential transfer can now be enabled independently for OpenCode, Claude Code,
  Codex, GitHub CLI, Pi, and TradingView. Every provider defaults off, while
  configuration and non-secret TradingView behavior remain available separately.

### Changed

- `sandbox --version` and Windows setup metadata now include one lexically sortable
  UTC build-freshness label before the abbreviated source revision.
- `sandbox up` now uses a four-hour launch-to-ready timeout by default. A positive
  `--timeout` value replaces it for one run.
- `sandbox up` now identifies fresh versus retained mode before provisioning,
  reports a non-secret result for every enabled credential provider, and prints
  preparation, provisioning, and total elapsed time before optional attach.
- `sandbox plan` now explains that disabled credential transfer is the secure
  default and points to the explicit `credentialSync` opt-in.
- `sandbox config` now distinguishes a newly created default from an existing
  configuration, refreshes a complete sample and adjacent editor JSON Schema,
  and points to `sandbox plan` as the next validation step.
- The C/C++ stack now includes current stable CMake alongside Visual Studio Build
  Tools and the Windows 11 SDK.
- Nushell now starts without its welcome banner and uses the same selected
  Starship prompt as PowerShell, while preserving user `config.nu`.

### Fixed

- Herdr now preserves a host Nushell default inside the Sandbox when the selected
  guest provisioning plan includes Nushell, instead of always forcing PowerShell 7.
- Installer Welcome and Finish headings now show only the release version, while
  build freshness and source revision remain in diagnostic metadata.
- Release binaries now use Go 1.26.7, incorporating current standard-library
  security fixes.
- Custom project provisioning failures now retain the original cause while naming
  the affected workspace and its `.herdr-sandbox\provision.ps1` profile.
- Enabling credential transfer for an existing ready Sandbox now applies selected
  OpenCode, Claude Code, Codex, GitHub CLI, Pi, and TradingView credentials before
  unchanged-package retained provisioning performs its longer idempotent refresh.
- Ctrl+C now acknowledges cancellation immediately, identifies pre-launch,
  retained-ready, and fresh-bootstrap outcomes, cancels retained provisioning
  without waiting up to 90 seconds for an Explorer restart, reports status 130,
  and restores immediate termination behavior for a second interrupt.
- Detaching from Herdr now labels the bounded guest-server persistence check and
  confirms when the guest remains ready instead of pausing silently.
- Retained provisioning now restores each app-owned tool directory to the front of
  machine `PATH` after an external installer prepends a competing runtime path.

## v0.0.19

### Added

- Selected coding agents now receive Herdr awareness automatically. Existing host
  integrations are synchronized without being replaced, while Herdr installs an
  offered integration only when that agent is available and no integration exists.
- One optional shared host model directory now maps read/write at `C:\Models` for
  guest AI tools. Herdr Sandbox uses the same root for verified local VoxCPM2
  models and provisions only the CPU runtime with GPU layers disabled in the
  existing HyperFrames stack.

### Changed

- HyperFrames skills no longer load into every OpenCode session. The stack keeps
  them outside normal agent discovery and the new `hyperframes-opencode` command
  activates them only for an explicitly started OpenCode session.
- Local VoxCPM2 narration now uses the selected German Herdr narrator reference as
  one stable default voice across segments. Projects can explicitly select Voice
  Design or another reference, and the concise `tts.ps1` command exposes both paths
  directly in the guest.
- Provisioning now resolves the current stable release of external programs at
  execution time, while explicit project versions remain exact and release
  metadata, signatures, and checksums still bind each selected payload.
- OpenSSH now prefers a digest-backed stable server MSI and uses the strictly
  named official Preview package only when no usable stable server release exists.
- The audio stack disables REAPER's in-app update checks before first launch while
  preserving existing REAPER settings.
- Fresh TradingView guests now reject optional analytics and advertising cookies
  before first launch, so the privacy consent prompt does not block the chart.

### Fixed

- WinGet package read-back no longer warns when a numeric version differs only by
  omitted trailing zero fields or when a package name repeats its package ID.
- Visual Studio Build Tools layout preparation now accepts current Visual Studio
  18 channel metadata, including build-qualified channel IDs and numeric
  product-line versions.
- GeistMono provisioning now extracts and validates only the Regular and Bold font
  files used by Terminal instead of treating unrelated release inventory and
  unused weights as a deployment contract.
- TradingView Desktop provisioning now downloads the official signed
  `stable/latest` MSIX directly, derives version and architecture from its Appx
  identity, and no longer depends on WinGet's build-filtered metadata.
- Provisioning no longer blocks a usable Sandbox because an installed tool renders
  an unfamiliar or different version string. Package and executable version
  read-backs now warn after successful installation or command execution, while
  payload integrity, publisher identity, safe paths, exit status, and real
  capability probes remain strict.
- Retained provisioning failures now show one concise plain-text cause instead of
  repeating the failure as raw PowerShell CLIXML.
- HyperFrames provisioning no longer rejects the verified VoxCPM2 provider only
  because its build metadata names another HyperFrames version. The current
  HyperFrames release is provisioned and real runtime behavior now determines
  compatibility.
- Guest OpenCode now keeps automatic clipboard copy when text is selected in
  Herdr, matching the established mouse-selection workflow.
- Guest agent configuration repositories can now create linked worktrees while
  the managed routing overlay remains excluded from commits.
- Microsoft OpenJDK provisioning now trusts the resolved stable WinGet package and
  publisher-owned command paths, then proves the compiler/runtime pair with a real
  Java compile and run instead of rejecting valid package-to-runtime version
  formatting differences.

## v0.0.18

### Added

- A new optional `audio` stack provisions REAPER plus AudioGridder
  Server and clients, making the Sandbox the VST execution machine. Project
  provisioning owns the guest VST set, while the production host DAW client is a
  manual prerequisite; native acceptance inserts the guest client in REAPER and
  requires a real local AudioGridder worker connection.
- A new optional `hyperframes` stack provisions the latest stable
  HyperFrames CLI, Node.js 22+, full FFmpeg/FFprobe, managed Chrome Headless
  Shell, and global skills for every supported coding agent. Provisioning checks
  the core doctor boundary and a software H.264 encode without claiming hardware
  encoder availability.

### Fixed

- Current TVControl releases no longer fail provisioning on an obsolete source
  digest and launch TradingView Desktop directly from the interactive agent
  session.
- Fresh and retained `sandbox up` now validate Herdr-Win provisioning against
  its matching runtime identity and use the verified guest executable location,
  allowing provisioning to continue into initial workspace creation after the
  server starts.
- GitHub CLI account transfer now resolves each token's current login before guest
  import, preserving selected accounts while avoiding failures after account renames
  or username case normalization.
- `sandbox init --stack all` now includes every generic stack, including Audio,
  HyperFrames, and Python AI; only checkout-specific Handy and Herdr remain
  explicit selections.
- Retained Android provisioning now reuses fully verified Platform Tools instead
  of rerunning the Android package operation that can fast-fail on an already
  provisioned guest.

## v0.0.16

### Fixed

- Host GitHub CLI credential transfer no longer performs a redundant `/user` API
  lookup before the existing strict guest import and verification.
- TradingView stack provisioning now uses release-pinned installer metadata,
  avoiding runtime catalog and manifest lookups before the verified download.

## v0.0.15

### Added

- Base provisioning now includes the native `opensrc` CLI for package-source
  inspection and keeps fetched sources in the persistent tool cache.

### Fixed

- Generic stacks, including Go, now work in otherwise empty projects. `sandbox plan`
  reports where each resolved tool version came from.
- Project-profile errors identify the affected workspace, host directory, and
  source profile.
- Fresh authenticated TradingView guests open a controllable chart instead of
  the first-run Welcome dialog, without replacing retained user tabs.
- Android Platform Tools verification avoids a crash-prone package listing and
  tolerates the harmless OpenJDK processor-group warning.
- `sandbox down` preserves verified Tailscale state and bounds lifecycle and
  process waits while retaining rollback on a failed stop.

## v0.0.13

### Added

- The CLI accepts both `sandbox --version` and `sandbox version`, and setup keeps
  an up-to-date `config.sample.json` without replacing user configuration.
- Optional persistent Herdr worktrees survive fresh Sandboxes under one dedicated
  host root and use Herdr's normal create, reopen, and remove lifecycle.
- New Android, C/C++, Java, NSIS, and Nushell stacks add verified native Windows
  toolchains. `sandbox init --stack all` selects every standalone stack.
- The TradingView stack can transfer the signed session cookie pair from an
  available host login, launch Desktop visibly, and expose TVControl to OpenCode
  as an explicit session-only MCP opt-in.

### Changed

- Built-in tool versions are resolved and checked before guest mutation; conflicts
  name every owner, while `sandbox plan` shows the selected value and source.
- Fresh and retained `sandbox up` use Herdr-Win's unattended remote provisioning
  path as the single guest runtime and server lifecycle owner.
- Git-backed configuration roots can fast-forward before `up`, after `down`, or
  explicitly through `sandbox pull-host-config`, while unsafe local state is left
  for the user to resolve.
- Fresh configuration selects every coding agent with a verified WinGet package;
  remove unwanted entries from `wingetPackages.add`.
- Setup, repair, upgrade, and uninstall now stop exact installed commands, preserve
  a running Windows Sandbox, recover retryable failures, and keep user
  configuration unless deletion is explicitly selected.
- The current installer uses one new product identity and does not migrate older
  installer formats. Remove an older-format installation with its matching
  uninstaller before installing this release.

## v0.0.12

### Changed

- The installed and portable command is now `sandbox.exe`, invoked as `sandbox`.
  Setup removes the former executable only for a proven owned upgrade and does not
  retain a compatibility alias.
- GitHub Releases now display SHA-256 digests for the installer and portable ZIP,
  which form the complete downloadable artifact set.

## v0.0.11

### Added

- A `handy` project shortcut provisions its Windows toolchain with Bun,
  Rust/MSVC, CMake, WebView2, and the project-pinned Vulkan SDK.

### Changed

- The Windows installer improves interrupted-upgrade, PATH registration, and
  quiet-uninstall recovery.

## v0.0.10

### Added

- A `python-ai` shortcut provisions Python 3.13 and uv with a persistent dependency
  cache while projects retain their own frameworks and lockfiles.
- QR-assisted mobile Herdr access can use device-owned Ed25519 keys over the
  stable private Tailscale identity. A dedicated key-only endpoint keeps its
  host fingerprint across fresh Sandboxes, while the mobile command prints the
  secret-free connection profile and manual fallback.

### Fixed

- Setup and uninstall recover interrupted or drifted installer state and return
  actionable terminal results instead of stranding the progress page.
- Uninstall no longer fails when an active agent or tool temporarily locks
  disposable package-cache or machine-local state.

## v0.0.9

### Added

- A `tradingview` stack provisions verified TradingView Desktop and TVControl for
  visible chart automation inside Windows Sandbox.

## v0.0.8

### Added

- A version command reports the release and abbreviated source revision, and the
  new security policy documents the real host/guest trust model.
- The `herdr` shortcut provisions the Windows toolchain used by Herdr checkouts;
  the `playwright-cli` stack prepares the official Edge extension integration.
- Git-backed coding-agent configuration retains usable repository state in the
  guest, while an experimental Vulkan runtime remains an explicit opt-in.

### Changed

- Configuration sync treats missing optional host Git, GitHub CLI, or login state
  as a clean no-op and protects known credential roots from folder mappings.
- The supported Windows Terminal `system` theme uses a deterministic guest prompt
  baseline.

### Fixed

- GitHub CLI and OpenCode authentication/configuration now import without host
  credential dialogs and reapply the guest-wide OpenCode permission policy.
- Ready guests can apply package-plan changes through retained reprovisioning, and
  larger configuration archives transfer without the former SSH pipe timeout.
- Process output and diagnostics are bounded and terminal-safe, SSH configuration
  updates retry concurrent edits, and failed installer replacement restores the
  prior application state.
