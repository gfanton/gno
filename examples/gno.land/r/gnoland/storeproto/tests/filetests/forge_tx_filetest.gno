// PKGPATH: gno.land/r/test/forger
package forger

import store "gno.land/r/gnoland/storeproto"

// A realm cannot build the store's Tx, open or not.
func main(cur realm) {
	tx := &store.Tx{}
	tx.Set("l/owned", "x")
}

// Error:
// cannot allocate gno.land/r/gnoland/storeproto.Tx in realm gno.land/r/test/forger
