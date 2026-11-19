// Package record packs string fields into one string, so a realm stores a
// record as a single value instead of one object per struct.
package record

import (
	"strconv"
	"strings"
)

// Pack writes each field as its byte length, a colon and the field, so a
// field may hold any byte.
func Pack(fields ...string) string {
	var b strings.Builder
	for _, f := range fields {
		b.WriteString(strconv.Itoa(len(f)))
		b.WriteByte(':')
		b.WriteString(f)
	}
	return b.String()
}

// Unpack returns the fields of a string made by Pack, however many there
// are, and panics on any other string.
func Unpack(s string) []string {
	var fields []string
	for s != "" {
		length, body, found := strings.Cut(s, ":")
		n, err := strconv.Atoi(length)
		if !found || err != nil || n < 0 || n > len(body) {
			panic("record: corrupt")
		}

		fields = append(fields, body[:n])
		s = body[n:]
	}
	return fields
}

// Field returns fields[i], or "" for a record written before field i existed.
func Field(fields []string, i int) string {
	if i >= len(fields) {
		return ""
	}
	return fields[i]
}

// Grow returns fields with at least n of them, the new ones empty.
func Grow(fields []string, n int) []string {
	for len(fields) < n {
		fields = append(fields, "")
	}
	return fields
}
