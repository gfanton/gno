// Package storeproto prototypes an upgradeable store: this realm keeps the
// records, the entry points and the events for good, and runs every call
// through a Logic that GovDAO can replace.
package storeproto

import (
	"chain"
	"chain/runtime"
	"errors"
	"strconv"
	"strings"

	"gno.land/p/nt/avl/v0"
	"gno.land/r/gov/dao"
)

// Logic is the store's rules. A realm offers one from its init; GovDAO
// makes it live. A Logic keeps no state of its own: what it knows is in tx.
type Logic interface {
	// Exec runs a write. Args are the verb's, as strings.
	Exec(tx *Tx, verb string, args []string) string
	// Query answers a markdown read: a Render path, "block/...", "badge/...".
	Query(tx *Tx, path string) string
	// View answers a structured read with a value of the Logic's own type,
	// or nil when there is nothing at path.
	View(tx *Tx, path string) any
}

// bootLogic goes live by offering itself, while the store has no Logic.
const bootLogic = "gno.land/r/gnoland/storeproto/logic/v1"

var (
	data       avl.Tree // key -> packed record, in the format the Logic chose
	candidates avl.Tree // realm path -> Logic
	live       Logic
	livePath   string
)

// Register lists the calling realm as an app, typically from its init. It
// reaches the live Logic as the verb "register".
func Register(cur realm, slug, title, tagline, category string, palette int) {
	if live == nil {
		chain.Emit("StoreRegisterRejected", "path", cur.Previous().PkgPath(), "reason", "no_logic")
		return
	}

	exec(cur, "register", slug, title, tagline, category, strconv.Itoa(palette))
}

// Star reaches the live Logic as the verb "star".
func Star(cur realm, slug string) {
	exec(cur, "star", slug)
}

// Call runs any verb of the live Logic, so a later Logic can add verbs
// this realm has no function for.
func Call(cur realm, verb, payload string) string {
	return exec(cur, verb, payload)
}

func exec(cur realm, verb string, args ...string) string {
	if live == nil {
		panic("store: no logic")
	}

	caller := cur.Previous()
	return run(&Tx{
		open:       true,
		writable:   true,
		caller:     caller.Address(),
		callerPath: caller.PkgPath(),
		userCall:   caller.IsUserCall(),
	}, verb, args)
}

func run(tx *Tx, verb string, args []string) string {
	out := live.Exec(tx, verb, args)
	tx.open = false
	tx.flush()
	return out
}

// Render serves the live Logic's markdown.
func Render(path string) string {
	return query(path)
}

// Block returns a markdown block another realm embeds in its Render.
func Block(list string, n int) string {
	return query("block/" + list + "/" + strconv.Itoa(n))
}

// Badge returns a markdown line for the app listed at path.
func Badge(path string) string {
	return query("badge/" + path)
}

func query(path string) string {
	if live == nil {
		return ""
	}

	tx := &Tx{open: true}
	out := live.Query(tx, path)
	tx.open = false
	return out
}

// View returns the live Logic's answer for path, in a type the Logic
// declares, or nil. Clients read it with vm/qeval_json.
func View(path string) any {
	if live == nil {
		return nil
	}

	tx := &Tx{open: true}
	out := live.View(tx, path)
	tx.open = false
	return out
}

// Read returns the raw record under key, as the Logic that wrote it packed
// it.
func Read(key string) (string, bool) {
	return read(key)
}

// Scan returns up to limit raw records with start <= key < end, as
// alternating keys and values.
func Scan(start, end string, limit int) []string {
	return scan(start, end, limit)
}

func read(key string) (string, bool) {
	v, ok := data.Get(key).(string)
	return v, ok
}

func scan(start, end string, limit int) []string {
	var out []string
	if limit <= 0 {
		return out
	}

	data.Iterate(start, end, func(k string, v any) bool {
		out = append(out, k, v.(string))
		return len(out) >= 2*limit
	})
	return out
}

// Offer nominates the calling realm's Logic. It changes nothing until
// GovDAO executes a ProposeLogic for that realm, except for bootLogic.
func Offer(cur realm, l Logic) {
	caller := cur.Previous()
	path := caller.PkgPath()
	if !strings.HasPrefix(path, runtime.ChainDomain()+"/r/") {
		panic("store: only a realm offers a logic")
	}
	if l == nil {
		panic("store: nil logic")
	}
	if candidates.Has(path) {
		panic("store: " + path + " already offered its logic")
	}

	candidates.Set(path, l)
	chain.Emit("StoreLogicOffered", "path", path)
	if live == nil && path == bootLogic {
		activate(path)
	}
}

// ProposeLogic returns a GovDAO proposal that makes the Logic offered by
// path the live one. Naming an earlier one rolls back.
func ProposeLogic(cur realm, path string) dao.ProposalRequest {
	if !candidates.Has(path) {
		panic("store: no logic offered by " + path)
	}

	return proposal(cur, "Run the store on "+path,
		"Makes the logic offered by "+path+" the store's rules. Its records stay where they are.",
		func() error { return activate(path) })
}

// ProposeCall returns a GovDAO proposal that runs verb on the Logic live
// now. It fails if another Logic is live by execution: the verb may no
// longer mean what was voted.
func ProposeCall(cur realm, verb, payload string) dao.ProposalRequest {
	if live == nil {
		panic("store: no logic")
	}

	voted := livePath
	return proposal(cur, "Store: "+strconv.Quote(verb)+" "+strconv.Quote(payload),
		"Runs the verb "+strconv.Quote(verb)+" with "+strconv.Quote(payload)+" on the store, under "+voted+".",
		func() error {
			if livePath != voted {
				return errors.New("store: the logic changed since the proposal")
			}

			run(&Tx{
				open:       true,
				writable:   true,
				caller:     chain.PackageAddress(govDAO),
				callerPath: govDAO,
				gov:        true,
			}, verb, []string{payload})
			return nil
		})
}

const govDAO = "gno.land/r/gov/dao"

func proposal(cur realm, title, desc string, apply func() error) dao.ProposalRequest {
	return dao.NewProposalRequest(title, desc, dao.NewSimpleExecutor(0, cur, func(realm) error { return apply() }, ""))
}

func activate(path string) error {
	l, ok := candidates.Get(path).(Logic)
	if !ok {
		return errors.New("store: no logic offered by " + path)
	}

	live, livePath = l, path
	chain.Emit("StoreLogicActivated", "path", path)
	return nil
}

// LogicPath is the realm path of the live Logic, or "".
func LogicPath() string {
	return livePath
}
