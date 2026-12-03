package main

import (
	"bytes"
	"context"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"maps"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"sort"
	"strings"
	"time"

	"herdr-sandbox/internal/installerartifact"
	"herdr-sandbox/internal/productidentity"
)

const (
	currentSandboxNativeEnvironment    = "HERDR_SANDBOX_CURRENT_NATIVE"
	currentSandboxStackEnvironment     = "HERDR_SANDBOX_CURRENT_NATIVE_STACK"
	currentSandboxPayloadEnvironment   = "HERDR_SANDBOX_CURRENT_NATIVE_PAYLOAD"
	currentSandboxPreflightEnvironment = "HERDR_SANDBOX_CURRENT_PREFLIGHT"
	currentSandboxPreflightTimeout     = 45 * time.Second
	// The current all-stack release set includes a publisher-declared 3,171 MB
	// installer requirement and still needs space for candidate extraction.
	currentSandboxReleaseMinimumFreeBytes uint64 = 4 << 30
)

var currentSandboxFixtureSafeDirectories = []string{
	"C:/Workspaces/herdr-sandbox-native-core",
	"C:/Workspaces/herdr-sandbox-native-handy",
	"C:/Workspaces/herdr-sandbox-native-herdr",
}

type currentSandboxProcessIdentity struct {
	Role        string `json:"role"`
	PID         int    `json:"pid"`
	SessionID   int    `json:"sessionId"`
	CreationUTC string `json:"creationUtc"`
	Executable  string `json:"executable"`
}

type currentSandboxIdentity struct {
	SchemaVersion int                             `json:"schemaVersion"`
	Herdr         []currentSandboxProcessIdentity `json:"herdr"`
	SSHD          currentSandboxProcessIdentity   `json:"sshd"`
}

func nativeCurrentSandbox(ctx context.Context, stdout, stderr io.Writer) (resultErr error) {
	if err := requireCurrentSandbox(); err != nil {
		return err
	}
	commit, err := cleanPackageSource(ctx)
	if err != nil {
		return err
	}
	evidence, err := installerartifact.Read(filepath.Join("build", "dist", canonicalLocalEvidenceName))
	if err != nil {
		return fmt.Errorf("read current installer provenance; build the candidate with package first: %w", err)
	}
	if evidence.Product != productidentity.ApplicationName {
		return errors.New("current-Sandbox acceptance requires the Sandbox installer, not a workstation installer")
	}
	if err := validateLocalInstallerSource(ctx, evidence.Identity.Revision); err != nil {
		return err
	}
	if err := verifyCurrentSandboxCandidate(evidence); err != nil {
		return err
	}
	fmt.Fprintf(stdout, "Verifying installer %s (SHA-256 %s), source %s, checkout %s.\n", evidence.Identity.Freshness, evidence.InstallerSHA256, evidence.Identity.Revision, commit)
	defer func() {
		// Even a cancelled run must report whether its source and candidate stayed
		// unchanged. This check grants no further provisioning time.
		checkContext, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
		current, sourceErr := cleanPackageSource(checkContext)
		if sourceErr == nil && current != commit {
			sourceErr = errors.New("source commit changed during current-Sandbox acceptance")
		}
		resultErr = errors.Join(resultErr, sourceErr, verifyCurrentSandboxCandidate(evidence))
		result := "passed"
		if resultErr != nil {
			result = "failed"
		}
		report := struct {
			nativeAcceptanceEvidence
			InstallerSHA256 string `json:"installerSHA256"`
			SourceRevision  string `json:"sourceRevision"`
		}{nativeAcceptanceEvidence{
			Kind: "current-sandbox-acceptance", Commit: commit,
			Platform: runtime.GOOS + "/" + runtime.GOARCH,
			Command:  "go run ./cmd/task native-current-sandbox", Result: result,
			Boundaries: []string{"base-and-default-packages", "all-init-stacks", "handy-and-herdr", "audio-reaper-connection", "preserved-ssh-and-herdr"},
		}, evidence.InstallerSHA256, evidence.Identity.Revision}
		resultErr = errors.Join(resultErr, json.NewEncoder(stdout).Encode(report))
		if resultErr == nil {
			resultErr = writeArtifactEvidenceWithHash(stdout, "provisioning-verified-local-installer", canonicalLocalInstallerPath("."), evidence.InstallerSHA256)
		}
	}()
	if err := currentSandboxProvisioningPreflight(ctx, stdout, stderr); err != nil {
		return err
	}
	return nativeCurrentSandboxProvisioning(ctx, stdout, stderr, "")
}

