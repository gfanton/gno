// Package view holds the types the store's first rules return from View.
package view

// Listing is a listing as logic/v1 returns it.
type Listing struct {
	Slug  string
	Path  string
	Title string
	Stars int
}
