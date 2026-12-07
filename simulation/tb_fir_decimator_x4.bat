
iverilog.exe -DSIMULATION -o .\tb_fir_decimator_x4.vvp .\tb_fir_decimator_x4.v ..\source\fir_decimator_x4.v
pause 

vvp.exe .\tb_fir_decimator_x4.vvp
del .\tb_fir_decimator_x4.vvp
pause 

gtkwave tb_fir_decimator_x4.vcd
