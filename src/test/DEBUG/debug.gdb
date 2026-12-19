# The session of testbench/debug_flow.py, which sets $sim_out before sourcing it. Each `echo CHECK` line starts a block
# that the flow compares.
set confirm off
set pagination off
set remotetimeout 600
target extended-remote 127.0.0.1:3333
# The clock of the simulation stops while the reset input is active, so the first reset the synchronous logic sees is
# the one the debugger asks for (ndmreset).
echo CHECK reset\n
monitor reset halt
flushregs
info registers pc
echo CHECK registers\n
info registers misa
echo CHECK load\n
load
compare-sections
echo CHECK breakpoint\n
break Accumulate
continue
backtrace
p x
p/x $pc
echo CHECK memory\n
set var counter = 100
p counter
x/2wx &table
echo CHECK step\n
stepi
info registers pc
finish
p counter
delete
echo CHECK hardware\n
hbreak Collatz
continue
delete
watch traced
continue
delete
echo CHECK trace\n
break Work
jump _start
delete
