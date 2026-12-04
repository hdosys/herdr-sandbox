package sandbox

import (
	"archive/zip"
	"bytes"
	"context"
	"crypto/sha256"
	_ "embed"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"time"
)

//go:embed assets/guest-provisioning.ps1
var guestProvisioningScript string

const (
	reprovisionResultSchema        = 5
	explorerRestartStatusSchema    = 1
	explorerRestartStatusPending   = "pending"
	explorerRestartStatusSucceeded = "succeeded"
	explorerRestartStatusFailed    = "failed"
	explorerRestartStatusTimeout   = 90 * time.Second
	maximumWSBSize                 = 1024 * 1024
)

type reprovisionResult struct {
	SchemaVersion           int      `json:"schemaVersion"`
	ArchiveSHA256           string   `json:"archiveSha256"`
	ProjectCount            int      `json:"projectCount"`
	ExplorerRestartPrepared bool     `json:"explorerRestartPrepared"`
	ExplorerRestartID       string   `json:"explorerRestartId"`
	ExplorerRestartTaskName string   `json:"explorerRestartTaskName"`
	Failures                []string `json:"failures"`
	OptionalFailures        []string `json:"optionalFailures"`
}

type developmentProvisioningError struct {
	failures             []string
	optional             []string
	tailscaleNotEnrolled bool
}

func (err *developmentProvisioningError) Error() string {
	details := make([]string, 0, len(err.failures)+len(err.optional))
	for _, failure := range err.failures {
		details = append(details, sanitizeTerminalText(failure, 4096))
	}
	for _, failure := range err.optional {
		details = append(details, "optional: "+sanitizeTerminalText(failure, 4096))
	}
	return fmt.Sprintf("development setup incomplete (failed steps: %d): %s", len(err.failures), strings.Join(details, "; "))
}

func writeDevelopmentIncompleteGuidance(output io.Writer, retry string) {
	fmt.Fprintln(output, "Sandbox is running. Attach now with `sandbox attach` to use Herdr.")
	fmt.Fprintln(output, "Development setup is incomplete. Already provisioned tools remain usable; features depending on failed or unfinished setup may be unavailable.")
	fmt.Fprintf(output, "Fix the reported failure, then run `%s`. Completed unchanged steps are preserved. Do not run `sandbox down`.\n", retry)
}

type explorerRestartStatus struct {
	SchemaVersion int    `json:"schemaVersion"`
	RestartID     string `json:"restartId"`
	TaskName      string `json:"taskName"`
	State         string `json:"state"`
	SessionID     int    `json:"sessionId"`
	StoppedPIDs   []int  `json:"stoppedPids"`
	StartedPIDs   []int  `json:"startedPids"`
	Message       string `json:"message"`
}

