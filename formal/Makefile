SBY ?= sby

# ── Targets ───────────────────────────────────────────────────────────────

.PHONY: all fifo decoder clean

all: fifo decoder

# Standalone two-entry FIFO proof (prove + cover tasks).
fifo: fifo.sby qoi_fifo_formal.sv
	$(SBY) -f fifo.sby

# Full qoi_decoder proof (bmc + prove + cover tasks).
decoder: qoi_decoder.sby qoi_decoder_sva.sv qoi_decoder_formal.sv qoi_fifo_formal.sv
	$(SBY) -f qoi_decoder.sby

clean:
	rm -rf fifo_prove fifo_cover
	rm -rf qoi_decoder_bmc qoi_decoder_prove qoi_decoder_cover
