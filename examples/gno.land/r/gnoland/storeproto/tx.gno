package storeproto

import "chain"

// Tx is what a Logic gets for one call: who called, and the store's records.
// The store closes it when the call returns, so a Logic that keeps one
// keeps nothing. Only the store can make an open one.
type Tx struct {
	open       bool
	writable   bool // false under Render and the other reads
	caller     address
	callerPath string // "" for a user
	userCall   bool
	gov        bool
	// pending holds the call's writes until it returns. A write applied
	// from inside a Logic's method is saved on the spot, tree nodes and
	// all, so ten of them would save the tree's upper nodes ten times.
	pending []write
}

type write struct {
	key, value string
	remove     bool
}

// Caller is the address of the user or realm that called the store.
func (tx *Tx) Caller() address {
	return tx.caller
}

// CallerPath is the calling realm's path: "" for a direct user call, an
// /e/ path for a `maketx run` script.
func (tx *Tx) CallerPath() string {
	return tx.callerPath
}

// IsUserCall reports a direct user call (MsgCall), which no realm and no
// `maketx run` script can make on a user's behalf.
func (tx *Tx) IsUserCall() bool {
	return tx.userCall
}

// IsGov reports a call that executes a GovDAO proposal. Caller is then
// GovDAO's realm.
func (tx *Tx) IsGov() bool {
	return tx.gov
}

// Get returns the record under key.
func (tx *Tx) Get(key string) (string, bool) {
	tx.mustBe(false)

	for i := len(tx.pending) - 1; i >= 0; i-- {
		if w := tx.pending[i]; w.key == key {
			return w.value, !w.remove
		}
	}
	return read(key)
}

// Range returns up to limit records with start <= key < end, in key
// order, as alternating keys and values.
func (tx *Tx) Range(start, end string, limit int) []string {
	tx.mustBe(false)

	tx.flush()
	return scan(start, end, limit)
}

func (tx *Tx) Set(key, value string) {
	tx.mustBe(true)

	tx.pending = append(tx.pending, write{key: key, value: value})
}

func (tx *Tx) Remove(key string) {
	tx.mustBe(true)

	tx.pending = append(tx.pending, write{key: key, remove: true})
}

func (tx *Tx) flush() {
	for _, w := range tx.pending {
		if w.remove {
			data.Remove(w.key)
		} else {
			data.Set(w.key, w.value)
		}
	}
	tx.pending = nil
}

// Emit emits an event from the store's own path, whichever Logic runs.
func (tx *Tx) Emit(typ string, attrs ...string) {
	tx.mustBe(true)

	chain.Emit(typ, attrs...)
}

func (tx *Tx) mustBe(writable bool) {
	if tx == nil || !tx.open {
		panic("store: tx is closed")
	}
	if writable && !tx.writable {
		panic("store: tx is read-only")
	}
}
