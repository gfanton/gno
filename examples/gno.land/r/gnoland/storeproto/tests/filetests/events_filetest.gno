// PKGPATH: gno.land/r/test/eventsapp
package eventsapp

import (
	"testing"

	"gno.land/p/nt/testutils/v0"
	store "gno.land/r/gnoland/storeproto"
	_ "gno.land/r/gnoland/storeproto/logic/v1"
)

// An event a logic emits through its Tx carries the store's path, so a
// follower reads one source whichever logic is live.
func main(cur realm) {
	store.Register(cross(cur), "events-app", "Events App", "A tagline", "utilities", 0)

	testing.SetRealm(testing.NewUserRealm(testutils.TestAddress("eventsfan")))
	store.Star(cross(cur), "events-app")
}

// Events:
// [
//   {
//     "type": "StoreRegistered",
//     "attrs": [
//       {
//         "key": "path",
//         "value": "gno.land/r/test/eventsapp"
//       },
//       {
//         "key": "slug",
//         "value": "events-app"
//       }
//     ],
//     "pkg_path": "gno.land/r/gnoland/storeproto"
//   },
//   {
//     "type": "StoreStarred",
//     "attrs": [
//       {
//         "key": "slug",
//         "value": "events-app"
//       }
//     ],
//     "pkg_path": "gno.land/r/gnoland/storeproto"
//   }
// ]
