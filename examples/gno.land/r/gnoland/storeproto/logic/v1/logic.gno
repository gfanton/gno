// Package logic is the store's first rules. It holds no state: every
// record lives in the store realm, under the keys below.
//
//	l/<slug>          record: path, title, stars
//	p/<path>          slug
//	t/<title>         slug of the listing holding the title
//	s/<slug>/<addr>   a star
//	top/<rank>/<slug> listings by stars, most first
//	m/paused          set while GovDAO pauses listings
package logic

import (
	"chain/runtime"
	"strconv"
	"strings"

	"gno.land/p/gnoland/storeproto/record"
	"gno.land/p/gnoland/storeproto/view/v1"
	store "gno.land/r/gnoland/storeproto"
)

// Record fields. A later logic may append more: every read goes through
// record.Field and every write keeps the fields it does not know.
const (
	fPath = iota
	fTitle
	fStars
	nFields
)

type rules struct{}

func init(cur realm) {
	store.Offer(cross(cur), rules{})
}

func (rules) Exec(tx *store.Tx, verb string, args []string) string {
	switch verb {
	case "register":
		register(tx, arg(args, 0), arg(args, 1))
	case "star":
		star(tx, arg(args, 0))
	case "ping":
		return "pong"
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

// register lists the calling realm, or renames its listing. It never
// panics: an app calls it from its init, and a panic would abort the deploy.
func register(tx *store.Tx, slug, title string) {
	path := tx.CallerPath()
	if reason := upsert(tx, path, slug, title); reason != "" {
		tx.Emit("StoreRegisterRejected", "path", path, "reason", reason)
		return
	}

	slug, _ = tx.Get("p/" + path)
	tx.Emit("StoreRegistered", "path", path, "slug", slug)
}

func upsert(tx *store.Tx, path, slug, title string) string {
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

func star(tx *store.Tx, slug string) {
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

// topKey sorts the listings with the most stars first.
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
		b.WriteString("- [" + f[fTitle] + "](" + strings.TrimPrefix(f[fPath], runtime.ChainDomain()) + ") ★" + f[fStars] + "\n")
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
	return view.Listing{Slug: slug, Path: f[fPath], Title: f[fTitle], Stars: stars(f)}
}
