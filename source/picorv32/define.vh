/*
 * define.vh - FPGA 工程全局宏
 *
 * 需要这些宏的源文件在文件头以 `include "define.vh"` 引入。
 *
 * 注意：必须在 picorv32.v 之前被包含——`PICORV32_REGS` 决定软核使用哪个
 * 寄存器堆实现（本工程使用 picosoc_regs，ENABLE_IRQ_QREGS=1 时为 36 项）。
 */

`ifndef DEFINE_VH
`define DEFINE_VH

// 寄存器堆：使用工程自带的 picosoc_regs
`ifndef PICORV32_REGS
`ifdef PICORV32_V
`error "define.vh must be included before picorv32.v!"
`endif
`define PICORV32_REGS picosoc_regs
`endif

// RAM 从机实现（FPGA 块 RAM）
`ifndef PICOSOC_MEM
`define PICOSOC_MEM picosoc_bram
`endif

// 关闭 picorv32_wb
`ifndef PICORV32_WB
// `define PICORV32_WB 1
`endif

// UART 模块选择：定义 USE_OPTUART 使用 optuart（多数表决采样，容错更强），
// 否则使用 simpleuart。二者寄存器接口一致，可直接替换。
`ifndef PICOSOC_UART
`define PICOSOC_UART optuart
//`define PICOSOC_UART simpleuart
`endif

// 标记 picosoc 相关文件已被读入（用于检查文件读入顺序）
`define PICOSOC_V

`endif // DEFINE_VH
