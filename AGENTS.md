# herdr-sandbox repository overlay

The global OpenCode working agreement owns reusable personal workflow. This file
owns only herdr-sandbox product, architecture, native-boundary, provisioning, and
verification rules; it overrides global defaults where they differ. Do not copy
the global workflow or recreate project `.opencode/` configuration.

## Canonical owners and precedence

- Code and tests own detailed implementation behavior.
- `README.md` owns practical public onboarding plus a portfolio-facing overview
  of product value, engineering decisions, and verification; detailed behavior
  and design remain canonical in the owners below.
- Before committing README changes, run one public-audience pass. Keep only copy
  that helps a reader act, understand user value, or assess the engineering;
  verification assignments, backlog status, and agent-process history stay in
  their canonical owners.
- `PRODUCT.md` owns stable user-visible CLI behavior, terminology, and acceptance
  outcomes.
- `ARCHITECTURE.md` owns technical boundaries, state, external integrations, and
  verification architecture.
- `SECURITY.md` owns the public threat model, supported security-reporting path,
  accepted security trade-offs, and release-verification guidance.
- `CHANGELOG.md` owns concise user-visible changes not yet or already grouped by
  release; GitHub Releases retain exact published artifact notes.
- `BACKLOG.md` owns open product work.
- `AGENT_IMPROVEMENTS.md` owns evidence-backed repository-specific agent, tooling,
  and test improvements.
- `.agent/sessions/<session-id>/` owns ignored task-local `TASK.md`, `STATE.md`, and
  `LOG.md` for long work.
- `.agent/deferred-verification/` owns ignored, workspace-persistent pending,
  running, completed, and blocked verifier assignments.

Do not invent another active memory owner or carry product facts/task history from
another repository into these files. After system/current-user instructions,
local precedence is this file, `PRODUCT.md`, `ARCHITECTURE.md`, active session
state, then `BACKLOG.md`.

Route durable decisions to exactly one owner above. Cross-project workflow belongs
in the global OpenCode configuration, not this repository.

## Repository and session boundaries

- Treat this directory as the repository root and work on `main`; stop for
  direction on another branch.
- Do not read or modify `reference/` or `references/` unless the user names the
  exact path.
- Never commit `.agent/`, generated run workspaces, logs, binaries, credentials,
  private keys/tokens, or local runtime state.
- Before each installer test, check free capacity on the host and target volumes.
  After a terminal test or superseding a candidate, remove its unneeded task-owned
  run copies on both systems, including large data archives and extraction trees.
  Keep concise required evidence, the current canonical artifact and useful verified
  shared caches. Confirm process termination and exact ownership first; do not
  delete active run mappings, installed tool locations, user data or uncertain
  outputs, and never use cleanup as authority to close a ready Sandbox. Do not
  accumulate obsolete runs until a volume is full or the user has to clean it.
- Long/resumable work uses one `.agent/sessions/<session-id>/` unless
  `OPENCODE_SESSION_DIR` or `AGENT_SESSION_DIR` selects it. Never create root
  `TASK.md`, `STATE.md`, or `LOG.md`; never write another session's directory.

## Product and implementation invariants

- This project currently has no backward-compatibility contract. Do not add or
  retain legacy formats, layouts, versions, migrations, shims, aliases, fallback
  paths, cleanup bridges, or dual behavior. A future exception requires an
  explicit current-user decision and a matching canonical product or architecture
  contract in the same milestone; historical releases alone never authorize it.
- Post-install version strings and duplicated package or file metadata are
  diagnostic only. Warn on missing or mismatched version read-back and continue
  when installation plus the required command or capability succeeded. Keep
  payload integrity, publisher identity, safe paths, process exit status, and real
  capability failures terminal.
- Agent-invoked host console subprocesses must not create visible console windows.
  Capture output/exit status through a hidden process-tree console inherited by
  descendants; a consoleless parent is insufficient for toolchains that spawn
  console grandchildren.
- Agent-invoked noninteractive guest console processes use hidden-window options,
  including Windows PowerShell 5.1 `-WindowStyle Hidden`. Only a real interactive
  terminal check and the product-required visible Sandbox bootstrap console may be
  visible.
- Hidden-window behavior belongs to the launched process path, not a user-managed
  setting or alternate mode.
- Keep a ready app-owned Sandbox alive while iterating on provisioning or shell
  integration. Exercise changed deployment paths idempotently in that guest;
  replace it only for final reproducibility or when the isolation boundary changes.
  Preserve a ready guest for user-observed UI acceptance before replacement.