func provisionSession(ctx context.Context, options Options, plan runPlan, ready readyStatus, provisioning provisioningPlan, hostHerdr HostHerdr, tailscaleBootstrap tailscaleBootstrap) (connection Connection, resultErr error) {
	wasReady := ready.SchemaVersion != 0
	var developmentFailure *developmentProvisioningError
	recordFailure := func(role string, failure error) {
		if developmentFailure == nil {
			developmentFailure = &developmentProvisioningError{}
		}
		message := fmt.Sprintf("%s: %v", role, failure)
		developmentFailure.failures = append(developmentFailure.failures, message)
		fmt.Fprintf(options.Output, "Provisioning failed: %s. Independent work continues.\n", message)
	}
	provisioning.Mounts = plan.Mounts
	provisioning.Workspaces = plan.Workspaces
	fmt.Fprintf(options.Output, "Provisioning Sandbox run %s; matching installed tools will be reused...\n", plan.ID)
	kind, retry := operationKindReprovision, "sandbox refresh"
	if !wasReady || options.initialSetup {
		kind, retry = operationKindSetup, "sandbox up"
	}
	if len(options.Stacks) > 0 {
		// Use canonical labels, never interpolate unchecked CLI text into guidance.
		_, labels, err := normalizeProjectInitStacks(options.Stacks)
		if err != nil {
			return Connection{}, err
		}
		for _, label := range labels {
			retry += " --stack " + label
		}
	}
	operation, err := startSessionOperation(plan.RunDirectory, plan.ID, kind,
		"bootstrap", "Waiting for the SSH management connection.")
	if err != nil {
		return Connection{}, err
	}
	defer func() {
		state := operationStateSucceeded
		phase := "completed"
		message := "Provisioning and configuration verification succeeded."
		if developmentFailure != nil && len(developmentFailure.optional) > 0 {
			state = operationStateFailed
			phase = "optional-unavailable"
			message = "Sandbox ready; optional features unavailable: " + strings.Join(developmentFailure.optional, "; ") + ". Run " + retry + " to resume."
		}
		if resultErr != nil {
			state = operationFailureState(ctx, resultErr)
			phase = operation.Phase
			message = resultErr.Error()
		}
		if developmentFailure != nil && developmentFailure.tailscaleNotEnrolled {
			phase = "tailscale-not-enrolled"
			if state == operationStateSucceeded {
				state = operationStateFailed
			}
		}
		finished, finishErr := finishSessionOperation(plan.RunDirectory, operation, state, phase, message)
		if finishErr != nil {
			if resultErr == nil {
				connection = Connection{}
				resultErr = finishErr
			} else {
				resultErr = fmt.Errorf("%w; additionally publish retained operation outcome: %v", resultErr, finishErr)
			}
			return
		}
		operation = finished
		if resultErr != nil {
			if operation.Phase == "development-incomplete" {
				writeDevelopmentIncompleteGuidance(options.Output, retry)
			} else if operation.Phase == "bootstrap" {
				fmt.Fprintf(options.Output, "Sandbox preserved. If bootstrap failed, use its retry command in the guest console, then run `%s` again. Do not run `sandbox down`.\n", retry)
			} else {
				fmt.Fprintf(options.Output, "Sandbox preserved. Correct the reported error and run `%s` again; do not run `sandbox down`.\n", retry)
			}
		}
	}()
	updateOperation := func(phase, message string) error {
		updated, err := updateSessionOperation(plan.RunDirectory, operation, phase, message)
		if err != nil {
			return err
		}
		operation = updated
		return nil
	}

	connectable, err := waitForConnectable(ctx, plan.StatusDirectory, options.Output)
	if err != nil {
		return Connection{}, err
	}
	if wasReady && !sameConnectionIdentity(connectable, ready) {
		return Connection{}, errors.New("retained ready identity differs from the bootstrap SSH identity")
	}
	if err := updateOperation("connection-verification", "Verifying the existing SSH connection."); err != nil {
		return Connection{}, err
	}
	connection, err = writeRunConnection(plan, connectable, hostHerdr.commandPath)
	if err != nil {
		return Connection{}, err
	}
	if err := verifySSH(ctx, connection); err != nil {
		return Connection{}, err
	}
	if err := installRunConnectionAlias(plan.DataDirectory, connection); err != nil {
		return Connection{}, err
	}
	applySelectedRemoteKeys := func() error {
		if sameRemoteSSHAuthorizedKeys(plan.RemoteSSHAuthorizedKeys, provisioning.RemoteSSHAuthorizedKeys) {
			return nil
		}
		if err := updateOperation("remote-ssh-keys", "Applying configured device access without restarting the guest."); err != nil {
			return err
		}
		fmt.Fprintln(options.Output, "Applying and verifying changed remote SSH keys...")
		if err := applyRemoteKeysToRun(ctx, connection, plan.InputDirectory, provisioning.RemoteSSHAuthorizedKeys); err != nil {
			return fmt.Errorf("apply configured remote SSH keys; guest preserved: %w", err)
		}
		plan.RemoteSSHAuthorizedKeys = provisioning.RemoteSSHAuthorizedKeys
		return nil
	}
	if wasReady {
		if err := applySelectedRemoteKeys(); err != nil {
			return Connection{}, err
		}
	}
	snapshot, cleanupSnapshot, err := prepareRetainedProvisioningSnapshot(ctx, plan, provisioning)
	if err != nil {
		return Connection{}, err
	}
	defer cleanupSnapshot()
	snapshot.Resume = options.resume
	if options.resume {
		fmt.Fprintln(options.Output, "Applying changes; successful steps with unchanged inputs are preserved.")
	}
	plan.Workspaces = snapshot.Workspaces
	plan.ActiveWorkspace = snapshot.ActiveWorkspace
	plan.RequiresVisualStudioLayout = snapshot.RequiresVisualStudioLayout
	plan.TradingViewEnabled = snapshot.TradingViewEnabled
	if plan.RequiresVisualStudioLayout && !options.repairReady {
		if err := updateOperation("visual-studio-layout", "Preparing the required Visual Studio Build Tools layout on the host."); err != nil {
			return Connection{}, err
		}
		fmt.Fprintln(options.Output, "Preparing the required Visual Studio Build Tools layout on the host...")
		if err := prepareVisualStudioLayout(ctx, plan, options.Output); err != nil {
			if ctx.Err() != nil {
				return Connection{}, ctx.Err()
			}
			recordFailure("Visual Studio layout", err)
		}
	}

	credentialsSyncedEarly := wasReady && !options.repairReady && shouldSyncCredentialsBeforeRetainedProvisioning(plan, snapshot, provisioning.CredentialSync)
	if credentialsSyncedEarly {
		if err := updateOperation("credential-sync", "Applying selected credentials before retained provisioning."); err != nil {
			return Connection{}, err
		}
		fmt.Fprintln(options.Output, "Applying and verifying selected credentials before retained provisioning...")
		syncContext, cancelSync := context.WithTimeout(ctx, configurationSyncTimeout)
		err = syncDevelopmentConfiguration(syncContext, connection, plan.WindowsTerminal, plan.Packages, codingAgentSyncConfiguration{}, provisioning.CredentialSync, snapshot.TradingViewEnabled, plan.WorktreeDirectory != "", snapshot.Directory, options.Output)
		cancelSync()
		if err != nil {
			if ctx.Err() != nil {
				return Connection{}, ctx.Err()
			}
			recordFailure("Early credential sync", err)
			credentialsSyncedEarly = false
		}
	}
	if err := updateOperation("development-provisioning", "Running the current Base, user, and project provisioning."); err != nil {
		return Connection{}, err
	}
	if err := runWithRetainedProgress(ctx, plan.StatusDirectory, options.Output, func(progress progressStatus) error {
		return updateOperation(progress.Phase, progress.Message)
	}, func(progressContext context.Context) error {
		err := runGuestProvisioning(progressContext, connection, snapshot, false)
		if guestFailure, ok := errors.AsType[*developmentProvisioningError](err); ok {
			if developmentFailure == nil {
				developmentFailure = guestFailure
			} else {
				developmentFailure.failures = append(developmentFailure.failures, guestFailure.failures...)
				developmentFailure.optional = append(developmentFailure.optional, guestFailure.optional...)
			}
			return nil
		}
		return err
	}); err != nil {
		return Connection{}, err
	}
	if developmentFailure != nil {
		for _, failure := range developmentFailure.failures {
			fmt.Fprintf(options.Output, "Provisioning failed: %s\n", failure)
		}
		for _, failure := range developmentFailure.optional {
			fmt.Fprintf(options.Output, "Warning: %s\n", failure)
		}
	}
	if options.repairReady {
		// A repair must not reload a usable Herdr server or refresh unrelated configuration.
		connection.guestHerdrPath = ready.HerdrBinary
		connection.HerdrVersion = hostHerdr.version
		connection.HerdrProtocol = hostHerdr.protocol
		connection.herdrRuntimeVersion = hostHerdr.runtimeVersion
		if err := verifyGuestHerdr(ctx, connection); err != nil {
			return Connection{}, fmt.Errorf("verify ready guest during continuation (use sandbox refresh if its runtime changed): %w", err)
		}
		if err := hostHerdr.verifyUnchanged(ctx); err != nil {
			return Connection{}, err
		}
		if len(plan.RemoteSSHAuthorizedKeys) > 0 {
			access, err := verifyRemoteSSH(ctx, connection, plan.DataDirectory, plan.RemoteSSHAuthorizedKeys)
			if err != nil {
				return Connection{}, err
			}
			connection.RemoteAccess = &access
		}
		return finishDevelopmentProvisioning(connection, developmentFailure, updateOperation, options.Output)
	}
	tailscaleReady := !plan.Tailscale
	if plan.Tailscale {
		if err := updateOperation("tailscale-identity", "Verifying Tailscale identity without interrupting retained connections."); err != nil {
			return Connection{}, err
		}
		fmt.Fprintln(options.Output, "Verifying Tailscale identity...")
		tailscaleContext, cancelTailscale := context.WithTimeout(ctx, tailscaleIdentityTimeout)
		if wasReady {
			err = verifyRetainedTailscale(tailscaleContext, connection, plan.DataDirectory)
		} else {
			err = configureFreshTailscale(tailscaleContext, connection, plan.DataDirectory, tailscaleBootstrap, options.Output)
		}
		cancelTailscale()
		tailscaleReady = err == nil
		if err != nil {
			if ctx.Err() != nil {
				return Connection{}, ctx.Err()
			}
			recordFailure("Tailscale", err)
			developmentFailure.tailscaleNotEnrolled = tailscaleBootstrap.confirmedNotEnrolled(wasReady, err)
		}
	}
	if err := updateOperation("configuration-sync", "Reapplying and verifying selected development configuration."); err != nil {
		return Connection{}, err
	}
	writeProvisioningConfiguration(options.Output, "Reapplying and verifying development configuration", plan.Packages, provisioning.CodingAgentSync)
	syncContext, cancelSync := context.WithTimeout(ctx, configurationSyncTimeout)
	credentialReportOutput := options.Output
	remainingCredentials := provisioning.CredentialSync
	if credentialsSyncedEarly {
		credentialReportOutput = nil
		remainingCredentials = credentialSyncConfiguration{}
	}
	err = syncDevelopmentConfiguration(syncContext, connection, plan.WindowsTerminal, plan.Packages, provisioning.CodingAgentSync, remainingCredentials, snapshot.TradingViewEnabled, plan.WorktreeDirectory != "", snapshot.Directory, credentialReportOutput)
	cancelSync()
	if err != nil {
		if ctx.Err() != nil {
			return Connection{}, ctx.Err()
		}
		recordFailure("Configuration sync", err)
	}
	if err := updateOperation("herdr-provision", "Provisioning and activating the matching guest Herdr runtime."); err != nil {
		return Connection{}, err
	}
	provision, err := hostHerdr.provisionRemote(ctx, connection)
	if err != nil {
		return Connection{}, err
	}
	connection.guestHerdrPath = provision.Binary
	connection.HerdrVersion = hostHerdr.version
	connection.HerdrProtocol = hostHerdr.protocol
	connection.herdrRuntimeVersion = hostHerdr.runtimeVersion
	if err := publishGuestHerdrExecutable(ctx, connection, provision.Binary); err != nil {
		return Connection{}, err
	}
	if err := updateOperation("verification", "Verifying the retained Herdr server after provisioning."); err != nil {
		return Connection{}, err
	}
	if err := verifyGuestHerdr(ctx, connection); err != nil {
		return Connection{}, fmt.Errorf("verify guest Herdr after retained provisioning: %w", err)
	}
	if err := updateOperation("herdr-integrations", "Installing missing Herdr integrations for selected coding agents."); err != nil {
		return Connection{}, err
	}
	installedIntegrations, err := installMissingGuestHerdrIntegrations(ctx, connection, provisioning.CodingAgentSync)
	if err != nil {
		if ctx.Err() != nil {
			return Connection{}, ctx.Err()
		}
		recordFailure("Herdr integrations", err)
	}
	if len(installedIntegrations) > 0 {
		fmt.Fprintf(options.Output, "Herdr integrations installed: %s\n", strings.Join(installedIntegrations, ", "))
	}
	if wasReady {
		fmt.Fprintln(options.Output, "Updated tools are available in newly opened terminals. Already running agents and MCP servers keep their previous environment; reopen only the affected process when a command is missing.")
	}
	ready = readyStatus(connectable)
	ready.SchemaVersion = readyStatusSchemaVersion
	ready.HerdrVersion = hostHerdr.version
	ready.HerdrRuntimeVersion = hostHerdr.runtimeVersion
	ready.HerdrProtocol = hostHerdr.protocol
	ready.HerdrBinary = provision.Binary
	if wasReady {
		// Keep the last verified runtime identity usable even if a later refresh fails.
		if err := writeReadyStatus(plan.StatusDirectory, ready); err != nil {
			return Connection{}, err
		}
	} else {
		if err := updateOperation("herdr-workspace", "Creating missing initial project workspaces without replacing existing ones."); err != nil {
			return Connection{}, err
		}
		if err := runGuestProvisioning(ctx, connection, snapshot, true); err != nil {
			return Connection{}, err
		}
	}
	if len(provisioning.RemoteSSHAuthorizedKeys) > 0 && !tailscaleReady {
		recordFailure("Remote SSH", errors.New("blocked because Tailscale setup failed"))
	}
	if len(provisioning.RemoteSSHAuthorizedKeys) > 0 && tailscaleReady {
		if !wasReady {
			if err := updateOperation("remote-ssh-preparation", "Preparing general SSH access over Tailscale."); err != nil {
				return Connection{}, err
			}
			if _, err := prepareRemoteSSH(ctx, connection, plan.DataDirectory, plan.RemoteSSHAuthorizedKeys); err != nil {
				return Connection{}, err
			}
			if err := activateRemoteSSH(ctx, connection); err != nil {
				return Connection{}, err
			}
			if err := applySelectedRemoteKeys(); err != nil {
				return Connection{}, err
			}
		}
		if err := updateOperation("remote-ssh-verification", "Verifying general SSH access over Tailscale."); err != nil {
			return Connection{}, err
		}
		access, err := verifyRemoteSSH(ctx, connection, plan.DataDirectory, plan.RemoteSSHAuthorizedKeys)
		if err != nil {
			return Connection{}, err
		}
		connection.RemoteAccess = &access
		fmt.Fprintf(options.Output, "Tailnet SSH endpoint verified: %s\n", access.URI)
	}
	if err := hostHerdr.verifyUnchanged(ctx); err != nil {
		return Connection{}, err
	}
	if !tailscaleReady && (developmentFailure == nil || !developmentFailure.tailscaleNotEnrolled) {
		// Do not publish ready status while enrollment/capture is incomplete. A later
		// up must return through enrollment and endpoint preparation, not ready repair.
		if err := updateOperation("tailscale-identity", "Tailscale identity is pending. Complete authorization or correct the reported error, then run sandbox up again. Guest preserved."); err != nil {
			return Connection{}, err
		}
		return connection, developmentFailure
	}
	if !wasReady && tailscaleReady {
		if err := writeReadyStatus(plan.StatusDirectory, ready); err != nil {
			return Connection{}, err
		}
	}
	return finishDevelopmentProvisioning(connection, developmentFailure, updateOperation, options.Output)
}

