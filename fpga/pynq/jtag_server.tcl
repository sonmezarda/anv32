# Board access over JTAG for tools/anv32_jtag.py, which starts this in xsdb.
# No software runs on the PS: its registers set up DDR, clocks and level
# shifters (ps7_init.tcl from the Vivado hardware export), and the halted
# Cortex-A9 is only the debugger's way to DDR and the mailbox.
#
#   xsdb jtag_server.tcl <bitstream> <ps7_init.tcl>
#
# Then one command per line on stdin, one answer per line on stdout. Answers
# start with "@ok" or "@error"; anything else is tool chatter.
#   r <addr>                 read a word
#   w <addr> <value>         write a word
#   load <addr> <file>       copy a file into memory
#   save <addr> <words> <file>
#   quit

fconfigure stdout -buffering line
proc answer {status text} {
    puts "@$status [string map {\n { } \r {}} $text]"
    flush stdout
}

set stuck "the board is connected, but its ARM debug port does not answer. The boot\
    jumper is only read at power-on: with it on JTAG, switch the board off, wait\
    a few seconds and switch it on again"

if {[catch {
    lassign $argv bitstream ps7_init
    connect
    # The cable takes a moment to show up; each try also waits a few seconds itself
    for {set try 0} {[catch {targets -set -nocase -filter {name =~ "APU*"}}]} {incr try} {
        if {$try == 3} {
            if {[string match *xc7z* [targets]]} { error $stuck }
            error "no Zynq on JTAG: check power, the USB cable, and that Vivado's hardware manager is closed"
        }
        # A debug port left in an error state hides the APU until it is reset
        catch {targets -set -nocase -filter {name =~ "DAP*"} -timeout 1; rst -dap}
        after 250
    }
    if {[catch {rst -system} message]} { error "$stuck ($message)" }
    after 1000
    fpga -file $bitstream
    source $ps7_init
    ps7_init
    ps7_post_config
    targets -set -nocase -filter {name =~ "*Cortex-A9*#0"}
    catch {stop}
    configparams force-mem-accesses 1
} message]} {
    answer error $message
    exit 1
}
answer ok ready

while {[gets stdin line] >= 0} {
    if {[catch {
        switch [lindex $line 0] {
            r       { set result [format 0x%08x [mrd -value [lindex $line 1]]] }
            w       { mwr [lindex $line 1] [lindex $line 2]; set result "" }
            load    { dow -data [lindex $line 2] [lindex $line 1]; set result "" }
            save    { mrd -bin -file [lindex $line 3] [lindex $line 1] [lindex $line 2]; set result "" }
            quit    { answer ok bye; exit 0 }
            default { error "unknown command: $line" }
        }
    } message]} {
        answer error $message
    } else {
        answer ok $result
    }
}
