# vivado -mode batch -source fpga/pynq/create_project.tcl -tclargs build/pynq [build|project] [board repo] [MHz] [MUL_PIPE]
# Needs the TUL PYNQ-Z2 board files installed in Vivado. Board preset supplies
# DDR/MIO settings; no hand-written DDR timing values are assumed here.
set root [file normalize [file join [file dirname [info script]] ../..]]
cd $root
set out [file normalize [expr {[llength $argv] ? [lindex $argv 0] : "build/pynq"}]]
if {[llength $argv] > 2 && [lindex $argv 2] ne ""} {
    set_param board.repoPaths [concat [get_param board.repoPaths] [list [file normalize [lindex $argv 2]]]]
}
set mhz      [expr {[llength $argv] > 3 ? [lindex $argv 3] : 25}]
set mul_pipe [expr {[llength $argv] > 4 ? [lindex $argv 4] : 0}]
set cpu_hz   [expr {$mhz * 1000000}]
if {[file exists $out/anv32.xpr]} { error "Project already exists: $out/anv32.xpr" }
set boards [get_board_parts -quiet *pynq-z2*]
if {![llength $boards]} { error "Install the TUL PYNQ-Z2 Vivado board files first (see docs/pynq_doom.md)." }
create_project anv32 $out -part xc7z020clg400-1
set_property board_part [lindex $boards end] [current_project]
proc rtl_sources {directory} {
    set files [glob -nocomplain -types f -directory $directory *.sv]
    foreach child [glob -nocomplain -types d -directory $directory *] {
        set files [concat $files [rtl_sources $child]]
    }
    return $files
}
add_files [concat [rtl_sources $root/rtl] {fpga/pynq/anv32_pynq.sv fpga/pynq/anv32_hdmi_tx.sv}]
add_files -fileset constrs_1 {fpga/pynq/leds.xdc fpga/pynq/hdmi.xdc}
set_property used_in_synthesis false [get_files hdmi.xdc]
update_compile_order -fileset sources_1
create_bd_design anv32_system
create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7:5.5 ps
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
    -config {make_external "FIXED_IO, DDR" apply_board_preset "1" Master "Disable" Slave "Disable"} [get_bd_cells ps]
set_property -dict [list CONFIG.PCW_USE_M_AXI_GP0 {1} CONFIG.PCW_USE_S_AXI_HP0 {1} \
    CONFIG.PCW_USE_S_AXI_HP1 {1} CONFIG.PCW_USE_S_AXI_HP2 {1} CONFIG.PCW_S_AXI_HP2_DATA_WIDTH {64} CONFIG.PCW_S_AXI_HP0_DATA_WIDTH {64} \
    CONFIG.PCW_S_AXI_HP1_DATA_WIDTH {64} CONFIG.PCW_EN_CLK0_PORT {1} \
    CONFIG.PCW_M_AXI_GP0_FREQMHZ $mhz \
    CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ $mhz] [get_bd_cells ps]
create_bd_cell -type module -reference anv32_pynq cpu
set_property -dict [list CONFIG.CLK_FREQ $cpu_hz CONFIG.MUL_PIPE $mul_pipe] [get_bd_cells cpu]
create_bd_cell -type module -reference anv32_hdmi_tx hdmi
set_property CONFIG.CLK_MHZ $mhz [get_bd_cells hdmi]
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_interconnect:2.1 control
set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {1}] [get_bd_cells control]
connect_bd_intf_net [get_bd_intf_pins ps/M_AXI_GP0] [get_bd_intf_pins control/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins control/M00_AXI] [get_bd_intf_pins cpu/s_axi]
connect_bd_intf_net [get_bd_intf_pins cpu/m_axi_i] [get_bd_intf_pins ps/S_AXI_HP0]
connect_bd_intf_net [get_bd_intf_pins cpu/m_axi_d] [get_bd_intf_pins ps/S_AXI_HP1]
connect_bd_intf_net [get_bd_intf_pins cpu/m_axi_v] [get_bd_intf_pins ps/S_AXI_HP2]
create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 reset
create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 locked
set_property CONFIG.CONST_VAL 1 [get_bd_cells locked]
create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 zero
set_property CONFIG.CONST_VAL 0 [get_bd_cells zero]
# ext_reset_in takes its polarity from FCLK_RESET0_N. aux_reset_in is active low
# by default: tied to 0 it would hold the whole design in reset.
connect_bd_net [get_bd_pins locked/dout] [get_bd_pins reset/dcm_locked] [get_bd_pins reset/aux_reset_in]
connect_bd_net [get_bd_pins zero/dout] [get_bd_pins reset/mb_debug_sys_rst]
connect_bd_net [get_bd_pins ps/FCLK_RESET0_N] [get_bd_pins reset/ext_reset_in]
connect_bd_net [get_bd_pins ps/FCLK_CLK0] [get_bd_pins cpu/clk_i] \
    [get_bd_pins ps/M_AXI_GP0_ACLK] [get_bd_pins ps/S_AXI_HP0_ACLK] \
    [get_bd_pins ps/S_AXI_HP1_ACLK] [get_bd_pins ps/S_AXI_HP2_ACLK] [get_bd_pins hdmi/clk_i] [get_bd_pins reset/slowest_sync_clk] \
    [get_bd_pins control/ACLK] [get_bd_pins control/S00_ACLK] [get_bd_pins control/M00_ACLK]
