# Herdr Sandbox

**Disposable Windows workstations for coding agents.**

[![Nightly checks](https://github.com/hdosys/herdr-sandbox/actions/workflows/nightly.yml/badge.svg)](https://github.com/hdosys/herdr-sandbox/actions/workflows/nightly.yml) [![Release](https://github.com/hdosys/herdr-sandbox/actions/workflows/release.yml/badge.svg)](https://github.com/hdosys/herdr-sandbox/actions/workflows/release.yml) [![Go 1.26.7](https://img.shields.io/badge/Go-1.26.7-00ADD8?logo=go&logoColor=white)](go.mod) ![Windows Sandbox](https://img.shields.io/badge/platform-Windows%20Sandbox-0078D4?logo=windows11&logoColor=white) [![License: Apache 2.0](https://img.shields.io/badge/license-Apache%202.0-blue.svg)](LICENSE)

Run coding agents in a prepared, isolated, native Windows environment without
loading your main machine with project SDKs, build tools, agent processes, and
experimental runtime state. Your selected work stays available on the host. The
Windows environment is disposable.

Start a Sandbox from a project and keep working in your normal host terminal.
Reuse that guest while it is productive, or recreate it when you want a clean
workstation again.

For a physical Windows computer or VM, the separate
[direct Windows setup](#direct-windows-setup-development-candidate) uses the same
package and stack implementations without creating a Sandbox.

[Why](#why-disposable-workstations) · [Engineering](#engineering-approach) · [How it works](#how-it-works) · [Get started](#get-started) · [Configuration](#configuration) · [Commands](#commands) · [Stacks](#supported-stacks) · [Security](#security-boundaries) · [Troubleshooting](#troubleshooting) · [Optional workflows](#optional-workflows) · [Development](#development) · [Docs](#documentation)

## See it in action

https://github.com/user-attachments/assets/b6c02367-683b-4a1f-94e6-b662149d89d9

Work from the normal host terminal while Herdr connects to coding agents inside
Windows Sandbox. Detach and reconnect to the same OpenCode session without
switching to an RDP workflow.

## Why disposable workstations?

Coding agents can install dependencies, compile projects, run experiments, and
accumulate temporary state much faster than a manually maintained developer
machine can be cleaned. Herdr Sandbox separates the work worth keeping from the
environment used to produce it.

The host keeps source, identity, configuration, cache, and diagnostics. The guest
owns compilation, agent execution, and disposable runtime state.

| Keep on the host | Recreate in Windows Sandbox |
| --- | --- |
| Selected projects and optional persistent worktrees | Coding agents and their processes |
| Approved agent configuration and shared models | Native Windows compilers, SDKs, and tools |
| Verified package cache and diagnostics | Build processes, experiments, and guest-local temporary state |

The goal is not to preserve a long-lived machine. It is to preserve the developer
workflow: keep what matters, replace the execution environment, and continue from
the normal terminal.

## What you get

- **Less host toolchain drift:** keep project SDKs, compilers, and agent processes inside the guest instead of accumulating them on the host.
- **A disposable workstation for agents:** recreate the Windows environment instead of manually untangling experimental tools and temporary state.
- **Confidence in real Windows behavior:** compile, test, package, and automate GUI applications in Windows Sandbox instead of a compatibility layer.
- **Your normal terminal:** Herdr attaches from the host, so routine work does not require RDP or a second desktop workflow.
- **Repeatable setup:** select composable tool stacks or keep an idempotent PowerShell profile with the project.
- **Retry without starting over:** correct a failed initial project profile and rerun `sandbox up`. Use `sandbox refresh` for later updates. Both reuse successful unchanged steps in the same compatible guest.
- **Deliberate persistence:** source, optional worktree and shared model roots, approved agent configuration, and a verified package cache survive; guest tools and processes do not.
- **Remote access to agents:** use Herdr from another device over Tailscale to review notifications, answer agent questions, and run project commands.
- **Explicit opt-ins:** browser automation, TradingView, audio, and microphone remain off unless selected.

## Engineering approach

- **One control plane:** standard-library-first Go owns CLI, configuration, lifecycle, SSH, cleanup, and packaging. PowerShell 5.1 is limited to Windows provisioning.
- **One owner per responsibility:** state, process identity, project profiles, installer behavior, and external integrations have explicit boundaries rather than parallel implementations.
- **Fail-closed lifecycle handling:** cancellation, bounded process trees, atomic state publication, strict parsing, and ownership checks prevent uncertain cleanup or attachment.
- **Reproducible provisioning:** versions, package identity, hashes, signatures, and realized state are checked where the external boundary supports them. Repeated runs converge without duplicating work.
- **Separate assurance and publication:** fast tests and static checks cover the control plane. Explicit Windows Sandbox checks exercise provisioning, SSH, and attach; release automation packages the accepted source and verifies uploaded artifact digests.

## How it works

Herdr Sandbox applies the host and guest split as a product boundary, not just a
packaging detail:

```mermaid
flowchart LR
    Host["Host terminal<br/>sandbox (Go)"]
    HostHerdr["Host Herdr<br/>remote provision + attach"]
    Projects[("Selected projects")]
    Worktrees[("Optional persistent<br/>Herdr worktrees")]
    Models[("Optional shared<br/>AI models")]
    Config["Approved agent config"]

    subgraph Guest["Disposable Windows Sandbox"]
        Provision["PowerShell 5.1<br/>provisioning"]
        Agents["Agents + native<br/>toolchains"]
        Herdr["Versioned Herdr<br/>sidecar + server"]
    end

    Host -->|launch + lifecycle| Provision
    Host -->|final config + verified SSH target| HostHerdr
    Projects <-->|narrow writable mappings| Agents
    Worktrees <-->|dedicated writable mapping| Agents
    Models <-->|shared writable mapping| Agents
    Config -->|verified SSH only| Agents
    Provision --> Agents
    HostHerdr -->|provision + validate| Herdr
    HostHerdr <-->|console-backed attach| Herdr
```

Go makes lifecycle decisions; PowerShell performs Windows-specific provisioning.

> [!IMPORTANT]
> Windows Sandbox separates this work from the normal Windows installation, but selected projects remain writable and guest administrators can access explicitly transferred credentials. Networking is enabled. Keep backups and normal supply-chain controls; see [Security boundaries](#security-boundaries) before using untrusted code.

## Get started

### Prerequisites

- Windows 10 or Windows 11 with hardware virtualization and Windows Sandbox support.
- Windows Terminal, the Windows OpenSSH Client (`ssh.exe` on host `PATH`), and internet access for cache misses.
- [Herdr Extended](https://github.com/hdosys/herdr-ext) on host `PATH`.
- Go 1.26.7 or newer only when building this repository from source.

If Windows Sandbox is not enabled, run the following from elevated Windows PowerShell and restart Windows:

```powershell
Enable-WindowsOptionalFeature -Online -FeatureName Containers-DisposableClientVM -All
```

### Install with WinGet (recommended)

Herdr Sandbox requires Herdr Extended. Its WinGet ID remains `hdosys.herdr-win`.
Install both packages with:

```powershell
winget install hdosys.herdr-win hdosys.herdr-sandbox
```

Update both:

```powershell
winget upgrade hdosys.herdr-win hdosys.herdr-sandbox
```

Herdr Extended provides the Windows server and remote provisioning used by Herdr
Sandbox. It remains a separate package. WinGet catalog updates can lag GitHub
releases; use the direct installers below when you need the newest release before
it reaches WinGet.

### Direct installer alternative

Download and verify the latest [Herdr Extended](https://github.com/hdosys/herdr-ext/releases/latest)
and [Herdr Sandbox](https://github.com/hdosys/herdr-sandbox/releases/latest)
setups, then install Herdr Extended first. GitHub displays the SHA-256 digest for each
release asset.

### Verify installation

Open a new terminal and confirm:

```powershell
herdr --version
sandbox --version
```

The Herdr result must contain the exact `herdr-ext` marker.

> [!WARNING]
> The Herdr Extended and Herdr Sandbox installers are currently unsigned. For direct
> downloads, use the linked releases and verify their GitHub SHA-256 digests.

<details>
<summary><strong>Installer and uninstall behavior</strong></summary>

- Setup owns the fixed `%LOCALAPPDATA%\Programs\Herdr Sandbox` binary directory and replaces that complete directory during upgrade.
- `%APPDATA%\herdr-sandbox\config.json` and `user.ps1` are created only when absent and survive upgrades and normal uninstall. Select **Also delete config.json and user.ps1** only when that removal is intended.
- Files manually placed inside the installed binary directory are removed during upgrade or uninstall; projects, Herdr Extended, and unrelated user data remain outside installer ownership.
- Remove an older-format installation with its matching uninstaller before installing the current release. The current setup deliberately does not migrate historical installer formats.
- Uninstall from **Settings → Apps → Installed apps**. A running Windows Sandbox is preserved and becomes unmanaged rather than being closed by setup.

</details>

<details>
<summary><strong>Portable ZIP and source build</strong></summary>

#### Portable ZIP

Download `herdr-sandbox_<version>_windows_amd64.zip`, verify its GitHub SHA-256 asset digest, and extract all four files into one directory. Keep the three support files beside `sandbox.exe`, then run `.\sandbox.exe` or add that directory to user `PATH`.

#### Build from source

From the repository root:

```powershell
go run ./cmd/task verify
go run ./cmd/task build
```

The checked build writes the same four files to `build\bin`. Use that executable directly or add the directory to user `PATH`.

</details>

### Choose what the guest can access

Start with the project folder you want to expose. `sandbox up` guides first-use
project and stack selection and offers optional Tailscale access. Your selected
folder is used without a second confirmation. No separate `init`, `plan`, or JSON editing is required.
An existing project profile is reused, not overwritten. An explicit child folder
never silently selects a broader ancestor profile; protected home roots are refused.

For optional memory, agent-sync, package, or additional mapping changes, use
`sandbox config`. It creates the user-owned configuration only when absent.
See [Configuration](#configuration) for the field reference.

Agent configuration transfer defaults on; credential transfer defaults off.
A transferred Git-backed configuration includes its repository history, which
may contain old secrets. Disable any `codingAgentSync` source whose full contents
are not safe for the guest.

### Launch your first project

From the project root, start:

```powershell
sandbox up
```

Follow the prompts to choose from [Supported stacks](#supported-stacks). To supply
the selection explicitly, use `sandbox up --project "D:\Projects\project" --stack go`.
Repeat `--stack` to combine compatible entries, add `--remote-access` to enable
Tailscale. Explicit selections run without confirmation; `--yes` skips the optional
remote-access question during guided selection. New profiles live at `.herdr-sandbox\provision.ps1`.
`up` provisions the guest and attaches Herdr in the normal host terminal; the
visible Sandbox bootstrap console needs no input.

After detaching, the guest stays ready:

```powershell
sandbox status
sandbox up
```

After initial setup completes, `up` only verifies and connects. It does not
update tools or configuration, even after a failed later refresh. Use
`sandbox refresh` to adopt changes without attaching; successful unchanged steps
are retained. It requires an existing app-owned guest and never starts or replaces
one. Use `sandbox attach` to connect without resuming incomplete initial setup.
Run `sandbox down` when finished. Before any mutation it warns that guest-only
data will be lost and host edits will not be rolled back. It executes without another confirmation.

Use `sandbox up --no-attach` from a headless caller, then attach later from a real
terminal. Plain `ssh sandbox` remains available for diagnostics.

### Enable access from your tailnet

On the host, run:

```powershell
sandbox remote
```

The plain-text menu lists saved devices and lets you enable access, add a device,
rename it, replace its key, remove it, or apply saved access. With noninteractive
input, the same command only lists devices and available connection details.

Choose **Add device**, name it, and paste its one public SSH key. On the client
device, copy an existing public key with standard OpenSSH tools:

```powershell
Get-Content "$HOME/.ssh/id_ed25519.pub" | Set-Clipboard
```

On macOS or Linux, run `cat ~/.ssh/id_ed25519.pub` and copy the displayed line.
If the device has no key, create one there with `ssh-keygen -t ed25519`; never
overwrite an existing private key. No SSH connection between clients is needed.
Private keys stay on their originating devices. Sandbox does not import key files
or discover incoming authorized-key lists.

**Approve only devices whose owners may administer the guest and access its
mapped resources.** Each approved change is saved on this host and automatically
applied to a running tailnet guest without provisioning, restarting SSH or Herdr,
or disconnecting sessions. With no managed guest, it is saved for the next `up`;
remote management never starts one. An incompatible running guest is preserved.
If live application fails, the change remains saved but unconfirmed, and previous
access may remain active. Pending removals stay visible; resolve the reported
condition and run `sandbox remote apply`.

```powershell
sandbox remote add --name Laptop     # Paste one public-key line to grant access
sandbox remote rename --device Laptop --name Travel
sandbox remote replace --device Travel # Paste the replacement public key
sandbox remote remove --device Travel
sandbox remote enable
sandbox remote apply                 # Apply the saved selection again
sandbox remote --qr                  # Connection details and URI-only QR
```

`--device` accepts a saved name or fingerprint, including for an older unnamed
key. Replacement keeps the name unless `--name` supplies another. Explicit actions
execute without a confirmation prompt; add and
replace read the public key from standard input. Removing a key blocks new
authentication only, not existing SSH sessions. The managing host's reserved
identity cannot be renamed, replaced, or removed here.

The host already has `ssh sandbox` and
`herdr --remote sandbox --remote-keybindings server` through its managed identity. Other devices use the
DNS commands printed by `sandbox remote`, including the `WDAGUtilityAccount`
username, rather than their local username. Verify the displayed host fingerprint
on first connection. A `Permission denied (publickey)` error means the username
or offered device key needs checking, not that the Sandbox needs reprovisioning.
See [optional workflows](#optional-workflows) for manual
configuration and forwarding.

## Configuration

Project profiles own per-project tools. `config.json` and `user.ps1` own global
choices. Setup never overwrites either user-owned file.

Nushell is always installed by Base, alongside PowerShell 7. It needs no project
stack or `user.ps1` call and cannot be disabled through `wingetPackages.remove`.

### Global configuration

Open the user-owned configuration:

```powershell
sandbox config
```

The command creates `config.json` only when absent. Setup, portable first use, and
`sandbox config` refresh the app-owned `config.sample.json` and
`config.schema.json` references without replacing user configuration. Global
PowerShell additions belong in `user.ps1`:

```text
%APPDATA%\herdr-sandbox\config.json
%APPDATA%\herdr-sandbox\config.sample.json
%APPDATA%\herdr-sandbox\config.schema.json
%APPDATA%\herdr-sandbox\user.ps1
```

New configurations include `"$schema": "./config.schema.json"`, so compatible
editors discover the adjacent schema without a network request. Reference-file
refreshes never rewrite existing configurations. The schema checks JSON structure
only; `sandbox plan` remains authoritative for paths, overlaps, package policy,
and credentials.

`config.json` is strict JSON. Start with the settings you need; omitted fields
use their defaults. For example, to use 32 GiB of memory and map one project:

```json
{
  "$schema": "./config.schema.json",
  "memoryMB": 32768,
  "workspaces": {
    "project": "D:\\Projects\\project"
  }
}
```

Replace the path with an existing project folder. The key `project` makes its
guest path `C:\Workspaces\project`. Add optional mappings only when needed; the
generated `config.sample.json` provides a complete example.

Use `sandbox plan` when you want a read-only preview of configuration and resolved
tool versions. Apply changes to a compatible ready guest with `sandbox refresh`,
without replacing it.

<details>
<summary><strong>Complete config.json field reference</strong></summary>

Workspace and mount names use letters, numbers, `.`, `_`, or `-`, start with a
letter or number, and are at most 64 characters.

| Field | Value and effect |
| --- | --- |
| `$schema` | Optional editor hint. When present, it must be `./config.schema.json`. |
| `cacheDirectory` | Absolute dedicated cache root, created when absent. Empty or omitted uses `<system-temp>\herdr-sandbox\cache`, normally `%TEMP%\herdr-sandbox\cache`. Never point it at shared data. |
| `worktreeDirectory` | Existing dedicated host directory mapped read-write to `C:\Worktrees`. `""` disables it. |
| `modelsDirectory` | Existing dedicated host directory mapped read-write to `C:\Models`. `""` disables it. |
| `ttsBundle` | Optional absolute local TTS bundle ZIP with an adjacent `.sha256` file. Requires `modelsDirectory`. Empty selects the latest stable engine release. See [HyperFrames](#optional-workflows) for the required bundle contract. |
| `memoryMB` | Integer Sandbox memory limit in MiB, minimum `2048`. `--memory-mb` overrides one run. |
| `audio` | Boolean enabling guest audio output. |
| `audioInput` | Boolean enabling guest microphone input. |
| `tailscale` | Boolean enabling the Sandbox's stable Tailscale identity with browser sign-in on first use. |
| `remoteSSHAuthorizedKeys` | Array of at most seven additional unique public keys: Ed25519, RSA of at least 2048 bits, or ECDSA nistp256/384/521. A nonempty array requires `tailscale: true`. Every enabled `up` adds the app-owned host management public key separately. |
| `remoteSSHDeviceNames` | Optional map from an authorized key's SHA-256 fingerprint to its device label. Existing unnamed keys remain valid; `sandbox remote` manages these names in the same configuration. |
| `configurationSync.pullHostGitRepositoriesOnUp` | Opt-in boolean allowing fast-forward-only pulls of detected host Git config repositories before setup or refresh configuration transfer, not ready reconnects. Defaults to `false`. |
| `configurationSync.pullHostGitRepositoriesOnDown` | Opt-in boolean allowing the same pull policy during `down`. Defaults to `false`. |
| `codingAgentSync.opencode` | Boolean streaming OpenCode configuration into the guest. Defaults to `true`. |
| `codingAgentSync.claudeCode` | Boolean streaming Claude Code configuration into the guest. Defaults to `true`. |
| `codingAgentSync.codex` | Boolean streaming Codex configuration into the guest. Defaults to `true`. |
| `codingAgentSync.githubCopilot` | Boolean streaming GitHub Copilot configuration into the guest. Defaults to `true`. |
| `codingAgentSync.pi` | Boolean streaming Pi configuration into the guest. Defaults to `true`. |
| `credentialSync.opencode` | Boolean streaming an existing OpenCode API credential. |
| `credentialSync.apify` | Boolean streaming the private host `.usage-status.env` for Apify usage status. |
| `credentialSync.claudeCode` | Boolean streaming an existing Claude Code credential. |
| `credentialSync.codex` | Boolean streaming an existing Codex credential. |
| `credentialSync.githubCLI` | Boolean streaming an existing GitHub CLI credential. |
| `credentialSync.pi` | Boolean streaming an existing Pi credential. |
| `credentialSync.tradingView` | Boolean streaming existing TradingView session cookies. |
| `workspaces.<name>` | Existing absolute project-directory string mapped read-write to `C:\Workspaces\<name>`. |
| `mounts.<name>.path` | Existing absolute generic-directory string mapped to `C:\Mounts\<name>`. |
| `mounts.<name>.readOnly` | Required boolean. `true` blocks guest writes through that mapping. |
| `workspaceDiscovery.root` | Existing parent directory whose direct child directories become workspaces. `""` disables discovery. |
| `workspaceDiscovery.exclude` | Array of at most 64 unique Go RE2 patterns matched against direct child names. |
| `wingetPackages.remove` | Array of supported Base package IDs to remove from the default set. |
| `wingetPackages.add` | Array of supported Base package IDs to add. Defaults to `Anomaly.OpenCode`, `Anthropic.ClaudeCode`, `OpenAI.Codex`, and `GitHub.Copilot`. OpenCode uses verified official stable 1.x release assets, not WinGet's 2.x package. |
| `wingetPackages.versions.<packageID>` | Exact WinGet version string for a selected package. Omit it for newest-stable resolution. |

</details>

### Project profiles

`sandbox init` writes direct calls into `.herdr-sandbox\provision.ps1` so
`sandbox plan` can inspect requirements without executing project code. Advanced
profiles may call the supported functions in
[`provisioning\stacks.ps1`](provisioning/stacks.ps1) and add idempotent Windows
PowerShell 5.1 for project-specific tools. Keep application dependencies and
lockfiles in their normal project owners.

The first C/C++, Rust/MSVC, or Handy run may briefly show Microsoft Visual Studio
Installer while Herdr Sandbox prepares a verified Build Tools layout in its cache.
Nothing is installed into the host development environment.

### Zed editor and settings

Zed is installed by default. Initial setup and `sandbox refresh` copy `settings.json`,
`keymap.json`, `tasks.json`, and JSON snippets/themes from the host's
`%APPDATA%\Zed` into the guest. Missing host files are skipped and guest-only
files are preserved. Sessions, installed extensions, and credential stores are
not copied. Settings retain comments and values, so adjust host-only paths when
needed and review any secrets embedded in settings before transfer.

To disable both installation and sync, add `ZedIndustries.Zed` to
`wingetPackages.remove`. Custom `--user-data-dir` profiles are not discovered.

### Herdr settings

Herdr Extended transfers settings from its selected host configuration, including
a custom `HERDR_CONFIG_PATH` and custom keybinding commands (`keys.command`). Keep
your shortcut definitions in that host configuration rather than recreating them
in each disposable guest. Commands transfer unchanged, so their tools and scripts
must also be available in the guest; Sandbox does not invent or rewrite shortcuts.

Sandbox applies only its guest shell and mapped worktree overrides. Herdr preserves
the target's shell, starting directory, worktree directory, onboarding state,
sound-file paths, and free-form agent arguments, which may contain machine-local
paths or credentials. Other settings, including command bindings, transfer from
the host. Both the host exporter and guest importer need a matching Herdr Extended
build with this contract; the `herdr-ext` version marker alone does not prove it.

Initial provisioning adopts transferable host Herdr settings. Use
`sandbox refresh` to adopt changes in a retained guest; ordinary `up`
connects or resumes unfinished development rather than refreshing settings.
Full provisioning passes `--overwrite-config` to Herdr's remote `--provision`
operation, preserving only those environment-specific exclusions. An unchanged
configuration is not rewritten. `sandbox attach` and ordinary reconnects do not
transfer settings or ask configuration questions.

Transferable settings include `ui.tab_bar_right` command and text entries and
their separator. Configure usage displays in the selected host Herdr configuration
rather than maintaining a separate setup in each disposable guest. Commands must
use paths and tools available in the guest.

This requires a Herdr Extended build supporting explicit configuration overwrite
during provisioning. Released Herdr Extended `2026.10.03.3` lacks that contract;
use a matching development candidate until a public release includes it. Sandbox
checks the capability before launch and does not download an unreleased runtime.

<details>
<summary><strong>Agent configuration sync</strong></summary>

Configuration transfer is enabled by default for OpenCode, Claude Code, Codex,
GitHub Copilot CLI, and Pi. Set an individual `codingAgentSync` field to `false`
to disable that source. Credential transfer is a separate opt-in through
`credentialSync`. Missing host
credentials leave the guest unchanged. Turning an entry off stops later
transfers but does not revoke a credential already present in a retained guest;
closing the Sandbox remains the cleanup boundary. GitHub CLI `config.yml` and
TradingView stack/privacy settings remain usable without transferring accounts
or session cookies. Review these
choices before the first `up`. Approved files travel over verified SSH; a
Git-backed configuration root also transfers repository metadata and object
history, which may contain old secrets. Disable any root whose complete history is
not safe for the guest. Private SSH and GPG keys, conversations, logs, caches, and
machine-bound credentials stay on the host. Agent installation remains a separate
`wingetPackages.add` choice. `sandbox plan` lists configuration and credential
selections separately.

```json
{
  "credentialSync": {
    "apify": false,
    "opencode": false,
    "claudeCode": false,
    "codex": false,
    "githubCLI": false,
    "pi": false,
    "tradingView": false
  }
}
```

For persistent Apify usage status, create `.usage-status.env` in the host OpenCode
configuration directory (normally `%USERPROFILE%\.config\opencode`) with
`APIFY_TOKEN="your-token"`. Exclude `/.usage-status.env` in that checkout's local
`.git/info/exclude` **before** saving the token. Enable `credentialSync.apify` in
Herdr Sandbox's host `config.json`, then run `sandbox refresh` for an existing
guest or `sandbox up` for initial setup. The private file travels
over verified SSH, not Git or a mapped host directory.

Inside the guest, **Apify access** on the taskbar opens a masked paste dialog.
Enter only the token, then choose **Save**. Usage status reads it on its next
refresh. Cancel or empty input changes nothing. This dialog changes only the
guest copy; a later enabled host transfer replaces it. Keep the host token for
reuse after closing and recreating the Sandbox. Never paste tokens into chats,
command lines, or tracked files.

When enabled, registered configuration repositories fast-forward before setup or
refresh transfers configuration and after `down`. Merely opening a ready guest
does not pull. Local edits are never rebased, stashed, or overwritten; divergence
and authentication failures are reported for the user to resolve.

</details>

<details>
<summary><strong>Mappings and optional settings</strong></summary>

- Prefer read-only `mounts` for reference material. Writable mappings expose host
  data to every guest administrator process.
- `modelsDirectory` must be a dedicated existing AI-model folder. Every guest
  administrator can read and modify it; Herdr Sandbox verifies selected TTS model
  files again before activation.
- `workspaceDiscovery` selects only direct child directories and supports explicit
  exclusion patterns. The nearest profiled project is included automatically.
- Audio output and microphone input are separate opt-ins. Changing either requires
  a fresh guest.
- Add `KhronosGroup.VulkanRT` only for the experimental vGPU-backed runtime path.
  It does not install a Vulkan SDK or host driver.

</details>

<details>
<summary><strong>Persistent Herdr worktrees</strong></summary>

Set `worktreeDirectory` to an existing dedicated host folder when Herdr-created
linked checkouts should survive fresh Sandboxes. Use Herdr for their complete
lifecycle:

| Goal | Command | Result |
| --- | --- | --- |
| Create and open | `herdr worktree create --cwd "<main-checkout>" --branch "<branch>" --base "<ref>"` | Creates a linked checkout and opens its workspace. |
| Discover | `herdr worktree list --cwd "<main-checkout>" --json` | Lists checkouts and open workspace IDs. |
| Reopen | `herdr worktree open --cwd "<main-checkout>" --path "<checkout>"` | Reopens an existing checkout after a fresh Sandbox. |
| Remove | `herdr worktree remove --workspace "<workspace-id>"` | Removes the checkout but keeps its branch. |

These are guest-native linked worktrees. Keep the main workspace at the same guest
path, use Herdr rather than host Git for lifecycle operations, and remove linked
worktrees before removing their main workspace. `sandbox clean` and uninstall
preserve the dedicated root.

</details>

## Commands

Command output is plain, deterministic, and redirect-safe. Results go to stdout
and errors go to stderr.

| Command | Behavior |
| --- | --- |
| `sandbox` | Shows a read-only overview and next actions. |
| `sandbox up [--project PATH] [--stack NAME]... [--remote-access] [--yes] [--memory-mb MB] [--timeout DURATION] [--no-attach]` | Guides first setup, resumes incomplete initial setup, or opens a usable guest. Explicit `--stack all` provisions all generic stacks, also with an existing profile or running guest, without overwriting profiles. Without `--stack`, opening a usable guest performs no updates. |
| `sandbox refresh [--project PATH] [--timeout DURATION]` | Updates only an existing app-owned guest, reusing successful unchanged steps, without attaching. |
| `sandbox remote [--qr]` | Lists devices and connection details, with a plain menu on interactive input. `--qr` shows a connection QR without opening the menu. See device subcommands above. |
| `sandbox status [--verbose]` | Read-only guest usability and latest setup result. `--verbose` adds diagnostics. Returns zero only for `ready`. |
| `sandbox down` | Discards only the app-owned guest without another confirmation; preserves opted-in Tailscale state. |

Use `sandbox COMMAND --help` for command-scoped help. Advanced commands remain
available without being prerequisites for first use:

| Command | Behavior |
| --- | --- |
| `sandbox config` | Creates and opens user configuration without replacing an existing file. |
| `sandbox version` or `sandbox --version` | Prints the release, sortable UTC build freshness, and abbreviated source revision. |
| `sandbox plan` | Shows the validated plan and ready-guest differences without changing state. |
| `sandbox init [--stack NAME]...` | Creates a project profile, interactively when no stack is supplied. |
| `sandbox pull-host-config` | Fast-forwards explicitly registered configuration repositories without touching a guest. |
| `sandbox attach` | Attaches to a ready Herdr Sandbox guest without reprovisioning. |
| `sandbox clean` | Removes inactive run data only after verifying it is safe to delete. |

Lifecycle commands remove stale data only after verifying that no owned Sandbox
process still uses it. Changed or uncertain state is preserved and reported.
Settings that change host mappings or the isolation boundary require
`sandbox down` before the next `up`. `sandbox up` has a four-hour
launch-to-terminal-ready timeout by default. A positive `--timeout DURATION`
replaces it for one run, while caller cancellation can still stop the operation
sooner.

## Supported stacks

Start with the one stack that matches the project. Repeat `--stack` only to combine
compatible entries. The exclusive `all` selection installs every generic stack
and is intended for exhaustive environments rather than the usual first run.

<details>
<summary><strong>Complete built-in stack catalog</strong></summary>

| Selection | Guest tooling |
| --- | --- |
| `all` | Every generic built-in: Android, Audio, Bun, Cargo Nextest, C/C++, .NET, Go, HyperFrames, Java, Just, Node/Playwright, NSIS, Playwright CLI, Python AI with current stable Python and uv, Rust/MSVC, TradingView, and Zig; checkout-specific Handy and Herdr remain separate |
| `android` | Current Android SDK command-line tools, Platform Tools/ADB, and the shared current stable Microsoft OpenJDK stack |
| `audio` | REAPER plus AudioGridder Server and clients, with production VST execution inside the Sandbox |
| `cpp` | C and C++ with current stable Visual Studio Build Tools, Windows 11 SDK, and CMake |
| `dotnet` | Current stable .NET SDK family |
| `go` | Go |
| `hyperframes` | Node.js 22+, full FFmpeg/FFprobe, managed Chrome Headless Shell, and manually activated HyperFrames skills for OpenCode |
| `java` | Current stable Microsoft OpenJDK family |
| `node` | Latest stable Node.js, Playwright, and Chromium |
| `nsis` | NSIS compiler for building Windows installers |
| `playwright-cli` | Playwright CLI without a bundled browser |
| `python` | Latest stable Python |
| `python-ai` | Current stable Python and uv for CPU inference, notebooks, and API-based projects |
| `rust` | Rust with MSVC Build Tools |
| `tradingview` | TradingView Desktop and TVControl; host login transfer requires `credentialSync.tradingView` |
| `zig` | Zig |

Project profiles may also call direct Bun, Cargo Nextest, Just, and uv helpers.
The `all` expansion uses the Python AI composition as its single Python and uv
owner, avoiding redundant standalone calls.
Omitted external-tool versions resolve to the current official stable release at
provisioning time. Explicit project versions remain exact and never fall back.

</details>

<details>
<summary><strong>Checkout-specific Handy and Herdr shortcuts</strong></summary>

These repository-specific shortcuts remain outside `all`:

| Shortcut | Intended setup |
| --- | --- |
| `handy` | The current Handy Windows checkout, including Bun, Rust/MSVC, CMake, Vulkan SDK, and WebView2 |
| `herdr` | Herdr and Herdr Extended checkouts, including Python, Rust/MSVC, Zig, Bun, Cargo Nextest, Just, and Git for Windows `sh` |

Dependencies and application commands remain project-owned. `sandbox plan`
expands each composition without executing the profile.
If custom project provisioning fails, the error names the workspace and its
`.herdr-sandbox\provision.ps1` profile before preserving the original cause.

</details>

## Direct Windows setup (development candidate)

`herdr-workstation_setup.exe` prepares the current computer instead of launching
Windows Sandbox. Windows 11 x64 is recommended; the native runtime requires
Windows x64 build 19041 or newer and Windows PowerShell 5.1. Run it elevated as
the Windows user who will use the tools. Elevating with a different administrator
account configures that account, not the signed-in user's profile.

This is a local setup program for targets without SSH, not another background
service. It uses the same provisioning and configuration owners as the Sandbox
path. Installed tools retain their normal uninstallers.

### Create, build and test an installation

Use the installed Sandbox application under the user whose configuration you want
to capture. Review the existing selection with `sandbox config` and `sandbox plan`,
then create a named installation:

```powershell
sandbox workstation create MeinPC
sandbox workstation build MeinPC
```

`create` saves a private snapshot. `build` consumes that snapshot, not later changes
to the source computer. No source checkout, Go toolchain or release tag is needed.
The build computer needs the NSIS compiler, available through the `nsis` Sandbox
stack or `winget install --id NSIS.NSIS --exact --source winget`. The application
does not silently install a compiler on the host.

The resulting private installer is
`%LOCALAPPDATA%\Herdr Installations\MeinPC\herdr-workstation_setup.exe`, with its
matching `herdr-workstation_setup.data.zip`, JSON provenance and saved `profile.json`.
The data companion carries the prepared dependencies without recompression;
large selections exceed NSIS's 2-GiB single-executable limit. Each name has one
current installer. These saved installations survive ordinary Sandbox cleanup and
application uninstall. Creating an existing name never overwrites it; use a new
name for a new snapshot. A rebuild updates only the verified owned artifact.

On the Windows host, test that exact built installation:

```powershell
sandbox workstation test MeinPC
```

The test requires no existing Sandbox. It never closes a running guest for you;
save its work before separately choosing `sandbox down`. It bootstraps only SSH,
runs the personal installer and independently checks its results. After success,
use `sandbox attach` in a real terminal. Building inside a guest is supported, but
starting a nested Sandbox is not. Before discarding a build guest, copy its private
installer, data ZIP and matching JSON provenance to persistent host storage. Test that set on
the host with `sandbox workstation test --installer "C:\path\herdr-workstation_setup.exe"`.
No separate profile is needed for this copied-installer path.

Copy the private EXE and matching data ZIP together to a local directory on
the new computer, then run the EXE. JSON provenance is only for development and
Sandbox testing, not installation. Use NTFS or exFAT storage for data files larger
than 4 GiB. No separate profile, source-computer connection or SSH is required on
the target. For unattended installation:

```powershell
(Start-Process .\herdr-workstation_setup.exe -ArgumentList '/S' -Wait -PassThru).ExitCode
```

**Do not publish this personal installer.** Supported selected settings include
Herdr, OpenCode, Claude Code, Codex, Copilot, Pi, shared agent skills, GitHub CLI,
Zed, Windows Terminal, Nushell, Starship and Git. Referenced skill scripts/assets
and tracked supporting files from agent configuration repositories are included,
without their Git metadata. Supported authentication follows the same independent
`credentialSync` selections and provider exporters as normal provisioning. The
private installer can grant access to those accounts. SSH private keys, project
trees and Git history are not captured. Shared target transformations adapt shell
paths and starting directories; source file hashes alone are not usability checks.

The development sidecar records the profile digest and file count; named builds identify their
source as a saved installation, not a new live capture. Creating an installation
inside a guest captures that guest's accessible settings, not an unseen complete
host configuration. Create a new named installation
on the source computer, then build it to capture later changes. Build preparation
resolves and verifies the selected software inputs through the shared cache owners.
The installer reads the data companion directly during extraction, without a
whole-archive hash prepass or an intermediate ZIP copy, rather than downloading
those packages again. Unsupported or expired authentication and licences remain explicit
provider boundaries; copied data is not a guarantee of a successful account login.

### Completion, failures and resume

Every independent selected step is attempted. Failed prerequisites block only
their dependants, not unrelated tools. Each step runs in a bounded process tree;
the overall safety deadline covers the complete selected plan. Integrity failure
never activates a component. Explicit cancellation can still interrupt setup.

The final HTML/JSON report lives below
`%ProgramData%\herdr-workstation\<Windows-user-SID>`. It distinguishes successful,
retained, failed, unavailable, blocked and interrupted/pending work. An incomplete
run returns nonzero and is not presented as a fully successful setup. `setup.log`
beside the report records installer output across timestamped attempts; private
credential diagnostics are withheld rather than written into that log.

Run the installer again to resume. Protected setup state retains its embedded
configuration snapshot. `/REFRESH` deliberately repeats completed work. The shared
configuration application owns selected target transformations. Sandbox-only
security changes, audio disabling, SSH setup, firewall rules and the OpenCode
Sandbox allow-all policy are not applied. Existing Herdr is retained without an
automatic update or live-session restart.

Advanced automation can select a distinct protected control-state directory with
`/ROOT=C:\ProgramData\<owned-directory>` (CLI: `--root`). This changes only setup
control state; it does not isolate installed Windows applications or duplicate the
shared verified download cache.

For developers only, the canonical source-build candidate is produced with
`go run ./cmd/task package-workstation v0.0.28` at
`build/dist/herdr-workstation_setup.exe`, with required data ZIP and provenance
JSON beside it. `--profile FILE` builds an existing private snapshot explicitly.
This target is separate from `herdr-sandbox_setup.exe`; neither package task
removes the other product's canonical candidate. No public workstation release
is implied by a local development build. This task delegates to the same runtime
builder used by `sandbox workstation build`; it is not the product workflow.

<details>
<summary><strong>Test the workstation installer in a fresh Sandbox</strong></summary>

On the Windows host, use the current Sandbox CLI and keep the workstation
installer's matching `.json` sidecar beside it:

```powershell
sandbox up --provisioning installer --installer "C:\path\herdr-workstation_setup.exe" --no-attach
```

This is an alternative provisioning path, not an installation on top of a normal
development guest. It refuses any existing Sandbox and never closes it for you.
Save your work before separately choosing to close a guest. From a clean source
checkout with its matching built candidate, the equivalent host gate is:

```powershell
go run ./cmd/task native-installer-sandbox
```

Only OpenSSH and inbox PowerShell 5.1 run before the exact NSIS installer. Its
embedded package/stack selection and personal settings are applied directly; no
current host profile replaces the candidate's captured settings. Dedicated credentials,
Git history, arbitrary project/user script effects, Tailscale/remote setup and
normal Sandbox configuration policies are excluded. A local `ttsBundle` selection
is rejected because the native installer cannot reproduce it.

Independent checks validate installed effects and settings hashes. The command
prints each result and preserves native reports in the guest. It never runs normal
provisioning to conceal a failure. Host and installed guest Herdr must match before
the server/workspaces become ready; a mismatch is reported without replacement.
After successful installer checks, the test Sandbox switches SSH to the inbox
`cmd.exe` test transport shell. Normal Sandbox provisioning retains PowerShell 7;
your interactive shell inside Herdr is unchanged. The workstation installer itself
does not configure SSH.
Then use `sandbox attach` or `herdr --remote sandbox --remote-keybindings server`
in a real terminal. Server keybindings are selected, so
custom commands run in the guest and their tools/scripts must exist there.

The outer default deadline is 49 hours; individual steps remain bounded and
`--timeout` can shorten the run. A receiver test in an already prepared guest does
not establish fresh-machine or interactive-attach acceptance.

</details>

## Security boundaries

See [`SECURITY.md`](SECURITY.md) for vulnerability reporting, the complete threat
model, and practical guidance for credential-free or externally network-restricted
use.

Guest processes have administrator access inside Windows Sandbox. Only select host folders deliberately, prefer read-only mounts, and treat every credential copied into the network-enabled guest as accessible to its workloads.

- Writable host access is limited to selected projects, explicit writable mounts,
  the optional worktree and shared model roots, cache, and run status.
- The host home root, general AppData, unselected repositories, and private SSH or
  GPG keys are never mapped.
- Approved portable credentials travel only over verified SSH and never enter
  persistent run input or logs. Machine-bound credentials stay on the host.
- Downloads and cache hits are checked against package identity, versions, hashes,
  signatures, or metadata as applicable.
- Lifecycle commands revalidate process and path ownership before attachment or
  cleanup. Uncertain state is preserved.
- The disposable guest profile reduces some Windows protections and is not a
  hardened production workstation.

## Troubleshooting

Start with `sandbox status`; it reports the guest and next action without changing
state or cleaning stale data. Use `sandbox clean` for explicit inactive-run cleanup.

| Symptom | Action |
| --- | --- |
| Windows Sandbox is unavailable | Enable `Containers-DisposableClientVM` from elevated Windows PowerShell, restart Windows, and confirm hardware virtualization is enabled. |
| `up` refuses an existing Sandbox | Run `sandbox status` and follow its next action. Use `down` only when it identifies the app-owned guest. |
| Automatic attach is unavailable in a headless process | Run `sandbox up --no-attach`, then use `sandbox attach` from a real terminal. |
| `ssh sandbox` no longer connects | Run `sandbox status`. If the guest is gone, run `sandbox up` to create a verified target. |
| Legacy global Base is refused | Preserve `%APPDATA%\herdr-sandbox\base.ps1`, move only deliberate additions to `user.ps1`/config/project ownership, archive the legacy file under a non-reserved name, and retry. |
| Host configuration pull fails | Resolve the named repository's local state, upstream, authentication, network, or timeout problem, or disable the relevant automatic hook. |
| Guest Herdr provisioning fails | Update Herdr Extended, confirm host `ssh.exe` and `ssh sandbox`, then inspect the failed phase with `sandbox status`. |
| A profile calls `Install-NushellStack` | Remove that call. Nushell is mandatory Base tooling; select an exact version through `wingetPackages.versions` instead. |
| Project provisioning fails | Correct the named profile, then rerun `sandbox up` for incomplete initial setup or `sandbox refresh` for a later update. Successful unchanged steps are retained; free-form profiles remain indivisible. Keep the Sandbox open. |
| Supertonic CPU runtime is unavailable | The Sandbox and rendering remain ready; TTS stays deactivated. Correct the fault, then resume initial setup with `sandbox up` or retry a later update with `sandbox refresh`. Refresh also adopts changed configuration, TTS selections or Herdr runtime; it does not clear caches or force dependency reinstallation. |
| Minimal bootstrap fails before SSH | Use the retry command shown in the existing Sandbox console, then rerun `sandbox up` on the host. |
| Initial provisioning is slow | The first run downloads selected toolchains; C/C++, Rust/MSVC, and Handy also prepare a Visual Studio layout. Later runs reuse the cache. |

<details>
<summary><strong>Audio, remote access, and Tailscale troubleshooting</strong></summary>

| Symptom | Action |
| --- | --- |
| Audio or microphone is unavailable | Set `audio` or `audioInput` to `true`, run `sandbox down`, then start a fresh guest. |
| The host AudioGridder client does not find the Sandbox server | Start **AudioGridder Server** in the guest, use `<Guest IP>:0` from `sandbox status`, and confirm the VST was installed through guest project or user provisioning. |
| Remote access is not ready | Use `sandbox remote` to inspect saved and applied access, then `sandbox remote apply` after resolving any reported condition. Check tailnet access to TCP 22 and the printed username. With no guest, start one explicitly using `sandbox up`. |
| The remote SSH host key changed | Refuse the connection. The fingerprint must survive fresh Sandboxes for the same host user; inspect protected identity and Tailscale state rather than accepting an unexpected key. |
| Tailscale enrollment is pending or refused | Follow the browser link printed by `sandbox up`; complete any required device or Tailnet Lock approval. Check device key expiry if a previously working identity stops connecting. |

</details>

## Optional workflows

<details>
<summary><strong>Android wireless debugging</strong></summary>

Select `android` on the host and provision the guest:

```powershell
sandbox init --stack android
sandbox up
```

In a guest terminal, use the pairing and debugging endpoints shown by an Android
11 or newer device:

```powershell
adb pair <phone-ip>:<pairing-port>
adb connect <phone-ip>:<debugging-port>
adb devices -l
```

The two ports can differ. Pairing keys remain disposable guest state. Windows
Sandbox has no supported arbitrary USB passthrough, so use a host toolchain for
USB, `fastboot`, recovery, or restricted-network workflows.

</details>

<details>
<summary><strong>Playwright CLI with the guest Edge profile</strong></summary>

Select `playwright-cli`. The stack prepares Microsoft's official
[Playwright Extension](https://chromewebstore.google.com/detail/playwright-extension/mmlmfjhmonkocbjadbfplnigmagldckm)
for the existing Edge profile:

```powershell
sandbox init --stack playwright-cli
sandbox up
```

In the guest Edge profile, enable the extension and copy its displayed
`PLAYWRIGHT_MCP_EXTENSION_TOKEN=...` line. Open **Playwright browser access** from
the guest taskbar or Start menu, paste the line, and choose **Save**. Provisioning
never opens or waits for this dialog; closing it or leaving it empty changes
nothing, and manual browser approval remains available.

After saving, start the agent in a new PowerShell terminal tab so it receives the
token. Existing agents keep their previous environment. Attach automation to the
same guest Edge profile:

```powershell
playwright-cli.cmd -s=edge-main attach --extension=msedge
# Run Playwright CLI commands here.
playwright-cli.cmd -s=edge-main detach
```

A fresh Sandbox has a fresh Edge profile, so enabling the extension and pasting
its new token remain one-time steps in that guest. Do not create a second browser
or profile for this integration.

</details>

<details>
<summary><strong>AudioGridder VST server</strong></summary>

The `audio` stack runs VSTs inside Windows Sandbox while the normal host DAW uses
the AudioGridder client. Install the matching client release reported by
provisioning on the host, select the stack, and add desired VST installers to
project or user provisioning. Use
`C:\Program Files\VstPlugins` for VST2 and
`C:\Program Files\Common Files\VST3` for VST3.

After `sandbox up`, start **AudioGridder Server** in the guest and configure the
host client with `<Guest IP>:0` from `sandbox status`. Set global `"audio": true`
only when guest-local REAPER playback should be audible.

</details>

<details>
<summary><strong>SSH, Herdr remoting, and services over Tailscale</strong></summary>

Use the Sandbox like another machine in your existing tailnet, from any permitted
node. The SSH endpoint uses standard port 22, normal shells and remote commands,
including Herdr's own remoting and SSH TCP forwarding. No dedicated tag or manually
created Tailscale auth key is needed. Your existing tailnet policy still applies.

Prefer `sandbox remote` as described above. For optional manual
configuration, enable Tailscale and add only additional device public keys:

```json
{
  "tailscale": true,
  "remoteSSHAuthorizedKeys": [
    "ssh-ed25519 <device-public-key-base64> phone"
  ]
}
```

The host management public key is added automatically at every `up` with
`tailscale: true`, even without additional keys. At most seven additional keys
are accepted: Ed25519, RSA of at least 2048 bits, and ECDSA nistp256/384/521.
Apply the deliberately saved selection with `sandbox remote apply`. A ready
tailnet guest receives the keys without a restart. With no guest, the selection
remains saved for initial startup:

```powershell
sandbox up
```

On first use, the Tailscale sign-in link opens in your default browser and remains
printed if you need to open it manually. Authorize the Sandbox in your existing
tailnet. Startup waits up to eight minutes. Later starts restore
the protected Sandbox identity automatically. The host keeps its separate identity.
For unattended starts over the long term, disable key expiry for this particular
Sandbox device in the Tailscale admin console. Device approval, Tailnet Lock,
revocation and expired keys still require the appropriate account action.

Run `sandbox remote` on the host for compact connection commands and the SSH
host-key fingerprint; add `--qr` for a URI-only QR. Verify the fingerprint on first
connection.
Retained refreshes verify the live Tailscale identity without stopping its service.
Private recovery state is captured at initial setup and explicit shutdown, not
every refresh. After an unexpected guest loss, the saved snapshot may be older.
For example, from another authorized node (replace the example DNS name):

```powershell
ssh WDAGUtilityAccount@herdr-sandbox.example.ts.net
herdr machine add WDAGUtilityAccount@herdr-sandbox.example.ts.net
ssh -N -L 8080:localhost:8080 WDAGUtilityAccount@herdr-sandbox.example.ts.net
```

The last command makes a Sandbox service on port 8080 reachable at
`localhost:8080` on your client. Other service ports work the same way. Direct
access through the Tailscale IP additionally needs the service to listen there
and a targeted Windows Firewall rule; startup does not open all ports.
Private client keys stay on their originating devices. The management SSH
connection remains isolated on the guest's management address.

</details>

<details>
<summary><strong>HyperFrames activation and shared models</strong></summary>

The HyperFrames stack resolves the latest stable CLI and full FFmpeg release
when the profile does not request versions. Provisioning runs HyperFrames doctor,
checks its managed browser, stages the current skills outside normal agent discovery,
and proves a software H.264 encode with `libx264`. From the intended project
directory, start one HyperFrames-enabled OpenCode session with:

```powershell
hyperframes-opencode
```

Ordinary `opencode` sessions do not load the HyperFrames skill metadata. Browser
GPU acceleration and FFmpeg hardware encoding are separate; the Sandbox profile
does not claim a hardware encoder.

To persist AI models, create one shared model folder and set `modelsDirectory`
to its absolute host path. Herdr Sandbox maps it read/write at `C:\Models`, where
guest tools can download models. HyperFrames TTS uses Supertonic 3 by default,
with original ONNX models, CPU inference, 16 threads, 10 denoising steps, sequential
chunks of at most 300 characters, and no batching. The built-in voices are M1-M5
and F1-F5. The direct CLI defaults to German and M1:

```powershell
tts.ps1 --text "Dies ist eine maschinell erzeugte Sprachaufnahme." --voice M1 --output narration.wav
```

For HyperFrames requests, set `lang` to `de` and select the desired voice. Speech
is machine-generated and must be disclosed as such; the model's OpenRAIL-M license
and use restrictions apply. VoxCPM2 remains available via `--provider voxcpm2`,
including its narrator reference, `--voice` WAV, and `--design` choices.

A local bundle that includes Qwen3 also enables `--provider qwen3`. Supertonic/M1
remains the default; Qwen uses Ryan unless `--voice` selects another preset:

```powershell
tts.ps1 --provider qwen3 --voice ryan --lang de --text "Dies ist ein Sprachtest." --output qwen.wav
```

This private evaluation option uses standalone `qwen3-tts.cpp` with a Q8_0
CustomVoice model and an F16 vocoder, not llama.cpp or ONNX and not all-INT8.
Its runtime redistribution rights are unconfirmed, so the engine bundle remains
local-only. Selecting Qwen never changes the default or silently substitutes it
when Supertonic is unavailable.

Until a public engine release includes Supertonic, select the verified local bundle
explicitly in the host `config.json`:

```json
{
  "modelsDirectory": "D:\\Models",
  "ttsBundle": "D:\\TTS\\hyperframes-voxcpm2-local-windows-x64.zip"
}
```

Keep its adjacent `.sha256` file. An empty `ttsBundle` selects the latest stable
[`hyperframes-voxcpm2`](https://github.com/hdosys/hyperframes-voxcpm2/releases/latest)
release, which must contain the same Supertonic contract. Invalid local input never
falls back to a download. Provisioning installs the bundle's hash-locked Python
dependencies in a dedicated guest environment and verifies the model files before
activation. Models persist in the shared root, including roughly 5 GB for the
selectable VoxCPM2 engine and 400 MB for Supertonic. Neither engine uses Sandbox
vGPU or Vulkan. Empty `modelsDirectory` disables this integration.

</details>

## Development

The repository uses one Go task runner for formatting, tests, stable builds, real
Windows Sandbox checks, and release packaging.

Local packaging writes one installer to `build\dist\herdr-sandbox_setup.exe`
with `herdr-sandbox_setup.json` beside it as provenance for later acceptance.
Release packaging produces the versioned installer and portable ZIP instead.
See [`ARCHITECTURE.md`](ARCHITECTURE.md) for the full verification architecture.

<details>
<summary><strong>Verification and packaging command reference</strong></summary>

```powershell
go run ./cmd/task verify
go run ./cmd/task verify-integration
go run ./cmd/task package v0.0.RELEASE_ID
go run ./cmd/task release VERSION
go run ./cmd/task provisioning-preflight
go run ./cmd/task native-current-sandbox
go run ./cmd/task native-current-sandbox --stack NAME
go run ./cmd/task package-current-sandbox v0.0.RELEASE_ID
go run ./cmd/task native-all-stacks
```

- `verify` is the fast local check: formatting, Go modernization, Staticcheck,
  nilness analysis, PowerShell parsing, focused tests and `go vet`. It does not
  rebuild. Use `build` for a CLI binary or `package` for an installer.
- `verify-integration` adds external PowerShell and Git behavior for nightly or
  explicitly requested assurance.
- `package VERSION` requires clean committed source and builds only the canonical
  local installer plus its provenance sidecar. Its output is explicitly unverified;
  the full current-guest gate below must pass before installer handoff.
  `package VERSION --release`
  builds the public versioned installer and ZIP pair for release automation.
- `release VERSION` accepts only a clean committed checkout contained in its
  configured upstream. It validates the matching changelog section, confirms the
  source commit stays unchanged and the tag is unused, then creates and pushes
  the annotated tag consumed by release automation. Run it only after accepting
  the installer and a freshly provisioned Sandbox; it does not rerun tests,
  installation, or provisioning. `VERSION` has the form `v0.0.RELEASE_ID`.
- `provisioning-preflight` checks production provisioning parsers plus available
  Java, Android, and Visual Studio inputs in the active Sandbox before a slower
  native or installed-candidate run. It does not install or update tools.
- Run `native-current-sandbox` **from the repository inside the running Sandbox**,
  not on the host, with clean source and the matching canonical installer plus
  JSON sidecar from `package`. Its result identifies that installer's SHA-256 and
  source revision; changed inputs invalidate acceptance. A guest terminal or the
  existing verified SSH connection can run it without an independent agent session.
  Only a successful full run emits the provisioning-verified installer result.
  Without arguments it
  replays Base and the canonical `all`
  stack selection plus the project-specific compositions, then checks the
  REAPER-to-AudioGridder connection. Add `--stack NAME` to check one existing
  `sandbox init` selection using the real package installers and capability
  checks, without replaying desktop/shell setup or unrelated stacks. Both paths
  preserve the running Sandbox, SSH and Herdr processes. The focused path needs
  the existing guest, network/package access and at least 4 GiB free; run one
  provisioning check at a time. It retains installed tools and removes temporary
  test inputs. `--stack all` is narrower than the no-argument full gate, because
  it omits Base, the extra project compositions and the audio connection smoke.
  Production checks rerun without completion checkpoints, but can reuse verified
  installed tools and caches. This is not a clean-install or every-feature claim:
  authenticated workflows, physical devices, interactive attach and installer
  lifecycle remain separate. Optional model checks require the existing
  `HERDR_SANDBOX_CURRENT_NATIVE_MODELS=C:\Models` input and prepared models.
  It does not replace a final fresh-Sandbox check of first setup.
- `package-current-sandbox` covers fresh install, same-version repair, a
  current-layout immediate-predecessor upgrade, installed-payload provisioning,
  configuration and development-environment preservation, and quiet uninstall
  cleanup. It reuses the existing canonical installer and its original build
  identity, building only the distinct predecessor fixture. Keep the JSON sidecar
  with the installer. Missing or stale evidence requires a new `package` run.
- `native-all-stacks` provisions a fresh real Windows Sandbox and exercises the
  complete toolchain, managed SSH, REAPER-to-AudioGridder connection, and a real
  NSIS compile without installing a release candidate.

</details>

## Documentation

- Stable user-visible behavior: [`PRODUCT.md`](PRODUCT.md)
- Technical boundaries: [`ARCHITECTURE.md`](ARCHITECTURE.md)
- Security policy and threat model: [`SECURITY.md`](SECURITY.md)
- User-visible release history: [`CHANGELOG.md`](CHANGELOG.md)
- Open work: [`BACKLOG.md`](BACKLOG.md)

## License

`herdr-sandbox` is licensed under the [Apache License, Version 2.0](LICENSE). The
same file retains the BSD notice for the bundled `rsc.io/qr` component.
