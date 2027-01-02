//go:build go1.27 && goexperiment.jsonv2

package arri_test

import (
	jsonv2 "encoding/json/v2"
	"testing"
)

func BenchmarkItemsDecodeStdV2(b *testing.B) {
	b.ReportAllocs()
	for i := 0; i < b.N; i++ {
		var v benchItemsStd
		if err := jsonv2.Unmarshal(benchItemsJSON, &v); err != nil {
			b.Fatal(err)
		}
	}
}

func BenchmarkItemsEncodeStdV2(b *testing.B) {
	var v benchItemsStd
	jsonv2.Unmarshal(benchItemsJSON, &v)
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		if _, err := jsonv2.Marshal(v); err != nil {
			b.Fatal(err)
		}
	}
}
