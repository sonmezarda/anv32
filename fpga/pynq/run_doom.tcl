# Runs a program on the PYNQ-Z2 over JTAG, with nothing running on the PS:
# programs the bitstream, brings up the PS (DDR) from the XSA, copies the
# program into DDR, starts anv32 through the control block (anv32_ps_ctrl),
# then prints the console and saves each frame the program reports.
#
#   xsct fpga/pynq/run_doom.tcl build/pynq/anv32_pynq.bit build/pynq/anv32_pynq.xsa \
#        build/doom/doom.bin [frames.bin] [max frames]
#
# frames.bin has the format of tb_platform's frame dump, so
# tools/doom_frames.py turns it into pictures. The program is the same image
# that runs in simulation (linked at 0x80000000, with its simulation device
# at 0x20000000 answered by the control block).
#
# Not run yet: written without the board at hand.

lassign $argv bitfile xsa program frames_file max_frames
if {$program eq ""} {
    error "usage: xsct run_doom.tcl <bitstream> <xsa> <program.bin> \[frames.bin\] \[max frames\]"
}
if {$max_frames eq ""} { set max_frames 0 }

set CTRL      0x43C00000
set DDR_BASE  0x10000000
proc ctrl {offset} { return [expr {$::CTRL + $offset}] }
proc phys {core_addr} { return [expr {$core_addr - 0x80000000 + $::DDR_BASE}] }

# Extract the PS init script from the XSA before touching the board.
set xsa [file normalize $xsa]
close [file tempfile ps_init]
try {
    exec unzip -p $xsa ps7_init.tcl > $ps_init

    connect
    targets -set -nocase -filter {name =~ "*APU*"}
    rst -system
    after 1000
    fpga -file $bitfile
    loadhw $xsa
    source $ps_init
    ps7_init
    ps7_post_config
} finally {
    file delete $ps_init
}

targets -set -nocase -filter {name =~ "*Cortex-A9*#0"}
stop

mwr [ctrl 0x00] 0
set drain_deadline [expr {[clock milliseconds] + 1000}]
while {[mrd -value [ctrl 0x08]] & 4} {
    if {[clock milliseconds] >= $drain_deadline} {
        error "anv32 DDR transactions did not drain after clearing RUN"
    }
    after 1
}
dow -data $program $DDR_BASE
mwr [ctrl 0x04] $DDR_BASE
mwr [ctrl 0x00] 1
puts "anv32 running from DDR at [format 0x%08x $DDR_BASE]"

set fd ""
if {$frames_file ne ""} { set fd [open $frames_file wb] }
set seen 0
set tmp [file join [file dirname [file normalize $program]] frame.tmp]

proc append_words {fd tmp addr words} {
    mrd -bin -file $tmp $addr $words
    set in [open $tmp rb]
    puts -nonewline $fd [read $in]
    close $in
}

while {1} {
    # Console
    while {[expr {[mrd -value [ctrl 0x08]] & 2}]} {
        set c [mrd -value [ctrl 0x10]]
        if {$c & 0x100} { puts -nonewline [format %c [expr {$c & 0xFF}]] }
    }
    flush stdout

    # Frames
    set frames [mrd -value [ctrl 0x14]]
    if {$frames != $seen} {
        set seen $frames
        puts "\[pynq\] frame $frames"
        if {$fd ne ""} {
            append_words $fd $tmp [phys [mrd -value [ctrl 0x1C]]] 256
            append_words $fd $tmp [phys [mrd -value [ctrl 0x18]]] 16000
            flush $fd
        }
    }

    if {[expr {[mrd -value [ctrl 0x08]] & 1}]} {
        puts "\[pynq\] exit code [mrd -value [ctrl 0x0C]]"
        break
    }
    if {$max_frames != 0 && $seen >= $max_frames} {
        puts "\[pynq\] stopped after $seen frames"
        break
    }
    after 50
}

if {$fd ne ""} { close $fd }
file delete -force $tmp
