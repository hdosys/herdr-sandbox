package sandbox

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"
)

func TestDevelopmentIncompleteGuidanceKeepsUsabilityAndFailureDistinct(t *testing.T) {
	var output bytes.Buffer
	writeDevelopmentIncompleteGuidance(&output, "sandbox refresh")
	for _, want := range []string{
		"Sandbox is running", "Attach now with `sandbox attach` to use Herdr",
		"Already provisioned tools remain usable", "failed or unfinished setup may be unavailable",
		"run `sandbox refresh`", "Do not run `sandbox down`",
	} {
		if !strings.Contains(output.String(), want) {
			t.Fatalf("missing guidance %q in %q", want, output.String())
		}
	}
	failure := &developmentProvisioningError{failures: []string{"project audio: REAPER failed"}}
	for _, want := range []string{"development setup incomplete", "failed steps: 1", "project audio: REAPER failed"} {
		if !strings.Contains(failure.Error(), want) {
			t.Fatalf("error hides incomplete development: %q", failure.Error())
		}
	}
	if strings.Contains(failure.Error(), "ready") {
		t.Fatal("component failure claims readiness before the connection was verified")
	}
	t.Log(output.String() + "sandbox: " + failure.Error())
}

func TestGuestProvisioningRetriesCorrectedProfileInWindowsPowerShell51(t *testing.T) {
	// This isolated production transport/profile boundary is part of the fast gate.
	t.Setenv(fastTestsEnvironment, "")
	root := t.TempDir()
	guestRoot := filepath.Join(root, "guest")
	workspaces := filepath.Join(root, "workspaces")
	project := filepath.Join(workspaces, "project")
	source := filepath.Join(root, "source")
	projects := filepath.Join(source, "projects")
	workingProject := filepath.Join(workspaces, "working")
	statusRoot := filepath.Join(root, "status")
	for _, directory := range []string{project, projects, workingProject, statusRoot} {
		if err := os.MkdirAll(directory, 0o700); err != nil {
			t.Fatal(err)
		}
	}
	base, err := os.ReadFile(filepath.Join("testdata", "retry-provisioning-base.ps1"))
	if err != nil {
		t.Fatal(err)
	}
	productionBase, err := os.ReadFile(filepath.Join("..", "..", "provisioning", "base.ps1"))
	if err != nil {
		t.Fatal(err)
	}
	files := map[string][]byte{
		baseProvisioningName: base, stackProvisioningName: productionBase,
		userProvisioningName: []byte("# no user customization"), provisioningProcessName: provisioningProcessSource,
		playwrightAccessName: playwrightAccessScript, apifyAccessName: apifyAccessScript,
		oracleResearchPatchName: oracleResearchPatch, "oracle-patch.json": oraclePatchManifest,
		guestFinalizationName: guestFinalizationScript, wingetPackagePlanFileName: []byte("{}"),
		toolVersionPlanFileName: []byte("{}"), workspaceManifestName: []byte("{}"),
	}
	for name, data := range files {
		if err := os.WriteFile(filepath.Join(source, name), data, 0o600); err != nil {
			t.Fatal(err)
		}
	}
	profile := filepath.Join(projects, "project.ps1")
	workingProfile := filepath.Join(projects, "working.ps1")
	if err := os.WriteFile(workingProfile, []byte("param($ProjectDirectory)\n[IO.File]::AppendAllText((Join-Path $ProjectDirectory 'accepted.txt'), 'working')"), 0o600); err != nil {
		t.Fatal(err)
	}
	snapshot := provisioningSnapshot{Directory: source, ProcessOwnerPath: filepath.Join(source, provisioningProcessName),
		PackagePlanPath: filepath.Join(source, wingetPackagePlanFileName), ToolVersionPlanPath: filepath.Join(source, toolVersionPlanFileName),
		WorkspaceManifestPath: filepath.Join(source, workspaceManifestName), ProjectScriptsDirectory: projects,
		Workspaces: []workspacePlan{{Name: "project", ProvisioningPath: profile}, {Name: "working", ProvisioningPath: workingProfile}}}
	for index, profileScript := range []string{
		"param($ProjectDirectory)\nthrow 'intentional project failure'",
		"param($ProjectDirectory)\n[IO.File]::WriteAllText((Join-Path $ProjectDirectory 'accepted.txt'), 'corrected')",
		"param($ProjectDirectory)\nthrow 'intentional project failure'",
	} {
		if err := os.WriteFile(profile, []byte(profileScript), 0o600); err != nil {
			t.Fatal(err)
		}
		if index == 2 {
			if err := os.WriteFile(filepath.Join(source, userProvisioningName), []byte("throw 'intentional required failure'"), 0o600); err != nil {
				t.Fatal(err)
			}
		}
		archive, err := buildReprovisionArchive(snapshot)
		if err != nil {
			t.Fatal(err)
		}
		digest := fmt.Sprintf("%x", sha256.Sum256(archive))
		attempt := fmt.Sprintf("20261002-12000%d-abcdef12", index)
		launcherScript := buildReprovisionLauncher(digest, len(archive), 2, attempt, "HerdrSandbox-ExplorerRestart-"+attempt, false, provisioningSnapshot{Resume: index > 0})
		launcherScript = strings.ReplaceAll(launcherScript, guestWorkspacesDirectory, workspaces)
		launcherScript = strings.ReplaceAll(launcherScript, `C:\SandboxStatus`, statusRoot)
		launcher := sshArchiveLauncherBytes(launcherScript)
		command := buildSSHArchiveTransportCommand(digest, len(archive), launcher, 30*time.Second, attempt)
		command = strings.ReplaceAll(command, guestRootDirectory, guestRoot)
		output, runErr := runLocalSSHTransport(t, command, launcher, archive, nil)
		result, err := decodeReprovisionResult(output)
		if index == 2 {
			if runErr == nil || !strings.Contains(string(output), "intentional project failure") || !strings.Contains(string(output), "intentional required failure") {
				t.Fatalf("required failure lost earlier independent failure: %v: %s", runErr, output)
			}
		} else if runErr != nil || err != nil || result.ArchiveSHA256 != digest || result.ProjectCount != 2 {
			t.Fatalf("same-guest provisioning result failed: run=%v decode=%v output=%s", runErr, err, output)
		}
		if index == 0 {
			if len(result.Failures) != 1 || !strings.Contains(result.Failures[0], `workspace "project"`) || !strings.Contains(result.Failures[0], "intentional project failure") {
				t.Fatalf("project failure not preserved: %v: %s", runErr, output)
			}
		} else if index == 1 && len(result.Failures) != 0 {
			t.Fatalf("corrected same-guest retry retained failures: %v", result.Failures)
		}
		if data, err := os.ReadFile(filepath.Join(workingProject, "accepted.txt")); err != nil || string(data) != "working" {
			t.Fatalf("independent project did not finish: %q %v", data, err)
		}
		entries, err := os.ReadDir(filepath.Join(guestRoot, "staging"))
		if err != nil || len(entries) != 0 {
			t.Fatalf("provisioning left attempt input: %v %v", entries, err)
		}
	}
	if data, err := os.ReadFile(filepath.Join(project, "accepted.txt")); err != nil || string(data) != "corrected" {
		t.Fatalf("corrected profile did not execute in the same project: %q %v", data, err)
	}
}

