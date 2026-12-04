# PRODUCT.md

## Purpose

Herdr Sandbox exposes the `sandbox` Windows command for running development and agent workloads inside disposable Windows Sandbox instances. A persistent Herdr server runs in the guest and the Herdr thin client remains on the host, attaching to that server over SSH.

## Product at a glance

The current product contract is:

### Failure isolation in every provisioning target

- System-wide GeistMono Nerd Fonts use the same elevated installation owner on
  Sandbox and workstation targets: permanent files in `%WINDIR%\Fonts`, HKLM font
  registration, normal inherited Windows font read permissions, session activation
  and `WM_FONTCHANGE`. Rerunning current provisioning replaces the exact former
  target-owned private-path registrations, without deleting the old files or font
  caches. Unrecognized registrations and different existing destination bytes are
  preserved and reported as conflicts, not silently overwritten. Existing saved
  installers must be rebuilt with the corrected payload before rerunning setup.

- A package lookup, download, checksum, signature, installation or capability
  failure stops that component, never the whole provisioning run. Every selected
  independent step must still be attempted, including independent parallel work.
- Dependent actions run only after their prerequisites succeed. Rejected payloads
  are never executed, and a failed or blocked component is never recorded as
  successful or retained as complete on the next attempt.
- Normal Sandbox provisioning and direct workstation setup share this contract.
  They finish with a truthful report of successful, retained, failed, unavailable
  and dependency-blocked work. Completed work is preserved for selective retry;
  a package failure never requires recreating the Sandbox or starting from zero.
- Explicit cancellation, an untrusted shared execution/state boundary, or loss of
  the required transport can prevent further work. These are not package errors
  and must be reported separately. A custom script that throws can be isolated
  from other profiles, but execution cannot resume at its next statement.
- Development incompleteness is separate from Sandbox connection readiness.
  Preserve a usable guest and connection whenever their actual prerequisites work,
  while reporting unavailable components rather than claiming full success.

### Direct Windows workstation setup

- Local configuration import honors absolute target overrides for
  `CLAUDE_CONFIG_DIR`, `CODEX_HOME`, `COPILOT_HOME`, `PI_CODING_AGENT_DIR`, and
  `HERDR_CONFIG_PATH`. Configuration and supported credentials share the resolved
  destination; managed Sandbox destinations remain unchanged.

- The private installer is an alternative delivery path for the same provisioned
  development system, including selected settings and supported authentication.
  Its target need not be reachable over SSH. Installation is entirely local;
  SSH belongs only to the automated Sandbox test harness, never a post-install
  dependency or a separate configuration/authentication delivery requirement.
  It requires Windows x64 build 19041 or newer, under the
  intended user's elevated account; Windows 11 is recommended. The existing
  Sandbox product remains intact. Protected control state is separate from
  user-writable runtime caches and toolchain homes.
- An incomplete installer run returns a nonzero CLI outcome with the complete
  report described above. Re-running resumes unfinished or changed work.
- `setup.log` beside the report records the complete installer output and appends
  timestamped attempts during resume. It stays private; the report links to it.
  Hash-verified download caches use the short machine-local
  `%ProgramData%\herdr-workstation\cache` path, independently of per-user/run control
  state, so retries can reuse downloads and Visual Studio layout paths stay short.
- Package, stack, Windows-preference and configuration-transformation owners are
  shared with normal Sandbox provisioning. A second implementation of tool setup,
  shell paths, starting directories or provider configuration is not a delivery
  variant. Selected settings are adapted to the target, not merely copied with
  matching source hashes. The installed Terminal, Nushell, Herdr and selected agent
  integrations must actually start and use the resulting configuration.
- Local installation preserves audio functionality and Windows protections,
  including Defender, SmartScreen, UAC and Firewall. It does not run the Sandbox
  transport bootstrap or weaken protections to install a package. Setup requests
  administrator rights once and uses a restricted same-user child for packages
  that prohibit elevation. The remaining selected Windows preferences reuse the
  normal provisioning owner rather than a separate workstation settings list.
- Workstation setup leaves the protected Widgets `AllowNewsAndInterests` and
  Windows Feeds `EnableFeeds` policies unchanged. Its desktop-preferences result
  excludes those policies and explicitly reports them as unchanged, not applied.
  Other selected desktop settings remain.
- Compatible, healthy newer Microsoft UI Xaml 2.8 framework registrations are
  retained rather than downgraded to the materialized package version.
- Captured TradingView credentials do not select the TradingView development
  stack. Selected credentials still import; TVControl integration requires the
  explicitly selected stack.
- The installer details show each step starting and its terminal result, with
  live package output and immediate failure diagnostics. WinGet readiness includes
  initialization and a real query of its community source, not just a version check.
- `sandbox workstation create NAME` saves the current configured package, stack
  and selected personal-configuration snapshot under
  `%LOCALAPPDATA%\Herdr Installations\NAME`, preserving existing names.
  `sandbox workstation build NAME` builds that saved snapshot using the installed
  payload and NSIS compiler, without Go, a source checkout or a release tag.
  `sandbox workstation test NAME` verifies snapshot/artifact identity and reuses
  the installer-only fresh-Sandbox path from the host, never replacing a live guest.
  `test --installer FILE` tests a copied installer plus its matching sidecar without
  requiring the original saved profile or source computer.
  The named collection is outside disposable run state and uninstall cleanup.
- The installer applies its embedded snapshot automatically on the new computer;
  no external profile or access to the old computer is required. Empty settings
  capture is an error, never a supposedly personal generic installer. Developer
  `package-workstation VERSION` uses the same product builder rather than a second
  implementation. Public release remains a separate user decision.
- This is a **private personal installer containing selected credentials**, never
  a public release artifact. It includes settings and supported authentication
  through the existing selected configuration/credential exporters and applies
  their existing target transformations locally. It does not scrape additional
  keyrings, copy SSH private keys, project data or Git history. The exact private
  snapshot is retained in protected per-user control state for resume.
- Required package/tool inputs are materialized by default through the shared
  verified cache owners. Installation reuses those inputs without direct WinGet
  installation or repeated network downloads. Already compressed payloads do not
  undergo expensive recompression. A format-size limit must be reported explicitly;
  it must not silently produce an incomplete or online-only installer.
- Nushell owns its generated `terminal-fragments/nu/nu.json`; it is not copied
  from the old machine. Other authored terminal fragments remain part of the snapshot.
- Capture uses the existing package/configuration selection and agent authored-root
  lists and tracked authored files, including referenced scripts/assets, portable Claude MCP data and selected
  GitHub CLI config. The build sidecar records profile identity, counts and its
  saved-installation or direct-capture source. A guest snapshot is not proof of
  complete host capture.

- The host `sandbox` command starts, provisions, inspects, and stops an app-owned Windows Sandbox while Herdr keeps the interactive terminal on the host.
- Selected projects and explicit cache, mount, worktree, and model roots can persist on the host. Unselected host data is not mapped, and guest tools and processes remain disposable.
- `sandbox up` reports whether it will create a guest or provision an existing
  compatible app-owned guest. After incomplete initial provisioning, `up` automatically
  resumes unfinished steps and steps whose recorded inputs changed. Successful
  unchanged steps are retained. `sandbox refresh` explicitly updates an existing
  guest using those same checkpoints, without attaching. A normal `up` opens a
  previously usable environment even after a failed later refresh, without pulling
  host configuration or provisioning. Incomplete initial `setup` still resumes.
  Fixed mappings must still match before a provisioning operation;
  `up` never replaces the guest automatically.
- `sandbox up --stack all` explicitly provisions every generic stack even when a
  project profile already exists or the current guest is ready. Repeated `--stack`
  selects individual stacks using the same catalog as `init`. With an existing
  profile these are additional selections for this run, not edits to that profile.
  Completed unchanged steps remain reusable. Without `--stack`, the ordinary
  ready-environment open behavior remains unchanged.
- Windows PowerShell 5.1 provisions selected tools and verifies their integrity, ownership, and real capabilities. Omitted external-tool versions resolve to current stable releases; explicit project versions remain exact.
- Herdr Sandbox is pre-1.0. Only the latest published release is supported, breaking changes may occur, and no backward-compatibility promise applies.

## Terminology

