"""CoCoTB testbench for qoi_decoder.
Verifies decoded pixels against the phoboslab reference implementation.
"""

import random
import struct
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer
from cocotb.utils import get_sim_time

import sys, os
sys.path.insert(0, os.path.dirname(__file__))
import qoi_ref


# ── Testbench helpers ─────────────────────────────────────────────────────

class TB:
    def __init__(self, dut):
        self.dut = dut
        cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    async def reset(self):
        self.dut.rst.value = 1
        self.dut.s_axis_tvalid.value = 0
        self.dut.s_axis_tdata.value = 0
        self.dut.s_axis_tkeep.value = 0
        self.dut.s_axis_tlast.value = 0
        self.dut.m_axis_tready.value = 1
        for _ in range(4):
            await RisingEdge(self.dut.clk)
        self.dut.rst.value = 0
        await RisingEdge(self.dut.clk)

    async def send_qoi_stream(self, qoi_bytes, backpressure=False):
        """Pack qoi_bytes into 5-byte beats and drive s_axis."""
        dut = self.dut
        beats = qoi_ref.pack_to_beats(qoi_bytes)
        for idx, (tdata, tkeep) in enumerate(beats):
            is_last = (idx == len(beats) - 1)
            if backpressure:
                # Randomly de-assert valid to stress back-pressure handling
                while random.random() < 0.3:
                    dut.s_axis_tvalid.value = 0
                    await RisingEdge(dut.clk)
            dut.s_axis_tdata.value = tdata
            dut.s_axis_tkeep.value = tkeep
            dut.s_axis_tlast.value = int(is_last)
            dut.s_axis_tvalid.value = 1
            await RisingEdge(dut.clk)
            while not dut.s_axis_tready.value:
                await RisingEdge(dut.clk)
        dut.s_axis_tvalid.value = 0

    async def collect_pixels(self, timeout_cycles=10000, backpressure=False):
        """Collect m_axis output until tlast. Returns list of (r,g,b,a).

        CoCoTB reads signals AFTER the clock edge (new combinational state).
        m_axis_tvalid can drop to 0 immediately after a pixel fires (e.g. when
        chunk_dec processes the next byte in the same cycle).  We therefore
        snapshot valid, ready, data, and tlast BEFORE each edge and use those
        snapshots — which exactly match the hardware view at the edge — to
        detect transfers.
        """
        dut = self.dut
        pixels = []

        # Seed the pre-edge snapshots with the current (post-reset) state
        for _ in range(timeout_cycles):
            # Capture signals BEFORE the clock edge
            snap_valid = bool(dut.m_axis_tvalid.value)
            snap_data  = int(dut.m_axis_tdata.value)
            snap_last  = bool(dut.m_axis_tlast.value)

            # Optionally randomise ready (hardware will sample at the next edge)
            if backpressure:
                dut.m_axis_tready.value = random.choice([0, 1])
            snap_ready = bool(dut.m_axis_tready.value)

            await RisingEdge(dut.clk)

            # A transfer occurred at the edge iff both valid and ready were high
            if snap_valid and snap_ready:
                r = (snap_data >> 24) & 0xFF
                g = (snap_data >> 16) & 0xFF
                b = (snap_data >>  8) & 0xFF
                a = (snap_data >>  0) & 0xFF
                pixels.append((r, g, b, a))
                if snap_last:
                    dut.m_axis_tready.value = 1  # restore after frame
                    return pixels

        raise TimeoutError(f"collect_pixels timed out after {timeout_cycles} cycles")

    async def decode_frame(self, qoi_bytes, input_bp=False, output_bp=False):
        send   = cocotb.start_soon(self.send_qoi_stream(qoi_bytes, input_bp))
        pixels = await self.collect_pixels(backpressure=output_bp)
        await send
        return pixels

    async def check_frame(self, pixels, width, height, input_bp=False, output_bp=False):
        qoi_bytes = qoi_ref.encode(pixels, width, height)
        got = await self.decode_frame(qoi_bytes, input_bp=input_bp, output_bp=output_bp)
        ref = qoi_ref.decode(qoi_bytes)
        assert got == ref, f"mismatch: got {len(got)} pixels, expected {len(ref)}"
        assert got == pixels, f"pixel mismatch"
        return got