func finishDevelopmentProvisioning(connection Connection, failure *developmentProvisioningError, update func(string, string) error, output io.Writer) (Connection, error) {
	if failure != nil && failure.tailscaleNotEnrolled {
		if err := update("tailscale-not-enrolled", "Independent setup completed; Tailscale enrollment did not establish an identity. Guest preserved."); err != nil {
			return Connection{}, err
		}
		return connection, failure
	}
	if failure != nil && len(failure.failures) > 0 {
		if err := update("development-incomplete", "Terminal ready; independent development steps failed."); err != nil {
			return Connection{}, err
		}
		return connection, failure
	}
	if failure != nil && len(failure.optional) > 0 {
		fmt.Fprintln(output, "Sandbox ready; optional features unavailable. Correct the reported runtime fault, then use `sandbox status` for the continuation command. No automatic package-cache repair was attempted.")
	}
	return connection, nil
}

func retainedRunPlan(active activeSession, provisioning provisioningPlan, memoryMB int) (runPlan, error) {
	plan, differences, err := retainedRunPlanDetails(active, provisioning, memoryMB)
	if err != nil {
		return runPlan{}, err
	}
	if len(differences) > 0 {
		if len(differences) == 1 && differences[0] == "Tailscale identity selection" {
			return runPlan{}, errors.New("current Tailscale identity selection differs from the ready Sandbox; run `sandbox down` before `up` to launch the changed plan")
		}
		return runPlan{}, fmt.Errorf("current %s differ from the ready Sandbox; run `sandbox down` before `up` to launch the changed plan", strings.Join(differences, ", "))
	}
	return plan, nil
}

