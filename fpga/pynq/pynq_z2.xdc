# PYNQ-Z2 pins used by the anv32 build: the four user LEDs (LD0-LD3).
# Everything else the design needs (DDR, clock, reset) comes from the PS.
# Checked against neither the board nor its master XDC yet; compare before
# the first bitstream.
set_property -dict {PACKAGE_PIN R14 IOSTANDARD LVCMOS33} [get_ports {leds[0]}]
set_property -dict {PACKAGE_PIN P14 IOSTANDARD LVCMOS33} [get_ports {leds[1]}]
set_property -dict {PACKAGE_PIN N16 IOSTANDARD LVCMOS33} [get_ports {leds[2]}]
set_property -dict {PACKAGE_PIN M14 IOSTANDARD LVCMOS33} [get_ports {leds[3]}]
