
iverilog -DSIMULATION -o tb_measure.vvp tb_measure.v ../source/measure.v ../source/core.v 
pause

vvp tb_measure.vvp
del tb_measure.vvp
pause 

gtkwave tb_measure.vcd
