// PKGPATH: gno.land/r/test/gasapp
package gasapp

import (
	store "gno.land/r/gnoland/store/v0"
)

func main(cur realm) {
	store.Register(cross(cur), "gas-app", "Gas App", "A tagline", "utilities", 0)
	store.Render("")
}

// Gas:
// 20969859