func verifyCurrentSandboxCandidate(evidence localInstallerEvidence) error {
	current, err := installerartifact.Read(filepath.Join("build", "dist", canonicalLocalEvidenceName))
	if err != nil {
		return err
	}
	if current.Product != evidence.Product || current.Identity != evidence.Identity || current.InstallerSHA256 != evidence.InstallerSHA256 || !maps.Equal(current.PayloadSHA256, evidence.PayloadSHA256) {
		return errors.New("current installer provenance changed during verification")
	}
	hash, err := fileSHA256(canonicalLocalInstallerPath("."))
	if err != nil {
		return err
	}
	if hex.EncodeToString(hash) != evidence.InstallerSHA256 {
		return errors.New("current installer does not match the candidate under verification")
	}
	return nil
}

func currentSandboxProvisioningPreflight(ctx context.Context, stdout, stderr io.Writer) error {
	if err := requireCurrentSandbox(); err != nil {
		return err
	}
	if err := currentSandboxReleaseResourcePreflight(stdout); err != nil {
		return err
	}
	preflightContext, cancel := context.WithTimeout(ctx, currentSandboxPreflightTimeout)
	defer cancel()
	pattern := "^(TestAudioGridderReleaseManifestBindsSourceAndInstalledFilesInWindowsPowerShell51|TestAndroidPublishedArchiveInWindowsPowerShell51|TestCurrentProvisioningInputParsersInWindowsPowerShell51|TestCurrentSandboxProvisioningPreflight)$"
	command := hiddenCommandContext(preflightContext, "go", "test", "./internal/sandbox", "-run", pattern, "-count=1", "-timeout", "40s", "-v")
	command.Env = currentSandboxPreflightTestEnvironment()
	command.Stdout = stdout
	command.Stderr = stderr
	command.Stdin = os.Stdin
	if err := command.Run(); err != nil {
		return fmt.Errorf("run current-Sandbox provisioning preflight: %w", err)
	}
	_, err := fmt.Fprintln(stdout, "Current-Sandbox provisioning preflight passed.")
	return err
}

func requireCurrentSandbox() error {
	if runtime.GOOS != "windows" || !strings.EqualFold(os.Getenv("USERNAME"), "WDAGUtilityAccount") {
		return errors.New("run this task inside the running Windows Sandbox, not on the host; no guest is started or replaced")
	}
	return nil
}

func nativeCurrentSandboxStack(ctx context.Context, stack string, stdout, stderr io.Writer) error {
	if err := requireCurrentSandbox(); err != nil {
		return err
	}
	before, err := inspectCurrentSandboxIdentity(ctx)
	if err != nil {
		return err
	}
	if err := currentSandboxReleaseResourcePreflight(stdout); err != nil {
		return err
	}
	command := hiddenCommandContext(ctx, "go", "test", "./internal/sandbox", "-run", "^TestCurrentSandboxStackProvisioning$", "-count=1", "-timeout", "40m", "-v")
	command.Env = append(currentSandboxTestEnvironment(""), currentSandboxStackEnvironment+"="+stack)
	command.Stdout = stdout
	command.Stderr = stderr
	command.Stdin = os.Stdin
	runErr := command.Run()
	if runErr != nil {
		runErr = fmt.Errorf("run current-Sandbox stack provisioning: %w", runErr)
	}
	after, identityErr := inspectCurrentSandboxIdentity(ctx)
	if identityErr == nil {
		identityErr = verifyCurrentSandboxIdentityPreserved(before, after)
	}
	if err := errors.Join(runErr, identityErr); err != nil {
		return err
	}
	_, err = fmt.Fprintf(stdout, "Current-Sandbox stack %s passed using real provisioning; SSH and Herdr process identities are unchanged.\n", stack)
	return err
}

