package main

import (
	"bytes"
	"flag"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
)

type targetSpec struct {
	source    string
	output    string
	namespace string
}

var targets = []targetSpec{
	{
		source:    "fari/app_state.fari",
		output:    "FariAppStateGen.swift",
		namespace: "FariAppState",
	},
	{
		source:    "fari/menus.fari",
		output:    "FariMenusGen.swift",
		namespace: "FariMenus",
	},
	{
		source:    "fari/theme.fari",
		output:    "FariThemeGen.swift",
		namespace: "FariTheme",
	},
}

func resolveFaric(explicit, repoRoot string) (string, error) {
	if explicit != "" {
		path := explicit
		if !filepath.IsAbs(path) {
			if _, err := os.Stat(path); err != nil {
				path = filepath.Join(repoRoot, explicit)
			}
		}
		if _, err := os.Stat(path); err != nil {
			return "", fmt.Errorf("faric binary %q not accessible: %w", explicit, err)
		}
		return path, nil
	}
	if env := os.Getenv("FARIC"); env != "" {
		if _, err := os.Stat(env); err == nil {
			return env, nil
		}
	}
	candidates := []string{
		filepath.Join(repoRoot, "..", "fari", "bin", "faric"),
		filepath.Join(os.Getenv("HOME"), "repos/catena/fari/bin/faric"),
	}
	for _, c := range candidates {
		if c != "" {
			if st, err := os.Stat(c); err == nil && !st.IsDir() {
				return c, nil
			}
		}
	}
	if p, err := exec.LookPath("faric"); err == nil {
		return p, nil
	}
	return "", fmt.Errorf("faric binary not found (set -faric, FARIC, or add faric to PATH)")
}

func findRepoRoot() (string, error) {
	cwd, err := os.Getwd()
	if err != nil {
		return "", err
	}
	dir := cwd
	for {
		if _, err := os.Stat(filepath.Join(dir, "main.swift")); err == nil {
			if _, err := os.Stat(filepath.Join(dir, "fari")); err == nil {
				return dir, nil
			}
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			return "", fmt.Errorf("could not locate vitrum repo root from %s", cwd)
		}
		dir = parent
	}
}

func compileTarget(faric, root string, spec targetSpec) ([]byte, error) {
	srcPath := filepath.Join(root, spec.source)
	cmd := exec.Command(faric, "swift", "-namespace", spec.namespace, srcPath)
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		return nil, fmt.Errorf("%s -> %s: %w\n%s", spec.source, spec.output, err, stderr.String())
	}
	return stdout.Bytes(), nil
}

func main() {
	checkOnly := flag.Bool("check", false, "verify generated Swift files match checked Fari 4 sources without writing")
	faricFlag := flag.String("faric", "", "path to faric compiler binary")
	flag.Parse()

	root, err := findRepoRoot()
	if err != nil {
		fmt.Fprintf(os.Stderr, "farisync: %v\n", err)
		os.Exit(1)
	}
	faric, err := resolveFaric(*faricFlag, root)
	if err != nil {
		fmt.Fprintf(os.Stderr, "farisync: %v\n", err)
		os.Exit(1)
	}

	drifted := false
	for _, spec := range targets {
		generated, err := compileTarget(faric, root, spec)
		if err != nil {
			fmt.Fprintf(os.Stderr, "farisync: %v\n", err)
			os.Exit(1)
		}
		outPath := filepath.Join(root, spec.output)
		existing, readErr := os.ReadFile(outPath)
		if *checkOnly {
			if readErr != nil {
				fmt.Fprintf(os.Stderr, "farisync: missing %s (%v)\n", spec.output, readErr)
				drifted = true
				continue
			}
			if !bytes.Equal(existing, generated) {
				fmt.Fprintf(os.Stderr, "farisync: drift detected in %s (regenerate with `make fari-sync`)\n", spec.output)
				drifted = true
				continue
			}
			fmt.Printf("OK   %s (%s, %d bytes)\n", spec.output, spec.namespace, len(generated))
			continue
		}

		if err := os.MkdirAll(filepath.Dir(outPath), 0o755); err != nil {
			fmt.Fprintf(os.Stderr, "farisync: mkdir %s: %v\n", filepath.Dir(outPath), err)
			os.Exit(1)
		}
		if readErr == nil && bytes.Equal(existing, generated) {
			fmt.Printf("SAME %s (%s, %d bytes)\n", spec.output, spec.namespace, len(generated))
			continue
		}
		if err := os.WriteFile(outPath, generated, 0o644); err != nil {
			fmt.Fprintf(os.Stderr, "farisync: write %s: %v\n", spec.output, err)
			os.Exit(1)
		}
		fmt.Printf("GEN  %s (%s, %d bytes)\n", spec.output, spec.namespace, len(generated))
	}

	if drifted {
		os.Exit(1)
	}
}