func retainedRunPlanDetails(active activeSession, provisioning provisioningPlan, memoryMB int) (runPlan, []string, error) {
	differences := make([]string, 0, 5)
	if active.Tailscale != provisioning.Tailscale {
		differences = append(differences, "Tailscale identity selection")
	}
	dataDirectory := filepath.Dir(active.ConfigPath)
	runDirectory := dataDirectory
	dataDirectory = filepath.Dir(filepath.Dir(runDirectory))
	inputDirectory, err := canonicalMappedDirectory(filepath.Join(runDirectory, "input"))
	if err != nil {
		return runPlan{}, nil, err
	}
	statusDirectory, err := canonicalMappedDirectory(filepath.Join(runDirectory, "status"))
	if err != nil {
		return runPlan{}, nil, err
	}
	cacheDirectory, err := effectiveCacheDirectory(provisioning.CacheDirectory)
	if err != nil {
		return runPlan{}, nil, err
	}
	cacheDirectory, err = canonicalMappedDirectory(cacheDirectory)
	if err != nil {
		return runPlan{}, nil, err
	}
	worktreeDirectory := provisioning.WorktreeDirectory
	if worktreeDirectory != "" {
		worktreeDirectory, err = canonicalMappedDirectory(worktreeDirectory)
		if err != nil {
			return runPlan{}, nil, err
		}
	}
	modelsDirectory := provisioning.ModelsDirectory
	if modelsDirectory != "" {
		modelsDirectory, err = canonicalMappedDirectory(modelsDirectory)
		if err != nil {
			return runPlan{}, nil, err
		}
	}
	mounts, err := canonicalMountPlans(provisioning.Mounts)
	if err != nil {
		return runPlan{}, nil, err
	}
	workspaces, err := canonicalWorkspacePlans(provisioning.Workspaces)
	if err != nil {
		return runPlan{}, nil, err
	}
	runningRemoteSSHAuthorizedKeys, err := readRemoteSSHAuthorizedKeysInput(inputDirectory)
	if err != nil {
		return runPlan{}, nil, err
	}
	// Keys are mutable authorization, not a fixed WSB launch setting. Retain the
	// last applied snapshot here; provisioning reconciles changes over verified SSH.
	if err := validatePhysicalMappings(dataDirectory, inputDirectory, statusDirectory, cacheDirectory, worktreeDirectory, modelsDirectory, mounts, workspaces); err != nil {
		return runPlan{}, nil, err
	}
	expectedConfig, err := renderConfigWithMappedDirectories(inputDirectory, statusDirectory, cacheDirectory, worktreeDirectory, modelsDirectory, mounts, workspaces, memoryMB, provisioning.AudioOutput, provisioning.AudioInput, active.InstallerProvisioning)
	if err != nil {
		return runPlan{}, nil, err
	}
	actualConfig, err := readRetainedWSB(active.ConfigPath)
	if err != nil {
		return runPlan{}, nil, err
	}
	if !bytes.Equal(actualConfig, expectedConfig) {
		launchDifferences, differenceErr := describeWSBLaunchDifferences(actualConfig, expectedConfig)
		if differenceErr != nil {
			return runPlan{}, nil, differenceErr
		}
		differences = append(differences, launchDifferences...)
	}
	return runPlan{
		ID:                      active.RunID,
		DataDirectory:           dataDirectory,
		RunDirectory:            runDirectory,
		InputDirectory:          inputDirectory,
		StatusDirectory:         statusDirectory,
		CacheDirectory:          cacheDirectory,
		WorktreeDirectory:       worktreeDirectory,
		ModelsDirectory:         modelsDirectory,
		Tailscale:               active.Tailscale,
		RemoteSSHAuthorizedKeys: runningRemoteSSHAuthorizedKeys,
		Packages:                provisioning.Packages,
		CodingAgentSync:         provisioning.CodingAgentSync,
		CredentialSync:          provisioning.CredentialSync,
		WindowsTerminal:         provisioning.WindowsTerminal,
		Mounts:                  mounts,
		ConfigPath:              active.ConfigPath,
		PrivateKeyPath:          filepath.Join(dataDirectory, "identity", "id_ed25519"),
		PublicKeyPath:           filepath.Join(dataDirectory, "identity", "id_ed25519.pub"),
		Workspaces:              workspaces,
		SandboxExecutable:       active.ExecutablePath,
	}, differences, nil
}