func currentSandboxReleaseResourcePreflight(stdout io.Writer) error {
	localAppData := strings.TrimSpace(os.Getenv("LOCALAPPDATA"))
	volume := filepath.VolumeName(localAppData)
	if volume == "" {
		return errors.New("resolve current-Sandbox installation volume from LOCALAPPDATA")
	}
	root := volume + string(os.PathSeparator)
	available, err := currentSandboxAvailableDiskBytes(root)
	if err != nil {
		return err
	}
	if _, err := fmt.Fprintf(
		stdout,
		"Current-Sandbox resource preflight: %s has %.2f GiB free; %.2f GiB required.\n",
		root,
		float64(available)/(1<<30),
		float64(currentSandboxReleaseMinimumFreeBytes)/(1<<30),
	); err != nil {
		return err
	}
	return validateCurrentSandboxReleaseCapacity(root, available)
}

func validateCurrentSandboxReleaseCapacity(root string, available uint64) error {
	if available < currentSandboxReleaseMinimumFreeBytes {
		return fmt.Errorf(
			"current-Sandbox release acceptance requires at least %.2f GiB free on %s; %.2f GiB available",
			float64(currentSandboxReleaseMinimumFreeBytes)/(1<<30),
			root,
			float64(available)/(1<<30),
		)
	}
	return nil
}

func nativeCurrentSandboxProvisioning(ctx context.Context, stdout, stderr io.Writer, payloadDirectory string) error {
	if err := requireCurrentSandbox(); err != nil {
		return err
	}
	before, err := inspectCurrentSandboxIdentity(ctx)
	if err != nil {
		return err
	}
	gitSafeDirectories, err := readGlobalGitSafeDirectories(ctx)
	if err != nil {
		return err
	}

	command := hiddenCommandContext(ctx, "go", "test", "./internal/sandbox", "-run", "^(TestCurrentSandboxProvisioning|TestOracleResearchPatchPreservesLFInWindowsPowerShell51)$", "-count=1", "-timeout", "40m", "-v")
	command.Env = currentSandboxTestEnvironment(payloadDirectory)
	command.Stdout = stdout
	command.Stderr = stderr
	command.Stdin = os.Stdin
	runErr := command.Run()
	var audioErr error
	if runErr == nil {
		audioErr = runCurrentSandboxAudioSmoke(ctx, stdout, stderr)
	}
	gitRestoreErr := restoreGlobalGitSafeDirectories(ctx, gitSafeDirectories)
	after, identityErr := inspectCurrentSandboxIdentity(ctx)
	if identityErr == nil {
		identityErr = verifyCurrentSandboxIdentityPreserved(before, after)
	}
	if runErr != nil {
		runErr = fmt.Errorf("run current-Sandbox provisioning: %w", runErr)
	}
	if err := errors.Join(runErr, audioErr, gitRestoreErr, identityErr); err != nil {
		return err
	}
	_, err = fmt.Fprintln(stdout, "Current-Sandbox provisioning and REAPER-to-AudioGridder connection passed without restarting SSH or Herdr.")
	return err
}

func currentSandboxPreflightTestEnvironment() []string {
	filtered := make([]string, 0, len(os.Environ())+1)
	for _, entry := range os.Environ() {
		name, _, found := strings.Cut(entry, "=")
		if found && (strings.EqualFold(name, currentSandboxPreflightEnvironment) || strings.EqualFold(name, fastTestsEnvironment)) {
			continue
		}
		filtered = append(filtered, entry)
	}
	return append(filtered, currentSandboxPreflightEnvironment+"=1")
}

