# Vivado non-project full implementation flow
# Usage: vivado -mode batch -source syn.tcl
# Outputs: reports under syn/reports/

set part "xc7a35tcpg236-1"
set top  "qoi_decoder_top"

set script_dir [file dirname [file normalize [info script]]]
set src_dir    [file join $script_dir "../src"]
set rpt_dir    [file join $script_dir "reports"]
file mkdir $rpt_dir

# -------------------------------------------------------------------------
# Read sources
# -------------------------------------------------------------------------
read_verilog -sv [file join $src_dir "taxi_axis_if.sv"]
read_verilog -sv [file join $src_dir "taxi_axis_fifo.sv"]
read_verilog -sv [file join $src_dir "qoi_unpacker.sv"]
read_verilog -sv [file join $src_dir "qoi_chunk_dec.sv"]
read_verilog -sv [file join $src_dir "qoi_pixel_rec.sv"]
read_verilog -sv [file join $src_dir "qoi_decoder.sv"]
read_verilog -sv [file join $script_dir "qoi_decoder_top.sv"]

# -------------------------------------------------------------------------
# Constraints: 120 MHz clock
# -------------------------------------------------------------------------
read_xdc [file join $script_dir "timing.xdc"]

# -------------------------------------------------------------------------
# Synthesize
# -------------------------------------------------------------------------
synth_design -top $top -part $part -mode out_of_context
report_utilization       -file [file join $rpt_dir "utilization_synth.rpt"]
report_timing_summary    -file [file join $rpt_dir "timing_synth.rpt"] -max_paths 5
puts "\n=== Synthesis done ==="

# -------------------------------------------------------------------------
# Optimize
# -------------------------------------------------------------------------
opt_design
puts "\n=== opt_design done ==="

# -------------------------------------------------------------------------
# Place
# -------------------------------------------------------------------------
place_design
phys_opt_design
report_utilization       -file [file join $rpt_dir "utilization_placed.rpt"]
report_timing_summary    -file [file join $rpt_dir "timing_placed.rpt"] -max_paths 5
puts "\n=== Place done ==="

# -------------------------------------------------------------------------
# Route
# -------------------------------------------------------------------------
route_design
phys_opt_design
report_utilization       -file [file join $rpt_dir "utilization_routed.rpt"]
report_timing_summary    -file [file join $rpt_dir "timing_routed.rpt"] -max_paths 10
report_clock_interaction -file [file join $rpt_dir "clock_interaction.rpt"]
report_power             -file [file join $rpt_dir "power.rpt"]
puts "\n=== Route done. Reports written to $rpt_dir ==="
