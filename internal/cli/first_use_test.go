package cli

import (
	"bytes"
	"context"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"herdr-sandbox/internal/sandbox"
)

func TestFirstUpUsesSelectedFolderWithoutAnotherConfirmation(t *testing.T) {
	for _, explicit := range []bool{false, true} {
		deps := defaultCommandDependencies()
		deps.interactive = func(io.Reader) bool { return true }
		deps.firstUse = func(string) (sandbox.FirstUse, error) {
			return sandbox.FirstUse{Directory: `C:\Projects\demo`, NeedsProject: true}, nil
		}
		deps.inspect = func(context.Context) (sandbox.SessionStatus, error) {
			return sandbox.SessionStatus{State: sandbox.SessionStopped}, nil
		}
		deps.resolveHerdr = func(context.Context) (sandbox.HostHerdr, error) { return sandbox.HostHerdr{}, nil }
		initialized, provisioned, cleaned := false, false, false
		deps.initialize = func(path string, stacks []string) (sandbox.ProjectInitResult, error) {
			if path != `C:\Projects\demo` || len(stacks) != 1 || stacks[0] != "go" {
				t.Fatalf("unexpected selection: %s %v", path, stacks)
			}
			initialized = true
			return sandbox.ProjectInitResult{Path: "profile"}, nil
		}
		deps.cleanup = func(context.Context) (sandbox.CleanResult, error) { cleaned = true; return sandbox.CleanResult{}, nil }
		deps.pullHostConfigOnUp = func(context.Context) (sandbox.HostConfigurationPullResult, error) {
			return sandbox.HostConfigurationPullResult{}, nil
		}
		deps.up = func(_ context.Context, options sandbox.Options, _ sandbox.HostHerdr) (sandbox.Connection, error) {
			if !initialized || options.ProjectDirectory != `C:\Projects\demo` {
				t.Fatal("unapproved or lost project selection")
			}
			provisioned = true
			return sandbox.Connection{}, nil
		}
		var out, stderr bytes.Buffer
		args, input := []string{"up", "--no-attach"}, "\ngo\nn\n"
		if explicit {
			args = append(args, "--project", `C:\Projects\demo`, "--stack", "go")
			input = ""
		}
		code := runWithCommandDependencies(t.Context(), args, strings.NewReader(input), &out, &stderr, deps)
		if !initialized || !provisioned || !cleaned || code != 0 || strings.Contains(out.String(), "Use this project") {
			t.Fatalf("explicit=%t code=%d initialized=%t provisioned=%t cleanup=%t err=%s", explicit, code, initialized, provisioned, cleaned, &stderr)
		}
	}
}

func TestDownExecutesWithoutReadingConfirmationAndExplainsHostEdits(t *testing.T) {
	for _, input := range []string{"", "n\n"} {
		deps := defaultCommandDependencies()
		stopped := false
		deps.cleanup = func(context.Context) (sandbox.CleanResult, error) {
			return sandbox.CleanResult{}, nil
		}
		deps.down = func(context.Context) (sandbox.DownResult, error) {
			stopped = true
			return sandbox.DownResult{}, nil
		}
		deps.pullHostConfigOnDown = func(context.Context) (sandbox.HostConfigurationPullResult, error) {
			return sandbox.HostConfigurationPullResult{}, nil
		}
		var out, stderr bytes.Buffer
		code := runWithCommandDependencies(t.Context(), []string{"down"}, strings.NewReader(input), &out, &stderr, deps)
		if code != 0 || !stopped || strings.Contains(out.String(), "[y/N]") || !strings.Contains(out.String(), "NOT rolled back") || !strings.Contains(out.String(), "saved device keys remain") {
			t.Fatalf("code=%d %s %s", code, &out, &stderr)
		}
	}
}

func TestBareOverviewAndScopedHelpAreReadOnly(t *testing.T) {
	deps := defaultCommandDependencies()
	deps.inspect = func(context.Context) (sandbox.SessionStatus, error) {
		return sandbox.SessionStatus{State: sandbox.SessionStopped, NextAction: "Run sandbox up"}, nil
	}
	deps.cleanup = func(context.Context) (sandbox.CleanResult, error) {
		t.Fatal("overview mutated state")
		return sandbox.CleanResult{}, nil
	}
	var out, stderr bytes.Buffer
	if code := runWithCommandDependencies(t.Context(), nil, &bytes.Buffer{}, &out, &stderr, deps); code != 0 || !strings.Contains(out.String(), "Sandbox: stopped") {
		t.Fatalf("code=%d %s %s", code, &out, &stderr)
	}
	out.Reset()
	if code := runWithCommandDependencies(t.Context(), []string{"remote", "--help"}, &bytes.Buffer{}, &out, &stderr, deps); code != 0 || !strings.Contains(out.String(), "sandbox remote add") || strings.Contains(out.String(), "sandbox workstation") {
		t.Fatalf("unscoped help: %d %s", code, &out)
	}
}