- Treat every ready Sandbox as active production state. Never close, restart, or
  replace it without explicit approval from the current user; report or defer a
  fresh-native gate instead of consuming that instance.
- Executable wiring belongs under `cmd/`, testable behavior under `internal/`, and
  recurring repository automation under `cmd/task`.
- Start standard-library-only; prefer pure Go and avoid CGO/helper runtimes unless
  the required capability demands them.
- Use `context.Context` for subprocesses/long operations, propagate cancellation,
  and wrap errors with `%w` at responsibility boundaries.
- Use the standard `flag` package until real CLI complexity justifies a framework.
- Native/external process invocation must be explicit, bounded, and diagnosable;
  never silently switch executable, endpoint, credential, or compatibility path.
- Installer behavior is frozen at the app-local lifecycle contract. Continue
  rebuilding the unchanged canonical installer for production changes, but do not
  modify `packaging/windows/installer.nsi` or its lifecycle behavior unless the
  current user explicitly requests an installer change.
- Runtime lifecycle coordination remains app-local. Never broaden it into one
  machine-global product mutex; independently owned future Sandbox instances must
  remain able to run concurrently.

## Host/guest tool boundaries

### Rust stays off the host

- Never install or invoke host `rustup`, `rustc`, `cargo`, or `just` recipes that
  execute Rust. Host checkouts are source-inspection/patch-preparation only.
- The proven Windows Sandbox/Herdr boundary may install and run the pinned Rust
  toolchain inside the isolated guest through this repository's provisioning path.
- GitHub Actions owns release artifacts and is the fallback when guest provisioning
  is unavailable; host Rust is never a substitute.

### Provisioning is Windows PowerShell 5.1 only

- All repository-owned Windows/guest scripts use PowerShell; do not add or generate
  `.cmd`/`.bat` files. `cmd/task` is Go source, not permission for CMD scripts.
- PowerShell isolation smokes set `$ErrorActionPreference = 'Stop'` before setup
  and use purpose-specific variable names that do not collide case-insensitively
  with automatic variables such as `$HOME`.
- Windows PowerShell 5.1 exclusively owns bootstrap, Base, project/stack scripts,
  configuration sync, parser adapters, and verification.
- Installed PowerShell 7 is interactive guest tooling only and provisioning must
  never invoke `pwsh.exe`.
- Prefer direct Go process execution for application behavior and PowerShell for
  Windows-specific orchestration; do not add Makefiles or alternate shell task
  systems.

## Sandbox and security boundaries

- Keep host mappings narrow. Bootstrap/provisioning input is read-only; only the
  explicit per-run status directory, app-owned package/tool cache, shared models
  root, project roots, worktree root, and explicitly configured named folder
  mounts may be guest-writable. The models root maps only to `C:\Models`; folder
  mounts require an exact read-only selection and remain outside workspace state.
- Never map host home/app data, credentials, private SSH keys, or a parent broader
  than the exact project or generic folder root selected by the user.
- For managed Sandbox transport, approved coding-agent config/authentication is
  streamed over verified SSH and never staged in host run mappings. The private
  local installer is the explicitly authorized alternative transport described in
  `PRODUCT.md` and `SECURITY.md`; its target has no SSH requirement. Reuse the same
  selected exporters and target transformations. Never log or commit credential
  payloads or add machine-bound keyring scraping.
- Only the host SSH public key may enter the guest. Private keys remain on host.
- After the current user explicitly requests a lifecycle action that closes or
  replaces a ready guest, the product may force-terminate only the exact
  revalidated app-owned Sandbox client/process tree after preserving terminal
  status. This avoids Windows Sandbox confirmation prompts without granting an
  agent authority to consume a ready guest on its own. Never extend this permission
  to unrelated processes, VMs, evidence/cache, or user data.
- Network, firewall, SSH, package installation, and tunnel behavior require native
  evidence. Use stable `build/bin/` executable paths; do not switch to random
  `go run` binaries after approval.
- Herdr/TUI attach success requires a real interactive terminal with console-backed
  stdin/stdout/stderr. Redirected rejection, captured ANSI bytes, blank terminals,
  or a live process chain are not success.

## Verification

Protecting the user's time is the highest workflow priority. Optimize for a
verified usable Sandbox, not an early installer handoff. Never use the user's
manual provisioning as the first correctness check. Make proportionate decisions
under `PRODUCT.md`'s provisioning priority instead of inventing unavailable
validation prerequisites or asking the user to resolve routine engineering trade-offs.

Use repository-owned tasks and the smallest ladder covering the change:

