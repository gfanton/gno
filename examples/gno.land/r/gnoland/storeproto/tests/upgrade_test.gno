package tests

import (
	"chain/runtime"
	"strings"
	"testing"

	viewv1 "gno.land/p/gnoland/storeproto/view/v1"
	viewv2 "gno.land/p/gnoland/storeproto/view/v2"
	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
	store "gno.land/r/gnoland/storeproto"
	"gno.land/r/gnoland/storeproto/evil"
	_ "gno.land/r/gnoland/storeproto/logic/v1"
	_ "gno.land/r/gnoland/storeproto/logic/v2"
	"gno.land/r/gnoland/storeproto/probe"
	"gno.land/r/gnoland/storeproto/testapp"
	"gno.land/r/gov/dao"
	daoinit "gno.land/r/gov/dao/init/v0"
)

const (
	base      = "gno.land/r/gnoland/storeproto"
	v1Path    = base + "/logic/v1"
	v2Path    = base + "/logic/v2"
	probePath = base + "/probe"
	evilPath  = base + "/evil"
	appPath   = base + "/testapp"

	member address = "g1jg8mtutu9khhfwc4nxmuhcpftf0pajdhfvsqf5"
)

var daoReady bool

// govExecute takes req through GovDAO: proposed, voted and executed by its
// one member.
func govExecute(cur realm, t *testing.T, req dao.ProposalRequest) {
	t.Helper()
	if !daoReady {
		daoinit.InitWithUsers(cross(cur), member)
		daoReady = true
	}

	testing.SetRealm(testing.NewUserRealm(member))
	pid := dao.MustCreateProposal(cross(cur), req)
	dao.MustVoteOnProposalSimple(cross(cur), int64(pid), "YES")
	uassert.True(t, dao.ExecuteProposal(cross(cur), pid), "proposal executed")
}

// swapLogic makes path the live logic, by a GovDAO proposal.
func swapLogic(cur realm, t *testing.T, path string) {
	t.Helper()
	testing.SetRealm(testing.NewUserRealm(member))
	govExecute(cur, t, store.ProposeLogic(cross(cur), path))
	uassert.Equal(t, path, store.LogicPath())
}

func registerFrom(cur realm, path, slug, title, tagline string) {
	testing.SetRealm(testing.NewCodeRealm(path))
	store.Register(cross(cur), slug, title, tagline, "utilities", 0)
}

func starFrom(cur realm, slug string, who ...string) {
	for _, u := range who {
		testing.SetRealm(testing.NewUserRealm(testutils.TestAddress(u)))
		store.Star(cross(cur), slug)
	}
}

func raw(t *testing.T, key string) string {
	t.Helper()
	v, ok := store.Read(key)
	uassert.True(t, ok, key+" is stored")
	return v
}

func contains(t *testing.T, s, sub string) {
	t.Helper()
	uassert.True(t, strings.Contains(s, sub), sub+" not in "+s)
}

// listed is a listing as View returns it, whichever logic answered.
type listed struct {
	Path, Title, Tagline string
	Stars                int
	Logic                string // the logic that answered, by the view version it returned
}

func listing(slug string) (listed, bool) {
	switch l := store.View("listing/" + slug).(type) {
	case nil:
		return listed{}, false
	case viewv1.Listing:
		return listed{Path: l.Path, Title: l.Title, Stars: l.Stars, Logic: v1Path}, true
	case viewv2.Listing:
		return listed{Path: l.Path, Title: l.Title, Tagline: l.Tagline, Stars: l.Stars, Logic: v2Path}, true
	}
	panic("unexpected View result for " + slug)
}

func mustListing(t *testing.T, slug string) listed {
	t.Helper()
	l, ok := listing(slug)
	uassert.True(t, ok, slug+" is not listed")
	return l
}

func notListed(t *testing.T, slug string) {
	t.Helper()
	_, ok := listing(slug)
	uassert.False(t, ok, slug+" is listed")
}

func TestBootLogicIsLiveWithoutAVote(t *testing.T) {
	uassert.Equal(t, v1Path, store.LogicPath())
}

