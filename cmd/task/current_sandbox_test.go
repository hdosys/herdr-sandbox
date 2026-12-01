package main

import (
	"context"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"
)

func TestCurrentSandboxAudioConnection(t *testing.T) {
	if os.Getenv(currentSandboxNativeEnvironment) != "1" {
		t.Skip("explicit current-Sandbox audio acceptance")
	}
	if runtime.GOOS != "windows" || !strings.EqualFold(os.Getenv("USERNAME"), "WDAGUtilityAccount") {
		t.Fatal("audio acceptance refuses host execution")
	}
	t.Chdir(filepath.Join("..", ".."))
	ctx, cancel := context.WithTimeout(t.Context(), 8*time.Minute)
	defer cancel()
	before, err := inspectCurrentSandboxIdentity(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if err := runCurrentSandboxAudioSmoke(ctx, os.Stdout, os.Stderr); err != nil {
		t.Error(err)
	}
	after, err := inspectCurrentSandboxIdentity(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if err := verifyCurrentSandboxIdentityPreserved(before, after); err != nil {
		t.Error(err)
	}
}

func TestCurrentSandboxGatesRejectHostBeforeExecution(t *testing.T) {
	t.Setenv("USERNAME", "host-fixture")
	for _, args := range [][]string{
		{"native-current-sandbox"},
		{"native-current-sandbox", "--stack", "oracle"},
		{"provisioning-preflight"},
	} {
		err := run(t.Context(), args, io.Discard, io.Discard)
		if err == nil || !strings.Contains(err.Error(), "inside the running Windows Sandbox, not on the host") {
			t.Fatalf("%v host rejection = %v", args, err)
		}
	}
}

func TestCurrentSandboxEnvironmentCannotSkipNativeChecks(t *testing.T) {
	t.Setenv(fastTestsEnvironment, "1")
	t.Setenv(currentSandboxStackEnvironment, "oracle")
	t.Setenv(currentSandboxPayloadEnvironment, "unrelated-payload")
	for _, value := range currentSandboxTestEnvironment("") {
		name, _, _ := strings.Cut(value, "=")
		if strings.EqualFold(name, fastTestsEnvironment) || strings.EqualFold(name, currentSandboxStackEnvironment) || strings.EqualFold(name, currentSandboxPayloadEnvironment) {
			t.Fatalf("native check inherited selection or skip state: %s", name)
		}
	}
}

func TestRestoreGlobalGitSafeDirectoriesPreservesExistingEntries(t *testing.T) {
	if runtime.GOOS != "windows" {
		t.Skip("Windows Git configuration regression")
	}
	git, err := exec.LookPath("git")
	if err != nil {
		t.Skipf("git is unavailable: %v", err)
	}
	home := t.TempDir()
	config := filepath.Join(home, ".gitconfig")
	environment := append(os.Environ(), "HOME="+home, "USERPROFILE="+home, "GIT_CONFIG_GLOBAL="+config)
	run := func(args ...string) {
		t.Helper()
		command := exec.Command(git, args...)
		command.Env = environment
		if output, err := command.CombinedOutput(); err != nil {
			t.Fatalf("git %s: %v: %s", strings.Join(args, " "), err, output)
		}
	}
	run("config", "--global", "--add", "safe.directory", "C:/Workspaces/sandbox")
	run("config", "--global", "--replace-all", "safe.directory", currentSandboxFixtureSafeDirectories[0])
	for _, fixture := range currentSandboxFixtureSafeDirectories[1:] {
		run("config", "--global", "--add", "safe.directory", fixture)
	}

	t.Setenv("HOME", home)
	t.Setenv("USERPROFILE", home)
	t.Setenv("GIT_CONFIG_GLOBAL", config)
	if err := restoreGlobalGitSafeDirectories(context.Background(), []string{"C:/Workspaces/sandbox"}); err != nil {
		t.Fatal(err)
	}
	got, err := readGlobalGitSafeDirectories(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if strings.Join(got, "|") != "C:/Workspaces/sandbox" {
		t.Fatalf("safe directories = %v", got)
	}
}

func TestValidateCurrentSandboxReleaseCapacityRejectsInsufficientSpace(t *testing.T) {
	if err := validateCurrentSandboxReleaseCapacity(`C:\`, currentSandboxReleaseMinimumFreeBytes); err != nil {
		t.Fatalf("minimum release capacity: %v", err)
	}
	err := validateCurrentSandboxReleaseCapacity(`C:\`, currentSandboxReleaseMinimumFreeBytes-1)
	if err == nil || !strings.Contains(err.Error(), "requires at least 4.00 GiB") || !strings.Contains(err.Error(), "C:\\") {
		t.Fatalf("insufficient release capacity error = %v", err)
	}
}

func TestCurrentSandboxDevelopmentRejectsOptionalDegradation(t *testing.T) {
	if runtime.GOOS != "windows" {
		t.Skip("Windows PowerShell 5.1 acceptance runner")
	}
	root := t.TempDir()
	// The boundary fixture only returns component outcomes. The real acceptance
	// script must reject either failure list rather than trusting process exit 0.
	base := `param($Phase, $ProjectProvisioningDirectory, $WorkspacesDirectory, $PackagePlanPath, $UserProvisioningPath, $ProcessOwnerPath, $DevelopmentFailures, $OptionalFailures)
if ($env:ACCEPTANCE_FIXTURE_RESULT -eq 'optional') { $OptionalFailures.Add('TTS runtime unavailable') }
if ($env:ACCEPTANCE_FIXTURE_RESULT -eq 'required') { $DevelopmentFailures.Add('Compiler probe failed') }
Write-Output 'Independent work completed'
`
	if err := os.WriteFile(filepath.Join(root, "base.ps1"), []byte(base), 0o600); err != nil {
		t.Fatal(err)
	}
	script, err := filepath.Abs(filepath.Join("assets", "current-sandbox-development.ps1"))
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("USERNAME", "WDAGUtilityAccount")
	for _, result := range []string{"success", "required", "optional"} {
		t.Run(result, func(t *testing.T) {
			t.Setenv("ACCEPTANCE_FIXTURE_RESULT", result)
			ctx, cancel := context.WithTimeout(t.Context(), 15*time.Second)
			defer cancel()
			command := hiddenCommandContext(ctx, filepath.Join(os.Getenv("SystemRoot"), "System32", "WindowsPowerShell", "v1.0", "powershell.exe"),
				"-NoLogo", "-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", script, "-SnapshotDirectory", root, "-WorkspacesDirectory", root)
			output, err := command.CombinedOutput()
			if result == "success" {
				if err != nil || !strings.Contains(string(output), "passed without optional failures") {
					t.Fatalf("successful provisioning: %v: %s", err, output)
				}
			} else if err == nil || !strings.Contains(string(output), "Development verification incomplete") || !strings.Contains(string(output), map[string]string{"required": "Compiler probe failed", "optional": "TTS runtime unavailable"}[result]) {
				t.Fatalf("%s failure was not diagnosed: %v: %s", result, err, output)
			}
		})
	}
}