For provisioning changes, the agent must run the affected real production path
inside the already running Windows Sandbox before claiming acceptance. This
includes embedded patches, downloaded-input interpretation, package selection,
snapshot assembly, and process invocation, not only edits to `provisioning/`.
Identify the affected production path before editing and use
`go run ./cmd/task native-current-sandbox --stack NAME` with an existing init
selection, or the full task below for shared Base/orchestration changes.
This is part of the authorized fix, not an optional user-operated follow-up. The
task rejects host execution; run it from the guest checkout. An existing verified
SSH connection may launch the command there, but neither host mocks nor a host
provisioner substitute for guest evidence. Preserve the ready guest and its SSH
and Herdr processes. Never start a nested or replacement Sandbox to satisfy this
gate. If no guest is accessible, report native acceptance as blocked, not passed.

Run the gate against the final production-relevant source revision. Verify that
the guest checkout contains that revision and no different production changes;
an installed older payload or a passing earlier revision does not certify the
candidate. A later relevant edit invalidates only the affected evidence and
requires that path to run again. Build, parser, unit-test and patch-application
success alone never establish provisioning acceptance. Do not hand required
native verification back to the user as the next action.

Every newly delivered canonical Sandbox installer requires full current-guest
provisioning acceptance, including ordinary application changes, not just edits
to provisioning scripts. This repository overrides artifact-first handoff:
build the candidate internally, then complete
`go run ./cmd/task native-current-sandbox` without `--stack` before giving the
user an installer path, download link, or instruction to test it. A build alone
is explicitly unverified, not user-testable delivery. The builder owns this gate
in the current task. Run it directly in the guest or through the existing verified
SSH connection; `HERDR_ENV`, another agent, or an independent Herdr session is
not a prerequisite. Independent execution may use the existing asynchronous
result contract, but acceptance remains pending until its exact installer SHA-256
and source revision are reconciled. A focused stack check, build, successful retry,
retained completion marker or older passing candidate never replaces the full gate.
Missing access or conflicting provisioning stops delivery, not verification scope.
Do not hand the required check to the user or a deferred/nightly queue.

Use a clean frozen checkout with the matching canonical installer and sidecar.
The full task validates their source and digest before and after execution and
reports revision-bound acceptance. Only one provisioning check may mutate the
current guest at a time; worktrees do not isolate installed tools or machine state.
The executing owner preserves SSH, Herdr and the ready guest, diagnoses and fixes
demonstrated in-scope failures through the normal delivery path, and reports one
terminal result. Relevant fixes require a replacement
installer and affected acceptance on its source. A later successful attempt alone
does not establish the original failure's cause. Keep failure evidence and state
any still-unknown cause explicitly. Fresh-empty-guest reproduction and installed
installer lifecycle checks remain separate explicitly authorized boundaries.

Native tests must exercise the changed production inputs and capability checks,
not only an already-patched or completed installation. For a demonstrated fresh
versus retained environment difference, add the smallest isolated regression at
the existing test owner and prove rejection of the old behavior. Keep the guest's
real configuration intact; test-specific process environment and disposable inputs
may model the relevant default without reinstalling unrelated tools. A passing
retry never replaces this causal regression evidence.

When responding to an incomplete real setup, inspect its existing status first.
After the affected guest-local check, use the existing bounded
`sandbox up --no-attach --timeout DURATION` recovery on the host to verify the
actual selected setup, without closing the guest. Report these as distinct
results: the stack gate executes production code without completed-step reuse;
`up` validates the selected retained setup while preserving unchanged completed
steps. Neither proves a fresh installation on an empty guest. State the tested
source revision, command, outcome and any untested boundary in the final result.
Do not claim the original cause was fixed merely because a repeat run passed.

Keep targeted checks generic: reuse the initializer's stack selection, production
plans, libraries and capability checks. Do not add per-stack flags, a second
installer, copied stack catalogs or success based only on retained completion
markers. New stacks must participate through the canonical selection owner.
Short deterministic regressions for discovered parsing/process failures belong
in the fast gate when they can run without installation or network access.

1. Focused pure tests for parsing, rendering, status, and quoting.
2. `go run ./cmd/task fmt`, the fast product-focused `go run ./cmd/task test`, and
   applicable Windows PowerShell 5.1 syntax checks.
3. `go run ./cmd/task build` and the stable CLI under `build/bin` when binary
   behavior changed.
4. `go run ./cmd/task provisioning-preflight` for the bounded current-guest inputs
   and production parsers that can fail before expensive provisioning.