func runCurrentSandboxAudioSmoke(ctx context.Context, stdout, stderr io.Writer) error {
	smokeScript, err := filepath.Abs(filepath.Join("cmd", "task", "assets", "native-audio-connection-smoke.ps1"))
	if err != nil {
		return fmt.Errorf("resolve current-Sandbox audio smoke script: %w", err)
	}
	reaperScript, err := filepath.Abs(filepath.Join("cmd", "task", "assets", "native-audio-reaper-smoke.lua"))
	if err != nil {
		return fmt.Errorf("resolve current-Sandbox REAPER smoke script: %w", err)
	}
	for _, path := range []string{smokeScript, reaperScript} {
		if _, err := os.Stat(path); err != nil {
			return fmt.Errorf("find current-Sandbox audio smoke asset %s: %w", path, err)
		}
	}
	powerShell := filepath.Join(os.Getenv("SystemRoot"), "System32", "WindowsPowerShell", "v1.0", "powershell.exe")
	command := hiddenCommandContext(ctx, powerShell,
		"-NoLogo", "-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass",
		"-File", smokeScript, "-ReaperScriptPath", reaperScript)
	command.Stdout = stdout
	command.Stderr = stderr
	if err := command.Run(); err != nil {
		return fmt.Errorf("run current-Sandbox REAPER-to-AudioGridder connection smoke: %w", err)
	}
	return nil
}

func readGlobalGitSafeDirectories(ctx context.Context) ([]string, error) {
	command := hiddenCommandContext(ctx, "git", "config", "--global", "--get-all", "safe.directory")
	var output bytes.Buffer
	command.Stdout = &output
	command.Stderr = &output
	err := command.Run()
	if err != nil {
		var exitErr *exec.ExitError
		if !errors.As(err, &exitErr) || exitErr.ExitCode() != 1 {
			return nil, fmt.Errorf("read global Git safe directories: %w: %s", err, strings.TrimSpace(output.String()))
		}
	}
	text := strings.TrimSpace(output.String())
	if text == "" {
		return nil, nil
	}
	values := strings.Split(strings.ReplaceAll(text, "\r\n", "\n"), "\n")
	for _, value := range values {
		if strings.TrimSpace(value) == "" || strings.ContainsAny(value, "\r\n\x00") {
			return nil, errors.New("global Git safe-directory output is invalid")
		}
	}
	return values, nil
}

func restoreGlobalGitSafeDirectories(ctx context.Context, expected []string) error {
	current, err := readGlobalGitSafeDirectories(ctx)
	if err != nil || slices.Equal(current, expected) {
		return err
	}
	if !slices.Equal(current, currentSandboxFixtureSafeDirectories) {
		return fmt.Errorf("refuse to overwrite concurrently changed global Git safe directories: %q", current)
	}
	if len(expected) == 0 {
		command := hiddenCommandContext(ctx, "git", "config", "--global", "--unset-all", "safe.directory")
		if err := command.Run(); err != nil {
			var exitErr *exec.ExitError
			if !errors.As(err, &exitErr) || exitErr.ExitCode() != 5 {
				return fmt.Errorf("remove task-owned global Git safe directories: %w", err)
			}
		}
	} else {
		if err := hiddenCommandContext(ctx, "git", "config", "--global", "--replace-all", "safe.directory", expected[0]).Run(); err != nil {
			return fmt.Errorf("restore first global Git safe directory: %w", err)
		}
		for _, value := range expected[1:] {
			if err := hiddenCommandContext(ctx, "git", "config", "--global", "--add", "safe.directory", value).Run(); err != nil {
				return fmt.Errorf("restore global Git safe directory %s: %w", value, err)
			}
		}
	}
	restored, err := readGlobalGitSafeDirectories(ctx)
	if err != nil {
		return err
	}
	if !slices.Equal(restored, expected) {
		return fmt.Errorf("global Git safe directories were not restored: got %q want %q", restored, expected)
	}
	return nil
}