func shouldSyncCredentialsBeforeRetainedProvisioning(plan runPlan, snapshot provisioningSnapshot, credentials credentialSyncConfiguration) bool {
	if len(credentialSyncNames(credentials)) == 0 {
		return false
	}
	previous, previousFound, err := readBoundedRegularFile(filepath.Join(plan.InputDirectory, "provisioning", wingetPackagePlanFileName), maximumConfigurationFileSize)
	if err != nil || !previousFound {
		return false
	}
	current, currentFound, err := readBoundedRegularFile(snapshot.PackagePlanPath, maximumConfigurationFileSize)
	return err == nil && currentFound && bytes.Equal(previous, current)
}

func readRetainedWSB(path string) ([]byte, error) {
	info, err := os.Lstat(path)
	if err != nil {
		return nil, fmt.Errorf("inspect retained Sandbox configuration: %w", err)
	}
	reparse, err := fileInfoIsReparsePoint(info)
	if err != nil {
		return nil, fmt.Errorf("inspect retained Sandbox configuration reparse state: %w", err)
	}
	if reparse || !info.Mode().IsRegular() || info.Size() <= 0 || info.Size() > maximumWSBSize {
		return nil, errors.New("retained Sandbox configuration is not one bounded regular non-reparse file")
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("read retained Sandbox configuration: %w", err)
	}
	return data, nil
}

func prepareRetainedProvisioningSnapshot(ctx context.Context, plan runPlan, provisioning provisioningPlan) (provisioningSnapshot, func(), error) {
	parent := filepath.Join(plan.RunDirectory, "reprovision")
	if err := os.MkdirAll(parent, 0o700); err != nil {
		return provisioningSnapshot{}, func() {}, fmt.Errorf("create retained provisioning state directory: %w", err)
	}
	parent, err := canonicalMappedDirectory(parent)
	if err != nil {
		return provisioningSnapshot{}, func() {}, err
	}
	runID, err := newRunID()
	if err != nil {
		return provisioningSnapshot{}, func() {}, err
	}
	root := filepath.Join(parent, runID)
	if err := os.Mkdir(root, 0o700); err != nil {
		return provisioningSnapshot{}, func() {}, fmt.Errorf("create retained provisioning snapshot: %w", err)
	}
	cleanup := func() {
		_ = os.RemoveAll(root)
		_ = os.Remove(parent)
	}
	snapshot, err := prepareProvisioningSnapshot(ctx, root, filepath.Join(root, "provisioning"), provisioning)
	if err != nil {
		cleanup()
		return provisioningSnapshot{}, func() {}, err
	}
	return snapshot, cleanup, nil
}