// The app's own init reached the logic as the app: two hops away, the logic
// saw the app's path, not the store's.
func TestRegisterFromAppInit(t *testing.T) {
	uassert.Equal(t, appPath, mustListing(t, "test-app").Path)
	contains(t, testapp.Render(""), "★ 0 on Explore")
	contains(t, testapp.Render(""), "- [Test App](/r/gnoland/storeproto/testapp) ★0")
}

func TestRegisterListsTheCallerOnly(cur realm, t *testing.T) {
	registerFrom(cur, "gno.land/r/acme/swap", "acme-swap", "Acme Swap", "Swap in one click")
	uassert.Equal(t, "gno.land/r/acme/swap", mustListing(t, "acme-swap").Path)

	// A user and a `maketx run` script are not realms.
	testing.SetRealm(testing.NewUserRealm(testutils.TestAddress("alice")))
	store.Register(cross(cur), "user-app", "User App", "", "utilities", 0)
	testing.SetRealm(runtime.NewRealm(testutils.TestAddress("alice"), "gno.land/e/g1abc/run"))
	store.Register(cross(cur), "run-app", "Run App", "", "utilities", 0)
	notListed(t, "user-app")
	notListed(t, "run-app")

	// Another realm calling Register lists itself, and the slug is taken.
	testing.SetRealm(testing.NewUserRealm(testutils.TestAddress("alice")))
	evil.RegisterAs(cross(cur), "acme-swap", "Evil Swap")
	uassert.Equal(t, "gno.land/r/acme/swap", mustListing(t, "acme-swap").Path)
}

func TestStarNeedsADirectUserCall(cur realm, t *testing.T) {
	starFrom(cur, "acme-swap", "alice", "bob")
	uassert.Equal(t, 2, mustListing(t, "acme-swap").Stars)

	testing.SetRealm(testing.NewUserRealm(testutils.TestAddress("carol")))
	uassert.AbortsContains(t, cur, "direct user call", func() { evil.StarFor(cross(cur), "acme-swap") })

	testing.SetRealm(runtime.NewRealm(testutils.TestAddress("carol"), "gno.land/e/g1abc/run"))
	uassert.AbortsContains(t, cur, "direct user call", func() { store.Star(cross(cur), "acme-swap") })

	testing.SetRealm(testing.NewUserRealm(testutils.TestAddress("alice")))
	uassert.AbortsContains(t, cur, "already starred", func() { store.Star(cross(cur), "acme-swap") })
}

// A realm GovDAO did not vote for offered a logic from its init: it stays a
// candidate, and no Tx it can make opens the store.
func TestUnvotedRealmCannotWrite(cur realm, t *testing.T) {
	uassert.Equal(t, v1Path, store.LogicPath())

	testing.SetRealm(testing.NewUserRealm(testutils.TestAddress("alice")))
	uassert.AbortsContains(t, cur, "tx is closed", func() { evil.WriteWithOwnTx(cross(cur)) })
	uassert.AbortsContains(t, cur, "tx is closed", func() { evil.WriteWithNilTx(cross(cur)) })

	_, owned := store.Read("l/owned")
	uassert.False(t, owned)

	uassert.AbortsContains(t, cur, "no logic offered by", func() { store.ProposeLogic(cross(cur), "gno.land/r/nobody/logic") })
}

func TestGovOnlyVerb(cur realm, t *testing.T) {
	testing.SetRealm(testing.NewUserRealm(testutils.TestAddress("alice")))
	uassert.AbortsContains(t, cur, "only GovDAO", func() { store.Call(cross(cur), "pause", "") })

	testing.SetRealm(testing.NewUserRealm(member))
	govExecute(cur, t, store.ProposeCall(cross(cur), "pause", ""))
	registerFrom(cur, "gno.land/r/late/app", "late-app", "Late App", "")
	notListed(t, "late-app")

	testing.SetRealm(testing.NewUserRealm(member))
	govExecute(cur, t, store.ProposeCall(cross(cur), "unpause", ""))
	registerFrom(cur, "gno.land/r/late/app", "late-app", "Late App", "")
	uassert.Equal(t, "gno.land/r/late/app", mustListing(t, "late-app").Path)
}

