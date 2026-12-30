// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

package yamabiko

import (
	"context"
	"testing"
)

func TestLiveClientDropOld(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	mux := newTunMux(newProbePacketIO())
	lc := newLiveClient(ctx, mux, []string{"us", "hk"}, true, "us")

	oldPort := mux.Port()
	oldCtx, oldCancel := context.WithCancel(ctx)
	lc.old = []*liveRun{
		{
			name:   "us",
			port:   oldPort,
			cancel: oldCancel,
		},
	}

	if n := lc.DropOld(); n != 1 {
		t.Fatalf("expected DropOld() == 1, got %d", n)
	}
	if len(lc.old) != 0 {
		t.Fatalf("expected lc.old empty after DropOld, got %d", len(lc.old))
	}
	if !oldPort.retired.Load() {
		t.Fatal("expected old port to be retired immediately")
	}
	if oldCtx.Err() == nil {
		t.Fatal("expected old run context to be cancelled immediately")
	}
	if n := lc.DropOld(); n != 0 {
		t.Fatalf("expected second DropOld() == 0, got %d", n)
	}
}
