package sandbox

import (
	_ "embed"
	"fmt"
	"os"
	"path/filepath"
)

//go:embed assets/oracle-deep-research.patch
var oracleResearchPatch []byte

//go:embed assets/oracle-patch.json
var oraclePatchManifest []byte

const oracleResearchPatchName = "oracle-deep-research.patch"

func writeOracleResearchPatch(directory string) error {
	if err := os.WriteFile(filepath.Join(directory, "oracle-patch.json"), oraclePatchManifest, 0o600); err != nil {
		return fmt.Errorf("write Oracle patch manifest: %w", err)
	}
	if err := os.WriteFile(filepath.Join(directory, oracleResearchPatchName), oracleResearchPatch, 0o600); err != nil {
		return fmt.Errorf("write Oracle research patch: %w", err)
	}
	return nil
}