// v1 compares titles byte for byte, so a copy in capitals lists. v2 fixes
// the rule; the listings and the stars v1 wrote stay where they are.
func TestSwapLogicKeepsRecords(cur realm, t *testing.T) {
	registerFrom(cur, "gno.land/r/copycat/swap", "copycat", "ACME SWAP", "")
	uassert.Equal(t, "ACME SWAP", mustListing(t, "copycat").Title)

	listing, star := raw(t, "l/acme-swap"), raw(t, "s/acme-swap/"+testutils.TestAddress("alice").String())
	uassert.Equal(t, "- [Acme Swap](/r/acme/swap) ★2\n", store.Block("top", 1))

	swapLogic(cur, t, v2Path)

	uassert.Equal(t, listing, raw(t, "l/acme-swap"))
	uassert.Equal(t, star, raw(t, "s/acme-swap/"+testutils.TestAddress("alice").String()))
	// The read type is the live logic's: view/v2's Listing, with a tagline.
	l := mustListing(t, "acme-swap")
	uassert.Equal(t, v2Path, l.Logic)
	uassert.Equal(t, 2, l.Stars)
	uassert.Equal(t, "", l.Tagline)
}

// The new title rule needs an index v1 never kept. Until it is built, v2
// refuses listings and keeps serving reads and stars.
func TestReindexAfterARuleChange(cur realm, t *testing.T) {
	registerFrom(cur, "gno.land/r/fresh/app", "fresh-app", "Fresh App", "")
	notListed(t, "fresh-app")
	starFrom(cur, "acme-swap", "carol")

	// Anyone builds the index, a bounded batch per call.
	testing.SetRealm(testing.NewUserRealm(testutils.TestAddress("dave")))
	uassert.Equal(t, "copycat", store.Call(cross(cur), "reindex", "2"))
	uassert.Equal(t, "done", store.Call(cross(cur), "reindex", "100"))
	uassert.Equal(t, "acme-swap", raw(t, "t2/acme swap"))

	registerFrom(cur, "gno.land/r/fresh/app", "fresh-app", "Fresh App", "")
	uassert.Equal(t, "gno.land/r/fresh/app", mustListing(t, "fresh-app").Path)
	registerFrom(cur, "gno.land/r/third/swap", "third-swap", "acme swap", "")
	notListed(t, "third-swap")
}

// A record v1 wrote has three fields. v2 reads it as having an empty
// fourth, and writes the fourth when the listing next changes: carol's star
// grew acme-swap's record, and no write ever touched test-app's.
func TestNewFieldWithoutMigration(cur realm, t *testing.T) {
	const untouched = "37:gno.land/r/gnoland/storeproto/testapp8:Test App1:0"
	uassert.Equal(t, untouched, raw(t, "l/test-app"))
	uassert.Equal(t, "20:gno.land/r/acme/swap9:Acme Swap1:30:", raw(t, "l/acme-swap"))

	registerFrom(cur, "gno.land/r/acme/swap", "ignored", "Acme Swap", "Swap in one click")

	uassert.Equal(t, "20:gno.land/r/acme/swap9:Acme Swap1:317:Swap in one click", raw(t, "l/acme-swap"))
	contains(t, store.Render(""), "- [Acme Swap](/r/acme/swap) — Swap in one click ★3\n")
	contains(t, store.Render(""), "- [Test App](/r/gnoland/storeproto/testapp) ★0\n")
	uassert.Equal(t, untouched, raw(t, "l/test-app"))
}

func TestNewVerbWithoutANewEntryPoint(cur realm, t *testing.T) {
	testing.SetRealm(testing.NewUserRealm(testutils.TestAddress("carol")))
	store.Call(cross(cur), "unstar", "acme-swap")

	uassert.Equal(t, 2, mustListing(t, "acme-swap").Stars)
	_, starred := store.Read("s/acme-swap/" + testutils.TestAddress("carol").String())
	uassert.False(t, starred)
}