def _make_pixels(n, value=None):
    if value is not None:
        return [value] * n
    return [(random.randint(0,255),)*4 for _ in range(n)]


# ── Tests ─────────────────────────────────────────────────────────────────

@cocotb.test()
async def test_run_basic(dut):
    tb = TB(dut)
    await tb.reset()
    px = (100, 150, 200, 255)
    pixels = [px] * 3
    await tb.check_frame(pixels, 3, 1)


@cocotb.test()
async def test_run_max(dut):
    """Single RUN chunk: 62 identical pixels."""
    tb = TB(dut)
    await tb.reset()
    px = (10, 20, 30, 255)
    pixels = [px] * 62
    await tb.check_frame(pixels, 62, 1)


@cocotb.test()
async def test_run_overflow(dut):
    """63 identical pixels → two RUN chunks (62 + 1 via DIFF/INDEX)."""
    tb = TB(dut)
    await tb.reset()
    px = (55, 66, 77, 255)
    pixels = [px] * 63
    await tb.check_frame(pixels, 63, 1)


@cocotb.test()
async def test_index(dut):
    """Pixel revisit via QOI_OP_INDEX."""
    tb = TB(dut)
    await tb.reset()
    px_a = (10, 20, 30, 255)
    px_b = (100, 110, 120, 255)
    # px_a appears twice with px_b in between; second px_a should be INDEX
    pixels = [px_a, px_b, px_a]
    await tb.check_frame(pixels, 3, 1)


@cocotb.test()
async def test_diff(dut):
    """QOI_OP_DIFF: small per-channel deltas."""
    tb = TB(dut)
    await tb.reset()
    pixels = [(128, 128, 128, 255), (129, 127, 129, 255)]
    await tb.check_frame(pixels, 2, 1)


@cocotb.test()
async def test_diff_boundary(dut):
    """DIFF at exact boundary values: dr in {-2, 1}."""
    tb = TB(dut)
    await tb.reset()
    pixels = [
        (100, 100, 100, 255),
        ( 98, 101, 100, 255),   # dr=-2, dg=+1
        ( 99, 100,  98, 255),   # dr=+1, db=-2
    ]
    await tb.check_frame(pixels, 3, 1)


@cocotb.test()
async def test_luma(dut):
    """QOI_OP_LUMA: medium green channel delta."""
    tb = TB(dut)
    await tb.reset()
    pixels = [(100, 100, 100, 255), (108, 115, 112, 255)]
    await tb.check_frame(pixels, 2, 1)


@cocotb.test()
async def test_luma_boundary(dut):
    """LUMA at boundary: dg = ±31."""
    tb = TB(dut)
    await tb.reset()
    pixels = [
        (100, 100, 100, 255),
        (100, 131, 100, 255),   # dg=+31
        (100, 100, 100, 255),   # dg=-31
    ]
    await tb.check_frame(pixels, 3, 1)


@cocotb.test()
async def test_rgb(dut):
    """QOI_OP_RGB: large color jump, alpha unchanged."""
    tb = TB(dut)
    await tb.reset()
    pixels = [(0, 0, 0, 128), (255, 0, 128, 128)]
    await tb.check_frame(pixels, 2, 1)


@cocotb.test()
async def test_rgba(dut):
    """QOI_OP_RGBA: alpha change."""
    tb = TB(dut)
    await tb.reset()
    pixels = [(128, 128, 128, 255), (128, 128, 128, 0)]
    await tb.check_frame(pixels, 2, 1)


@cocotb.test()
async def test_single_pixel(dut):
    """1×1 frame."""
    tb = TB(dut)
    await tb.reset()
    await tb.check_frame([(42, 84, 168, 200)], 1, 1)


