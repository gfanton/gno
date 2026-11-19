// Package testapp is an app as the store's docs tell one to list itself:
// from its init, and from an exported function anyone can call again.
package testapp

import store "gno.land/r/gnoland/storeproto"

func init(cur realm) {
	Relist(cross(cur))
}

func Relist(cur realm) {
	store.Register(cross(cur), "test-app", "Test App", "A tagline", "utilities", 3)
}

func Render(string) string {
	return "# Test App\n\n" + store.Badge("gno.land/r/gnoland/storeproto/testapp") + "\n\n" + store.Block("top", 3)
}
