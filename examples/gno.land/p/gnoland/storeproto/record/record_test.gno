package record

import (
	"testing"

	"gno.land/p/nt/uassert/v0"
)

func TestPackRoundTrip(t *testing.T) {
	in := []string{"gno.land/r/acme/swap", "a:b", "", "12:x"}
	out := Unpack(Pack(in...))

	uassert.Equal(t, len(in), len(out))
	for i := range in {
		uassert.Equal(t, in[i], out[i])
	}
}

func TestUnpackRejectsCorrupt(cur realm, t *testing.T) {
	for _, s := range []string{"x", "3:ab", "-1:", "2ab"} {
		uassert.PanicsWithMessage(t, cur, "record: corrupt", func() { Unpack(s) })
	}
}

func TestFieldAndGrow(t *testing.T) {
	f := Unpack(Pack("a", "b"))

	uassert.Equal(t, "", Field(f, 2))
	uassert.Equal(t, 4, len(Grow(f, 4)))
	uassert.Equal(t, "b", Grow(f, 4)[1])
}
