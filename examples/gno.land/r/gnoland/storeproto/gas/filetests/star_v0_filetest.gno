// PKGPATH: gno.land/r/test/gasapp
package gasapp

import (
	"testing"

	"gno.land/p/nt/testutils/v0"
	store "gno.land/r/gnoland/store/v0"
)

func main(cur realm) {
	store.Register(cross(cur), "gas-app", "Gas App", "A tagline", "utilities", 0)
	testing.SetRealm(testing.NewUserRealm(testutils.TestAddress("fan")))
	store.Star(cross(cur), "gas-app")
}

// Gas:
// 9425194
