package arri

import (
	"math/rand"
	"testing"
	"time"
)

func TestAppendTimestampMatchesAppendFormat(t *testing.T) {
	zones := []*time.Location{time.UTC, time.FixedZone("plus", 5*3600+30*60), time.FixedZone("minus", -8*3600)}
	times := []time.Time{
		{},
		time.Unix(0, 0),
		time.Date(1, 1, 1, 0, 0, 0, 0, time.UTC),
		time.Date(9999, 12, 31, 23, 59, 59, 999999999, time.UTC),
		time.Date(10000, 1, 1, 0, 0, 0, 0, time.UTC),
		time.Date(-1, 6, 15, 12, 30, 0, 0, time.UTC),
		time.Date(2001, 1, 1, 16, 0, 0, 5e6, time.UTC),
		time.Date(2024, 2, 29, 9, 8, 7, 123456789, time.UTC),
	}
	r := rand.New(rand.NewSource(1))
	for i := 0; i < 100000; i++ {
		times = append(times, time.Unix(r.Int63n(400000000000)-200000000000, r.Int63n(1e9)))
	}
	for _, value := range times {
		for _, zone := range zones {
			in := value.In(zone)
			expected := string(in.UTC().AppendFormat(nil, timestampLayout))
			if got := string(appendTimestamp(nil, in)); got != expected {
				t.Fatalf("%v: expected %s got %s", in, expected, got)
			}
		}
	}
}

func BenchmarkAppendTimestamp(b *testing.B) {
	value := time.Date(2024, 2, 29, 9, 8, 7, 123456789, time.UTC)
	buf := make([]byte, 0, 64)
	b.Run("appendTimestamp", func(b *testing.B) {
		for b.Loop() {
			buf = appendTimestamp(buf[:0], value)
		}
	})
	b.Run("AppendFormat", func(b *testing.B) {
		for b.Loop() {
			buf = value.UTC().AppendFormat(buf[:0], timestampLayout)
		}
	})
}