5. `go run ./cmd/task native-current-sandbox [--stack NAME]` for in-place real
   provisioning. Without selection it requires the current canonical installer,
   matching clean source and sidecar. A selected stack runs its production dependencies and capability
   checks without desktop/shell reconfiguration. Without selection, run Base/package/
   all-stack acceptance plus a task-owned REAPER-to-AudioGridder connection inside
   the active development Sandbox. It must never run bootstrap, reprovision SSH or
   Herdr, or change the existing SSH service, Herdr server, or remote-client bridge
   identities.
6. `go run ./cmd/task package-current-sandbox VERSION` for exact installer,
   registered identity, installed-payload provisioning, preservation, and quiet
   uninstall acceptance inside the active disposable Sandbox.
7. `go run ./cmd/task native-all-stacks` for the opt-in real Windows Sandbox +
   WinGet + all-stack + task-owned REAPER-to-AudioGridder connection + guest Herdr
   server + managed SSH smoke, followed by a real interactive remote-attach check
   when attach behavior changed.

`go run ./cmd/task verify` is the normal iteration gate covering formatting, a
clean Go modernization diff, pinned Staticcheck with all checks enabled, the
pinned Go nilness analyzer, one batched PowerShell parse, fast product tests,
and `go vet`. It does not rebuild or replace an existing artifact; `build` or
`package` owns compilation. It must remain within a five-minute hard
deadline and should normally finish within three minutes. The fast tests include
the bounded, isolated PowerShell 5.1 continuation and transport/profile checks;
their real script scopes and atomic state publication are normal iteration gates,
not deferred external-integration coverage. `go run ./cmd/task test-integration` and
`go run ./cmd/task verify-integration` own external PowerShell/Git execution and
the full nightly or explicitly requested assurance matrix. The full
`native-current-sandbox` gate is mandatory before installer handoff as specified
above; it is not a prerequisite of the internal `build` or `package` command.
The `package-current-sandbox` installed-lifecycle gate remains explicitly
requested only. Focused guest-local stack checks remain available for diagnosis,
without unrelated stacks or a complete reinstall as their prerequisites. Unit
tests do not replace native evidence.

`go run ./cmd/task provisioning-preflight` must finish within 45 seconds and runs
automatically before the full native and installed-candidate gates. A selected
stack instead checks guest identity/capacity and uses its own production parsers
and prerequisites, without requiring unrelated Visual Studio or audio inputs.
The full preflight checks only already available
current-guest inputs, production parsers, and the task-owned minimum free capacity
on the installation volume. The installed-candidate path revalidates it
immediately before that boundary. It never installs, updates, or replaces a tool
and does not replace installed or native
acceptance.

For installer work, `go run ./cmd/task package VERSION` owns the internal
candidate at `build/dist/herdr-sandbox_setup.exe` and its required
`build/dist/herdr-sandbox_setup.json` provenance sidecar; it is the only
routine local installable artifact. `go run ./cmd/task package VERSION --release`
is reserved for the exact versioned ZIP and installer release pair. Run the local
package task before native acceptance or `package-current-sandbox`. Report the
canonical installer path, content hash, source and completed provisioning evidence
only after the full current-guest gate passes. User testing is additional feedback,
not the first provisioning check. Never run `package-current-sandbox` from a dirty or
pre-commit checkout. Build the candidate from clean committed source, complete
the focused gates and push. The installed gate reuses that exact candidate and
its original identity, validates source and hashes, and builds only the distinct
immediate-predecessor fixture. Missing or stale evidence requires an explicit new
`package` run, not an automatic rebuild or a skip flag. Run exactly one
`package-current-sandbox VERSION` acceptance only when the current user explicitly
requests that installed-candidate gate. Release never invokes it. A later
production-relevant edit requires a new commit and candidate;
unchanged inputs never justify repeating the installed-candidate gate.

`go run ./cmd/task release VERSION` is intentionally mechanical. The current
user's release request confirms that the rebuilt installer and a freshly
provisioned Sandbox were already accepted. The command checks only the version,
matching changelog, clean pushed commit, unchanged source, and absent tag before
creating and pushing that tag. It never runs tests, provisioning, installation,
or a native gate. GitHub release automation packages and publishes the tag without
repeating those checks. Keep `native-current-sandbox` available as the explicit
in-place reprovisioning path when the user requests deployment evidence before
discarding a working guest.

For long-running GitHub Actions, check status no more than once every two minutes
and fetch detailed logs only after terminal failure. GitHub release artifacts do
not replace required local/guest evidence unless the boundary is blocked and
reported.

After submitting a WinGet community update, perform one post-submission status
read and report any remaining Microsoft-owned stages. Do not keep an interactive
watch open while those external checks run.
