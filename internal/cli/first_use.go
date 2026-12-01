package cli

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"strings"

	"herdr-sandbox/internal/sandbox"
)

func prepareFirstUse(ctx context.Context, options *sandbox.Options, stacks []string, remote, yes bool, input io.Reader, output, stderr io.Writer, deps commandDependencies) bool {
	reader := bufio.NewReaderSize(input, 8192)
	selection, err := deps.firstUse(options.ProjectDirectory)
	if err != nil {
		fmt.Fprintln(stderr, "sandbox: configuration was not changed:", err)
		return false
	}
	if !selection.NeedsProject {
		if len(stacks) > 0 {
			fmt.Fprintln(stderr, "sandbox: a project is already selected; its profile was not overwritten")
			return false
		}
		if remote && !selection.RemoteEnabled {
			_, saved, err := deps.changeRemote(ctx, sandbox.RemoteChange{Action: "enable"}, func(sandbox.RemoteSettings) bool {
				return true
			})
			if err != nil {
				fmt.Fprintln(stderr, "sandbox: remote configuration was not confirmed:", err)
				return false
			}
			if !saved {
				fmt.Fprintln(output, "Cancelled. Remote access settings were not changed.")
				return false
			}
		}
		return true
	}
	if !deps.interactive(input) && (len(stacks) == 0 || options.ProjectDirectory == "") {
		fmt.Fprintln(stderr, "sandbox: first use needs an explicit project and stack. Run sandbox up interactively, or sandbox up --project PATH --stack NAME --no-attach.")
		return false
	}
	if deps.interactive(input) && options.ProjectDirectory == "" {
		folder, err := readPrompt(reader, output, "Project folder ["+selection.Directory+"]: ", 4096)
		if err != nil {
			fmt.Fprintln(stderr, "sandbox:", err)
			return false
		}
		if folder != "" {
			selection.Directory = folder
		}
	}
	// A typed or chosen path is not implicitly its nearest parent profile.
	selection, err = deps.firstUse(selection.Directory)
	if err != nil {
		fmt.Fprintln(stderr, "sandbox: project selection was not changed:", err)
		return false
	}
	if !selection.NeedsProject && len(stacks) > 0 {
		fmt.Fprintln(stderr, "sandbox: the selected folder already has a profile; it was not overwritten")
		return false
	}
	if deps.interactive(input) {
		if selection.NeedsProject && len(stacks) == 0 {
			fmt.Fprintln(output, "Available stacks:", stackSelectionHelp)
			line, err := readPrompt(reader, output, "Required stacks (space or comma separated): ", 1024)
			if err != nil {
				fmt.Fprintln(stderr, "sandbox:", err)
				return false
			}
			stacks = strings.Fields(strings.ReplaceAll(line, ",", " "))
		}
		if !yes && options.ProjectDirectory == "" && !remote && !selection.RemoteEnabled {
			remote, err = confirmPrompt(reader, output, "Enable remote access through Tailscale? Browser sign-in may be required")
			if err != nil {
				fmt.Fprintln(stderr, "sandbox:", err)
				return false
			}
		}
	}
	if selection.NeedsProject && len(stacks) == 0 {
		fmt.Fprintln(stderr, "sandbox: choose at least one stack; nothing changed")
		return false
	}
	tools := strings.Join(stacks, ", ")
	if !selection.NeedsProject {
		tools = "existing project profile (unchanged)"
	}
	fmt.Fprintf(output, "Share this exact project read/write: %s\nTools: %s\nHost-file changes persist even after discarding the guest.\n", selection.Directory, tools)
	memory := options.MemoryMB
	if memory == 0 {
		memory = selection.MemoryMB
	}
	if memory > 0 {
		fmt.Fprintf(output, "Memory: %d MB (change with --memory-mb).\n", memory)
	}
	if err := ctx.Err(); err != nil {
		fmt.Fprintln(stderr, "sandbox:", err)
		return false
	}
	if selection.NeedsProject {
		result, err := deps.initialize(selection.Directory, stacks)
		if err != nil {
			fmt.Fprintln(stderr, "sandbox:", err)
			return false
		}
		fmt.Fprintln(output, "Created project profile:", result.Path)
	} else {
		fmt.Fprintln(output, "Using the existing project profile without changes.")
	}
	options.ProjectDirectory = selection.Directory
	if remote && !selection.RemoteEnabled {
		_, _, err := deps.changeRemote(ctx, sandbox.RemoteChange{Action: "enable"}, func(sandbox.RemoteSettings) bool { return true })
		if err != nil {
			fmt.Fprintln(stderr, "sandbox: project profile saved, but remote access configuration failed:", err)
			return false
		}
	}
	return true
}
