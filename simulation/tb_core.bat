
iverilog -DSIMULATION -o tb_core.vvp ../source/core.v tb_core.v
pause

vvp tb_core.vvp
del tb_core.vvp
pause 

gtkwave tb_core.vcd
