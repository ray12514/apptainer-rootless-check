// Compiled explicitly only with Red Hat Go 1.26 on Linux. In this toolchain
// crypto/boring.Enabled delegates to crypto/internal/backend.Enabled, which
// reports whether the OpenSSL backend initialized in FIPS mode.
package main

import (
	"crypto/boring"
	"crypto/fips140"
	"crypto/sha256"
	"fmt"
	"os"
	"reflect"
)

func main() {
	enabled, native, version := boring.Enabled(), fips140.Enabled(), fips140.Version()
	h := sha256.New()
	provider := reflect.Indirect(reflect.ValueOf(h)).Type().PkgPath()
	h.Write([]byte("abc"))
	digest := fmt.Sprintf("%x", h.Sum(nil))
	fmt.Printf("fips_backend=redhat-openssl openssl_fips_enabled=%t go_native_fips_enabled=%t module=%s\n", enabled, native, version)
	fmt.Printf("sha256_provider=%s sha256=%s\n", provider, digest)
	if !enabled || native || version != "v1.0.0" ||
		provider != "vendor/github.com/golang-fips/openssl/v2" ||
		digest != "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" {
		fmt.Fprintln(os.Stderr, "Red Hat Go did not confirm the expected OpenSSL FIPS backend and SHA-256 result.")
		os.Exit(1)
	}
}
