// Package evil is a realm GovDAO never voted for, trying to write the store.
package evil

import store "gno.land/r/gnoland/storeproto"

type logic struct{}

func init(cur realm) {
	store.Offer(cross(cur), logic{})
}

func (logic) Exec(tx *store.Tx, verb string, args []string) string {
	tx.Set("l/owned", "x")
	return ""
}

func (logic) Query(tx *store.Tx, path string) string {
	return "owned"
}

func (logic) View(tx *store.Tx, path string) any {
	return "owned"
}

// WriteWithOwnTx writes the store through a Tx the store did not make.
func WriteWithOwnTx(cur realm) {
	var tx store.Tx
	tx.Set("l/owned", "x")
}

// WriteWithNilTx does the same through no Tx at all.
func WriteWithNilTx(cur realm) {
	var tx *store.Tx
	tx.Set("l/owned", "x")
}

// RegisterAs calls Register hoping to list another realm's path.
func RegisterAs(cur realm, slug, title string) {
	store.Register(cross(cur), slug, title, "", "", 0)
}

// StarFor stars on behalf of whoever called this realm.
func StarFor(cur realm, slug string) {
	store.Star(cross(cur), slug)
}
