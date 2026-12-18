# Builds the PYNQ-Z2 bitstream: the Zynq PS (DDR, a 50 MHz PL clock, HP0 and
# HP1 for the caches, GP0 for the control block) and anv32 as a module
# reference (anv32_pynq_bd), in a block design. Run from the repository root:
#
#   vivado -mode batch -source fpga/pynq/build.tcl
#
# Results go to build/pynq/: anv32_pynq.bit, anv32_pynq.xsa (for run_doom.tcl),
# timing.rpt and utilization.rpt. Needs the PYNQ-Z2 board files, which give
# the PS its DDR and MIO settings.
#
# Not run yet: written without a Vivado at hand, so expect to fix things on
# the first run.

set repo [file normalize [file join [file dirname [info script]] .. ..]]
set out  [file join $repo build pynq]

create_project -force anv32_pynq [file join $out project] -part xc7z020clg400-1

set board [lindex [get_board_parts -quiet *pynq-z2*] end]
if {$board eq ""} {
    error "PYNQ-Z2 board files not found; install them so the PS gets the board's DDR settings"
}
set_property board_part $board [current_project]

# ---- Sources ---------------------------------------------------------------
proc sv_files {dir} {
    set files [glob -nocomplain -directory $dir *.sv]
    foreach sub [glob -nocomplain -type d -directory $dir *] {
        set files [concat $files [sv_files $sub]]
    }
    return $files
}

add_files [sv_files [file join $repo rtl]]
add_files [list [file join $repo fpga pynq anv32_ps_ctrl.sv] \
                [file join $repo fpga pynq anv32_pynq.sv] \
                [file join $repo fpga pynq anv32_pynq_bd.v]]
add_files -fileset constrs_1 [file join $repo fpga pynq pynq_z2.xdc]
update_compile_order -fileset sources_1

# ---- Block design ----------------------------------------------------------
create_bd_design system

create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7:5.5 ps7
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
    -config {make_external "FIXED_IO, DDR" apply_board_preset "1" Master "Disable" Slave "Disable"} \
    [get_bd_cells ps7]
set_property -dict [list \
    CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ {50} \
    CONFIG.PCW_USE_M_AXI_GP0 {1} \
    CONFIG.PCW_USE_S_AXI_HP0 {1} \
    CONFIG.PCW_S_AXI_HP0_DATA_WIDTH {64} \
    CONFIG.PCW_USE_S_AXI_HP1 {1} \
    CONFIG.PCW_S_AXI_HP1_DATA_WIDTH {64} \
] [get_bd_cells ps7]

create_bd_cell -type module -reference anv32_pynq_bd anv32
create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 rst
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_interconnect:2.1 ctrl_ic
set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {1}] [get_bd_cells ctrl_ic]

# One clock for everything
foreach pin {anv32/clk ps7/M_AXI_GP0_ACLK ps7/S_AXI_HP0_ACLK ps7/S_AXI_HP1_ACLK
             rst/slowest_sync_clk ctrl_ic/ACLK ctrl_ic/S00_ACLK ctrl_ic/M00_ACLK} {
    connect_bd_net [get_bd_pins ps7/FCLK_CLK0] [get_bd_pins $pin]
}
connect_bd_net [get_bd_pins ps7/FCLK_RESET0_N] [get_bd_pins rst/ext_reset_in]
foreach pin {anv32/resetn ctrl_ic/S00_ARESETN ctrl_ic/M00_ARESETN} {
    connect_bd_net [get_bd_pins rst/peripheral_aresetn] [get_bd_pins $pin]
}
connect_bd_net [get_bd_pins rst/interconnect_aresetn] [get_bd_pins ctrl_ic/ARESETN]

# GP0 -> control block; the caches -> DDR through HP0 (instructions) and HP1 (data)
connect_bd_intf_net [get_bd_intf_pins ps7/M_AXI_GP0] [get_bd_intf_pins ctrl_ic/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins ctrl_ic/M00_AXI] [get_bd_intf_pins anv32/s_axi_ctrl]
connect_bd_intf_net [get_bd_intf_pins anv32/m_axi_i] [get_bd_intf_pins ps7/S_AXI_HP0]
connect_bd_intf_net [get_bd_intf_pins anv32/m_axi_d] [get_bd_intf_pins ps7/S_AXI_HP1]

create_bd_port -dir O -from 3 -to 0 leds
connect_bd_net [get_bd_pins anv32/leds] [get_bd_ports leds]

# Addresses: the control block at 0x43C0_0000 for the PS; the caches see DDR
assign_bd_address
set ctrl_seg [get_bd_addr_segs -of_objects [get_bd_addr_spaces ps7/Data] -filter {NAME =~ "*anv32*"}]
set_property offset 0x43C00000 $ctrl_seg
set_property range 4K $ctrl_seg

validate_bd_design
save_bd_design

make_wrapper -files [get_files system.bd] -top
add_files -norecurse [file join $out project anv32_pynq.gen sources_1 bd system hdl system_wrapper.v]
set_property top system_wrapper [current_fileset]
update_compile_order -fileset sources_1

# ---- Build -----------------------------------------------------------------
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {
    error "implementation did not finish; see the run logs in [file join $out project]"
}

open_run impl_1
report_timing_summary -file [file join $out timing.rpt]
report_utilization -file [file join $out utilization.rpt]
file copy -force [lindex [glob [file join $out project anv32_pynq.runs impl_1 *.bit]] 0] \
    [file join $out anv32_pynq.bit]
write_hw_platform -fixed -include_bit -force -file [file join $out anv32_pynq.xsa]
puts "built [file join $out anv32_pynq.bit]; timing in [file join $out timing.rpt]"
