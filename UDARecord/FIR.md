
## UDA使用2：FIR模块的实现

### 1. 目标

* 对于Power开根，Power是Q58.8格式66-bit无符号整数，输出Q29.4格式33-bit无符号整数

### 2. Prompt与 AI 迭代过程

#### 第一轮：

**Prompt：**


**迭代过程**：

**sqrt module：**

```verilog
```

#### 第二轮：

**迭代过程**：uda修改了measure模块中的处理逻辑中的一些小bug，包括ans位宽、移位bit数

**Prompt：**

**AI 回答核心代码：**

```verilog

```

### 3. 调试与最终采纳的逻辑说明

* **调试过程**：
* **采纳理由**：

---