@cocotb.test()
async def test_two_consecutive_frames(dut):
    """Back-to-back frames verify LUT and prev_pixel reset between frames."""
    tb = TB(dut)
    await tb.reset()
    pixels_a = [(10, 20, 30, 255), (10, 20, 30, 255), (50, 60, 70, 255)]
    pixels_b = [(200, 100, 50, 128), (201, 101, 51, 128)]

    for pxlist, w, h in [(pixels_a, 3, 1), (pixels_b, 2, 1)]:
        got = await tb.check_frame(pxlist, w, h)
        await RisingEdge(dut.clk)


@cocotb.test()
async def test_all_same_pixels(dut):
    """200 identical pixels → multiple 62-pixel RUN chunks."""
    tb = TB(dut)
    await tb.reset()
    pixels = [(77, 88, 99, 255)] * 200
    await tb.check_frame(pixels, 200, 1)


@cocotb.test()
async def test_backpressure_output(dut):
    """Verify correct output when m_axis_tready is randomly de-asserted."""
    tb = TB(dut)
    await tb.reset()
    pixels = [(random.randint(0, 255),) * 4 for _ in range(20)]
    await tb.check_frame(pixels, 20, 1, output_bp=True)


@cocotb.test()
async def test_backpressure_input(dut):
    """Verify correct output when input is randomly stalled."""
    tb = TB(dut)
    await tb.reset()
    pixels = [(random.randint(0, 255),) * 4 for _ in range(20)]
    await tb.check_frame(pixels, 20, 1, input_bp=True)


# ── Chunk-type transition tests ───────────────────────────────────────────

def _diff_pixel(base, dr, dg, db):
    r, g, b, a = base
    return ((r + dr) & 0xFF, (g + dg) & 0xFF, (b + db) & 0xFF, a)


def _luma_pixel(base, dg, dr_offset, db_offset):
    r, g, b, a = base
    dr = dr_offset + dg
    db = db_offset + dg
    return ((r + dr) & 0xFF, (g + dg) & 0xFF, (b + db) & 0xFF, a)


async def _transition(dut, pixels):
    tb = TB(dut)
    await tb.reset()
    w = len(pixels)
    await tb.check_frame(pixels, w, 1)


@cocotb.test()
async def test_run_to_rgb(dut):
    base = (10, 20, 30, 255)
    await _transition(dut, [base]*3 + [(200, 100, 50, 255)])


@cocotb.test()
async def test_run_to_diff(dut):
    base = (100, 100, 100, 255)
    await _transition(dut, [base]*3 + [_diff_pixel(base, 1, -1, 0)])


@cocotb.test()
async def test_run_to_luma(dut):
    base = (100, 100, 100, 255)
    await _transition(dut, [base]*3 + [_luma_pixel(base, 10, 2, -3)])


@cocotb.test()
async def test_run_to_index(dut):
    px_a = (10, 20, 30, 255)
    px_b = (50, 60, 70, 255)
    await _transition(dut, [px_a, px_b, px_b, px_a])  # second px_a via INDEX


@cocotb.test()
async def test_diff_to_run(dut):
    base = (100, 100, 100, 255)
    diff = _diff_pixel(base, 1, 0, -1)
    await _transition(dut, [base, diff] + [diff]*3)


@cocotb.test()
async def test_diff_to_luma(dut):
    base = (100, 100, 100, 255)
    diff = _diff_pixel(base, 1, -1, 1)
    luma = _luma_pixel(diff, 15, 3, -2)
    await _transition(dut, [base, diff, luma])


@cocotb.test()
async def test_diff_to_rgb(dut):
    base = (100, 100, 100, 255)
    diff = _diff_pixel(base, 1, -1, 0)
    await _transition(dut, [base, diff, (200, 50, 150, 255)])


@cocotb.test()
async def test_diff_to_index(dut):
    px_a = (50, 60, 70, 255)
    base = (100, 100, 100, 255)
    diff = _diff_pixel(base, 0, 1, -1)
    await _transition(dut, [px_a, base, diff, px_a])


@cocotb.test()
async def test_luma_to_run(dut):
    base = (100, 100, 100, 255)
    luma = _luma_pixel(base, 8, -2, 3)
    await _transition(dut, [base, luma] + [luma]*4)


