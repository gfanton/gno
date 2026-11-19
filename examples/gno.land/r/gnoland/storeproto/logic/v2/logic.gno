// Package logic is the store's second rules, over the records the first
// wrote. It differs from v1 in three ways:
//
//   - a listing has a tagline, a fourth record field that v1's records lack;
//   - titles are unique whatever their case, which needs a new index
//     (t2/<folded title>) built by the verb "reindex" before listings reopen;
//   - a star can be taken back, with the verb "unstar".
//
// m/t2 is the reindex cursor: absent before the first batch, the last slug
// indexed during it, "done" after.
package logic

import (
	"chain/runtime"
	"strconv"
	"strings"

	"gno.land/p/gnoland/storeproto/record"
	"gno.land/p/gnoland/storeproto/view/v2"
	store "gno.land/r/gnoland/storeproto"
)

const (
	fPath = iota
	fTitle
	fStars
	fTagline
	nFields
)

const reindexed = "done"

type rules struct{}

func init(cur realm) {
	store.Offer(cross(cur), rules{})
}

func (rules) Exec(tx *store.Tx, verb string, args []string) string {
	switch verb {
	case "register":
		register(tx, arg(args, 0), arg(args, 1), arg(args, 2))
	case "star":
		star(tx, arg(args, 0))
	case "unstar":
		unstar(tx, arg(args, 0))
	case "reindex":
		n, _ := strconv.Atoi(arg(args, 0))
		return reindex(tx, n)
	case "pause", "unpause":
		if !tx.IsGov() {
			panic("store: only GovDAO pauses the store")
		}
		if verb == "pause" {
			tx.Set("m/paused", "1")
		} else {
			tx.Remove("m/paused")
		}
		tx.Emit("StorePaused", "paused", strconv.FormatBool(verb == "pause"))
	default:
		panic("store: unknown verb " + verb)
	}
	return ""
}

func arg(args []string, i int) string {
	if i >= len(args) {
		panic("store: missing argument")
	}
	return args[i]
}

func register(tx *store.Tx, slug, title, tagline string) {
	path := tx.CallerPath()
	if reason := upsert(tx, path, slug, title, tagline); reason != "" {
		tx.Emit("StoreRegisterRejected", "path", path, "reason", reason)
		return
	}

	slug, _ = tx.Get("p/" + path)
	tx.Emit("StoreRegistered", "path", path, "slug", slug)
}

