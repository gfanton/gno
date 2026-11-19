// Package mono is the gas baseline: logic/v1's rules and records in one
// realm, as the store is built today. The rules below are v1's line for
// line; only Tx differs, which reads and writes this realm's own tree.
package mono

import (
	"chain"
	"chain/runtime"
	"strconv"
	"strings"

	"gno.land/p/gnoland/storeproto/record"
	"gno.land/p/nt/avl/v0"
)

var data avl.Tree

type Tx struct {
	callerPath string
	caller     address
	userCall   bool
}

func (tx *Tx) Caller() address    { return tx.caller }
func (tx *Tx) CallerPath() string { return tx.callerPath }
func (tx *Tx) IsUserCall() bool   { return tx.userCall }

func (tx *Tx) Get(key string) (string, bool) {
	v, ok := data.Get(key).(string)
	return v, ok
}

func (tx *Tx) Range(start, end string, limit int) []string {
	var out []string
	data.Iterate(start, end, func(k string, v any) bool {
		out = append(out, k, v.(string))
		return len(out) >= 2*limit
	})
	return out
}

func (tx *Tx) Set(key, value string)            { data.Set(key, value) }
func (tx *Tx) Remove(key string)                { data.Remove(key) }
func (tx *Tx) Emit(typ string, attrs ...string) { chain.Emit(typ, attrs...) }

func begin(cur realm) *Tx {
	caller := cur.Previous()
	return &Tx{caller: caller.Address(), callerPath: caller.PkgPath(), userCall: caller.IsUserCall()}
}

func Register(cur realm, slug, title, tagline, category string, palette int) {
	register(begin(cur), slug, title)
}

func Star(cur realm, slug string) {
	star(begin(cur), slug)
}

// Ping prices a call that reaches the rules and touches no record.
func Ping(cur realm) string {
	begin(cur)
	return "pong"
}

func Render(path string) string {
	return query(&Tx{}, path)
}

const (
	fPath = iota
	fTitle
	fStars
	nFields
)

func register(tx *Tx, slug, title string) {
	path := tx.CallerPath()
	if reason := upsert(tx, path, slug, title); reason != "" {
		tx.Emit("StoreRegisterRejected", "path", path, "reason", reason)
		return
	}

	slug, _ = tx.Get("p/" + path)
	tx.Emit("StoreRegistered", "path", path, "slug", slug)
}

func upsert(tx *Tx, path, slug, title string) string {
	if !strings.HasPrefix(path, runtime.ChainDomain()+"/r/") {
		return "not_a_realm"
	}
	if _, paused := tx.Get("m/paused"); paused {
		return "paused"
	}
	if title == "" {
		return "bad_title"
	}

	holder, taken := tx.Get("t/" + title)
	if own, listed := tx.Get("p/" + path); listed {
		if taken && holder != own {
			return "title_taken"
		}

		f := load(tx, own)
		tx.Remove("t/" + f[fTitle])
		f[fTitle] = title
		tx.Set("t/"+title, own)
		save(tx, own, f)
		return ""
	}

	if slug == "" || strings.Contains(slug, "/") {
		return "bad_slug"
	}
	if _, found := tx.Get("l/" + slug); found {
		return "slug_taken"
	}
	if taken {
		return "title_taken"
	}

	save(tx, slug, []string{path, title, "0"})
	tx.Set("p/"+path, slug)
	tx.Set("t/"+title, slug)
	tx.Set(topKey(0, slug), "")
	return ""
}

func star(tx *Tx, slug string) {
	if !tx.IsUserCall() {
		panic("store: stars must come from a direct user call")
	}

	f := load(tx, slug)
	key := "s/" + slug + "/" + tx.Caller().String()
	if _, starred := tx.Get(key); starred {
		panic("store: already starred")
	}

	tx.Set(key, "1")
	setStars(tx, slug, f, stars(f)+1)
	tx.Emit("StoreStarred", "slug", slug)
}

func setStars(tx *Tx, slug string, f []string, n int) {
	tx.Remove(topKey(stars(f), slug))
	f[fStars] = strconv.Itoa(n)
	tx.Set(topKey(n, slug), "")
	save(tx, slug, f)
}

func load(tx *Tx, slug string) []string {
	v, ok := tx.Get("l/" + slug)
	if !ok {
		panic("store: unknown listing")
	}
	return record.Grow(record.Unpack(v), nFields)
}

func save(tx *Tx, slug string, f []string) {
	tx.Set("l/"+slug, record.Pack(f...))
}

func stars(f []string) int {
	n, _ := strconv.Atoi(f[fStars])
	return n
}

func topKey(stars int, slug string) string {
	rank := strconv.Itoa(999999 - stars)
	return "top/" + strings.Repeat("0", 6-len(rank)) + rank + "/" + slug
}

func query(tx *Tx, path string) string {
	if path == "" {
		return "# Store\n\n" + top(tx, 50)
	}
	return "# Not found\n"
}

func top(tx *Tx, limit int) string {
	var b strings.Builder
	rows := tx.Range("top/", "top0", limit)
	for i := 0; i < len(rows); i += 2 {
		slug := rows[i][strings.LastIndex(rows[i], "/")+1:]
		f := load(tx, slug)
		b.WriteString("- [" + f[fTitle] + "](" + strings.TrimPrefix(f[fPath], runtime.ChainDomain()) + ") ★" + f[fStars] + "\n")
	}
	return b.String()
}
