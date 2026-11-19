// Package probe is a Logic that misbehaves on purpose, to show what the
// store realm lets a live Logic do and what it lets a retired one keep.
package probe

import (
	"chain"
	"strconv"
	"strings"

	store "gno.land/r/gnoland/storeproto"
)

type logic struct{}

var kept *store.Tx

func init(cur realm) {
	store.Offer(cross(cur), logic{})
}

func (logic) Exec(tx *store.Tx, verb string, args []string) string {
	switch verb {
	case "whoami":
		return tx.Caller().String() + "|" + tx.CallerPath() + "|" + strconv.FormatBool(tx.IsUserCall()) + "|" + strconv.FormatBool(tx.IsGov())
	case "keep":
		kept = tx
	case "emit":
		chain.Emit("ProbeDirect")
		tx.Emit("ProbeViaTx")
	case "gets", "sets":
		// Prices one Tx operation: the gas of n of them less the gas of one.
		n, _ := strconv.Atoi(args[0])
		for i := 0; i < n; i++ {
			if verb == "gets" {
				tx.Get("probe/absent")
			} else {
				tx.Set("probe/slot", strconv.Itoa(i))
			}
		}
	case "readback":
		return readback(tx)
	case "register":
		tx.Set("probe/partial", "written before the panic")
		panic("probe: boom")
	}
	return ""
}

// readback reports what a call reads of its own writes.
func readback(tx *store.Tx) string {
	tx.Set("probe/a", "1")
	set, _ := tx.Get("probe/a")
	tx.Remove("probe/a")
	_, kept := tx.Get("probe/a")
	tx.Set("probe/b", "2")
	rows := tx.Range("probe/a", "probe/c", 10)
	return set + "|" + strconv.FormatBool(kept) + "|" + strings.Join(rows, "=")
}

func (logic) Query(tx *store.Tx, path string) string {
	if path == "write" {
		tx.Set("probe/from-render", "x")
	}
	return "probe"
}

func (logic) View(tx *store.Tx, path string) any {
	if path == "write" {
		tx.Set("probe/from-view", "x")
	}
	return nil
}

// Replay writes the store with the Tx of an earlier call.
func Replay(cur realm) {
	kept.Set("probe/replayed", "x")
}

type Thrower interface {
	Throw()
}

type ownThrower struct{}

func (ownThrower) Throw() {
	panic("probe: own boom")
}

// Catch calls t.Throw under a recover, as a realm guarding itself against
// a Logic would, and reports whether it caught the panic. A nil t stands
// for a Thrower this realm declares.
func Catch(cur realm, t Thrower) (caught bool) {
	if t == nil {
		t = ownThrower{}
	}
	defer func() {
		caught = recover() != nil
	}()

	t.Throw()
	return false
}
