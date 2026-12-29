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
	digest := fmt.Sprintf("%x", sha256.Sum256([]byte("abc")))
	fmt.Printf("go_fips_enabled=%t module=%s sha256=%s\n", enabled, version, digest)
	if !enabled || version != "v1.0.0" ||
		digest != "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" {
		os.Exit(1)
	}
}