func upsert(tx *store.Tx, path, slug, title, tagline string) string {
	if !strings.HasPrefix(path, runtime.ChainDomain()+"/r/") {
		return "not_a_realm"
	}
	if _, paused := tx.Get("m/paused"); paused {
		return "paused"
	}
	if cursor, _ := tx.Get("m/t2"); cursor != reindexed {
		return "reindexing"
	}
	if title == "" {
		return "bad_title"
	}

	holder, taken := tx.Get(titleKey(title))
	if own, listed := tx.Get("p/" + path); listed {
		if taken && holder != own {
			return "title_taken"
		}

		f := load(tx, own)
		if held, _ := tx.Get(titleKey(f[fTitle])); held == own {
			tx.Remove(titleKey(f[fTitle]))
		}
		f[fTitle], f[fTagline] = title, tagline
		tx.Set(titleKey(title), own)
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

	save(tx, slug, []string{path, title, "0", tagline})
	tx.Set("p/"+path, slug)
	tx.Set(titleKey(title), slug)
	tx.Set(topKey(0, slug), "")
	return ""
}

func titleKey(title string) string {
	return "t2/" + strings.ToLower(title)
}

// reindex files up to n more listings under their folded title, in slug
// order, and returns the cursor. Anyone may call it: it only derives the
// index from the listings. Of two listings whose titles fold alike, the
// first in slug order holds the title.
func reindex(tx *store.Tx, n int) string {
	cursor, _ := tx.Get("m/t2")
	if cursor == reindexed {
		return reindexed
	}

	rows := tx.Range("l/"+cursor+"\x00", "l0", n)
	for i := 0; i < len(rows); i += 2 {
		slug := strings.TrimPrefix(rows[i], "l/")
		title := record.Field(record.Unpack(rows[i+1]), fTitle)
		if holder, taken := tx.Get(titleKey(title)); taken {
			tx.Emit("StoreTitleConflict", "slug", slug, "holder", holder)
		} else {
			tx.Set(titleKey(title), slug)
		}
		cursor = slug
	}
	if len(rows) < 2*n {
		cursor = reindexed
	}

	tx.Set("m/t2", cursor)
	return cursor
}

func star(tx *store.Tx, slug string) {
	f, key := starOf(tx, slug)
	if _, starred := tx.Get(key); starred {
		panic("store: already starred")
	}

	tx.Set(key, "1")
	setStars(tx, slug, f, stars(f)+1)
	tx.Emit("StoreStarred", "slug", slug)
}

func unstar(tx *store.Tx, slug string) {
	f, key := starOf(tx, slug)
	if _, starred := tx.Get(key); !starred {
		panic("store: not starred")
	}

	tx.Remove(key)
	setStars(tx, slug, f, stars(f)-1)
	tx.Emit("StoreUnstarred", "slug", slug)
}

// starOf returns slug's record and the key of the caller's star on it.
func starOf(tx *store.Tx, slug string) ([]string, string) {
	if !tx.IsUserCall() {
		panic("store: stars must come from a direct user call")
	}
	return load(tx, slug), "s/" + slug + "/" + tx.Caller().String()
}

func setStars(tx *store.Tx, slug string, f []string, n int) {
	tx.Remove(topKey(stars(f), slug))
	f[fStars] = strconv.Itoa(n)
	tx.Set(topKey(n, slug), "")
	save(tx, slug, f)
}

func load(tx *store.Tx, slug string) []string {
	v, ok := tx.Get("l/" + slug)
	if !ok {
		panic("store: unknown listing")
	}
	return record.Grow(record.Unpack(v), nFields)
}

func save(tx *store.Tx, slug string, f []string) {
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

func (rules) Query(tx *store.Tx, path string) string {
	if n, ok := strings.CutPrefix(path, "block/top/"); ok {
		limit, _ := strconv.Atoi(n)
		return top(tx, limit)
	}
	if app, ok := strings.CutPrefix(path, "badge/"); ok {
		slug, listed := tx.Get("p/" + app)
		if !listed {
			return ""
		}
		return "★ " + load(tx, slug)[fStars] + " on Explore"
	}
	if path == "" {
		return "# Store\n\n" + top(tx, 50)
	}
	return "# Not found\n"
}

func top(tx *store.Tx, limit int) string {
	var b strings.Builder
	rows := tx.Range("top/", "top0", limit)
	for i := 0; i < len(rows); i += 2 {
		slug := rows[i][strings.LastIndex(rows[i], "/")+1:]
		f := load(tx, slug)
		b.WriteString("- [" + f[fTitle] + "](" + strings.TrimPrefix(f[fPath], runtime.ChainDomain()) + ")")
		if f[fTagline] != "" {
			b.WriteString(" — " + f[fTagline])
		}
		b.WriteString(" ★" + f[fStars] + "\n")
	}
	return b.String()
}

// View answers "listing/<slug>" with a view.Listing. The type is named
// only in this body, so a write never loads it.
func (rules) View(tx *store.Tx, path string) any {
	slug, ok := strings.CutPrefix(path, "listing/")
	if !ok {
		return nil
	}
	if _, listed := tx.Get("l/" + slug); !listed {
		return nil
	}

	f := load(tx, slug)
	return view.Listing{Slug: slug, Path: f[fPath], Title: f[fTitle], Stars: stars(f), Tagline: f[fTagline]}
}
