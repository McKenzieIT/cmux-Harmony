// Command cmux-harmony-gateway relays between cmux's local control socket on a
// Mac and the cmux Harmony app on a HarmonyOS phone.
package main

import (
	"os"

	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/cli"
)

// version is set at build time with -ldflags "-X main.version=…".
var version = "dev"

func main() {
	os.Exit(cli.Main(os.Args[1:], os.Stdout, os.Stderr, version))
}