func runGuestProvisioning(ctx context.Context, connection Connection, snapshot provisioningSnapshot, finalize bool) error {
	restartID, err := newRunID()
	if err != nil {
		return fmt.Errorf("create retained Explorer restart identity: %w", err)
	}
	restartTaskName := "HerdrSandbox-ExplorerRestart-" + restartID
	restartStatusPath := filepath.Join(connection.StatusDirectory, "explorer-restart-"+restartID+".json")
	if err := removeExplorerRestartStatus(restartStatusPath); err != nil {
		return err
	}
	finishRestart := func(required bool) (bool, error) {
		status, found, readErr := readOptionalStatus[explorerRestartStatus](restartStatusPath)
		var waitErr error
		if readErr != nil {
			waitErr = fmt.Errorf("read retained Explorer restart status before wait: %w", readErr)
		} else if !found {
			if required {
				waitErr = errors.New("retained provisioning did not publish prepared Explorer restart status")
			}
		} else if required && ctx.Err() == nil {
			restartContext, cancelRestart := context.WithTimeout(ctx, explorerRestartStatusTimeout)
			waitErr = status.validatePrepared(restartID, restartTaskName)
			if waitErr == nil {
				waitErr = startRetainedExplorerRestartTask(restartContext, connection, restartTaskName, status.SessionID)
			}
			if waitErr == nil {
				_, waitErr = waitForExplorerRestartStatus(restartContext, restartStatusPath, restartID, restartTaskName)
			}
			cancelRestart()
		} else if required {
			waitErr = ctx.Err()
		}
		cleanupTimeout := 30 * time.Second
		if ctx.Err() != nil {
			cleanupTimeout = 10 * time.Second
		}
		cleanupContext, cancelCleanup := context.WithTimeout(context.WithoutCancel(ctx), cleanupTimeout)
		cleanupErr := cleanupRetainedExplorerRestartTask(cleanupContext, connection, restartTaskName)
		cancelCleanup()
		return found, errors.Join(waitErr, cleanupErr)
	}
	finishError := func(cause error) error {
		_, finishErr := finishRestart(false)
		return errors.Join(cause, finishErr)
	}
	archive, err := buildReprovisionArchive(snapshot)
	if err != nil {
		return err
	}
	defer clear(archive)
	digest := fmt.Sprintf("%x", sha256.Sum256(archive))
	projectCount := workspaceProvisioningProfileCount(snapshot.Workspaces)
	launcher := buildReprovisionLauncher(digest, len(archive), projectCount, restartID, restartTaskName, finalize, snapshot)
	output, err := runSSHArchivePowerShell(ctx, connection, archive, launcher, "run guest provisioning")
	if err != nil {
		return finishError(err)
	}
	result, err := decodeReprovisionResult(output)
	if err != nil {
		return finishError(err)
	}
	if result.SchemaVersion != reprovisionResultSchema || result.ArchiveSHA256 != digest || result.ProjectCount != projectCount {
		return finishError(fmt.Errorf("verify retained provisioning result: schema=%d digest=%q projects=%d", result.SchemaVersion, result.ArchiveSHA256, result.ProjectCount))
	}
	if finalize && (len(result.Failures) != 0 || len(result.OptionalFailures) != 0) {
		return finishError(errors.New("guest finalization returned development failures"))
	}
	developmentResult := func(restartErr error) error {
		if restartErr != nil {
			result.Failures = append(result.Failures, "Explorer restart: "+restartErr.Error())
		}
		if len(result.Failures) == 0 && len(result.OptionalFailures) == 0 {
			return nil
		}
		return &developmentProvisioningError{failures: result.Failures, optional: result.OptionalFailures}
	}
	if !result.ExplorerRestartPrepared {
		if result.ExplorerRestartID != "" || result.ExplorerRestartTaskName != "" {
			return finishError(errors.New("retained provisioning returned Explorer restart identity without preparing a restart"))
		}
		found, finishErr := finishRestart(false)
		if found {
			return errors.Join(errors.New("retained provisioning published Explorer restart status without preparing a restart"), finishErr)
		}
		return developmentResult(finishErr)
	}
	if result.ExplorerRestartID != restartID || result.ExplorerRestartTaskName != restartTaskName {
		return finishError(errors.New("retained provisioning returned unexpected Explorer restart identity"))
	}
	_, err = finishRestart(true)
	return developmentResult(err)
}

func cleanupRetainedExplorerRestartTask(ctx context.Context, connection Connection, taskName string) error {
	script, err := buildExplorerRestartCleanupScript(taskName)
	if err != nil {
		return err
	}
	output, err := runSSHPowerShell(ctx, connection, bytes.NewReader(nil), script, "clean retained Explorer restart task", 1024)
	if err != nil {
		return err
	}
	if strings.TrimSpace(string(output)) != "verified" {
		return fmt.Errorf("clean retained Explorer restart task returned unexpected output: %s", boundedText(output))
	}
	return nil
}

func buildExplorerRestartCleanupScript(taskName string) (string, error) {
	if !strings.HasPrefix(taskName, "HerdrSandbox-ExplorerRestart-") || len(taskName) > 128 {
		return "", errors.New("retained Explorer restart task name is invalid")
	}
	return fmt.Sprintf(`$ErrorActionPreference = 'Stop'
$service = New-Object -ComObject 'Schedule.Service'
$service.Connect()
$root = $service.GetFolder('\')
$expectedPath = '\%s'
$running = $service.GetRunningTasks(1)
for ($index = 1; $index -le [int]$running.Count; $index++) {
    $instance = $running.Item($index)
    if ([string]$instance.Path -ceq $expectedPath) { $instance.Stop() }
}
$deadline = [DateTime]::UtcNow.AddSeconds(5)
do {
    $active = $false
    $running = $service.GetRunningTasks(1)
    for ($index = 1; $index -le [int]$running.Count; $index++) {
        if ([string]$running.Item($index).Path -ceq $expectedPath) { $active = $true }
    }
    if (-not $active) { break }
    if ([DateTime]::UtcNow -ge $deadline) { throw 'Owned Explorer restart task did not stop.' }
    Start-Sleep -Milliseconds 100
} while ($true)
$tasks = @($root.GetTasks(1) | Where-Object { [string]$_.Name -ceq '%s' })
if ($tasks.Count -gt 1) { throw 'Explorer restart task identity is ambiguous.' }
if ($tasks.Count -eq 1) {
    $root.DeleteTask('%s', 0)
}
$remaining = @($root.GetTasks(1) | Where-Object { [string]$_.Name -ceq '%s' })
if ($remaining.Count -ne 0) { throw 'Explorer restart task cleanup verification failed.' }
Write-Output 'verified'`, taskName, taskName, taskName, taskName), nil
}