- **Windows Sandbox**: Microsoft's disposable Windows guest environment.
- **Herdr**: the agent-aware terminal multiplexer at `herdr.dev`; its CLI and executable remain `herdr` and `herdr.exe`. Sandbox requires the maintained [`herdr-ext`](https://github.com/hdosys/herdr-ext) Windows distribution because upstream Herdr does not yet support running the Herdr server on Windows or provide the remote-provisioning behavior this workflow needs. The host command must identify itself with the exact `herdr-ext` marker and prove unattended `--remote <target> --provision --yes --json` behavior. Herdr Extended remains an independent distribution that Sandbox never installs or updates on the host.
- **Host**: the user's normal Windows machine.
- **Guest**: the disposable Windows Sandbox instance.

Herdr remains an independent generic remote client. Only Sandbox depends on Herdr;
Sandbox menus, device management, and lifecycle state do not belong in Herdr.

## Core Behavior

### Installer-only Sandbox acceptance

- `sandbox up --provisioning installer --installer FILE` selects the exact
  workstation setup executable and its adjacent product-bound JSON provenance.
  It requires a fresh Sandbox. An existing guest is preserved and blocks this
  mode; ordinary `up` also refuses to reprovision an installer-test guest.
- Bootstrap installs only the verified OpenSSH transport and uses inbox Windows
  PowerShell 5.1. It does not install WinGet, VC++, PowerShell 7 or development
  tools, run Base registry policies, or mute audio. A before/after transport
  baseline rejects development prerequisites introduced by bootstrap.
- The candidate's embedded snapshot is authoritative. The test-only SSH lease
  transports only its expected identity, never replacement configuration or
  credentials. The candidate itself owns applying the shared configuration and
  authentication transformations. Git history, arbitrary user/project script
  effects and transport/remote setup remain outside this experiment.
  The host's normal-provisioning `ttsBundle` selection does not apply to this
  test and neither overrides nor blocks the candidate's embedded snapshot.
- The exact NSIS installer runs visibly on the intended user's interactive guest
  desktop. `/PASSIVE` starts installation without wizard clicks and closes at
  completion; its details remain visible during work. A one-shot scheduled action
  retains the receiver's process lifetime, so host disconnect/cancellation stops
  the owned installer tree rather than leaving a detached installation.
  It is followed by independent package/command,
  selected compiler/runtime and configuration-hash checks. No normal provisioning
  runs before it or repairs its result afterward. Protected guest-local input and
  native reports remain available until the guest is explicitly discarded.
- Successful installation is distinct from terminal readiness. Independent
  installer acceptance permits switching OpenSSH from its initial PowerShell
  5.1 transport to the inbox `cmd.exe` byte-stream shell. This step
  belongs only to Sandbox testing; the workstation installer never sets up SSH.
  Only matching installed host/guest Herdr identities permit server startup, workspace opening
  and ready publication. An incompatible runtime is reported, never replaced.
  `--no-attach` skips only the interactive terminal, not these readiness checks.
  Normal Sandbox SSH retains its existing PowerShell 7 selection. The test-only
  transport choice changes neither Herdr's interactive shell nor the PowerShell
  5.1 provisioning owner.
- The mode's outer deadline is 49 hours, with a 48-hour installer ceiling and the
  installer's existing graph-derived per-step deadlines; `--timeout` overrides the
  outer deadline. Cancellation preserves the guest and terminates the owned
  execution tree. A failed test is not resumable through ordinary `up`.

The remaining Sandbox provisioning descriptions refer to the normal mode unless
explicitly stated otherwise.

### Commands and lifecycle

- The five main commands are `up`, `refresh`, `remote`, `status`, and `down`.
  Bare `sandbox` displays a read-only overview; `sandbox COMMAND --help` gives
  scoped help. Existing advanced commands and installer-only paths remain available.
- First `up` guides project and stack selection plus optional Tailscale access,
  without requiring `init`, `plan`, or JSON editing. `--project PATH`, repeated
  `--stack NAME` and `--remote-access` supply explicit choices. `--yes` skips the
  optional remote-access question during guided selection. Approval
  is for the exact selected folder. An explicit child path cannot silently widen
  to an ancestor profile; protected home roots are rejected before profile creation.
  Selecting a folder with a profile reuses it without rewriting it.
- Explicit commands and completed guided selections execute without a second
  confirmation. `down` still explains guest-data loss and preserves saved device
  identities; access changes still validate exact device keys. Missing required
  selections are requested interactively or rejected in noninteractive use.
- Interrupted operations retain their last phase so shutdown can distinguish an
  initial setup that never reached Tailscale from an identity that needs saving.
- `sandbox config` reports whether it created the default configuration or opened an existing file, then points to `sandbox plan` as the next validation step.
- `sandbox config`, setup, and portable first-use seeding refresh the app-owned adjacent `config.sample.json` and `config.schema.json`; they never rewrite an existing user-owned `config.json`. The optional `$schema` field accepts only `./config.schema.json`, gives editors local structural guidance, and never replaces runtime validation.
- After successful provisioning and before optional attach, `sandbox up` prints preparation, provisioning, and total elapsed time in one line.
- `sandbox config` creates only the user-owned `%APPDATA%\herdr-sandbox\config.json` when absent, never replaces an existing file, and asks the Windows Shell to open it with the application registered for `.json` files. It does not open a hard-coded editor or mutate Sandbox lifecycle state. `sandbox version` prints the build-owned release identity and abbreviated source revision without inspecting or mutating Sandbox state. `sandbox plan` validates and prints the effective configuration, generic folder mounts, workspaces, stacks, packages, resolved project-stack tool selections with every owner, and any exact ready-guest launch-plan differences without seeding configuration or changing app, host-tool, or Sandbox state.
- `sandbox init --stack <name>` creates one direct-call project profile at the current project root and never replaces an existing or ancestor-owned profile. `sandbox init --stack all` selects every generic technology, tool, and composition exactly once, including `audio`, `hyperframes`, and `python-ai`; checkout-specific `handy` and `herdr` shortcuts remain separate and `all` cannot be combined with another selection. The explicit virtual `herdr` selection makes an upstream Herdr checkout directly provisionable without repository guessing; it cannot be combined with an included `python`, `rust`, or `zig` selection. Generic stack profiles can initialize and provision an otherwise empty mapped project without requiring a repository manifest or dependency state.
- `sandbox up` launches and provisions a fresh Sandbox when none exists, resumes
  incomplete initial setup, or verifies and connects to a previously usable guest.
  It does not adopt configuration or package changes while merely connecting.
  `sandbox refresh [--project PATH] [--timeout DURATION]` updates a compatible
  retained guest without attaching. It requires an owned existing guest, including
  after stale-state cleanup; it never falls through to fresh startup or silently
  replaces a guest for changed fixed mappings. `sandbox attach` only verifies and
  connects. `status` reports usability and setup completeness separately, with
  `--verbose` for full diagnostics; `clean` explicitly removes inactive app-owned
  run workspaces. The workstation setup `--refresh` flag is unchanged.

- The build-owned identity printed by `sandbox version` includes one lexically
  sortable UTC freshness label as `YYYY.MM.DD.HHMMZ` before the abbreviated source
  revision.

### Project selections and models

- The virtual `python-ai` init selection supplies current stable Python plus uv for CPU/API AI projects and cannot be combined with the overlapping `python` or `herdr` selections. It writes one direct `Install-PythonAIStack` call; repository contents are never guessed.
- The virtual `audio` init selection writes one direct `Install-AudioStack` call that makes Windows Sandbox the AudioGridder VST execution server. It resolves the current stable REAPER and AudioGridder releases, disables REAPER's in-app update checks before first launch, and binds the selected payloads to WinGet metadata, a published digest, or the exact release payload downloaded in that provisioning operation. It excludes AAX, configures server ID 0 to scan the canonical guest VST folders, and allows only the host gateway through the guest firewall on TCP 55056 and 55088 through 56088. Project or user provisioning installs the production VST set in the guest. The production host DAW and matching AudioGridder client remain manually installed and target the current guest IP reported by `sandbox status`. Guest REAPER and the local client endpoint `127.0.0.1:0` exist primarily to prove a real connection to the same server during native acceptance. Provisioning never launches or terminates REAPER or AudioGridder Server. Global config `audio: true` remains the separate opt-in for hearing guest-local playback.
- The virtual `handy` init selection makes the current Handy Windows checkout directly provisionable. It writes one `Install-HandyStack` call and cannot be combined with the overlapping `rust` or `herdr` selections. The stack validates Handy's project identity, reuses Bun and Rust/MSVC, resolves current stable CMake, Vulkan SDK, and WebView2 releases, and supplies the corrected SPIRV-Headers CMake target required by its native dependency build. Application dependencies, models, signing, and project files remain owned by Handy.
- The virtual `hyperframes` init selection writes one direct `Install-HyperFramesStack` call and requires no project identity or dependency file. Omitted versions resolve the latest stable Node.js, WinGet `Gyan.FFmpeg` full build, and npm `hyperframes` release; explicit profile values remain exact. The stack requires Node.js 22 or newer, exposes `hyperframes.cmd`, installs HyperFrames' managed Chrome Headless Shell, and stages every current HyperFrames skill outside all agent discovery roots. Ordinary OpenCode sessions therefore load no HyperFrames skill metadata. The explicit `hyperframes-opencode` command starts a separate OpenCode process for the current directory, forwards its arguments, and exposes the staged skills to that child only through process-scoped inline configuration. Provisioning requires Git for the official skills installer, runs machine-readable doctor checks for Node.js, FFmpeg, FFprobe, and Chrome, then proves a `libx264` software encode with FFprobe. Windows Sandbox vGPU may accelerate the browser, but it does not establish an FFmpeg hardware encoder and the stack makes no such promise.
- An explicit nonempty `modelsDirectory` maps one shared host root read/write at `C:\Models` for persistent AI models. HyperFrames TTS defaults to Supertonic 3 with original unquantized ONNX models, CPU-only inference, 16 intra-op threads, 10 denoising steps, sequential chunks of at most 300 characters, and batch mode off. The direct `tts.ps1` CLI defaults to German/M1 and supports M1-M5/F1-F5; HyperFrames requests explicitly select `lang=de` and the desired voice. Output must be disclosed as machine-generated under the model's OpenRAIL-M license and use restrictions. `--provider voxcpm2` retains the CPU-only VoxCPM2 engine with the German Herdr narrator, `--voice` reference WAV and `--design` options. No NeuTTS provider is installed. The stack verifies bundle and model integrity before activation; missing Supertonic setup fails rather than choosing another provider. The bundle's HyperFrames version remains diagnostic provenance, not a compatibility gate. Empty or omitted `modelsDirectory` disables this integration.

- A selected local TTS bundle may additionally supply Qwen3-TTS-12Hz-0.6B-CustomVoice as an explicit `--provider qwen3` private evaluation option. Its default preset is Ryan; Supertonic/M1 remains the implicit provider and voice. Qwen uses a standalone GGML CPU runtime, a Q8_0 model with retained floating-point tensors, and an F16 vocoder. Provisioning binds its two model files and exact executable to the verified bundle, rehashes the models before activation, and publishes `HF_QWEN3_TTS_CLI` and `HF_QWEN3_TTS_MODEL_DIR`. Bundles without Qwen remain valid and publish no Qwen paths. Qwen never acts as an implicit fallback. Public runtime redistribution is outside this private-use contract.

### Output, bootstrap, and attachment

- Public host commands use plain, redirect-safe text with descriptive sections, indented fields, deterministic ordering, and one item per line for multi-value results. They do not require color, terminal-width detection, or a TUI framework; errors remain on stderr and command results remain on stdout.
- The guest displays its minimal PowerShell bootstrap in a visible console. Once
  SSH is available, the host runs all development provisioning and finalization
  over that verified connection and displays progress. An early bootstrap failure
  prints a command to retry in that same console without discarding the guest.
- The guest resolves and installs current stable Microsoft WinGet, VC++ runtime, and PowerShell 7 releases. OpenSSH prefers the newest usable stable server MSI and permits only a strictly named official `Preview` MSI when no usable stable server release exists. Every selected bootstrap payload remains bound to official metadata, digest, package hash, and applicable signature checks. After SSH and final guest configuration are ready, the existing host Herdr command provisions its matching complete Windows runtime and persistent server through `herdr --remote sandbox --provision --yes --json`. Sandbox never copies a host executable through bootstrap input or installs Herdr through WinGet.
- Installed version strings and duplicated package, manifest, or executable version metadata are diagnostics. Missing, unfamiliar, or mismatched version read-back emits a warning and does not discard a successful installation. Required commands and capabilities, process success, payload hashes, signatures, publisher identity, and safe paths remain mandatory.
- The host management connection authenticates with an app-owned SSH key. Its private key stays on the host; only the public key enters the guest. With Tailscale enabled, every `up` also authorizes that same host key for remote access. Additional devices retain their own private keys; none enter host configuration, run state, QR output, or the guest.
- Normal interactive `up` provisions and verifies the ready guest, then runs the host `herdr --remote` client. A successful client exit prints `Detached.` and returns immediately without another SSH connection. Server persistence after detach belongs to explicit interactive acceptance, not the ordinary disconnect path. Installation success or plain SSH alone is insufficient for readiness. Explicit `up --no-attach` succeeds at the same terminal-ready boundary and leaves the verified guest available for a later `sandbox attach` or `herdr --remote sandbox --remote-keybindings server`.
- The automatic TUI attach requires real interactive console input, output, and error streams. Without `--no-attach`, a redirected or headless caller fails before cleanup, provisioning, download, or host-tool mutation and points to the intentional headless option; it must never send a live TUI into log files or present a blank terminal as success.
- Fresh guest readiness includes one focused initial guest workspace with a root terminal pane, so remote attach never opens an empty client surface.
- The Sandbox tool never installs, updates, or replaces host Herdr. It resolves
  the existing standard `herdr.exe` command, requires bounded `--version` and
  `status client --json` identity fields, and fingerprints the selected command
  plus active runtime. Provisioning through `up` or `refresh` probes unattended
  remote provisioning. Attachment rechecks launch identity without repeating
  those probes or distribution hashes; its guest status query also proves SSH
  execution without a separate connectivity probe. Additive Herdr-owned JSON
  fields do not make an otherwise compatible build unusable.
- Sandbox applies only its guest shell and enabled worktree-directory overrides to the existing guest Herdr configuration, preserving other values during that preliminary patch and refusing observed concurrent edits. For full fresh and retained provisioning it then invokes exact `herdr --remote sandbox --provision --overwrite-config --yes --json`. Herdr owns host-settings transfer, including custom `keys.command` entries unchanged. Only onboarding state, `terminal.default_shell`, `terminal.new_cwd`, `worktrees.directory`, free-form `agent.args`, and `ui.sound.path|done_path|request_path` remain target-local. Those exceptions protect environment-specific paths, execution arguments and possible credentials; command bindings are not categorically excluded. Their referenced tools and scripts must exist in the guest. Sandbox strictly validates the returned target, Windows platform, canonical local executable path, binary outcome, server start/reload/restart outcome, configuration outcome (`applied`, `unchanged` or `no_source`), distribution version, and protocol while allowing additive Herdr-owned fields. Both host exporter and guest importer must support this settings contract. Sandbox never updates installed Herdr itself. It independently verifies the running server identity and capability. Herdr owns the guest executable's storage layout; Sandbox verifies its non-reparse file and parent without prescribing a directory.
- A retained retry may provision over stale ready metadata, then republishes the verified current identity before later remote and unchanged-host checks. Immediately before reporting success, Sandbox revalidates that the host command and runtime did not change. It installs or updates only the `sandbox` alias through the user's standard SSH configuration.
- In the guest, the exact verified runtime directory becomes the unique first machine `PATH` entry. The same PATH plus `HERDR_SANDBOX_HERDR_EXE` are the explicit launch environment for every initial mapped-project workspace, without copying or wrapping the binary. The printed `herdr --remote sandbox --remote-keybindings server` command therefore reattaches with guest custom shortcuts and without a Sandbox-owned guest runtime or second server lifecycle path.
- The CLI does not create a host-side Herdr workspace or pane as a substitute for remote attach.

### Failure, retention, and cleanup

- A fresh Tailscale failure before enrollment is attempted, with no prior or
  newly created state, remains recorded as
  `tailscale-not-enrolled` after independent setup finishes. It does not publish
  full readiness. `down` can skip identity recovery only while no protected identity
  exists; attempted enrollment, unknown failures, missing connection evidence and
  existing identities retain preservation checks.

- The shared failure-isolation contract above applies to every package and built-in
  stack, not a list of specially tolerated packages. Independent configuration and
  integration phases also continue after a component failure. After readiness checks
  succeed, the guest is `ready` even when its provisioning operation is `failed`.
  Required development failures return nonzero and print `sandbox attach` for work.
  An unavailable Supertonic CPU runtime instead leaves the Sandbox and rendering
  ready, reports TTS unavailable, and allows normal attach. The latest operation
  retains that incomplete optional outcome. After correction, `up` resumes initial
  setup; `refresh` retries an incomplete later update.
  Rejected package data and unclassified TTS failures remain component errors;
  failed TTS validation removes its environment and command-path
  activation rather than selecting another provider. Existing processes may retain
  their inherited environment until restarted.

- Continuation reuses input-bound successful Base steps and complete user/project
  profiles. Free-form profiles are indivisible steps; their arbitrary internal
  effects and dependencies are not inferred. HyperFrames rendering is a separate
  checkpoint from TTS. A corrected profile is rerun, while unchanged successful
  profiles are skipped. Changed shared profile inputs invalidate their dependants.
  Missing completion evidence never implies success. A guest provisioned by an
  older build therefore needs one current run to establish these records.
- When repairing incomplete initial development on an already verified ready guest, `up`
  does not refresh host configuration, credentials, the selected TTS bundle or the
  Herdr server. It still verifies SSH and the ready Herdr identity. Use `sandbox refresh`
  to adopt changed configuration, bundle selections or a changed Herdr runtime.
  Failed or interrupted core setup still follows its required finalization path.
  Continuation performs one attempt per selected step. It neither clears a package
  cache nor forces dependency reinstallation to conceal incomplete package files.

- Failure names the failed phase and points to bounded, terminal-safe diagnostics. `up` has a four-hour launch-to-ready deadline by default; an explicit positive `--timeout` replaces it for that run, while caller cancellation and narrower external-operation timeouts remain enforced. Ctrl+C cancels retained provisioning, skips the terminal Explorer-restart wait, performs only bounded task cleanup, preserves Sandbox state, and exits with status 130; a second Ctrl+C restores the operating system's immediate termination behavior. Retained reprovisioning publishes live progress and one host-owned bounded current/latest operation result separately from guest readiness, so a failed refresh never erases or falsely downgrades an otherwise ready guest. If a retained operation exits without a terminal result, the next lifecycle-lock owner records it as interrupted before any close, replacement, or cleanup mutation; another operation cannot silently overwrite a still-running record.
- Terminal provisioning errors retain the individual component causes, not only
  their count. The current run keeps one bounded `last-failure.json` alongside
  `operation.json`. A retry or later success does not erase it. Both status views
  show its cause, phase, time and file path, clearly distinguishing a previous
  unsuccessful attempt from the current outcome. A new unsuccessful attempt
  replaces that record; explicit inactive-run cleanup removes it with its run.
  Truncated diagnostics are marked. Historical failure never downgrades readiness.
- Cancelled pre-launch preparation reports that no Sandbox was launched. After
  launch, the guest is preserved; minimal bootstrap may finish independently.
  Development cancellation closes the SSH input lease and waits boundedly for
  its owned process tree to terminate before reporting the cancelled attempt.
- `up` continues unfinished initial setup of exact app-owned starting or connectable
  guests and opens an initialized usable guest. Correct a failed later update and
  run `refresh` to resume it; matching installed tooling is reused. Unmanaged, changed-mapping,
  or ownership-uncertain state remains refused. A receiver crash with uncertain
  leftover transfer state is reported without automatically deleting its inputs.
  Windows-equivalent mapped-path casing and ordering do not force replacement.
- Current package additions, removals, and version selections are applied by retained reprovisioning. Changed retained plans still name the exact differing audio input, audio output, memory, cache, folder mounts, workspace, Tailscale, or residual launch-contract fields. Remote SSH keys are mutable authorization: `refresh` applies pending key changes to the existing endpoint. Key-only changes do not require `down` or a new guest.
- `status` summarizes app-owned guest usability separately from the current or latest setup result, with warnings and next actions. Missing completion evidence is explicit. `status --verbose` additionally shows start time, age, versions/protocol, workspace identities, bounded timings, diagnostics, processes, and guest free capacity queried over verified SSH. Capacity describes the guest `C:` logical volume, not its host-storage footprint. Status waits only boundedly for the lifecycle lock and may return a stable read-only snapshot while retained reprovisioning owns it. Exit status is zero only for `ready`; non-ready states return one. A failed setup can coexist with a usable ready guest and remains visible in both output forms.
- `down` warns before any mutation that guest-only data will be lost and host
  edits are not rolled back, then executes without a confirmation prompt. It bounds
  lifecycle-lock and process inspection/termination waits, and reports an actionable
  status command when another operation remains active. It is idempotent and
  terminates only the revalidated app-owned launcher/client tree without opening
  the Windows close-confirmation dialog. Unowned or changed processes are refused.
- When stable Tailscale identity is enabled for a ready guest, `down` stops the service, protects local state against the already verified identity, and terminates the guest without control-plane readiness or a successful-path service restart. A failed persistence or termination attempt restarts Tailscale before returning.
- After syntax validation, mutating lifecycle commands use the shared
  lifecycle-locked cleanup owner; `clean` invokes it directly. It preserves the
  exact running app-owned guest and removes only validated inactive run data.
  Stale active and SSH target state may be removed only when process evidence
  proves no Sandbox launcher or client remains. Unmanaged, changed, unsafe, or
  uncertain state is preserved. Bare `sandbox`, `status`, remote listing, help,
  `plan`, and invalid command lines do not clean up or mutate lifecycle state.

## Product Direction

This project is a standalone Windows Sandbox workflow with no external compatibility target.

Prefer the happy path and fast real feedback over broad configuration, compatibility variants, or speculative abstractions.

### Compatibility and development releases

Herdr Sandbox is pre-1.0 and makes no backward-compatibility promise.

- Development release tags are monotonic `v0.0.N` identifiers, beginning with `v0.0.0`. Every tag attempt consumes its `N`; identifiers are never reused, so failed attempts may leave gaps between published releases.
- Only the latest published release is supported. Breaking changes may occur and are documented in [`CHANGELOG.md`](CHANGELOG.md).

### Release formats and installer ownership

- Every release offers both a per-user Windows installer and a ZIP download. Both share exactly `sandbox.exe`, `base.ps1`, `stacks.ps1`, and `LICENSE.txt`; setup additionally owns `uninstall.exe` and its `uninstall.ps1` quiet runner.
- The ZIP contains the same four application files at its root and remains a permanent portable release artifact. Neither release format contains Herdr or becomes an input to a combined package.
- The current product-GUID uninstall key, product-bound repair intent, and fixed registered `%LOCALAPPDATA%\Programs\Herdr Sandbox` location establish ownership. That entire fixed directory is an installer-owned binary root.
- Setup refuses a nonempty unregistered root, snapshots registration values before preparation, stages and backs up the supported payload, replaces the complete owned root on upgrade, and restores the previous supported payload plus exact registration state when replacement fails.
- Setup refreshes app-owned `%APPDATA%\herdr-sandbox\config.sample.json` and `config.schema.json` on every install or upgrade; neither reference is user-owned.
- Setup has no marker file, installer-state schema, mixed-directory ownership, junction, versioned directory, persistent transaction journal, generic manifest engine, or PowerShell installer engine. Rerunning setup rewrites the complete payload and repairs recognized incomplete state; power-loss rollback is not promised.
- One installer-only mutex serializes setup and uninstall, so ordinary `sandbox` commands never produce the installer-busy message.
- Setup accepts only its current product registration, payload names, and direct application protocol. It does not parse, migrate, alias, delete, or otherwise adopt historical installer formats or executable names. Remove an older-format installation with its matching uninstaller before installing the current release.

### Setup and uninstall lifecycle

- Setup converges user `PATH` by preserving its registry kind and first unique unrelated entries, removing empty and duplicate effective entries, and retaining one canonical product entry. Successful setup records only that it manages that entry.
- Uninstall removes every effective product entry, including literal, quoted, slash, duplicate, and expanded-variable forms, while preserving distinct Unicode spellings and unique unrelated entries.
- Before the repair, upgrade, or uninstall path acquires the application lifecycle gate, the installer invokes the hidden `--installer-stop-processes` command through the installed executable. Discovery, exact full-image-path validation, force termination, and exit confirmation share one five-second total deadline. The command targets only other processes running that exact installed `sandbox.exe`, and never targets a process tree or `WindowsSandbox.exe`. A failure stops before installed-file mutation and asks the user to close the named command manually.
- Uninstall holds the lifecycle mutex continuously across its strict hidden cleanup command, cleanup commit, and recursive deletion of the registered binary root. The child receives exact ordered `--installer-lifecycle-lock-held` and optional `--delete-configuration` flags and never reacquires that mutex.
- Cleanup always removes app-owned `config.sample.json` and `config.schema.json`, preserves a running Sandbox as unmanaged, and treats locked cache or state files as nonblocking residuals.
- A late binary-root removal failure restores an exact resumable uninstall registration, so another uninstall continues after the lock clears without requiring setup.
- Quiet uninstall has a 30-second total bound, returns the real terminal status, and terminates only its owned process tree on timeout.
- **Also delete config.json and user.ps1**, and exact silent `/DELETE_CONFIG`, remain the only authorization to remove user-owned configuration outside the binary root.

### Installer experience and artwork

- Welcome and Finish headings show only the short release version. Build freshness
  and source revision remain available in executable and installer metadata and
  never appear in those user-facing headings.
- Interactive setup follows Welcome/License/Files/Finish. Installation and uninstall both show their real progress details by default. The license page displays Apache License 2.0 before installation. Successful setup ends on a finish page that explains the terminal-first next steps and offers one optional link to the product's setup and usage guide. A fresh interactive install also shows a checked **Open Herdr Sandbox configuration** option. Selecting Finish while it remains checked runs the canonical configuration-open path so `%APPDATA%\herdr-sandbox\config.json` opens with the application registered for `.json` files. Repair, upgrade, and silent setup, including standard WinGet installation, do not show the option or open it. Setup launches no product GUI or browser.
- A terminal interactive failure shows one actionable explanation before setup closes completely; it never leaves an aborted Files page open. Silent setup/uninstall shows no blocking dialog and reports the same terminal outcome through a stable exit code.
- Welcome and Finish share artwork whose sole editable source is `packaging/windows/assets/installer-welcome-finish-source.png`. Five linear-light Lanczos3 renders cover 96/120/144/168/192 DPI at exactly 164x314, 205x393, 246x471, 287x550, and 328x628 pixels. Setup selects the nearest listed scale from its effective system DPI at GUI initialization and displays that bitmap at native size without NSIS stretching, cropping, or alignment scaling.

## Productive Development Guest

### Persistent paths and workspace selection

- Guest-only worktree routing must never become host workflow state. When a
  selected agent configuration root is Git-backed, configuration sync registers
  a required guest-local clean filter that removes only the managed routing block
  from check-in content while preserving ordinary edits. An instruction file
  created solely for guest routing is also excluded from normal staging. These
  controls live only in guest Git metadata, so a later guest push and host pull
  cannot carry the `C:\Worktrees` block.
- `%APPDATA%\herdr-sandbox\config.json` may declare up to 16 named `mounts` whose strict entries contain only an absolute existing host `path` and an explicit `readOnly` boolean. Each folder appears deterministically at `C:\Mounts\<name>`; `true` exposes it read-only and `false` allows persistent host writes from the guest. A generic mount is never a project workspace: it does not select an active directory, run a project profile, enter the workspace manifest, or create a Herdr workspace. Names and host paths are unique case-insensitively, volume roots and reparse-bearing paths are rejected, and mounts may not overlap another mount, workspace, cache, private run state, protected host root, or app-owned root selected for recursive uninstall removal. Ordinary selected profile descendants remain valid, but known SSH/GPG, cloud/container, coding-agent authentication, GitHub CLI, and Windows credential roots reject both an enclosing mapping and any descendant mapping. Any mount or access change requires `down` before the next `up`.
- The same config may set one optional absolute `worktreeDirectory`. Empty or omitted disables persistent linked worktrees. A selected existing physical non-reparse host root maps read/write only at `C:\Worktrees`; configuration sync sets guest Herdr's native `[worktrees].directory` to that root and adds only `C:/Worktrees/*` to guest Git trust. `Git.Git` must remain selected. The directory must not overlap configuration, cache, private run state, workspaces, folder mounts, protected roots, or sensitive credential locations, and any change requires a fresh Sandbox. Herdr and Git remain the only worktree create/list/open/remove owners; Sandbox adds no parallel lifecycle, leases, pruning, or deletion. When enabled, configuration sync projects one guest-only managed block into each selected agent's native global instructions. That block routes lifecycle mechanics through `herdr worktree` while leaving the user's existing instructions authoritative over whether and when worktrees are created or removed; host instructions remain unchanged. `sandbox clean` and uninstall preserve the root. These linked worktrees are guest-native because Git records their guest paths in the mapped main repository, so the same main workspace must return at the same guest path and host-side portability is not promised.
- The same config may set one optional absolute `modelsDirectory`. Empty or omitted creates no model mapping and does not contact the TTS release or model sources. A selected existing physical non-reparse host root must not overlap configuration, cache, run state, worktrees, mounts, or workspaces and maps read/write only at `C:\Models`; changing it requires a fresh Sandbox. Guest administrators and tools may create or replace any content there, so the folder must contain no unrelated private data. `up` resolves the current stable GitHub Latest engine release unless `ttsBundle` explicitly selects an absolute local `hyperframes-voxcpm2-local-windows-x64.zip` with its adjacent SHA-256 sidecar. That selection requires `modelsDirectory`, must identify a clean committed local build, and never falls back to a public release on failure. The host verifies the archive and stages it in the same model cache for both fresh and retained provisioning. The HyperFrames stack rehashes selected models before activation. `sandbox clean` and uninstall preserve the shared model root and the selected source bundle.
- `%APPDATA%\herdr-sandbox\config.json` may declare a name-to-path map of additional
  project workspaces and optional `workspaceDiscovery` with an absolute `root`
  and Go/RE2 `exclude` patterns. Only nonexcluded direct child directories are
  selected; discovery never recurses or maps the parent. A workspace needs no
  profile, but a present `.herdr-sandbox\provision.ps1` is validated and run.
  Explicit workspaces retain their name when deduplicated by physical path, and
  independent validation errors are reported together. Implicit current-directory
  discovery may use the nearest ancestor profile; an explicit `--project` selection
  must not broaden to one. First-use guidance supplies missing project choices.
  `memoryMB` defaults to 32768, minimum 2048; `--memory-mb` overrides one run without
  rewriting configuration. `audio` and `audioInput` default false and independently
  select output and microphone sharing. With both off, playback is muted and audio
  services disabled; input opt-in retains those services with output initially
  muted. Changing either selection requires `down` before the next `up`.
- Project provisioning validation failures identify each failing workspace name,
  host directory, and source profile path, so a copied inspection filename is
  never the only diagnostic identity.
- `sandbox remote` lists devices, fingerprints, and saved versus applied state.
  Interactive input offers a plain menu; noninteractive input only lists. Available
  actions are `add --name NAME`, `rename --device NAME --name NEW`,
  `replace --device NAME [--name NEW]`, `remove --device NAME`, `enable`, and `apply`.
  Device selectors also accept fingerprints. Add and replace consume one pasted
  public key from stdin, with standard OpenSSH copy instructions on the client;
  no SSH connection between clients, file importer, or incoming-list discovery is
  required. Mutations show the selection and execute without another confirmation;
  `apply` uses the already saved selection.
- The existing raw `remoteSSHAuthorizedKeys` array remains the authorization owner.
  Optional `remoteSSHDeviceNames` in the same host configuration maps fingerprints
  to labels, not a second device registry. Existing keys may remain unnamed;
  replacement retains an existing name unless another is supplied. The reserved
  managing-host identity cannot be renamed, replaced, or revoked as a device.
- Every approved edit is saved with an optimistic compare-and-swap check preserving
  unrelated host settings, then automatically applied through `ApplyRemoteKeys`
  to the current tailnet guest. No guest means saved for the next `up`, never
  automatic startup. A failed live application is explicitly saved but not confirmed;
  previous access may remain active, and pending removals stay visible until
  confirmed. `remote apply` retries the saved selection after the reported problem
  is resolved. Services and existing sessions remain running.
- `remoteSSHAuthorizedKeys` accepts at most seven additional unique canonical
  public keys: Ed25519, RSA of at least 2048 bits, or ECDSA nistp256/384/521.
  A nonempty array requires exact `"tailscale": true`. Every enabled `up` includes
  the app-owned host management key in the remaining slot, even when the array is
  empty. Ordinary Win32-OpenSSH listens on the stable MagicDNS name at TCP 22 for
  shells, remote commands, Herdr remoting, and TCP forwarding. Tailnet policy and
  SSH authentication both apply; no pairing server, automatic all-peer trust, or
  ACL change is introduced. Management SSH remains separately address-bound.
  The remote Ed25519 server key persists as current-user DPAPI ciphertext so its
  SHA-256 fingerprint survives fresh Sandboxes. `sandbox remote` includes available
  commands and that fingerprint; `--qr` adds a URI-only QR. The host retains
  `ssh sandbox` and `herdr --remote sandbox --remote-keybindings server` using its managed identity; other
  devices use the DNS commands with their own private keys. Changing authorized
  keys through the device actions takes effect for new authentication only after
  confirmed application. Removal does not terminate existing sessions. Forwarding binds
  loopback by default; direct service access needs an
  intentional service bind and firewall rule.
- The same config may set `cacheDirectory` to an absolute, dedicated Herdr Sandbox cache directory on any available drive; it must not be a shared data directory because uninstall treats it as disposable and attempts recursive removal. Files still locked by an active compiler, test, agent, or tool are preserved without blocking application removal. When omitted or empty, the cache defaults beneath the system-selected temporary directory (`<system-temp>\herdr-sandbox\cache`, normally `%TEMP%\herdr-sandbox\cache`); the guest always sees the selected directory at `C:\HerdrSandbox\cache`. Caching is strictly demand-driven: a normal provisioning run stores only payloads it actually needs, and later normal runs reuse them without downloading those payloads again; no separate warm, prefetch, or scheduled mode exists. The guest caches the immutable WinGet bundle/dependencies, VC++ runtime, OpenSSH MSI, supported WinGet installer payloads, and each concretely resolved Rust distribution by verified digest, then copies executable bootstrap inputs guest-local before use. Herdr's matching runtime travels through its managed remote SSH provisioning path and never enters the Sandbox package cache or read-only bootstrap input. Because Microsoft's layout bootstrapper cannot create a complete layout inside a Windows 10 Sandbox, `sandbox up` creates or updates the required Visual Studio Build Tools layout automatically on the host only when the selected project needs it and no valid Current layout exists; the guest then revalidates, materializes, and installs that layout offline. Provisioning time is evaluated against the selected project plan and cache state rather than one universal wall-clock target: the maximal `native-all-stacks` fixture deliberately installs every supported stack as a breadth and compatibility gate and is not representative of normal project startup. Performance work requires a measured regression or concrete critical-path owner in a realistic project plan; adding supported stacks does not block unrelated feature work.
- When Current Visual Studio layout preparation fails, provisioning may continue with an existing cached A/B layout only after its signed channel, artifact hashes, selected components, bootstrapper, and safe paths all revalidate. The cached build is reported as a warning. An unavailable or unverifiable layout remains a failure.
- The optional `wingetPackages` object in `%APPDATA%\herdr-sandbox\config.json` customizes the global Base package set through `remove`, `add`, and `versions`: `remove` may name only known non-core defaults, `add` contains exact WinGet package IDs, and `versions` assigns an exact version to a retained or added package. PowerShell 7 remains protected Core tooling. Invalid/conflicting entries, unavailable versions, and failed installation commands fail without silently falling back; omitted versions retain latest-stable behavior. A current ready guest applies package-plan changes through retained reprovisioning without replacement. When installation succeeds but WinGet cannot confirm the exact installed ID/version, provisioning emits a clear warning and continues so WinGet correlation defects do not discard an otherwise usable guest. Package-specific functional verification remains strict. Adding `KhronosGroup.VulkanRT` is the disabled-by-default experimental Vulkan opt-in: provisioning succeeds only when `vulkaninfo` discovers at least one physical device through the already enabled vGPU. It installs no SDK, compatibility mapping package, host driver, or vendor-extension mode. Package selection owns installation, not personal configuration copying.

### Configuration and credential sync

- Zed (`ZedIndustries.Zed`) is a removable Base default. Provisioning resolves the
  current stable user-scope package and verifies `zed --version` without opening
  the editor. Initial setup and `refresh` copy host `%APPDATA%\Zed\settings.json`, `keymap.json`,
  `tasks.json`, and JSON files under `snippets` and `themes` to the same guest
  configuration root over verified SSH. Missing files are skipped; guest-only
  files remain. JSONC comments and user settings are preserved byte-for-byte,
  including host-specific paths that may need manual adjustment. Sessions,
  databases, logs, installed extensions, Git metadata, and credential stores are
  not copied. Secrets explicitly embedded in these authored settings travel with
  the settings; no credential-store discovery or login is performed. Removing
  `ZedIndustries.Zed` through `wingetPackages.remove` disables installation and
  configuration discovery/transfer. The selected host Zed root also participates
  in the existing optional host-configuration Git pulls, only when it is itself a
  physical repository. Custom `--user-data-dir` profiles are not discovered.

- Herdr's portable settings come from its selected host configuration, including
  `HERDR_CONFIG_PATH`. Initial provisioning and explicit `sandbox refresh` adopt
  them through Herdr's `--provision --overwrite-config` operation. Ordinary `up`
  reuse and attach neither transfer configuration nor ask configuration questions.
  Herdr's dedicated overwrite flag, not general `--yes`, authorizes replacement;
  unchanged settings are not rewritten. Sandbox selects the guest shell but does
  not copy the full Herdr file or duplicate its merge rules. Tab-bar entries and
  custom command bindings transfer unchanged; the environment-specific exclusions
  under Output, bootstrap, and attachment remain guest-owned. Agent configuration
  and enabled credentials use Sandbox's separate transfer. Missing host Herdr
  configuration leaves portable guest settings unchanged.

- After guest verification, `up` reports each enabled credential provider as transferred and verified or skipped with a non-secret reason; it never prints credential paths or values.
- When no credential provider is enabled, `sandbox plan` identifies this as the secure default and names the `credentialSync` owner for explicit opt-in.
- The optional strict `configurationSync` object has exact booleans `pullHostGitRepositoriesOnUp` and `pullHostGitRepositoriesOnDown`, both defaulting false when omitted or newly introduced. Before `up` transfers configuration, and only after `down` has terminally stopped the owned Sandbox, the corresponding enabled action updates every explicitly registered transferred configuration root that is itself one physical Git repository. The Herdr Sandbox configuration root is updated first and `config.json` is reloaded before remaining roots are selected. The explicit host-only `sandbox pull-host-config` command performs the same update regardless of both automation flags and never starts, stops, or copies from a Sandbox. No path searches an ancestor repository. Pulls are promptless, hook-free, and fast-forward-only; compatible local edits remain, while divergence, overlapping edits, detached `HEAD`, a remote-backed branch without upstream, authentication/network failure, or timeout fails without rebase, merge commit, stash, conflict resolution, or guest-to-host copying. A post-stop pull failure leaves the shutdown successful but returns a clear command failure. `sandbox plan` reports both flags and never pulls.
- The optional strict `codingAgentSync` object has exact boolean fields `opencode`, `claudeCode`, `codex`, `githubCopilot`, and `pi`. Every field defaults to `true`, including when the object or a newly introduced field is absent from an existing config; setting one agent field false prevents discovery and configuration transfer for that agent. Missing host configuration is a clean no-op. The feature copies approved user-authored configuration, never conversations, runtime history, logs, caches, project trust, arbitrary home content, or machine-bound keyring state. When an enabled agent root or the shared skills root is itself one standard physical Git worktree using files-based refs, tracked files and bounded repository metadata are copied so branch, remote, upstream, index, refs, objects, retained local edits, and tracked deletions remain usable in the guest. Hooks, reflogs, linked-worktree state, active operations, external object stores, other ref storage, and known credential/runtime paths fail closed or remain excluded.
- The separate optional strict `credentialSync` object has exact boolean fields `apify`, `opencode`, `claudeCode`, `codex`, `githubCLI`, `pi`, and `tradingView`. Every field defaults to `false`; unknown fields, aliases, duplicates, nulls, and non-booleans fail. Each enabled field discovers and transfers only that provider's documented portable credential owner, independently of coding-agent configuration selection. Missing host credentials are a clean no-op. When the retained package plan is unchanged, explicit refresh applies selected credentials immediately after SSH verification and before the longer Base and project reprovision. Successfully applied credentials are not exported or transferred again in the final configuration pass. A failed early transfer remains a reported failure; the final pass still attempts the selected credentials. A changed package plan retains package-first ordering. Turning a field off stops later discovery and transfer but never deletes or revokes credentials already present in the ready guest. Closing the Sandbox remains the credential cleanup boundary. `sandbox plan` reports credential transfers separately and displays `(none)` for the default selection.
- `credentialSync.apify` transfers the private `.usage-status.env` from the selected host OpenCode configuration root to `%USERPROFILE%\.config\opencode\.usage-status.env` over verified SSH. Its quoted `APIFY_TOKEN` assignment is the existing usage-status reader's input. Base adds **Apify access** to Start and the taskbar beside browser access. Its independent, masked paste dialog saves a bare token only in the guest; Save with empty input, Cancel and close preserve the existing value. A saved value is available at the next status refresh without restarting agents. The host copy remains authoritative on subsequent enabled transfers; there is no guest-to-host copy. Provisioning never opens or waits for the dialog.
- Host Git configuration, GitHub CLI `config.yml`, and successful authenticated accounts are separate optional configuration-sync inputs. GitHub `hosts.yml`, `gh` account discovery, login, HTTPS credential-helper setup, and status verification require `credentialSync.githubCLI`; missing selected credentials produce an empty transfer while guest Git still receives only the selected workspace trust entries. Windows Terminal `light` and `dark` themes select their matching guest prompt preset; its supported dynamic `system` theme uses the deterministic dark guest baseline rather than blocking startup.
- Imported GitHub CLI tokens use the CLI's plain-file storage only inside the disposable guest, never its Windows credential store. An authenticated import requires selected Git. For every imported host, configuration sync makes the exact resolved `gh auth git-credential` command the host-specific HTTPS Git helper so an inherited Git Credential Manager cannot open an account dialog; the token source, empty helper-chain reset, and helper are all read back before ready.

### Project stacks and tool resolution

- A project `.herdr-sandbox\provision.ps1` may directly call the built-in `Install-HerdrStack`, `Install-BunStack`, `Install-DotNetStack`, `Install-GoStack`, `Install-NodeStack`, `Install-PythonStack`, `Install-Uv`, `Install-PythonAIStack`, `Install-ZigStack`, `Install-RustMSVCStack`, `Install-CargoNextest`, and `Install-Just` functions before or alongside project-specific PowerShell. `Install-HerdrStack` is the repository-specific virtual composition: it validates `Cargo.toml`, reuses the standard Python, Zig, Rust/MSVC, Bun, Cargo Nextest, and Just stacks, resolves current stable Python and Zig unless the project supplies an exact selection, and lets the standard Rust/MSVC stack use the checkout's optional `rust-toolchain.toml` only when no explicit toolchain or stack constraint wins. The standard Python stack owns the compatible `python3` command, while conditional Base Git for Windows owns validation and PATH exposure of its shipped `sh.exe`; the Herdr composition only requires those capabilities and places libghostty Zig output below guest-local Cargo build state. The nonexecuting plan adapter expands that call into its existing concrete package identities, including latest-stable Bun and Base `Git.Git`. `Install-DotNetStack` owns only the highest stable numeric `Microsoft.DotNet.SDK.<major>` family and latest SDK, which includes its modern runtimes; it never installs .NET Framework, preview SDKs, Visual Studio, or a compatibility path. An omitted version resolves the latest available stable version through the stack's existing package/channel owner and is concretized before cache/install; every explicit version remains exact and fails without fallback. `Install-NodeStack` defaults to latest-stable Node.js, resolves npm's current stable Playwright `latest` dist-tag, and installs that version's matching full Chromium/headless-shell payload; only an explicit `PlaywrightVersion` pins a different exact version. Tooling, npm cache, and browsers stay guest-local below `C:\HerdrSandbox\tools`, later shells receive `PLAYWRIGHT_BROWSERS_PATH`, and provisioning requires a successful headless Chromium launch. It never runs npm dependency installation in a mapped project; TypeScript, Playwright test packages, other npm dependencies, and .NET target frameworks remain project state owned by their project files.
- A custom project-profile failure names its workspace and
  `.herdr-sandbox\provision.ps1` owner before preserving the original PowerShell
  cause.
- Successful provisioning into a usable development Sandbox is the highest product
  priority. Apply reasonable security with the strongest practical checks available
  from the authoritative publisher, rather than inventing prerequisites it does not
  provide. Missing supplementary checks, diagnostic version metadata or a preferred
  checksum type must not block an otherwise usable supported package. Use the
  available publisher integrity evidence and real capability checks, report any
  material remaining uncertainty, and continue. Proven corruption, unsafe payloads
  or paths, untrusted sources and failed required capabilities still fail.
- Provisioning resolves current stable versions when a selected step must run,
  unless `user.ps1`, a project profile, or package configuration selects an exact
  version. Initial continuation and retained `sandbox refresh` preserve successful
  unchanged checkpointed steps; an older installed version alone is not completion
  evidence. Changed inputs invalidate the corresponding records. When invoked,
  `Install-PythonStack` resolves the highest stable numeric `Python.Python.<series>`
  family and latest patch without an explicit selection; a requested series or
  version remains exact.
- Before fresh or retained guest mutation, the nonexecuting planner merges every selected built-in tool requirement across `user.ps1` and all selected project profiles and prints the winning selection, source, and every owner. An explicit provisioning value, including an explicitly selected project version source, wins over an automatically discovered optional project version file; that optional file wins over the stack default or latest-stable resolver. Equal winning values are shared. Conflicting explicit values, conflicting selected project sources, and incompatible stack constraints fail before mutation. Missing optional version files never fail. The project-local `$projectPlaywrightVersion` selector explicitly chooses bounded non-reparse `frontend\package-lock.json` v3 state and requires matching exact `@playwright/test`, `playwright`, and `playwright-core` versions. Rust considers an exact `rust-toolchain.toml` channel only when no provisioning value or stack constraint already owns `rust-toolchain`; it remains separate from the `Rustlang.Rustup` package version. Generic stacks require no project manifest or dependency state, while project-specific shortcuts retain only their documented identity inputs.
- The directly callable `Install-CppStack` reuses the current stable Visual Studio Build Tools layout with only the x64 MSVC tools and the highest stable Windows 11 SDK component in its catalog, and installs the current stable CMake release through the shared verified package owner. It persists the official x64 Developer PowerShell environment required by new SSH and Herdr shells, exposes `cl`, `link`, `lib`, `nmake`, `msbuild`, `rc`, and `cmake`, and proves both C and C++ compile/run paths. It adds no LLVM, MinGW, MSYS2, project dependency, or second compiler or Visual Studio owner.
- The directly callable `Install-JavaStack` resolves the highest stable numeric `Microsoft.OpenJDK.<major>` family and latest update through the existing hash-verified cached MSI path. The package family remains project-stack-owned and cannot also be configured as a global Base addition. A matching update is retained; otherwise the publisher-required uninstall-previous path runs before installing the target, while inconclusive remaining-version output is only a warning. The stack persists and verifies `JAVA_HOME`, exposes the exact publisher-owned `java` and `javac` commands, and proves a compile/run path. It adds no alternate JDK vendor, JRE-only path, build tool, framework, or project dependency.
- The directly callable `Install-AndroidStack` resolves Google's current stable Windows command-line tools from the official SDK repository and verifies its published checksum and size, installs latest stable Platform Tools when absent, exposes `android.exe` and `adb.exe`, and persists `ANDROID_HOME` plus disposable `ANDROID_USER_HOME` state. Retained provisioning keeps an existing Platform Tools payload after its safe tree and wireless `pair`/`connect` commands pass; source and ADB version strings remain warning-only diagnostics. Android reuses the current stable Microsoft OpenJDK stack and publishes that same verified `JAVA_HOME` as `ANDROID_JAVA_HOME`. Android 11+ devices connect through standard wireless `adb pair` and `adb connect`. The stack adds no Android Studio, emulator, SDK platform/build-tools default, Gradle distribution, project dependency, USB passthrough, host ADB daemon, or device credentials.
- Also directly callable, `Install-NSISStack` reserves `NSIS.NSIS` from global Base additions, resolves the latest stable x86 Nullsoft installer by default, and reuses the hash-verified package cache plus the publisher's silent `/S` contract. It exposes only the installed `makensis.exe` from the verified publisher path and compiles a minimal Windows installer with warnings treated as errors. It does not run the generated installer, mutate project files, introduce another packaging path, or pin a version unless a project explicitly requests one. This repository's profile and package task use the same dynamically resolved compiler.
- The directly callable built-in `Install-PlaywrightCLIStack` is separate from `Install-NodeStack`: both reuse the same latest-stable Node.js runtime owner, but only Node installs Playwright-managed Chromium. The CLI stack resolves npm's current stable `@playwright/cli` release unless a profile supplies an exact version, disables update query/state through the supported `NO_UPDATE_NOTIFIER` environment, exposes `playwright-cli.cmd`, downloads no browser, registers Microsoft's official Playwright Extension for Edge from the Chrome Web Store, and never launches or creates a browser/profile. It pins **Playwright browser access** beside Edge on the taskbar and also adds it to Start. Clicking it opens an independent paste dialog accepting the extension's complete copied assignment or bare token. Save publishes the token only to disposable guest Process and Machine environment state; Cancel, empty input, or closing the dialog leaves it unchanged. Provisioning never launches or waits for the dialog. Bootstrap reuses the latest saved guest token and supplies it to initial Herdr workspaces; without one, provisioning continues immediately and manual browser approval remains available. New PowerShell terminal tabs refresh the saved token even when the Herdr server is already running. Reopen an agent in a new tab after saving; existing agent processes retain their previous environment. Agent automation then uses only `playwright-cli.cmd -s=edge-main attach --extension=msedge` and `detach`; it never uses `open`, `install-browser`, a persistent/alternate profile, or a custom extension.
- The same built-in stack owner exposes `Install-HandyStack` for the current Handy checkout. Its nonexecuting plan identity expands to Bun, Rust/MSVC, and the current stable CMake, Vulkan SDK, and WebView2 package group; Rust/MSVC triggers the existing host Visual Studio layout owner. Provisioning verifies CMake and Vulkan with a compiled C++ probe and keeps the corrected SPIRV-Headers package under guest-local tools. The separate experimental global `KhronosGroup.VulkanRT` addition is not used by this project stack.
- The directly callable built-in `Install-TradingViewStack` reuses latest-stable Node.js,
  resolves current stable TVControl once and downloads TradingView Desktop from
  its official `stable/latest` endpoint,
  installs them in the stable guest-local `C:\HerdrSandbox\tools\tvcontrol` and
  `C:\HerdrSandbox\tools\TradingView.TradingViewDesktop` roots, and exposes
  `tv.cmd`, `tvcontrol.cmd`, and `TradingView.exe`. Desktop verifies the unchanged
  signed MSIX and derives its version from the embedded Appx identity, but does
  not register AppX, whose manifest requires build 19042.
  Native build-19041 acceptance proved visible Desktop launch, CDP, exact
  TVControl launch selection, healthy API/datafeed state, and compatibility.
  When `credentialSync.tradingView` is true, selecting this stack also transfers
  an available account session from the
  installed host MSIX package family `TradingView.Desktop_n534cwy3pjxzj`
  through the verified configuration-sync SSH path. Only the signed `sessionid`
  and `sessionid_sign` cookie pair for TradingView domains enters the disposable
  guest; missing host profile/login state is a clean no-op, unrelated guest
  cookies survive, and a running guest Desktop blocks refresh rather than being
  terminated. Before the first guest launch, the same profile owner records an
  essential-only privacy choice that rejects TradingView analytics and advertising
  cookies and suppresses the consent prompt. These two non-secret settings are
  created in the guest and are never copied from the host. With credential
  transfer disabled, this privacy update preserves existing guest session rows.
  When OpenCode is
  available, configuration sync also manages one
  disabled-by-default local `tvcontrol` MCP definition using the verified
  absolute Node.js and TVControl server paths, loopback CDP port 9222, advanced
  tools disabled, and telemetry disabled. Enter `/mcps` in OpenCode to enable it
  for the current session only; every new session starts without its tools in
  model context. Provisioning and configuration sync never launch Desktop, sign
  in interactively, read charts/accounts, or edit a mapped project's package
  files. The stack applies the reviewed TVControl input-setter correction only
  to a whole-file-hash-verified source, preserving every input not requested by
  the caller. Already corrected bytes are accepted without rewriting; unknown
  source stops provisioning for review. This does not pin the npm version.
  `TradingView.exe` is verified and exposed through guest `PATH`.
  The managed Start-menu and taskbar shortcut remains the explicit manual launch
  path and passes only `--remote-debugging-port=9222`. TVControl has one direct
  upstream launch path. Because TVControl and the guest agent run in the same
  interactive Session 1 context, its `launch` command and `tv_launch` tool
  directly spawn the visible Desktop with CDP. Either launch path exposes CDP to
  guest processes until Desktop exits.
- Nushell (`Nushell.Nushell`) is mandatory Core/Base tooling in every Sandbox, independent of project selection. `wingetPackages.remove` cannot disable it; `wingetPackages.versions` may select an exact version, otherwise provisioning resolves latest stable. There is no optional Nushell stack or project installation call. Base uses the hash-verified cached x64 machine-scope MSI, exposes `%ProgramFiles%\nu\bin\nu.exe`, and requires successful command startup. Its vendor autoload file suppresses the welcome banner and initializes the selected Starship prompt without replacing user `config.nu`. It adds no plugins or Rust toolchain.
- For every selected Python 3 runtime, `Install-PythonStack` copies the complete installed runtime, including its DLLs and standard library, into app-owned `C:\HerdrSandbox\tools\python\bin`. It supplies byte-identical `python.exe` and `python3.exe`, verifies both interpreters and their app-local library root, and exposes that directory through guest `PATH`. The commands and virtual environments based on them do not depend on another Python installation being present in the caller's `PATH`. Conditional Base `Git.Git` similarly validates and exposes its shipped `bin\sh.exe`. Because maintained Herdr recipes require `python3` and `sh`, a Herdr plan fails before launch when `Git.Git` was removed.
- `Install-PythonAIStack` is a virtual composition over current stable Python and latest-stable `astral-sh.uv`. uv is reserved to the project-stack package owner, its concurrency-safe dependency cache persists at `C:\HerdrSandbox\cache\uv`, and uv-managed Python downloads are disabled so the standard Python stack remains the only runtime owner. The nonexecuting plan expands the composition to `python` and `uv`. Frameworks, notebooks, provider SDKs, project environments, and lockfiles remain project-owned; CUDA requires a separately accepted and natively verified hardware path.

### Release-owned guest environment

- Release-owned `base.ps1` and `stacks.ps1` supply every built-in provider/adapter and update with the application. `%APPDATA%\herdr-sandbox\user.ps1` is the one seeded-once user-owned global PowerShell extension; the installer seeds it and `config.json` when absent, while portable use retains the same first-mutating-command fallback. Both paths refresh the app-owned configuration sample and adjacent editor schema. Config owns global package selection and project profiles own project-specific behavior.
- Release-owned `base.ps1` applies the pinned Just the Browser Edge policies plus the complete reviewed, nonvolatile registry delta produced by the privacy/debloat tool and deliberate Windows UI changes, including Explorer Folder Options and taskbar visibility settings that hide Search, Task View, Windows Widgets, News and Interests, and Weather. Review starts from the complete delta and removes only entries proven volatile, runtime-generated, duplicated, or unrelated to the intended user state; it does not sample a short allowlist. The selected disposable-guest profile intentionally includes the explicitly requested ShutUp10++ switches even when the tool marks them not recommended, including restrictions on Defender cloud/security features, SmartScreen, automatic Windows and driver updates, application inventory, KMS online activation, NCSI, telemetry, DRM, and the named Chromium/legacy Edge services. This registry phase is the first guest mutation after bootstrap input validation: it runs before WinGet download and every package/tool installation and reads back every value. Changed values request a bounded Explorer restart. Interactive provisioning performs it directly; SSH provisioning prepares a terminal restart that starts only after the provisioning command has completed.
- Base Development uses the dynamically resolved current WinGet bootstrap to install and verify latest available PowerShell 7, Git, GitHub CLI, Tailscale, Starship, fzf, ripgrep (`BurntSushi.ripgrep.MSVC`), actionlint (`rhysd.actionlint`), WinDirStat (`WinDirStat.WinDirStat`), File Pilot (`Voidstar.FilePilot`), matching Windows Terminal edition, and explicitly selected additions before user/project scripts run. It also resolves the current stable native `opensrc` Windows x64 release, verifies its official digest and exact version output, exposes `opensrc.exe`, and persists fetched sources only below `C:\HerdrSandbox\cache\opensrc` through `OPENSRC_HOME`; it does not install Node.js for this tool. Coding agents remain removable additions rather than protected Base packages: fresh configs and in-memory defaults select OpenCode, Claude Code, Codex, and GitHub Copilot, while an explicit `add` array remains authoritative. Base publishes and verifies guest machine and provisioning-process `OPENCODE_EXPERIMENTAL_DISABLE_COPY_ON_SELECT=false` before any coding agent can start. Every provisioning phase continues to run exclusively under inbox Windows PowerShell 5.1. PowerShell 7 is Core/Base-owned interactive guest tooling after provisioning. Base also resolves, verifies, and loads the current stable GeistMono Nerd Font for the disposable guest session. User/project scripts pin a development-tool version only when they define that exact constraint.
- The explicitly selected ShutUp10++ Chromium Edge controls are written from one table to both `HKCU\SOFTWARE\Policies\Microsoft\Edge` and `HKLM\SOFTWARE\Policies\Microsoft\Edge`, matching the complete user-and-machine state observed in ShutUp10++. The remaining pinned Just the Browser controls stay machine-wide only. Device-location denial owns both the supported App Privacy policy and the machine/user ConsentStore values confirmed by the reviewed delta.
- Windows application background execution remains enabled because installed-application refresh and the supported taskbar materialization path are functional behavior; provisioning must not write `BackgroundAccessApplications\GlobalUserDisabled`. The selected privacy profile does disable the separate application-inventory collector through `AppCompat\DisableInventory`.

### Guest identity and workspace startup

- The latest stable Tailscale Windows client is installed through the existing verified WinGet MSI cache path. Exact boolean `"tailscale": true` opts into one stable tailnet host named `herdr-sandbox`; Tailscale must remain in the selected Base package plan. The first enabled `up` starts ordinary unattended Tailscale enrollment, displays and opens a validated browser sign-in link through the same Windows Shell owner as `sandbox config`, and waits up to eight minutes for user/device approval. The link remains visible and a browser-opening failure is reported. No auth key, tag, or application-managed Tailnet ACL is required. Successful enrollment captures the independent Sandbox identity. Later fresh Sandboxes restore the same device identity, node key, IP and MagicDNS name without another login while that identity remains authorized. For uninterrupted starts, the owner may disable key expiry for this device in Tailscale; expiry, revocation, Tailnet Lock or device approval can still require account action. Unexpected identity or Windows user SID changes fail closed. No host Tailscale identity is copied, no Tailnet policy is broadened, and no Tailscale credential or state enters a Sandbox mapping. Omitted or false keeps Tailscale install-only.
- Sandbox-owned guest-local state lives beneath one understandable `C:\HerdrSandbox` root: `cache`, `tools`, `toolchains`, `build`, `staging`, and `visual-studio`. Herdr separately owns the storage location, complete Windows payload, and lifecycle state of its remote runtime. Sandbox records and publishes only the executable returned by Herdr for bootstrap workspace creation and remote SSH routing. Initial workspaces receive the published environment directly, and new PowerShell 7 shells refresh their process `PATH` from current machine and user values, without copying or wrapping the binary. The only persistent host mapping inside `C:\HerdrSandbox` is `cache`; app-owned sibling roots must not be created.
- Only after selected configuration is verified does SSH finalization create the
  missing Herdr workspaces and root panes for manifested projects, with each
  `C:\Workspaces\<name>` root as cwd. A retry reuses matching existing workspaces
  instead of duplicating them, and focuses the active project. Guest Git trusts
  exactly those manifested roots; wildcard safe-directory trust is forbidden.
- Herdr preserves an exact host Nushell default as guest `nu.exe`. PowerShell 7 remains Herdr's default when the host does not select Nushell.
- Selected host Git configuration, available GitHub CLI configuration and selected successful authenticated accounts, enabled coding-agent configuration and separately selected portable credentials, an available Herdr `config.toml`, and Windows Terminal settings/schemes are transferred together after project provisioning and SSH host verification but before any interactive workspace or shell pane is created. GitHub CLI credentials stored in the host keyring are exported only when `credentialSync.githubCLI` is true, through the installed `gh` boundary into memory and then guest `gh` standard input; tokens are never printed or persisted in host run state. The guest copies preserve the remaining host configuration but make installed PowerShell 7 (`pwsh.exe`) the default for Herdr, OpenSSH, and Windows Terminal, normalize every configured Terminal font to the verified `GeistMono Nerd Font`, and replace every synced Terminal profile's starting directory with the active mapped `C:\Workspaces\<name>` root, so host-only shells, fonts, and physical paths cannot break guest startup; when no host Herdr config exists, the guest receives only that required default-shell setting. The legacy Windows PowerShell 5.1 Terminal profile remains visible and host files remain unchanged. The guest's PowerShell all-host profile initializes Starship. An explicitly dark host Terminal application theme selects Starship's upstream Pastel Powerline preset; an explicitly light theme selects upstream Catppuccin Powerline with its palette changed from the dark default to `catppuccin_latte`. Every copied destination and generated Starship configuration is verified at its standard guest path and selected imported GitHub CLI accounts are status-verified. The host Herdr provision command then validates that final configuration and starts, reloads, or restarts the matching server before pane creation and attach; private SSH/GPG keys, unrelated Windows Credential Manager state, logs, runtime sockets, and unrelated home/AppData content remain excluded. The first attached viewport must therefore show the final selected prompt immediately, without `Ctrl+L`, shell restart, or another manual redraw.
- OpenCode, Claude Code, OpenAI Codex CLI, GitHub Copilot CLI, and Pi have fixed out-of-the-box configuration-sync contracts. When selected separately through `credentialSync`, OpenCode, Claude Code, Codex file-mode credentials, and Pi copy their documented portable credential files; Copilot reuses selected GitHub CLI authentication. Codex encrypted/keyring credentials and Copilot-native Windows Credential Manager tokens remain machine-bound and require one-time guest authentication. This copy-only support installs no agent CLI; package selection and project profiles remain the installation owners. Whenever OpenCode configuration is synchronized, its package is selected, or `opencode.exe` is already available, configuration sync reapplies one guest-managed policy after the host copy and replaces every top-level and per-agent permission with `allow`; host permission rules never govern the guest. A selected TradingView stack additionally registers the managed `tvcontrol` MCP server disabled by default for explicit session-only opt-in through `/mcps`. No permission or MCP policy is invented for the other agents.
- The same selected-agent sync preserves official Herdr integration assets already installed on the host. Copied Claude Code, Codex, and GitHub Copilot hook registrations replace only their absolute host hook path with the corresponding guest path; the synchronized integration bytes and unrelated settings remain unchanged. After the matching guest Herdr runtime is active, fresh and retained `up` install an integration only when Herdr reports that selected target as not installed and its agent command is available. Current, outdated, and repair-needed integrations are never replaced automatically, and targets Herdr does not offer are skipped.
- After installing the selected defaults and project stacks, provisioning applies one complete taskbar pin list through the supported Start Policy CSP in this exact order: Microsoft Edge, File Explorer, File Pilot, selected TradingView Desktop, Windows Terminal, then WinDirStat. The portable TradingView stack creates and verifies its Start-menu shortcut from the installed executable with the fixed `--remote-debugging-port=9222` argument before that conditional pin is added. Full-list ownership is required because appended policy pins do not reorder existing/default pins reliably. A matching existing layout is left untouched. Every change is read back exactly before requesting an Explorer restart; failed or matching policy state does not create a taskbar-owned request. Interactive provisioning performs that restart directly. SSH provisioning combines registry and taskbar requests into one prepared restart, activated after completion and verified through its terminal status. Failure to start a replacement reports the original cause with empty observed PID lists, not a fabricated PID zero.

### Isolation and acceptance

- Only explicitly configured project roots under `C:\Workspaces\<name>`, named folder mounts with `readOnly: false` under `C:\Mounts\<name>`, an explicitly selected `worktreeDirectory` at `C:\Worktrees`, and an explicitly selected `modelsDirectory` at `C:\Models` expose writable user data. The host home root, AppData roots, credentials, unselected repositories, and broader parents are not mapped; changing any mapping list or a mount's access requires a fresh Sandbox launch. The generated Sandbox contract explicitly enables Windows clipboard redirection so text and files can be copied between the host and guest without introducing another host mapping, and enables virtualized GPU acceleration when the Windows Sandbox host can provide it.
- Windows Sandbox has no supported per-instance CPU-priority control, and Windows client Hyper-V does not support per-VM weights, caps, or reserves under its root scheduler. The product therefore has no idle/low-priority mode and does not pretend that changing the launcher process priority controls guest vCPU scheduling.
- The Sandbox project profile installs and verifies Go, the current stable NSIS compiler, and the Oracle research stack. Routine provisioning does not rerun repository test, lint, build, or package suites; acceptance runs representative commands explicitly through the ready Herdr session while project edits persist on the host workspace.
- Provisioning aborts when installation fails or when required package identity,
  integrity, command ownership, execution, or a real capability cannot be proven.
  Unrelated warning text and duplicate version presentation are not failures after
  stronger evidence already proves the installed result.

### Oracle research tools

- `sandbox init --stack oracle` selects `Install-OracleStack`. The same
  function can be selected in `user.ps1`. It reuses Node, installs the exact
  `@steipete/oracle` version owned by `oracle-patch.json` with `oracle` and `oracle-mcp`, and installs regular official
  stable Google Chrome, Pandoc and Typst
  through the existing verified package adapters.
- Oracle is explicitly pinned while the local Deep Research selection correction
  is required. Provisioning verifies the official npm integrity and exact patch
  input/output hashes. Unknown or mixed module contents fail closed. The patch
  rejects inactive menu entries as selected research and rechecks research before
  sending, including the attachment dispatch boundary. Updates require a reviewed
  manifest/patch and real research acceptance, not an automatic latest-version install.
- Oracle uses regular Google Chrome with the dedicated guest-local
  `~/.oracle/browser-profile-chrome` manual-login profile, separate from daily Edge
  and Playwright extension access. There is no Edge fallback or Chrome-for-Testing
  downloader. This path never copies browser credentials or operates daily profiles.
  Provisioning never opens the browser, waits for login, or claims authentication.
  New Oracle configuration defaults to visible browser-based Deep Research with
  cookie copying disabled. Provisioning updates only `browser.chromePath` and
  `browser.manualLoginProfileDir` in existing Oracle configuration. Other settings
  and all previous profiles remain intact. In particular, an earlier Edge-backed
  `~/.oracle/browser-profile` is not reused, migrated or deleted. A fresh Chrome
  profile requires its own manual login.
  The same verified Chrome path is published as `CHROME_PATH` for Oracle MCP's browser
  preflight and passed to new guest workspaces. Existing agent sessions need a
  refreshed launch environment; they are not restarted automatically.
- The global agent workflow owns topic interpretation, account capability selection,
  visible manual login and research execution. A completed cited Markdown report
  can be rendered with `pandoc --from=markdown-smart report.md --pdf-engine=typst -o report.pdf`.
  Disabling smart punctuation preserves literal source URLs in the PDF text.
  Availability of tools is not a claim that login, research or PDF delivery passed.
