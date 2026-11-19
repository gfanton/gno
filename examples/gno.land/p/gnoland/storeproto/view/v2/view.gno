// Package view holds the types the store's second rules return from View.
// Fields are only appended: vm/qeval_json sends them by position.
package view

// Listing is a listing as logic/v2 returns it.
type Listing struct {
	Slug    string
	Path    string
	Title   string
	Stars   int
	Tagline string
}