connect_bd_net [get_bd_pins reset/interconnect_aresetn] [get_bd_pins control/ARESETN]
connect_bd_net [get_bd_pins reset/peripheral_aresetn] [get_bd_pins cpu/rst_n_i] [get_bd_pins hdmi/rst_n_i] \
    [get_bd_pins control/S00_ARESETN] [get_bd_pins control/M00_ARESETN]
make_bd_pins_external [get_bd_pins cpu/debug_leds]
set_property name debug_leds [get_bd_ports debug_leds_0]
foreach {from to} {hdmi/pixel_o cpu/pixel_i hdmi/pixel_reset_o cpu/pixel_reset_i cpu/rgb_o hdmi/rgb_i
                   cpu/de_o hdmi/de_i cpu/hsync_o hdmi/hsync_i cpu/vsync_o hdmi/vsync_i} {
    connect_bd_net [get_bd_pins $from] [get_bd_pins $to]
}
foreach pin {hdmi_data_p hdmi_data_n hdmi_clk_p hdmi_clk_n} {
    make_bd_pins_external [get_bd_pins hdmi/$pin]
    set_property name $pin [get_bd_ports ${pin}_0]
}
set ctrl_segment [get_bd_addr_segs -of_objects [get_bd_intf_pins cpu/s_axi]]
if {[llength $ctrl_segment] != 1} { error "Expected one AXI-Lite register segment, got $ctrl_segment" }
assign_bd_address -offset 0x43C00000 -range 4K \
    -target_address_space [get_bd_addr_spaces ps/Data] $ctrl_segment -force
assign_bd_address
validate_bd_design
if {[get_property CONFIG.C_AUX_RESET_HIGH [get_bd_cells reset]] != 0 || [get_property CONFIG.C_EXT_RESET_HIGH [get_bd_cells reset]] != 0} {
    error "Reset polarity differs from the connections above"
}
save_bd_design
generate_target all [get_files anv32_system.bd]
add_files [make_wrapper -files [get_files anv32_system.bd] -top]
set_property top anv32_system_wrapper [current_fileset]
update_compile_order -fileset sources_1
if {[lindex $argv 1] eq "build"} {
    launch_runs impl_1 -to_step write_bitstream -jobs 4
    wait_on_run impl_1
    if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} { error "Implementation failed" }
    open_run impl_1
    report_timing_summary -file $out/timing_summary.rpt
    report_utilization -file $out/utilization.rpt
    set setup_path [get_timing_paths -setup -max_paths 1]
    set hold_path [get_timing_paths -hold -max_paths 1]
    if {![llength $setup_path] || ![llength $hold_path]} { error "Missing routed timing paths" }
    set setup_slack [get_property SLACK $setup_path]
    set hold_slack [get_property SLACK $hold_path]
    if {$setup_slack < 0 || $hold_slack < 0} { error "Timing not met; inspect timing_summary.rpt" }
    set summary [open $out/summary.json w]
    puts $summary [format {{"cpu_hz":%d,"mul_pipe":%d,"setup_slack_ns":%s,"hold_slack_ns":%s,"timing_met":true}} $cpu_hz $mul_pipe $setup_slack $hold_slack]
    close $summary
    file copy -force $out/anv32.runs/impl_1/anv32_system_wrapper.bit $out/anv32.bit
    file copy -force $out/anv32.gen/sources_1/bd/anv32_system/hw_handoff/anv32_system.hwh $out/anv32.hwh
    # For JTAG loading without PYNQ Linux (run_doom.tcl)
    write_hw_platform -fixed -include_bit -force -file $out/anv32.xsa
    puts "Overlay: $out/anv32.bit and $out/anv32.hwh"
}
