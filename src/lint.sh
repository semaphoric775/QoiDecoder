#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

verilator --lint-only --Wall -sv \
    -Wno-PINCONNECTEMPTY \
    -Wno-GENUNNAMED \
    -Wno-PROCASSINIT \
    -Wno-UNUSEDSIGNAL \
    taxi_axis_if.sv \
    taxi_axis_fifo.sv \
    qoi_unpacker.sv \
    qoi_chunk_dec.sv \
    qoi_pixel_rec.sv \
    qoi_decoder.sv \
    --top-module qoi_decoder \
    2>&1
