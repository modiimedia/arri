package arri_test

import (
	"encoding/json"
	"reflect"
	"strconv"
	"testing"
	"time"

	arri "github.com/modiimedia/arri/languages/go/go-core"
)

// The bench server's echoItems payload: 20 items, about 2.4 KB
type benchItem struct {
	Id        string
	Name      string
	Price     float64
	Tags      []string
	CreatedAt time.Time
}

type benchItems struct {
	Items []benchItem
}

type benchItemStd struct {
	Id        string    `json:"id"`
	Name      string    `json:"name"`
	Price     float64   `json:"price"`
	Tags      []string  `json:"tags"`
	CreatedAt time.Time `json:"createdAt"`
}

type benchItemsStd struct {
	Items []benchItemStd `json:"items"`
}

var benchItemsJSON = func() []byte {
	items := benchItemsStd{}
	for i := 0; i < 20; i++ {
		items.Items = append(items.Items, benchItemStd{"item-" + strconv.Itoa(i), "Item number " + strconv.Itoa(i), float64(i) * 1.5, []string{"a", "b", "c"}, time.Unix(0, 0).UTC()})
	}
	b, _ := json.Marshal(items)
	return b
}()

func BenchmarkItemsDecodeArri(b *testing.B) {
	b.ReportAllocs()
	for i := 0; i < b.N; i++ {
		var v benchItems
		if err := arri.DecodeJSON(benchItemsJSON, &v, arri.EncodingOptions{}); err != nil {
			b.Fatal(err)
		}
	}
}

func BenchmarkItemsDecodeStd(b *testing.B) {
	b.ReportAllocs()
	for i := 0; i < b.N; i++ {
		var v benchItemsStd
		if err := json.Unmarshal(benchItemsJSON, &v); err != nil {
			b.Fatal(err)
		}
	}
}

func BenchmarkItemsEncodeArri(b *testing.B) {
	var v benchItems
	arri.DecodeJSON(benchItemsJSON, &v, arri.EncodingOptions{})
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		if _, err := arri.EncodeJSON(v, arri.EncodingOptions{}); err != nil {
			b.Fatal(err)
		}
	}
}

func BenchmarkItemsEncodeStd(b *testing.B) {
	var v benchItemsStd
	json.Unmarshal(benchItemsJSON, &v)
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		if _, err := json.Marshal(v); err != nil {
			b.Fatal(err)
		}
	}
}

func TestBenchItemsRoundTrip(t *testing.T) {
	var v benchItems
	if err := arri.DecodeJSON(benchItemsJSON, &v, arri.EncodingOptions{}); err != nil {
		t.Fatal(err)
	}
	if len(v.Items) != 20 || v.Items[3].Name != "Item number 3" || v.Items[3].Price != 4.5 || len(v.Items[3].Tags) != 3 {
		t.Fatalf("decoded wrong: %+v", v.Items[3])
	}
	out, err := arri.EncodeJSON(v, arri.EncodingOptions{})
	if err != nil {
		t.Fatal(err)
	}
	var again benchItems
	if err := arri.DecodeJSON(out, &again, arri.EncodingOptions{}); err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(v, again) {
		t.Fatalf("round trip differs:\n%s", out)
	}
}
