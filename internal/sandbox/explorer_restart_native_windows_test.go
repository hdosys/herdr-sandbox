package sandbox

import (
	"bytes"
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

// Exercise the real noninteractive producer and interactive scheduled action.
// No package installation, SSH/Herdr restart or guest replacement is involved.
func TestCurrentSandboxDeferredExplorerRestart(t *testing.T) {
	if os.Getenv(currentSandboxNativeEnvironment) != "1" {
		t.Skip("explicit current-Sandbox desktop acceptance")
	}
	if !strings.EqualFold(os.Getenv("USERNAME"), "WDAGUtilityAccount") {
		t.Fatal("native desktop acceptance refuses host execution")
	}
	ctx, cancel := context.WithTimeout(t.Context(), 3*time.Minute)
	defer cancel()
	identityScript := filepath.Join("..", "..", "cmd", "task", "assets", "current-sandbox-identity.ps1")
	inspectInfrastructure := func(checkContext context.Context) ([]byte, error) {
		command := hiddenCommandContext(checkContext, mustWindowsPowerShellPath(t), "-NoLogo", "-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", identityScript)
		return command.CombinedOutput()
	}
	before, err := inspectInfrastructure(ctx)
	if err != nil {
		t.Fatalf("inspect current SSH/Herdr identity: %v: %s", err, before)
	}
	t.Cleanup(func() {
		checkContext, stop := context.WithTimeout(context.Background(), 15*time.Second)
		defer stop()
		after, err := inspectInfrastructure(checkContext)
		if err != nil || !bytes.Equal(bytes.TrimSpace(before), bytes.TrimSpace(after)) {
			t.Errorf("SSH or Herdr identity changed during desktop acceptance: %v", err)
		}
	})
	output, err := runExplorerControllerLocally(ctx, `$ErrorActionPreference='Stop'
$sessions = @(Get-Process explorer -ErrorAction Stop | ForEach-Object { [int]$_.SessionId } | Sort-Object -Unique)
if ($sessions.Count -ne 1 -or $sessions[0] -le 0) { throw 'Interactive Explorer session is not unique.' }
[Console]::Out.Write($sessions[0])`)
	if err != nil {
		t.Fatal(err)
	}
	sessionID, err := strconv.Atoi(strings.TrimSpace(string(output)))
	if err != nil {
		t.Fatal(err)
	}
	producerBody, err := os.ReadFile(filepath.Join("testdata", "explorer-restart-producer.ps1"))
	if err != nil {
		t.Fatal(err)
	}
	driver, err := filepath.Abs(filepath.Join("testdata", "explorer-restart-driver.ps1"))
	if err != nil {
		t.Fatal(err)
	}
	quote := func(value string) string { return "'" + strings.ReplaceAll(value, "'", "''") + "'" }
	for _, scenario := range []string{"failure", "cancelled", "success"} {
		t.Run(scenario, func(t *testing.T) {
			root := t.TempDir()
			restartID, err := newRunID()
			if err != nil {
				t.Fatal(err)
			}
			taskName := "HerdrSandbox-ExplorerRestart-" + restartID
			producerName := taskName + "-producer"
			t.Cleanup(func() {
				cleanupCtx, stop := context.WithTimeout(context.Background(), 30*time.Second)
				defer stop()
				for _, name := range []string{producerName, taskName} {
					script, err := buildExplorerRestartCleanupScript(name)
					if err == nil {
						_, err = runExplorerControllerLocally(cleanupCtx, script)
					}
					if err != nil {
						t.Errorf("cleanup %s: %v", name, err)
					}
				}
			})
			readyMarker, releaseMarker := filepath.Join(root, "producer-ready.json"), filepath.Join(root, "release")
			statusPath := filepath.Join(root, "explorer-restart-"+restartID+".json")
			producerPath, activationPath := filepath.Join(root, "producer.ps1"), filepath.Join(root, "activate.ps1")
			cleanupPath := filepath.Join(root, "cleanup.ps1")
			var cleanupScripts []string
			for _, name := range []string{producerName, taskName} {
				script, err := buildExplorerRestartCleanupScript(name)
				if err != nil {
					t.Fatal(err)
				}
				cleanupScripts = append(cleanupScripts, script)
			}
			if err := os.WriteFile(cleanupPath, []byte(strings.Join(cleanupScripts, "\n")), 0o600); err != nil {
				t.Fatal(err)
			}
			basePath := filepath.Join(root, baseProvisioningName)
			if err := os.WriteFile(basePath, []byte(readDefaultBaseProvisioning(t)), 0o600); err != nil {
				t.Fatal(err)
			}
			header := fmt.Sprintf("$env:HERDR_SANDBOX_STATUS_DIRECTORY=%s\n$env:HERDR_SANDBOX_EXPLORER_RESTART_ID=%s\n$env:HERDR_SANDBOX_EXPLORER_RESTART_TASK_NAME=%s\nRemove-Item Env:HERDR_SANDBOX_EXPLORER_RESTART_PREPARED -ErrorAction SilentlyContinue\n$readyMarker=%s\n$releaseMarker=%s\n$restartTaskName=%s\n$fixtureCase=%s\n$basePath=%s\n", quote(root), quote(restartID), quote(taskName), quote(readyMarker), quote(releaseMarker), quote(taskName), quote(scenario), quote(basePath))
			if err := os.WriteFile(producerPath, []byte("$ErrorActionPreference='Stop'\n"+header+string(producerBody)), 0o600); err != nil {
				t.Fatal(err)
			}
			activation, err := buildExplorerRestartStartScript(taskName, sessionID)
			if err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(activationPath, []byte(activation), 0o600); err != nil {
				t.Fatal(err)
			}
			command := hiddenCommandContext(ctx, mustWindowsPowerShellPath(t), "-NoLogo", "-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", driver,
				"-ProducerPath", producerPath, "-ProducerTaskName", producerName, "-RestartTaskName", taskName, "-ReadyMarker", readyMarker, "-ReleaseMarker", releaseMarker, "-StatusPath", statusPath, "-ActivationPath", activationPath, "-CleanupPath", cleanupPath, "-ExpectedSessionID", strconv.Itoa(sessionID), "-Case", scenario)
			if output, err := command.CombinedOutput(); err != nil || !strings.Contains(string(output), "verified-handoff:"+scenario) {
				t.Fatalf("native handoff: %v: %s", err, output)
			}
			if scenario == "failure" {
				status, found, err := readOptionalStatus[explorerRestartStatus](statusPath)
				if err != nil || !found {
					t.Fatalf("failure status: %t %v", found, err)
				}
				if err := status.validate(); err != nil {
					t.Fatal(err)
				}
				if status.State != explorerRestartStatusFailed || len(status.StoppedPIDs) != 0 || len(status.StartedPIDs) != 0 || !strings.Contains(status.Message, "instead of") {
					t.Fatalf("invalid early-failure record: %+v", status)
				}
				if _, err := waitForExplorerRestartStatus(ctx, statusPath, restartID, taskName); err == nil || !strings.Contains(err.Error(), "instead of") {
					t.Fatalf("original restart failure was hidden by the status reader: %v", err)
				}
			} else if scenario == "cancelled" {
				status, found, err := readOptionalStatus[explorerRestartStatus](statusPath)
				if err != nil || !found {
					t.Fatalf("cancelled request record: %v", err)
				}
				if err := status.validatePrepared(restartID, taskName); err != nil {
					t.Fatalf("cancelled request was activated: %v", err)
				}
			} else {
				status, err := waitForExplorerRestartStatus(ctx, statusPath, restartID, taskName)
				if err != nil {
					t.Fatal(err)
				}
				t.Logf("registered interactive Explorer replaced: stopped=%v started=%v session=%d", status.StoppedPIDs, status.StartedPIDs, status.SessionID)
			}
		})
	}
}