func currentSandboxTestEnvironment(payloadDirectory string) []string {
	filtered := make([]string, 0, len(os.Environ())+2)
	for _, entry := range os.Environ() {
		name, _, found := strings.Cut(entry, "=")
		if !found || strings.EqualFold(name, currentSandboxNativeEnvironment) ||
			strings.EqualFold(name, currentSandboxPayloadEnvironment) ||
			strings.EqualFold(name, currentSandboxStackEnvironment) ||
			strings.EqualFold(name, fastTestsEnvironment) {
			continue
		}
		filtered = append(filtered, entry)
	}
	filtered = append(filtered, currentSandboxNativeEnvironment+"=1")
	if payloadDirectory != "" {
		filtered = append(filtered, currentSandboxPayloadEnvironment+"="+payloadDirectory)
	}
	return filtered
}

func inspectCurrentSandboxIdentity(ctx context.Context) (currentSandboxIdentity, error) {
	script, err := filepath.Abs(filepath.Join("cmd", "task", "assets", "current-sandbox-identity.ps1"))
	if err != nil {
		return currentSandboxIdentity{}, fmt.Errorf("resolve current-Sandbox identity script: %w", err)
	}
	if _, err := os.Stat(script); err != nil {
		return currentSandboxIdentity{}, fmt.Errorf("find current-Sandbox identity script: %w", err)
	}
	powerShell := filepath.Join(os.Getenv("SystemRoot"), "System32", "WindowsPowerShell", "v1.0", "powershell.exe")
	command := hiddenCommandContext(ctx, powerShell, "-NoLogo", "-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", script)
	var output bytes.Buffer
	command.Stdout = &output
	command.Stderr = &output
	if err := command.Run(); err != nil {
		return currentSandboxIdentity{}, fmt.Errorf("inspect current Sandbox SSH and Herdr identity: %w: %s", err, strings.TrimSpace(output.String()))
	}
	decoder := json.NewDecoder(&output)
	decoder.DisallowUnknownFields()
	var identity currentSandboxIdentity
	if err := decoder.Decode(&identity); err != nil {
		return currentSandboxIdentity{}, fmt.Errorf("decode current Sandbox SSH and Herdr identity: %w", err)
	}
	if err := decoder.Decode(&struct{}{}); !errors.Is(err, io.EOF) {
		return currentSandboxIdentity{}, errors.New("decode current Sandbox SSH and Herdr identity: trailing data")
	}
	if identity.SchemaVersion != 1 || identity.SSHD.Role != "sshd-service" || identity.SSHD.PID <= 0 || len(identity.Herdr) < 1 {
		return currentSandboxIdentity{}, errors.New("current Sandbox SSH and Herdr identity is incomplete")
	}
	serverCount := 0
	for _, process := range identity.Herdr {
		if process.Role == "server" {
			serverCount++
		}
		if process.PID <= 0 || process.SessionID < 0 || process.CreationUTC == "" || !filepath.IsAbs(process.Executable) {
			return currentSandboxIdentity{}, fmt.Errorf("current Sandbox Herdr %s identity is invalid", process.Role)
		}
	}
	if serverCount != 1 || !filepath.IsAbs(identity.SSHD.Executable) || identity.SSHD.CreationUTC == "" {
		return currentSandboxIdentity{}, errors.New("current Sandbox server or SSH service identity is invalid")
	}
	sort.Slice(identity.Herdr, func(left, right int) bool { return identity.Herdr[left].PID < identity.Herdr[right].PID })
	return identity, nil
}

func verifyCurrentSandboxIdentityPreserved(before, after currentSandboxIdentity) error {
	afterByPID := make(map[int]currentSandboxProcessIdentity, len(after.Herdr))
	for _, process := range after.Herdr {
		afterByPID[process.PID] = process
	}
	for _, expected := range before.Herdr {
		actual, found := afterByPID[expected.PID]
		if !found || actual != expected {
			return fmt.Errorf("current-Sandbox provisioning changed Herdr %s process identity: before=%+v after=%+v", expected.Role, expected, actual)
		}
	}
	if after.SSHD != before.SSHD {
		return fmt.Errorf("current-Sandbox provisioning changed OpenSSH service identity: before=%+v after=%+v", before.SSHD, after.SSHD)
	}
	return nil
}
