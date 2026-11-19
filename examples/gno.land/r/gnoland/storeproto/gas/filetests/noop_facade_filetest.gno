// PKGPATH: gno.land/r/test/gasapp
package gasapp

import (
	store "gno.land/r/gnoland/storeproto"
	_ "gno.land/r/gnoland/storeproto/logic/v1"
)

func main(cur realm) {
	_ = store.Render
}

// Gas:
// 62672
