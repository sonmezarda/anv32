# PYNQ-Z2 user LEDs. PS DDR/FIXED_IO pins and FCLK constraints come from the
# processing_system7 board preset and generated IP constraints.
set_property -dict {PACKAGE_PIN R14 IOSTANDARD LVCMOS33} [get_ports {debug_leds[0]}]
set_property -dict {PACKAGE_PIN P14 IOSTANDARD LVCMOS33} [get_ports {debug_leds[1]}]
set_property -dict {PACKAGE_PIN N16 IOSTANDARD LVCMOS33} [get_ports {debug_leds[2]}]
set_property -dict {PACKAGE_PIN M14 IOSTANDARD LVCMOS33} [get_ports {debug_leds[3]}]
set_false_path -to [get_ports {debug_leds[*]}]