func TestOptionalProvisioningDoesNotBlockReadyConnection(t *testing.T) {
	connection := Connection{GuestIP: "192.0.2.1", HerdrVersion: "test"}
	var output bytes.Buffer
	var phase string
	update := func(value, _ string) error { phase = value; return nil }
	got, err := finishDevelopmentProvisioning(connection, &developmentProvisioningError{optional: []string{"TTS unavailable"}}, update, &output)
	if err != nil || got.GuestIP != connection.GuestIP || phase != "" || !strings.Contains(output.String(), "optional features unavailable") {
		t.Fatalf("optional failure blocked ready connection: %#v %v %s", got, err, output.String())
	}
	_, err = finishDevelopmentProvisioning(connection, &developmentProvisioningError{failures: []string{"project failed"}}, update, &output)
	if err == nil || phase != "development-incomplete" {
		t.Fatalf("required failure was hidden: %v %q", err, phase)
	}
}

func TestProvisioningStepContinuationInWindowsPowerShell51(t *testing.T) {
	// Real script scopes and atomic state publication cannot be proved by Go-only tests.
	t.Setenv(fastTestsEnvironment, "")
	setup := provisioningPowerShellFunctionSetup(t, provisioningPowerShellFunctionSource{
		path:  filepath.Join("..", "..", "provisioning", "base.ps1"),
		names: []string{"Get-ProvisioningBoundedDiagnosticText", "Test-ProvisioningTerminalError", "Get-ProvisioningStepFingerprint", "Initialize-ProvisioningSteps", "Save-ProvisioningSteps", "Invoke-ProvisioningStep", "Invoke-ProvisioningIndependentStep", "Invoke-ProvisioningStackStep", "Invoke-ProvisioningExtensionScript", "Get-ProvisioningPackagePrerequisites", "Get-ProvisioningPackageJobs", "Prepare-ProvisioningWinGet", "Test-ProvisioningPreparation", "Test-ProvisioningWorkstation"},
	}, provisioningPowerShellFunctionSource{
		path:  filepath.Join("..", "..", "provisioning", "stacks.ps1"),
		names: []string{"Install-HyperFramesStack", "Install-StackHyperFramesOptionalTTS", "Assert-StackSupertonicRuntime", "Install-StackVisualStudioBuildTools"},
	})
	fixture, err := os.ReadFile(filepath.Join("testdata", "provisioning-continuation.ps1"))
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(t.TempDir(), "continuation.ps1")
	if err := os.WriteFile(path, []byte("$ErrorActionPreference = 'Stop'\nSet-StrictMode -Version 2.0\n"+setup+string(fixture)), 0o600); err != nil {
		t.Fatal(err)
	}
	command := hiddenCommand(mustWindowsPowerShellPath(t), "-NoLogo", "-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", path)
	command.Env = slices.DeleteFunc(os.Environ(), func(entry string) bool {
		name, _, _ := strings.Cut(entry, "=")
		return strings.EqualFold(name, "PSModulePath")
	})
	if output, err := command.CombinedOutput(); err != nil || !strings.Contains(string(output), "verified selective continuation") {
		t.Fatalf("selective continuation failed: %v: %s", err, output)
	}
}