func buildExplorerRestartStartScript(taskName string, sessionID int) (string, error) {
	if !strings.HasPrefix(taskName, "HerdrSandbox-ExplorerRestart-") || !runIDPattern.MatchString(strings.TrimPrefix(taskName, "HerdrSandbox-ExplorerRestart-")) || sessionID <= 0 || sessionID > 2147483647 {
		return "", errors.New("prepared Explorer restart identity is invalid")
	}
	return fmt.Sprintf(`$ErrorActionPreference = 'Stop'
$service = New-Object -ComObject 'Schedule.Service'
$service.Connect()
$task = $service.GetFolder('\').GetTask('%s')
if ([int]$task.State -ne 3 -or [int]$task.Definition.Triggers.Count -ne 0) { throw 'Prepared Explorer restart task is not idle and untriggered.' }
$instance = $task.RunEx($null, 4, %d, $null)
if ($null -eq $instance) { throw 'Explorer restart task did not return an execution instance.' }
foreach ($item in @($instance, $task, $service)) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($item) }
Write-Output 'started'`, taskName, sessionID), nil
}

func startRetainedExplorerRestartTask(ctx context.Context, connection Connection, taskName string, sessionID int) error {
	script, err := buildExplorerRestartStartScript(taskName, sessionID)
	if err != nil {
		return err
	}
	output, err := runSSHPowerShell(ctx, connection, nil, script, "start prepared Explorer restart", 1024)
	if err != nil {
		return err
	}
	if strings.TrimSpace(string(output)) != "started" {
		return errors.New("explorer restart activation returned unexpected output")
	}
	return nil
}

func removeExplorerRestartStatus(path string) error {
	info, err := os.Lstat(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("inspect retained Explorer restart status: %w", err)
	}
	reparse, err := fileInfoIsReparsePoint(info)
	if err != nil {
		return fmt.Errorf("inspect retained Explorer restart status reparse state: %w", err)
	}
	if reparse || !info.Mode().IsRegular() || info.Size() <= 0 || info.Size() > maxStatusFileBytes {
		return errors.New("retained Explorer restart status is not one bounded regular non-reparse file")
	}
	if err := os.Remove(path); err != nil {
		return fmt.Errorf("remove prior retained Explorer restart status: %w", err)
	}
	return nil
}

func waitForExplorerRestartStatus(ctx context.Context, path, restartID, taskName string) (explorerRestartStatus, error) {
	ticker := time.NewTicker(250 * time.Millisecond)
	defer ticker.Stop()
	for {
		status, found, err := readOptionalStatus[explorerRestartStatus](path)
		if err != nil {
			return explorerRestartStatus{}, fmt.Errorf("read retained Explorer restart status: %w", err)
		}
		if found {
			if err := status.validate(); err != nil {
				return explorerRestartStatus{}, fmt.Errorf("validate retained Explorer restart status: %w", err)
			}
			if status.RestartID != restartID || status.TaskName != taskName {
				return explorerRestartStatus{}, errors.New("retained Explorer restart status identity does not match the request")
			}
			switch status.State {
			case explorerRestartStatusSucceeded:
				return status, nil
			case explorerRestartStatusFailed:
				return explorerRestartStatus{}, fmt.Errorf("retained Explorer restart failed: %s", status.Message)
			}
		}
		select {
		case <-ctx.Done():
			return explorerRestartStatus{}, fmt.Errorf("wait for retained Explorer restart status: %w", ctx.Err())
		case <-ticker.C:
		}
	}
}

func (status explorerRestartStatus) validate() error {
	if status.SchemaVersion != explorerRestartStatusSchema || status.SessionID <= 0 ||
		strings.TrimSpace(status.RestartID) != status.RestartID || status.RestartID == "" || len(status.RestartID) > 128 ||
		status.TaskName != "HerdrSandbox-ExplorerRestart-"+status.RestartID {
		return errors.New("restart status for Explorer has an invalid schema or session")
	}
	validatePIDs := func(name string, values []int) error {
		seen := make(map[int]bool, len(values))
		for _, value := range values {
			if value <= 0 || seen[value] {
				return fmt.Errorf("restart status for Explorer has invalid %s PIDs", name)
			}
			seen[value] = true
		}
		return nil
	}
	if err := validatePIDs("stopped", status.StoppedPIDs); err != nil {
		return err
	}
	if err := validatePIDs("started", status.StartedPIDs); err != nil {
		return err
	}
	switch status.State {
	case explorerRestartStatusPending:
		if len(status.StoppedPIDs) == 0 || len(status.StartedPIDs) != 0 || status.Message != "" {
			return errors.New("pending Explorer restart status has terminal data")
		}
	case explorerRestartStatusSucceeded:
		if len(status.StoppedPIDs) == 0 || len(status.StartedPIDs) == 0 || status.Message != "" {
			return errors.New("succeeded Explorer restart status is incomplete")
		}
		stopped := make(map[int]bool, len(status.StoppedPIDs))
		for _, value := range status.StoppedPIDs {
			stopped[value] = true
		}
		for _, value := range status.StartedPIDs {
			if stopped[value] {
				return errors.New("restart status for Explorer reused one stopped PID")
			}
		}
	case explorerRestartStatusFailed:
		if strings.TrimSpace(status.Message) == "" || len(status.Message) > 4096 {
			return errors.New("failed Explorer restart status message is invalid")
		}
	default:
		return fmt.Errorf("restart status for Explorer has invalid state %q", status.State)
	}
	return nil
}

