package sandbox

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// This opt-in exercises the production updater against the current guest's real
// tailnet listener. Only its temporary test key is added and removed; no service
// or Sandbox is started, stopped or reprovisioned.
func TestRemoteKeysCurrentSandbox(t *testing.T) {
	if os.Getenv("HERDR_SANDBOX_REMOTE_KEY_TEST") != "1" {
		t.Skip("requires explicit current-Sandbox remote-key acceptance")
	}
	if !strings.EqualFold(os.Getenv("USERNAME"), "WDAGUtilityAccount") {
		t.Fatal("current-Sandbox acceptance refuses host execution")
	}
	powerShell := mustWindowsPowerShellPath(t)
	root := `C:\HerdrSandbox\remote-ssh`
	original, err := os.ReadFile(filepath.Join(root, "authorized_keys"))
	if err != nil {
		t.Fatal(err)
	}
	keys, err := decodeRemoteSSHAuthorizedKeys(original)
	if err != nil || len(keys) >= maximumRemoteSSHAuthorizedKeys {
		t.Fatalf("current key set cannot admit a temporary acceptance key: %v", err)
	}
	processBefore, err := os.ReadFile(filepath.Join(root, "process.json"))
	if err != nil {
		t.Fatal(err)
	}
	var state struct {
		TailscaleIPv4 string `json:"tailscaleIPv4"`
	}
	if err := json.Unmarshal(processBefore, &state); err != nil || state.TailscaleIPv4 == "" {
		t.Fatal("remote endpoint address unavailable")
	}
	if address, err := netip.ParseAddr(state.TailscaleIPv4); err != nil || !address.Is4() {
		t.Fatal("remote endpoint address is not a valid IPv4 literal")
	}
	temporary := t.TempDir()
	ctx, cancel := context.WithTimeout(t.Context(), 3*time.Minute)
	defer cancel()
	createDevice := func(name string) (string, string) {
		t.Helper()
		identity := filepath.Join(temporary, name)
		keygen := hiddenCommandContext(ctx, filepath.Join(os.Getenv("ProgramFiles"), "OpenSSH", "ssh-keygen.exe"), "-q", "-t", "ed25519", "-N", "", "-f", identity)
		if output, err := keygen.CombinedOutput(); err != nil {
			t.Fatalf("temporary device identity: %v: %s", err, output)
		}
		public, err := os.ReadFile(identity + ".pub")
		if err != nil {
			t.Fatal(err)
		}
		key, err := canonicalRemotePublicKey(strings.TrimSpace(string(public)))
		if err != nil {
			t.Fatal(err)
		}
		return identity, key
	}
	identity, key := createDevice("device")
	replacementIdentity, replacementKey := createDevice("replacement")
	configurationRoot := t.TempDir()
	persistDevice := func(change RemoteChange) []string {
		t.Helper()
		settings, saved, err := changeRemoteAccessAt(ctx, configurationRoot, change, func(RemoteSettings) bool { return true }, "")
		if err != nil || !saved {
			t.Fatalf("persist %s: %t %v", change.Action, saved, err)
		}
		reloaded, err := loadGlobalConfiguration(filepath.Join(configurationRoot, globalConfigurationName))
		if err != nil {
			t.Fatal(err)
		}
		if !sameRemoteSSHAuthorizedKeys(reloaded.RemoteSSHAuthorizedKeys, settings.AuthorizedKeys) {
			t.Fatal("future provisioning would use different saved keys")
		}
		// The fixture controls only its own new device; all pre-existing live keys
		// remain outside the test's editable device configuration.
		return append(append([]string{}, keys...), settings.AuthorizedKeys...)
	}
	hostPublic, err := os.ReadFile(filepath.Join(root, "ssh_host_ed25519_key.pub"))
	if err != nil {
		t.Fatal(err)
	}
	knownHosts := filepath.Join(temporary, "known_hosts")
	if err := os.WriteFile(knownHosts, []byte(state.TailscaleIPv4+" "+strings.TrimSpace(string(hostPublic))+"\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	connect := func(identity string) ([]byte, error) {
		connectionContext, stop := context.WithTimeout(ctx, 15*time.Second)
		defer stop()
		command := hiddenCommandContext(connectionContext, "ssh.exe", "-F", "NUL", "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes", "-o", "StrictHostKeyChecking=yes",
			"-o", "ConnectTimeout=5", "-o", "UserKnownHostsFile="+knownHosts, "-o", "GlobalKnownHostsFile=NUL", "-i", identity,
			remoteSSHUser+"@"+state.TailscaleIPv4, "echo", "remote-key-accepted")
		return command.CombinedOutput()
	}
	if output, err := connect(identity); err == nil || !strings.Contains(string(output), "Permission denied (publickey)") {
		t.Fatalf("unapproved device was not rejected by public-key authentication: %v: %s", err, output)
	}
	apply := func(operationContext context.Context, selected []string, lockPrepared bool) error {
		script, err := remoteKeysUpdateScript(selected)
		if err != nil {
			return err
		}
		if lockPrepared {
			script = "$lockedPrepared = [IO.File]::Open('C:\\HerdrSandbox\\remote-ssh\\prepared.json', [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)\ntry { & {\n" + script + "\n} } finally { $lockedPrepared.Dispose() }"
		}
		command := hiddenCommandContext(operationContext, powerShell, "-NoLogo", "-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-EncodedCommand", encodePowerShell(script))
		output, err := command.CombinedOutput()
		if err != nil {
			return fmt.Errorf("key update: %w: %s", err, output)
		}
		_, err = decodeRemoteSSHRuntimeResult(output)
		return err
	}
	// Register bounded cleanup before any mutation, including partial failure.
	t.Cleanup(func() {
		cleanupContext, stop := context.WithTimeout(context.Background(), time.Minute)
		defer stop()
		if err := apply(cleanupContext, keys, false); err != nil {
			t.Errorf("temporary device authorization cleanup failed: %v", err)
		}
	})
	proposed := persistDevice(RemoteChange{Action: "add", Name: "Temporary device", PublicKey: key})
	if err := apply(ctx, proposed, true); err == nil || !strings.Contains(err.Error(), "being used by another process") || !strings.Contains(err.Error(), "Set-AtomicBytes") {
		t.Fatalf("locked prepared state did not reject the second publication: %v", err)
	}
	afterFailure, err := os.ReadFile(filepath.Join(root, "authorized_keys"))
	if err != nil || !bytes.Equal(afterFailure, original) {
		t.Fatal("failed prepared-state publication did not restore previous authorization")
	}
	if err := apply(ctx, proposed, false); err != nil {
		t.Fatal(err)
	}
	if output, err := connect(identity); err != nil || !strings.Contains(string(output), "remote-key-accepted") {
		t.Fatalf("newly approved device could not connect: %v: %s", err, output)
	}
	if err := apply(ctx, persistDevice(RemoteChange{Action: "rename", Device: "Temporary device", Name: "Renamed device"}), false); err != nil {
		t.Fatal(err)
	}
	// Exercise the SAME Go SSH-and-snapshot transaction used by remote apply and
	// refresh, not only the guest script. A rejected channel must not publish keys.
	inputDirectory := filepath.Join(temporary, "run-input")
	if err := os.Mkdir(inputDirectory, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := writeRemoteSSHAuthorizedKeysInput(inputDirectory, proposed); err != nil {
		t.Fatal(err)
	}
	inputPath := remoteSSHAuthorizedKeysInputPath(inputDirectory)
	beforeInput, err := os.ReadFile(inputPath)
	if err != nil {
		t.Fatal(err)
	}
	connectionFor := func(name, privateKey string) Connection {
		config := renderSSHConfig(connectionStatus{IP: state.TailscaleIPv4, SSHUser: remoteSSHUser}, privateKey, knownHosts, state.TailscaleIPv4)
		path := filepath.Join(temporary, name)
		if err := os.WriteFile(path, []byte(config), 0o600); err != nil {
			t.Fatal(err)
		}
		return Connection{SSHConfigPath: path, SSHTarget: sshTargetName}
	}
	desired := persistDevice(RemoteChange{Action: "replace", Device: "Renamed device", PublicKey: replacementKey})
	denied := connectionFor("denied-config", replacementIdentity)
	if err := applyRemoteKeysToRun(ctx, denied, inputDirectory, desired); err == nil || !strings.Contains(err.Error(), "Permission denied (publickey)") {
		t.Fatalf("unapproved channel did not fail at authentication: %v", err)
	}
	if data, _ := os.ReadFile(inputPath); !bytes.Equal(data, beforeInput) {
		t.Fatal("failed live application advanced the run snapshot")
	}
	authorized := connectionFor("authorized-config", identity)
	if err := applyRemoteKeysToRun(ctx, authorized, inputDirectory, desired); err != nil {
		t.Fatal(err)
	}
	expectedInput, err := encodeRemoteSSHAuthorizedKeys(desired)
	if err != nil {
		t.Fatal(err)
	}
	if data, _ := os.ReadFile(inputPath); !bytes.Equal(data, expectedInput) {
		t.Fatal("verified live update did not publish the run snapshot")
	}
	if output, err := connect(identity); err == nil || !strings.Contains(string(output), "Permission denied (publickey)") {
		t.Fatalf("replaced key stayed authorized: %v: %s", err, output)
	}
	if output, err := connect(replacementIdentity); err != nil || !strings.Contains(string(output), "remote-key-accepted") {
		t.Fatalf("replacement device could not connect: %v: %s", err, output)
	}
	if err := apply(ctx, persistDevice(RemoteChange{Action: "remove", Device: "Renamed device"}), false); err != nil {
		t.Fatal(err)
	}
	if output, err := connect(replacementIdentity); err == nil || !strings.Contains(string(output), "Permission denied (publickey)") {
		t.Fatalf("removed temporary key remained authorized: %v: %s", err, output)
	}
	after, err := os.ReadFile(filepath.Join(root, "authorized_keys"))
	if err != nil || !bytes.Equal(after, original) {
		t.Fatal("original authorization set was not preserved")
	}
	processAfter, err := os.ReadFile(filepath.Join(root, "process.json"))
	if err != nil || !bytes.Equal(processBefore, processAfter) {
		t.Fatal("remote endpoint identity changed")
	}
}

func TestRemoteKeysRemainBoundToApprovedSnapshot(t *testing.T) {
	approved := []string{testEd25519PublicKey(1)}
	if err := verifyApprovedRemoteKeys(approved, approved); err != nil {
		t.Fatal(err)
	}
	if err := verifyApprovedRemoteKeys([]string{testEd25519PublicKey(2)}, approved); err == nil {
		t.Fatal("configuration substitution after approval was accepted")
	}
	if err := verifyApprovedRemoteKeys(nil, approved); err == nil {
		t.Fatal("configuration removal after approval was accepted")
	}
}