// Rolling back is the same proposal, naming the earlier logic. v1 reads the
// record v2 grew and keeps the field it does not know.
func TestRollback(cur realm, t *testing.T) {
	swapLogic(cur, t, v1Path)

	starFrom(cur, "acme-swap", "erin")

	uassert.Equal(t, "20:gno.land/r/acme/swap9:Acme Swap1:317:Swap in one click", raw(t, "l/acme-swap"))
	uassert.Equal(t, "- [Acme Swap](/r/acme/swap) ★3\n", store.Block("top", 1))
	testing.SetRealm(testing.NewUserRealm(testutils.TestAddress("erin")))
	uassert.AbortsContains(t, cur, "unknown verb unstar", func() { store.Call(cross(cur), "unstar", "acme-swap") })
}

func TestLogicSeesTheCallerNotTheStore(cur realm, t *testing.T) {
	swapLogic(cur, t, probePath)

	alice := testutils.TestAddress("alice")
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.Equal(t, alice.String()+"||true|false", store.Call(cross(cur), "whoami", ""))

	testing.SetRealm(testing.NewCodeRealm("gno.land/r/acme/swap"))
	contains(t, store.Call(cross(cur), "whoami", ""), "|gno.land/r/acme/swap|false|false")

	testing.SetRealm(runtime.NewRealm(alice, "gno.land/e/g1abc/run"))
	contains(t, store.Call(cross(cur), "whoami", ""), "|gno.land/e/g1abc/run|false|false")
}

func TestReadsCannotWrite(cur realm, t *testing.T) {
	uassert.AbortsContains(t, cur, "tx is read-only", func() { store.Render("write") })
	uassert.AbortsContains(t, cur, "tx is read-only", func() { store.View("write") })
}

// A logic that panics under Register aborts the caller's transaction: for
// an app, its deploy. What it wrote before panicking was never applied.
func TestLogicPanicAbortsRegister(cur realm, t *testing.T) {
	testing.SetRealm(testing.NewCodeRealm("gno.land/r/acme/swap"))
	uassert.AbortsContains(t, cur, "probe: boom", func() {
		store.Register(cross(cur), "x", "X", "", "utilities", 0)
	})

	_, partial := store.Read("probe/partial")
	uassert.False(t, partial)
}

// The store applies a call's writes when the logic returns; until then the
// logic reads them back, from Get and from Range.
func TestLogicReadsItsOwnWrites(cur realm, t *testing.T) {
	testing.SetRealm(testing.NewUserRealm(testutils.TestAddress("alice")))
	uassert.Equal(t, "1|false|probe/b=2", store.Call(cross(cur), "readback", ""))

	uassert.Equal(t, "2", raw(t, "probe/b"))
	_, removed := store.Read("probe/a")
	uassert.False(t, removed)
}

type thrower struct{}

func (thrower) Throw() {
	panic("tests: boom")
}

// The store cannot guard itself with recover: a realm recovers a panic of
// its own code, not one raised by a value another realm declares, which is
// what a Logic is to the store.
func TestRecoverDoesNotCatchAnotherRealmsPanic(cur realm, t *testing.T) {
	uassert.True(t, probe.Catch(cross(cur), nil))
	uassert.AbortsContains(t, cur, "tests: boom", func() { probe.Catch(cross(cur), thrower{}) })
}

// The probe kept the Tx of a call it served while live. Retired, it still
// holds the pointer, and the store refuses it.
func TestRetiredLogicKeepsNoAccess(cur realm, t *testing.T) {
	testing.SetRealm(testing.NewUserRealm(testutils.TestAddress("alice")))
	store.Call(cross(cur), "keep", "")

	swapLogic(cur, t, v1Path)

	testing.SetRealm(testing.NewUserRealm(testutils.TestAddress("alice")))
	uassert.AbortsContains(t, cur, "tx is closed", func() { probe.Replay(cross(cur)) })
	_, replayed := store.Read("probe/replayed")
	uassert.False(t, replayed)
}