func TestGuideReusesAnExplicitlySelectedExistingProfile(t *testing.T) {
	if runtime.GOOS != "windows" {
		t.Skip("Windows configuration owner")
	}
	root := t.TempDir()
	for variable, leaf := range map[string]string{"USERPROFILE": "home", "APPDATA": "app", "LOCALAPPDATA": "local"} {
		path := filepath.Join(root, leaf)
		if err := os.MkdirAll(path, 0o700); err != nil {
			t.Fatal(err)
		}
		t.Setenv(variable, path)
	}
	initial, existing := filepath.Join(root, "new"), filepath.Join(root, "existing")
	for _, path := range []string{initial, existing} {
		if err := os.MkdirAll(path, 0o700); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := sandbox.InitializeProject(existing, []string{"go"}); err != nil {
		t.Fatal(err)
	}
	deps := defaultCommandDependencies()
	deps.interactive = func(io.Reader) bool { return true }
	deps.initialize = func(string, []string) (sandbox.ProjectInitResult, error) {
		t.Fatal("guide attempted to overwrite an existing profile")
		return sandbox.ProjectInitResult{}, nil
	}
	options := sandbox.Options{ProjectDirectory: existing}
	var out, stderr bytes.Buffer
	if !prepareFirstUse(t.Context(), &options, nil, false, false, strings.NewReader(""), &out, &stderr, deps) || options.ProjectDirectory != existing {
		t.Fatalf("existing profile not reused: %+v %s %s", options, &out, &stderr)
	}
}

func TestRefreshRejectsMissingOrUnownedGuestBeforeEffects(t *testing.T) {
	for _, state := range []string{sandbox.SessionStopped, sandbox.SessionStale, sandbox.SessionUnmanaged} {
		deps := defaultCommandDependencies()
		deps.resolveHerdr = func(context.Context) (sandbox.HostHerdr, error) { return sandbox.HostHerdr{}, nil }
		deps.inspect = func(context.Context) (sandbox.SessionStatus, error) { return sandbox.SessionStatus{State: state}, nil }
		deps.cleanup = func(context.Context) (sandbox.CleanResult, error) {
			t.Fatal("refresh attempted to clear a non-running guest")
			return sandbox.CleanResult{}, nil
		}
		deps.up = func(context.Context, sandbox.Options, sandbox.HostHerdr) (sandbox.Connection, error) {
			t.Fatal("refresh entered new-guest startup")
			return sandbox.Connection{}, nil
		}
		var out, stderr bytes.Buffer
		if code := runWithCommandDependencies(t.Context(), []string{"refresh"}, &bytes.Buffer{}, &out, &stderr, deps); code != 1 {
			t.Fatalf("state=%s code=%d", state, code)
		}
	}
}

func TestUpExplicitStacksProvisionsExistingProfile(t *testing.T) {
	for _, state := range []string{sandbox.SessionStopped, sandbox.SessionReady} {
		t.Run(state, func(t *testing.T) {
			deps := defaultCommandDependencies()
			deps.resolveHerdr = func(context.Context) (sandbox.HostHerdr, error) { return sandbox.HostHerdr{}, nil }
			deps.inspect = func(context.Context) (sandbox.SessionStatus, error) { return sandbox.SessionStatus{State: state}, nil }
			deps.firstUse = func(string) (sandbox.FirstUse, error) { return sandbox.FirstUse{Directory: `C:\Projects\demo`}, nil }
			deps.initialize = func(string, []string) (sandbox.ProjectInitResult, error) {
				t.Fatal("existing profile must not be overwritten")
				return sandbox.ProjectInitResult{}, nil
			}
			deps.openReady = func(context.Context, io.Writer, sandbox.HostHerdr) (sandbox.Connection, error) {
				t.Fatal("explicit stacks must provision, not just open")
				return sandbox.Connection{}, nil
			}
			deps.cleanup = func(context.Context) (sandbox.CleanResult, error) { return sandbox.CleanResult{}, nil }
			deps.pullHostConfigOnUp = func(context.Context) (sandbox.HostConfigurationPullResult, error) {
				return sandbox.HostConfigurationPullResult{}, nil
			}
			provisioned := false
			deps.up = func(_ context.Context, options sandbox.Options, _ sandbox.HostHerdr) (sandbox.Connection, error) {
				if strings.Join(options.Stacks, ",") != "all" || options.Refresh {
					t.Fatalf("lost stack selection or forced refresh: %+v", options)
				}
				provisioned = true
				return sandbox.Connection{}, nil
			}
			var out, stderr bytes.Buffer
			code := runWithCommandDependencies(t.Context(), []string{"up", "--stack", "all", "--no-attach"}, &bytes.Buffer{}, &out, &stderr, deps)
			if code != 0 || !provisioned {
				t.Fatalf("code=%d provisioned=%t: %s %s", code, provisioned, &out, &stderr)
			}
		})
	}
}