func (status explorerRestartStatus) validatePrepared(restartID, taskName string) error {
	if err := status.validate(); err != nil {
		return err
	}
	if status.RestartID != restartID || status.TaskName != taskName || status.State != explorerRestartStatusPending {
		return errors.New("prepared Explorer restart status does not match the completed request")
	}
	return nil
}

func buildReprovisionArchive(snapshot provisioningSnapshot) ([]byte, error) {
	var buffer bytes.Buffer
	archive := zip.NewWriter(&buffer)
	total := int64(0)
	add := func(source, destination string) error {
		info, err := os.Lstat(source)
		if err != nil {
			return err
		}
		reparse, err := fileInfoIsReparsePoint(info)
		if err != nil {
			return err
		}
		if reparse || !info.Mode().IsRegular() || info.Size() > maximumConfigurationFileSize || total+info.Size() > maximumConfigurationSize {
			return fmt.Errorf("retained provisioning source is unsafe or too large: %s", source)
		}
		data, err := os.ReadFile(source)
		if err != nil {
			return err
		}
		writer, err := archive.Create(strings.ReplaceAll(destination, `\`, "/"))
		if err != nil {
			return err
		}
		if _, err := writer.Write(data); err != nil {
			return err
		}
		total += info.Size()
		return nil
	}
	files := []struct {
		source      string
		destination string
	}{
		{filepath.Join(snapshot.Directory, baseProvisioningName), baseProvisioningName},
		{filepath.Join(snapshot.Directory, stackProvisioningName), stackProvisioningName},
		{filepath.Join(snapshot.Directory, userProvisioningName), userProvisioningName},
		{snapshot.ProcessOwnerPath, provisioningProcessName},
		{filepath.Join(snapshot.Directory, oracleResearchPatchName), oracleResearchPatchName},
		{filepath.Join(snapshot.Directory, "oracle-patch.json"), "oracle-patch.json"},
		{filepath.Join(snapshot.Directory, playwrightAccessName), playwrightAccessName},
		{filepath.Join(snapshot.Directory, apifyAccessName), apifyAccessName},
		{filepath.Join(snapshot.Directory, guestFinalizationName), guestFinalizationName},
		{snapshot.PackagePlanPath, wingetPackagePlanFileName},
		{snapshot.ToolVersionPlanPath, toolVersionPlanFileName},
		{snapshot.WorkspaceManifestPath, workspaceManifestName},
	}
	for _, workspace := range snapshot.Workspaces {
		if workspace.ProvisioningPath == "" {
			continue
		}
		files = append(files, struct {
			source      string
			destination string
		}{filepath.Join(snapshot.ProjectScriptsDirectory, workspace.Name+".ps1"), filepath.Join("projects", workspace.Name+".ps1")})
	}
	for _, file := range files {
		if err := add(file.source, file.destination); err != nil {
			_ = archive.Close()
			return nil, fmt.Errorf("archive retained provisioning input %s: %w", file.destination, err)
		}
	}
	if err := archive.Close(); err != nil {
		return nil, fmt.Errorf("finalize retained provisioning archive: %w", err)
	}
	return buffer.Bytes(), nil
}

func workspaceProvisioningProfileCount(workspaces []workspacePlan) int {
	count := 0
	for _, workspace := range workspaces {
		if workspace.ProvisioningPath != "" {
			count++
		}
	}
	return count
}

func buildReprovisionLauncher(expectedDigest string, archiveLength, projectCount int, explorerRestartID, explorerRestartTaskName string, finalize bool, snapshot provisioningSnapshot) string {
	staging := guestArchiveStagingPowerShell("provisioning-"+explorerRestartID, "Guest provisioning", true)
	phase := "Development"
	if finalize {
		phase = "Finalize"
	}
	return fmt.Sprintf("%s\n$expectedArchiveLength = [long]%d\n$expectedArchiveDigest = '%s'\n$expectedProjectCount = %d\n$explorerRestartID = '%s'\n$explorerRestartTaskName = '%s'\n$provisioningPhase = '%s'\n%s",
		staging, archiveLength, expectedDigest, projectCount, explorerRestartID, explorerRestartTaskName, phase,
		fmt.Sprintf("$resumeProvisioning = $%t\n$audioOutputEnabled = $%t\n$audioInputEnabled = $%t\n", snapshot.Resume, snapshot.AudioOutput, snapshot.AudioInput)+guestProvisioningScript)
}

func decodeReprovisionResult(data []byte) (reprovisionResult, error) {
	data = bytes.TrimSpace(data)
	if err := validateExactJSONObjectShape(data, "retained provisioning result", []string{
		"schemaVersion", "archiveSha256", "projectCount", "explorerRestartPrepared", "explorerRestartId", "explorerRestartTaskName", "failures", "optionalFailures",
	}); err != nil {
		return reprovisionResult{}, err
	}
	var result reprovisionResult
	decoder := json.NewDecoder(bytes.NewReader(data))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(&result); err != nil {
		return reprovisionResult{}, fmt.Errorf("decode retained provisioning result: %w: %s", err, boundedText(data))
	}
	if err := decoder.Decode(&struct{}{}); !errors.Is(err, io.EOF) {
		return reprovisionResult{}, errors.New("decode retained provisioning result: trailing JSON data")
	}
	if result.Failures == nil || result.OptionalFailures == nil || len(result.Failures)+len(result.OptionalFailures) > 128 {
		return reprovisionResult{}, errors.New("retained provisioning failures must be a bounded array")
	}
	for _, failures := range [][]string{result.Failures, result.OptionalFailures} {
		for index, failure := range failures {
			if strings.TrimSpace(failure) == "" || len(failure) > 4096 {
				return reprovisionResult{}, errors.New("retained provisioning failure detail is empty or too large")
			}
			failures[index] = sanitizeTerminalText(failure, 4096)
		}
	}
	return result, nil
}
