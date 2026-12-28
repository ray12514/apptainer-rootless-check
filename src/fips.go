// This measures one probe process. The build separately inspects both Apptainer binaries.
package main

import (
	"crypto/fips140"
	"crypto/sha256"
	"fmt"
	"os"
)

func main() {
	enabled, version := fips140.Enabled(), fips140.Version()
	fmt.Printf("go_fips_enabled=%t module=%s sha256=%x\n", enabled, version, sha256.Sum256([]byte("abc")))
	if !enabled || version != "v1.0.0" {
		os.Exit(1)
	}
}
