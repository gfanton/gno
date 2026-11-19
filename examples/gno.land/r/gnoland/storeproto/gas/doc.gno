// Package gas holds filetests that price one call three ways: through the
// store realm and logic/v1 (facade), in one realm with the same rules
// (mono), and in store/v0. A star's price is its file's gas less the
// register file's; a noop file prices what every file pays before main.
package gas
