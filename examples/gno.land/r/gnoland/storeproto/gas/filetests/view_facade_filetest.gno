// PKGPATH: gno.land/r/test/gasapp
package gasapp

import (
	store "gno.land/r/gnoland/storeproto"
	_ "gno.land/r/gnoland/storeproto/logic/v1"
)

func main(cur realm) {
	store.Register(cross(cur), "gas-app", "Gas App", "A tagline", "utilities", 0)
	store.View("listing/gas-app")
}

// Gas:
// 1745784