@cocotb.test()
async def test_luma_to_diff(dut):
    base = (100, 100, 100, 255)
    luma = _luma_pixel(base, 10, 0, -1)
    diff = _diff_pixel(luma, -1, 1, 0)
    await _transition(dut, [base, luma, diff])


@cocotb.test()
async def test_luma_to_rgb(dut):
    base = (100, 100, 100, 255)
    luma = _luma_pixel(base, 5, 2, -2)
    await _transition(dut, [base, luma, (10, 200, 100, 255)])


@cocotb.test()
async def test_luma_to_index(dut):
    px_a = (20, 40, 60, 255)
    base = (100, 100, 100, 255)
    luma = _luma_pixel(base, 5, 0, 0)
    await _transition(dut, [px_a, base, luma, px_a])


@cocotb.test()
async def test_rgb_to_run(dut):
    px = (200, 100, 50, 255)
    await _transition(dut, [(0, 0, 0, 255), px] + [px]*4)


@cocotb.test()
async def test_rgb_to_diff(dut):
    base = (0, 0, 0, 255)
    px = (200, 100, 50, 255)
    diff = _diff_pixel(px, 1, -1, 0)
    await _transition(dut, [base, px, diff])


@cocotb.test()
async def test_rgb_to_luma(dut):
    base = (0, 0, 0, 255)
    px = (100, 100, 100, 255)
    luma = _luma_pixel(px, 12, -2, 3)
    await _transition(dut, [base, px, luma])


@cocotb.test()
async def test_rgb_to_index(dut):
    px_a = (100, 100, 100, 255)
    px_b = (200, 50, 150, 255)
    await _transition(dut, [px_a, px_b, px_a])


@cocotb.test()
async def test_rgba_to_run(dut):
    px = (128, 64, 32, 128)
    await _transition(dut, [(0, 0, 0, 255), px] + [px]*3)


@cocotb.test()
async def test_rgba_to_rgb(dut):
    px_rgba = (128, 64, 32, 128)
    px_rgb  = (10, 20, 30, 128)
    await _transition(dut, [(0, 0, 0, 255), px_rgba, px_rgb])


@cocotb.test()
async def test_index_to_run(dut):
    px_a = (50, 60, 70, 255)
    px_b = (80, 90, 100, 255)
    # px_a at start, px_b, then px_a via INDEX, then run of px_a
    await _transition(dut, [px_a, px_b, px_a, px_a, px_a])


@cocotb.test()
async def test_index_to_diff(dut):
    px_a = (100, 100, 100, 255)
    px_b = (50, 60, 70, 255)
    diff = _diff_pixel(px_a, 0, 1, -1)
    await _transition(dut, [px_a, px_b, px_a, diff])


# ── Header sideband test ──────────────────────────────────────────────────

@cocotb.test()
async def test_header_sideband(dut):
    """Verify cfg_* outputs carry header fields correctly."""
    tb = TB(dut)
    await tb.reset()

    width, height = 17, 5
    pixels = [(random.randint(0,255),)*4 for _ in range(width * height)]
    qoi_bytes = qoi_ref.encode(pixels, width, height, channels=4, colorspace=0)

    send = cocotb.start_soon(tb.send_qoi_stream(qoi_bytes))
    got  = await tb.collect_pixels()
    await send

    assert int(dut.m_cfg_width.value)      == width,  f"width: {int(dut.m_cfg_width.value)}"
    assert int(dut.m_cfg_height.value)     == height, f"height: {int(dut.m_cfg_height.value)}"
    assert int(dut.m_cfg_channels.value)   == 4
    assert int(dut.m_cfg_colorspace.value) == 0


# ── Integration test ──────────────────────────────────────────────────────

@cocotb.test()
async def test_random_image(dut):
    """Encode a random 16×8 RGBA image and verify pixel-perfect decode."""
    tb = TB(dut)
    await tb.reset()
    random.seed(42)
    w, h = 16, 8
    pixels = [(random.randint(0,255),)*4 for _ in range(w * h)]
    await tb.check_frame(pixels, w, h)