func TestGuestWorkspaceFinalizationRetriesWithoutDuplicatesInWindowsPowerShell51(t *testing.T) {
	requireExternalBoundaryTest(t, "Windows PowerShell 5.1 workspace finalization retry")
	fixture, err := os.ReadFile(filepath.Join("testdata", "retry-workspaces.ps1"))
	if err != nil {
		t.Fatal(err)
	}
	setup := provisioningPowerShellFunctionSetup(t, provisioningPowerShellFunctionSource{
		path: filepath.Join("assets", guestFinalizationName), names: []string{"Initialize-GuestWorkspaces"},
	})
	script := "$ErrorActionPreference = 'Stop'\nSet-StrictMode -Version 2.0\n" + setup + string(fixture)
	path := filepath.Join(t.TempDir(), "retry-workspaces.ps1")
	if err := os.WriteFile(path, []byte(script), 0o600); err != nil {
		t.Fatal(err)
	}
	command := hiddenCommand(mustWindowsPowerShellPath(t), "-NoLogo", "-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", path)
	if output, err := command.CombinedOutput(); err != nil || strings.TrimSpace(string(output)) != "verified" {
		t.Fatalf("workspace finalization retry failed: %v: %s", err, output)
	}
}

func TestRetainedRunPlanRequiresCompatibleExistingLaunchPlan(t *testing.T) {
	root := t.TempDir()
	dataDirectory := filepath.Join(root, "data")
	runID := "20260725-121936-0d9549e4"
	runDirectory := filepath.Join(dataDirectory, "runs", runID)
	inputDirectory := filepath.Join(runDirectory, "input")
	statusDirectory := filepath.Join(runDirectory, "status")
	cacheDirectory := filepath.Join(root, "cache")
	worktreeDirectory := filepath.Join(root, "worktrees")
	workspaceDirectory := filepath.Join(root, "workspace")
	for _, directory := range []string{inputDirectory, statusDirectory, filepath.Join(dataDirectory, "identity"), cacheDirectory, worktreeDirectory, workspaceDirectory} {
		if err := os.MkdirAll(directory, 0o700); err != nil {
			t.Fatal(err)
		}
	}
	configurationDirectory := filepath.Join(workspaceDirectory, projectConfigurationName)
	if err := os.MkdirAll(configurationDirectory, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(configurationDirectory, projectProvisioningName), []byte("Write-Output 'fixture'\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	inputDirectory, err := canonicalMappedDirectory(inputDirectory)
	if err != nil {
		t.Fatal(err)
	}
	statusDirectory, err = canonicalMappedDirectory(statusDirectory)
	if err != nil {
		t.Fatal(err)
	}
	cacheDirectory, err = canonicalMappedDirectory(cacheDirectory)
	if err != nil {
		t.Fatal(err)
	}
	worktreeDirectory, err = canonicalMappedDirectory(worktreeDirectory)
	if err != nil {
		t.Fatal(err)
	}
	workspaceDirectory, err = canonicalMappedDirectory(workspaceDirectory)
	if err != nil {
		t.Fatal(err)
	}
	terminal := testStableWindowsTerminalConfiguration()
	packages, err := resolveWingetPackagePlan(wingetPackageConfiguration{Remove: []string{}, Add: []string{}, Versions: map[string]string{}}, terminal)
	if err != nil {
		t.Fatal(err)
	}
	provisioning := provisioningPlan{
		CacheDirectory:    cacheDirectory,
		WorktreeDirectory: worktreeDirectory,
		MemoryMB:          4096,
		Packages:          packages,
		WindowsTerminal:   terminal,
		Workspaces: []workspacePlan{{
			Name:             "project",
			HostDirectory:    workspaceDirectory,
			GuestDirectory:   guestWorkspaceDirectory("project"),
			ProvisioningPath: filepath.Join(workspaceDirectory, projectConfigurationName, projectProvisioningName),
			Active:           true,
		}},
	}
	config, err := renderConfigWithWorktreeDirectory(inputDirectory, statusDirectory, cacheDirectory, worktreeDirectory, provisioning.Mounts, provisioning.Workspaces, 4096, provisioning.AudioOutput, provisioning.AudioInput)
	if err != nil {
		t.Fatal(err)
	}
	configPath := filepath.Join(runDirectory, applicationName+".wsb")
	if err := os.WriteFile(configPath, config, 0o600); err != nil {
		t.Fatal(err)
	}
	active := activeSession{RunID: runID, ConfigPath: configPath, ExecutablePath: filepath.Join(root, "WindowsSandbox.exe")}
	plan, err := retainedRunPlan(active, provisioning, 4096)
	if err != nil {
		t.Fatalf("retainedRunPlan: %v", err)
	}
	if plan.ID != runID || plan.DataDirectory != dataDirectory || plan.WorktreeDirectory != worktreeDirectory || len(plan.Workspaces) != 1 {
		t.Fatalf("retained plan = %#v", plan)
	}
	withOpenCode, err := resolveWingetPackagePlan(defaultWingetPackageConfiguration(), terminal)
	if err != nil {
		t.Fatal(err)
	}
	provisioning.Packages = withOpenCode
	provisioning.CredentialSync = credentialSyncConfiguration{OpenCode: true, GitHubCLI: true}
	plan, err = retainedRunPlan(active, provisioning, 4096)
	if err != nil || !plan.Packages.enabled(packageOpenCode) || plan.CredentialSync != provisioning.CredentialSync {
		t.Fatalf("retained dynamic plan = %#v, error = %v", plan, err)
	}
	legacyConfig := bytes.Replace(config, []byte(`,&#39;-AudioPlayback&#39;,&#39;Disabled&#39;`), nil, 1)
	if bytes.Equal(legacyConfig, config) {
		t.Fatal("current default-silent WSB has no explicit audio launch identity")
	}
	if err := os.WriteFile(configPath, legacyConfig, 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := retainedRunPlan(active, provisioning, 4096); err == nil || !strings.Contains(err.Error(), "audio output") {
		t.Fatalf("legacy retained audio output plan error = %v", err)
	}
	if err := os.WriteFile(configPath, config, 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := retainedRunPlan(active, provisioning, 8192); err == nil || !strings.Contains(err.Error(), "memory") || !strings.Contains(err.Error(), "differ from the ready Sandbox") {
		t.Fatalf("changed retained plan error = %v", err)
	}
	provisioning.WorktreeDirectory = ""
	if _, err := retainedRunPlan(active, provisioning, 4096); err == nil || !strings.Contains(err.Error(), "worktree directory") {
		t.Fatalf("changed retained worktree directory error = %v", err)
	}
	provisioning.WorktreeDirectory = worktreeDirectory
	provisioning.AudioOutput = true
	if _, err := retainedRunPlan(active, provisioning, 4096); err == nil || !strings.Contains(err.Error(), "audio output") {
		t.Fatalf("changed retained audio output selection error = %v", err)
	}
	provisioning.AudioOutput = false
	provisioning.AudioInput = true
	if _, err := retainedRunPlan(active, provisioning, 4096); err == nil || !strings.Contains(err.Error(), "audio input") {
		t.Fatalf("changed retained audio input selection error = %v", err)
	}
	provisioning.AudioInput = false
	provisioning.Tailscale = true
	if _, err := retainedRunPlan(active, provisioning, 4096); err == nil || !strings.Contains(err.Error(), "Tailscale identity selection differs") {
		t.Fatalf("changed retained Tailscale selection error = %v", err)
	}
	active.Tailscale = true
	plan, err = retainedRunPlan(active, provisioning, 4096)
	if err != nil || !plan.Tailscale {
		t.Fatalf("matching retained Tailscale plan = %#v, error = %v", plan, err)
	}
	previousKeys := []string{testEd25519PublicKey(1)}
	if err := writeRemoteSSHAuthorizedKeysInput(filepath.Join(runDirectory, "input"), previousKeys); err != nil {
		t.Fatal(err)
	}
	provisioning.RemoteSSHAuthorizedKeys = []string{testEd25519PublicKey(1), testEd25519PublicKey(2)}
	plan, differences, err := retainedRunPlanDetails(active, provisioning, 4096)
	if err != nil || len(differences) != 0 || !sameRemoteSSHAuthorizedKeys(plan.RemoteSSHAuthorizedKeys, previousKeys) {
		t.Fatalf("pending keys were treated as a fixed launch change or falsely marked applied: plan=%+v differences=%v error=%v", plan, differences, err)
	}
	if _, err := retainedRunPlan(active, provisioning, 4096); err != nil {
		t.Fatalf("key-only refresh demanded a new guest: %v", err)
	}
	stored, err := readRemoteSSHAuthorizedKeysInput(filepath.Join(runDirectory, "input"))
	if err != nil || !sameRemoteSSHAuthorizedKeys(stored, previousKeys) {
		t.Fatalf("planning advanced authorization without a live update: keys=%v error=%v", stored, err)
	}
	if err := writeRemoteSSHAuthorizedKeysInput(filepath.Join(runDirectory, "input"), provisioning.RemoteSSHAuthorizedKeys); err != nil {
		t.Fatal(err)
	}
	plan, err = retainedRunPlan(active, provisioning, 4096)
	if err != nil || !sameRemoteSSHAuthorizedKeys(plan.RemoteSSHAuthorizedKeys, provisioning.RemoteSSHAuthorizedKeys) {
		t.Fatalf("matching retained remote keys plan = %#v, error = %v", plan.RemoteSSHAuthorizedKeys, err)
	}
}

func TestCredentialSyncRunsBeforeUnchangedRetainedProvisioning(t *testing.T) {
	root := t.TempDir()
	input := filepath.Join(root, "input")
	previous := filepath.Join(input, "provisioning", wingetPackagePlanFileName)
	current := filepath.Join(root, "snapshot", wingetPackagePlanFileName)
	for _, directory := range []string{filepath.Dir(previous), filepath.Dir(current)} {
		if err := os.MkdirAll(directory, 0o700); err != nil {
			t.Fatal(err)
		}
	}
	writeTestFile(t, previous, `{"schemaVersion":1,"defaults":[],"additions":[]}`)
	writeTestFile(t, current, `{"schemaVersion":1,"defaults":[],"additions":[]}`)
	plan := runPlan{InputDirectory: input}
	snapshot := provisioningSnapshot{PackagePlanPath: current}
	credentials := credentialSyncConfiguration{OpenCode: true, ClaudeCode: true, Codex: true, GitHubCLI: true, Pi: true, TradingView: true}
	if !shouldSyncCredentialsBeforeRetainedProvisioning(plan, snapshot, credentials) {
		t.Fatal("unchanged retained package plan did not schedule early credential sync")
	}
	if shouldSyncCredentialsBeforeRetainedProvisioning(plan, snapshot, credentialSyncConfiguration{}) {
		t.Fatal("disabled credentials scheduled early credential sync")
	}
	writeTestFile(t, current, `{"schemaVersion":1,"defaults":[{"id":"Anomaly.OpenCode","version":""}],"additions":[]}`)
	if shouldSyncCredentialsBeforeRetainedProvisioning(plan, snapshot, credentials) {
		t.Fatal("changed retained package plan scheduled credential sync before package provisioning")
	}
}

func TestBuildReprovisionArchiveContainsOnlyCurrentProvisioningSnapshot(t *testing.T) {
	directory := t.TempDir()
	projects := filepath.Join(directory, "projects")
	if err := os.MkdirAll(projects, 0o700); err != nil {
		t.Fatal(err)
	}
	files := map[string]string{
		baseProvisioningName:                 "base",
		stackProvisioningName:                "stacks",
		userProvisioningName:                 "user",
		provisioningProcessName:              "process",
		playwrightAccessName:                 string(playwrightAccessScript),
		oracleResearchPatchName:              string(oracleResearchPatch),
		"oracle-patch.json":                  string(oraclePatchManifest),
		apifyAccessName:                      string(apifyAccessScript),
		guestFinalizationName:                string(guestFinalizationScript),
		wingetPackagePlanFileName:            "packages",
		toolVersionPlanFileName:              "tools",
		workspaceManifestName:                "workspaces",
		filepath.Join("projects", "one.ps1"): "project",
	}
	for name, contents := range files {
		if err := os.WriteFile(filepath.Join(directory, name), []byte(contents), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	snapshot := provisioningSnapshot{
		Directory:               directory,
		ProcessOwnerPath:        filepath.Join(directory, provisioningProcessName),
		ProjectScriptsDirectory: projects,
		PackagePlanPath:         filepath.Join(directory, wingetPackagePlanFileName),
		ToolVersionPlanPath:     filepath.Join(directory, toolVersionPlanFileName),
		WorkspaceManifestPath:   filepath.Join(directory, workspaceManifestName),
		Workspaces: []workspacePlan{
			{Name: "one", ProvisioningPath: filepath.Join(projects, "one.ps1")},
			{Name: "plain"},
		},
	}
	data, err := buildReprovisionArchive(snapshot)
	if err != nil {
		t.Fatalf("buildReprovisionArchive: %v", err)
	}
	reader, err := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	if err != nil {
		t.Fatal(err)
	}
	entries := map[string]bool{}
	for _, file := range reader.File {
		entries[file.Name] = true
	}
	for expected := range files {
		expected = filepath.ToSlash(expected)
		if !entries[expected] {
			t.Fatalf("archive is missing %s: %#v", expected, entries)
		}
	}
	if len(entries) != len(files) {
		t.Fatalf("archive entries = %#v", entries)
	}
}

func TestDecodeReprovisionResultIsStrict(t *testing.T) {
	valid := []byte(`{"schemaVersion":5,"archiveSha256":"abc","projectCount":3,"explorerRestartPrepared":true,"explorerRestartId":"20260801-080000-1234abcd","explorerRestartTaskName":"HerdrSandbox-ExplorerRestart-20260801-080000-1234abcd","failures":[],"optionalFailures":[]}`)
	result, err := decodeReprovisionResult(valid)
	if err != nil || result.ProjectCount != 3 || !result.ExplorerRestartPrepared {
		t.Fatalf("result = %#v, error = %v", result, err)
	}
	for _, invalid := range [][]byte{
		bytes.Replace(valid, []byte(`"optionalFailures":[]`), []byte(`"optionalFailures":null`), 1),
		bytes.Replace(valid, []byte(`"failures":[]`), []byte(`"failures":null`), 1),
		bytes.Replace(valid, []byte(`"failures":[]`), []byte(`"failures":[""]`), 1),
		bytes.Replace(valid, []byte(`"failures":[]`), []byte(`"failures":[1]`), 1),
		[]byte(`{"schemaVersion":2,"archiveSha256":"abc","projectCount":3,"explorerRestartPrepared":true,"explorerRestartId":"id","explorerRestartTaskName":"task","extra":true}`),
		[]byte(`{"schemaVersion":2,"archiveSha256":"abc","projectCount":3,"explorerRestartId":"id","explorerRestartTaskName":"task"}`),
		append(append([]byte{}, valid...), []byte(` {}`)...),
	} {
		if _, err := decodeReprovisionResult(invalid); err == nil {
			t.Fatalf("invalid result decoded: %s", invalid)
		}
	}
}

func TestExplorerRestartStatusContract(t *testing.T) {
	restartID := "20260801-080000-1234abcd"
	taskName := "HerdrSandbox-ExplorerRestart-" + restartID
	valid := []explorerRestartStatus{
		{SchemaVersion: 1, RestartID: restartID, TaskName: taskName, State: explorerRestartStatusPending, SessionID: 1, StoppedPIDs: []int{10}},
		{SchemaVersion: 1, RestartID: restartID, TaskName: taskName, State: explorerRestartStatusSucceeded, SessionID: 1, StoppedPIDs: []int{10}, StartedPIDs: []int{11}},
		{SchemaVersion: 1, RestartID: restartID, TaskName: taskName, State: explorerRestartStatusFailed, SessionID: 1, Message: "restart failed"},
	}
	for _, status := range valid {
		if err := status.validate(); err != nil {
			t.Fatalf("valid Explorer restart status %#v: %v", status, err)
		}
	}
	invalid := []explorerRestartStatus{
		{SchemaVersion: 2, RestartID: restartID, TaskName: taskName, State: explorerRestartStatusPending, SessionID: 1, StoppedPIDs: []int{10}},
		{SchemaVersion: 1, RestartID: restartID, TaskName: taskName, State: explorerRestartStatusPending, SessionID: 0, StoppedPIDs: []int{10}},
		{SchemaVersion: 1, RestartID: restartID, TaskName: taskName, State: explorerRestartStatusPending, SessionID: 1},
		{SchemaVersion: 1, RestartID: restartID, TaskName: taskName, State: explorerRestartStatusSucceeded, SessionID: 1, StoppedPIDs: []int{10}, StartedPIDs: []int{10}},
		{SchemaVersion: 1, RestartID: restartID, TaskName: taskName, State: explorerRestartStatusFailed, SessionID: 1},
		{SchemaVersion: 1, RestartID: restartID, TaskName: taskName, State: explorerRestartStatusFailed, SessionID: 1, StartedPIDs: []int{0}, Message: "failed before a process started"},
		{SchemaVersion: 1, RestartID: restartID, TaskName: taskName, State: "unknown", SessionID: 1, StoppedPIDs: []int{10}},
	}
	for _, status := range invalid {
		if err := status.validate(); err == nil {
			t.Fatalf("invalid Explorer restart status succeeded: %#v", status)
		}
	}
	if err := valid[0].validatePrepared(restartID, taskName); err != nil {
		t.Fatal(err)
	}
	if err := valid[0].validatePrepared("another-request", taskName); err == nil {
		t.Fatal("foreign prepared request accepted")
	}
	if err := valid[1].validatePrepared(restartID, taskName); err == nil {
		t.Fatal("terminal task accepted for activation")
	}
	path := filepath.Join(t.TempDir(), "explorer-restart.json")
	data := []byte(`{"schemaVersion":1,"restartId":"20260801-080000-1234abcd","taskName":"HerdrSandbox-ExplorerRestart-20260801-080000-1234abcd","state":"succeeded","sessionId":1,"stoppedPids":[10],"startedPids":[11],"message":""}`)
	if err := os.WriteFile(path, data, 0o600); err != nil {
		t.Fatal(err)
	}
	decoded, found, err := readOptionalStatus[explorerRestartStatus](path)
	if err != nil || !found || decoded.RestartID != restartID {
		t.Fatalf("read Explorer restart status = %#v, found=%t, error=%v", decoded, found, err)
	}
}

func TestBuildReprovisionLauncherUsesBoundedArchiveInputAndHiddenGuestState(t *testing.T) {
	digest := strings.Repeat("a", 64)
	restartID := "20260801-080000-1234abcd"
	taskName := "HerdrSandbox-ExplorerRestart-" + restartID
	launcher := buildReprovisionLauncher(digest, 1234, 2, restartID, taskName, false, provisioningSnapshot{AudioOutput: true})
	if !strings.Contains(launcher, "$audioOutputEnabled = $true") || !strings.Contains(launcher, "$audioInputEnabled = $false") {
		t.Fatal("desktop preferences lost the fixed audio selections")
	}
	for _, required := range []string{
		"[Console]::OpenStandardInput()",
		"$expectedArchiveLength = [long]1234",
		"Provisioning archive SHA-256 mismatch",
		"function Remove-GuestArchiveStaging",
		"staging cleanup did not remove all input",
		"Join-Path $PSScriptRoot 'staging'",
		"provisioning-" + restartID,
		"Assert-GuestArchiveTree",
		"New-Item -ItemType Directory -Path $projectsDirectory -Force",
		`$env:HERDR_SANDBOX_STATUS_DIRECTORY = 'C:\SandboxStatus'`,
		"HERDR_SANDBOX_EXPLORER_RESTART_PREPARED",
		"explorerRestartPrepared = $explorerRestartPrepared",
		restartID,
		taskName,
		`-UserProvisioningPath (Join-Path $expanded 'user.ps1')`,
		`-ProcessOwnerPath (Join-Path $expanded 'provisioning-process.cs')`,
		"*>&1",
	} {
		if !strings.Contains(launcher, required) {
			t.Fatalf("retained provisioning launcher is missing %q", required)
		}
	}
	if strings.Contains(launcher, "Remove-Item -LiteralPath $archive -Force -ErrorAction SilentlyContinue") ||
		strings.Contains(launcher, "Remove-Item -LiteralPath $expanded -Recurse -Force -ErrorAction SilentlyContinue") {
		t.Fatal("retained provisioning launcher silently ignores staging cleanup")
	}
	if strings.Contains(launcher, "$env:TEMP") {
		t.Fatal("retained provisioning launcher stages input outside the canonical guest root")
	}
}
